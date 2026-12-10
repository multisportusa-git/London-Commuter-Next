import Presentation
import Application
import Domain
import CoreLocation
import SwiftUI
import MapKit

// Drill-down screen reached by tapping a board row's expected time: a
// big dynamic countdown ring (the iOS 26/27 Live-Activity/Dynamic-Island
// look JB asked for) with the time/destination/platform/line detail
// below it, widget-card style. New feature, 2026-10-04.
//
// Walk-time/leave-by row added (Apple Maps integration, build 8 — see
// apple-maps-implementation-plan.md §3.2): a single "N min walk · leave
// by HH:MM" line computed via MKDirections, shown only when both
// location access and the station's coordinates are available — never
// blocks or alters the ring/detail card above it.
struct CountdownView: View {
    let departure: Departure
    let station: Station

    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var systemScheme
    // Change 161 (R113): the ring is no longer measured from a point captured when this view appears (any
    // re-appearance reset it, so it read as a full uniform ring at 8:21 and at 3:12); CountdownModel (CommuterCore)
    // draws the remaining fraction of a fixed ten-minute window.
    @State private var walk: (seconds: Int, metres: Int)?
    /// Where the vehicle is going, for the worked-out direction when the stop has no official sign (Change 161).
    @State private var destinationCoordinate: Coordinate?
    @MainActor private static var destinationCache: [String: Coordinate] = [:]
    /// Destination names the broker search could not place, for the session: opening the screen again does not
    /// search again (a miss is not a reason to hit the broker on every open).
    @MainActor private static var destinationMisses: Set<String> = []
    /// Per-station ETA cache + 5-min rate limit (apple-maps-
    /// implementation-plan.md §3.2 step 2) — a `@MainActor` static so it
    /// survives across this view's own re-creations as the board
    /// re-pushes the same drill-down, without needing a shared
    /// singleton object elsewhere.
    @MainActor private static var etaCache: [String: (walk: (seconds: Int, metres: Int), fetchedAt: Date)] = [:]

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }

    /// Change 131: the boarding point by the row's own mode: a bus or tram stop, a pier, else a platform.
    private var pointFieldTitle: String {
        switch departure.wireMode.boardingPointKind {
        case .stopLetter, .stand: "STOP"
        case .pier: "PIER"
        case .platform, .unknown: "PLATFORM"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                let accents = readableAccents
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    countdownRing(CountdownModel(timing: departure.timing(now: context.date), now: context.date, walkSeconds: walk?.seconds), arcColor: accents.arc)
                }
                .frame(width: 260, height: 260)
                .padding(.top, 12)

                detailCard
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 40)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Countdown")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                LockButton(activeColor: tokens.accent, inactiveColor: tokens.muted)
            }
        }
        .task(id: location.location) {
            await refreshWalkTimeIfNeeded()
        }
        .task(id: departure.destination) {
            await resolveDestinationCoordinate()
        }
    }

    /// Fetches a walking ETA to `station.coordinate` via MKDirections,
    /// cached per station id for 5 minutes so re-entering this screen
    /// (or a board refresh re-pushing it) doesn't re-query every time —
    /// apple-maps-implementation-plan.md §3.2 step 2. Silently leaves
    /// `walk` nil on any failure (no permission, no coordinates, no
    /// route found) — the row just doesn't show; ring/detail card are
    /// unaffected.
    @MainActor
    private func refreshWalkTimeIfNeeded() async {
        location.requestIfNeeded()
        // A fix's mere presence is what gates this: the request itself
        // uses MKMapItem.forCurrentLocation(), not location.location's
        // value, so only its non-nil-ness matters here.
        guard let coordinate = station.coordinate, location.location != nil else { return }

        if let cached = Self.etaCache[station.id], AppAmbient.now().timeIntervalSince(cached.fetchedAt) < 300 {
            walk = cached.walk
            return
        }

        do {
            let result = try await AppAmbient.walkRouting.etaFromHere(to: coordinate)
            walk = result
            Self.etaCache[station.id] = (walk: result, fetchedAt: AppAmbient.now())
        } catch {
            walk = nil
        }
    }

    /// Change 161: a colour that reads at `minimum`:1 against every one of `backgrounds`, else the theme's ink. The
    /// Monochrome palette's accent (#C9C9C1) is about 1.6:1 on white: the ring arc vanished and "Directions" looked
    /// disabled. A colour that cannot be read back as sRGB counts as failing, so it also becomes the ink.
    private func readable(_ color: Color, on backgrounds: [Color], minimum: Double) -> Color {
        guard let hex = color.hexString else { return tokens.ink }
        let passes = backgrounds.allSatisfy { background in
            guard let backgroundHex = background.hexString else { return false }
            return ColorContrast.ratio(hex, backgroundHex) >= minimum
        }
        return passes ? color : tokens.ink
    }

    /// The readable accent colours for the current theme, worked out once per body evaluation (a theme or palette
    /// change), not on every one-second tick of the ring.
    private var readableAccents: (arc: Color, link: Color) {
        (readable(tokens.accent, on: [tokens.divider, tokens.background], minimum: 3),
         readable(tokens.accent, on: [tokens.surface], minimum: 4.5))
    }

    /// The vehicle's destination as a coordinate, so a stop with no official sign can show the worked-out heading
    /// (Change 161). The shared terminus cache first, then a strict name match through the broker's station search
    /// (the same rule as the Leave-by board's terminus lookup); nothing is guessed, so no match is no direction.
    @MainActor
    private func resolveDestinationCoordinate() async {
        destinationCoordinate = nil
        guard SignWord.clean(departure.direction) == nil, !departure.destination.isEmpty else { return }
        let key = TripPlan.placeKey(departure.destination)
        if let known = TripPlan.terminusCoordinates[key] ?? Self.destinationCache[key] {
            destinationCoordinate = known
            return
        }
        if Self.destinationMisses.contains(key) { return }
        let display = lcDisplayName(departure.destination)
        // A failed request (offline, cancelled) is not a miss: only an answer with no match is remembered.
        guard let found = try? await AppAmbient.broker.searchStations(query: display) else { return }
        let match = found.first(where: { lcDisplayName($0.name).caseInsensitiveCompare(display) == .orderedSame && $0.coordinate != nil })
            ?? found.first(where: { TripPlan.placeKey($0.name) == key && $0.coordinate != nil })
        if let coordinate = match?.coordinate {
            Self.destinationCache[key] = coordinate
            destinationCoordinate = coordinate
        } else {
            Self.destinationMisses.insert(key)
        }
    }

    @ViewBuilder
    private func countdownRing(_ model: CountdownModel, arcColor: Color) -> some View {
        let due = model.isDue
        // The arc sits on the track, which sits on the screen background: it must read against both (3:1, a graphic).
        let arc = due ? Color(hex: "#E2667A") : arcColor
        ZStack {
            Circle()
                .stroke(tokens.divider, lineWidth: 16)
            Circle()
                .trim(from: 0, to: model.progress)
                .stroke(arc, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.9), value: model.progress)
            VStack(spacing: 6) {
                if model.isDeparted || model.notice != nil {
                    // The time has passed by more than a minute: never DUE forever, and the ring is empty. R274
                    // (Change 201): cancelled, or delayed with no estimate, says so: no countdown, no leave-by.
                    Text(model.statusLabel)
                        .font(settings.font.font(size: 20, weight: .bold))
                        .foregroundColor(tokens.ink)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                } else if due {
                    Text(model.statusLabel)
                        .font(settings.font.font(size: 40, weight: .bold))
                        .foregroundColor(tokens.ink)
                } else {
                    Text(model.label)
                        .font(.system(size: 44, weight: .bold, design: .monospaced))
                        .foregroundColor(tokens.ink)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
                Text(DepartureFormatting.clockTime(fromISO8601: departure.expectedAt))
                    .font(settings.font.font(size: 14 * 1, weight: .semibold))
                    .foregroundColor(tokens.muted)
            }
            .padding(24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.notice != nil ? model.statusLabel : model.isDeparted ? "Departed, check the board" : due ? "Due now" : model.hasTime ? "\(model.remainingSeconds / 60) minutes \(model.remainingSeconds % 60) seconds to go" : "Time unknown")
    }

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                let style = LCStyle(settings: settings, scheme: systemScheme)
                IdentityChip(line: departure.line, mode: departure.mode, style: style, compact: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(departure.destination)
                    .font(settings.font.font(size: 22, weight: .bold))
                    .foregroundColor(tokens.ink)
                // Change 161 (R113): the destination carries its direction (CLAUDE.md): the official sign alone, in
                // regular type, else the worked-out bound in italics with the compass needle. Nothing when neither
                // is known.
                if let label = CountdownModel.directionLabel(sign: departure.direction, from: station.coordinate, to: destinationCoordinate) {
                    TripDirectionText(TripDirectionModel(label))
                        .legacyBoundFace(settings.font, 14)
                        .font(settings.font.font(size: 14, weight: .regular))
                        .foregroundColor(tokens.muted)
                }
            }
            HStack(spacing: 18) {
                detailField(label: "FROM", value: station.name)
                detailField(label: pointFieldTitle, value: PlatformFormatting.cleanPlatform(departure.platform).isEmpty ? "—" : PlatformFormatting.cleanPlatform(departure.platform))
            }
            if departure.isDelayed {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Color(hex: "#E2667A"))
                        .font(.system(size: 12))
                    Text("Running \(departure.lateSeconds / 60) min late — scheduled \(DepartureFormatting.clockTime(fromISO8601: departure.scheduledAt))")
                        .font(settings.font.font(size: 12))
                        .foregroundColor(Color(hex: "#E2667A"))
                }
            }
            if let walk {
                walkRow(walk)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.surface)
        .cornerRadius(18)
    }

    /// "N min walk · leave by HH:MM" row (apple-maps-implementation-
    /// plan.md §3.2 step 3) with a Directions link that hands off to
    /// Apple Maps the same way RouteSetupView's route map does.
    ///
    /// Change 161 (R113): CountdownModel decides the words. A walk longer than the time left is "Too tight" (never
    /// "Leave now"); "Directions" and "Leave now" are drawn in a colour that reads (4.5:1) on the card.
    private func walkRow(_ walk: (seconds: Int, metres: Int)) -> some View {
        let linkColor = readableAccents.link
        return TimelineView(.periodic(from: .now, by: 5)) { context in
            let model = CountdownModel(timing: departure.timing(now: context.date), now: context.date, walkSeconds: walk.seconds)
            HStack(spacing: 10) {
                Image(systemName: "figure.walk")
                    .font(.system(size: 13))
                    .foregroundColor(tokens.muted)
                    .accessibilityHidden(true)
                walkWords(model, linkColor: linkColor, walk: walk)
                Spacer()
                if let coordinate = station.coordinate {
                    Button {
                        AppAmbient.openWalkingDirections(coordinate, station.name)
                    } label: {
                        HStack(spacing: 4) {
                            Text("Directions").underline()
                            Image(systemName: "arrow.turn.up.right").accessibilityHidden(true)
                        }
                    }
                    .font(settings.font.font(size: 12.5, weight: .bold))
                    .foregroundColor(linkColor)
                    .accessibilityLabel("Walking directions to \(station.name) in Maps")
                }
            }
        }
    }

    @ViewBuilder
    private func walkWords(_ model: CountdownModel, linkColor: Color, walk: (seconds: Int, metres: Int)) -> some View {
        switch model.leave {
        case .tooTight?:
            // Clear but not alarming: the theme's ink, bold, with a plain mark (no red).
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text(model.leaveLabel ?? "Too tight")
                    .font(settings.font.font(size: 13, weight: .bold))
            }
            .foregroundColor(tokens.ink)
        case .leaveNow?:
            Text(model.leaveLabel ?? "Leave now")
                .font(settings.font.font(size: 13, weight: .bold))
                .foregroundColor(linkColor)
        case .onTime?:
            Text(model.leaveLabel ?? "")
                .font(settings.font.font(size: 13))
                .foregroundColor(tokens.muted)
        case nil:
            // No readable departure time: only the walk, no verdict.
            Text("\(max(1, Int(safe: (Double(max(0, walk.seconds)) / 60).rounded(.up)))) min walk")
                .font(settings.font.font(size: 13))
                .foregroundColor(tokens.muted)
        }
    }

    private func detailField(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(tokens.muted)
            Text(value)
                .font(settings.font.font(size: 15, weight: .semibold))
                .foregroundColor(tokens.ink)
        }
    }
}

#Preview {
    NavigationView {
        CountdownView(
            departure: Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "3", direction: "Westbound",
                                  destination: "Liverpool Street", expectedAt: ISO8601DateFormatter().string(from: AppAmbient.now().addingTimeInterval(320)),
                                  scheduledAt: ISO8601DateFormatter().string(from: AppAmbient.now().addingTimeInterval(320)),
                                  secondsToArrive: 320, operatorName: nil, status: nil),
            station: Station(id: "1", name: "Woolwich Arsenal")
        )
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
        .environment(RiderLocation(request: {}))
    }
}


extension Color {
    /// "#RRGGBB" of this colour (sRGB), for contrast checks; nil when the colour cannot be converted (never a
    /// made-up black).
    var hexString: String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a),
              r.isFinite, g.isFinite, b.isFinite else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
