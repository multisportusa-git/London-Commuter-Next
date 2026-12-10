import Presentation
import Domain
import Application
import SwiftUI

// Clean typographic daylight board, ported from the Design canvas's
// BoardMinimal.dc.html (read this session). The mockup's terminus-
// arrival row is built on data the broker doesn't provide (an ETA at
// the final stop); rather than fabricate it, this uses the same
// Journey Planner-backed projection the App board shows.
//
// Feature parity with the App board (JB, 2026-10-05): Planned/Live,
// disruption awareness, commuter-route highlighting, arrival
// projection, and the same three-way drill-down (time/platform/
// destination) all apply here too, in this board's own fixed daylight
// palette (ThemeManager's tokens remain App-board-only, Phase 6).
struct MinimalBoardView: View {
    let station: Station
    let departures: [Departure]
    let isLoading: Bool
    let errorMessage: String?
    let isLiveMode: Bool
    let disruptions: [Disruption]
    let projectedArrivalTime: String
    let onTapStation: () -> Void
    let onRefresh: () -> Void
    let onSetLiveMode: (Bool) -> Void
    let onSetDestination: () -> Void
    /// Set when "Your commuter route only" matched nothing and every row is shown instead (B9).
    var routeNote: String? = nil

    @EnvironmentObject var settings: AppSettings

    private let ink = Color(hex: "#14171C")
    private let muted = Color(hex: "#8A8680")
    private let hairline = Color(hex: "#E2DDD2")
    private let accent = Color(hex: "#FF6A00")
    private let warn = Color(hex: "#C0392B")

    private var destinationLine: String? {
        departures.first?.destinationWithDirection
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                brandRow
                routeHeading
                modeTabs
                if let errorMessage {
                    bannerRow(errorMessage.uppercased())
                } else if isLiveMode, let disruption = disruptions.first {
                    bannerRow("\(disruption.category.uppercased()) — \(disruption.description)")
                }
                departuresArea
                arrivalRow
                refreshButton
                Text("LIVE — TFL STOPPOINT ARRIVALS")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color(hex: "#B8B2A4"))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: "#FAF8F3").ignoresSafeArea())
    }

    private var brandRow: some View {
        Button(action: onTapStation) {
            HStack(spacing: 9) {
                BrandMark(size: 18)
                (Text("London").fontWeight(.medium) + Text("Commuter").fontWeight(.bold).foregroundColor(accent))
                    .font(.system(size: 13))
                    .foregroundColor(ink)
            }
        }
        .buttonStyle(.plain)
    }

    private var routeHeading: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(station.name)
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(ink)
            if let destinationLine {
                Text("→ \(destinationLine)")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(muted)
            }
        }
    }

    /// Real PLANNED/LIVE control, wired to the same state the App board
    /// uses (ContentView's `isLiveMode`) — this used to be two static
    /// labels with LIVE always drawn as selected, regardless of mode.
    private var modeTabs: some View {
        HStack(spacing: 24) {
            Button { onSetLiveMode(false) } label: {
                Text("PLANNED")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.0)
                    .foregroundColor(isLiveMode ? Color(hex: "#B8B2A4") : ink)
            }
            .buttonStyle(.plain)
            Button { onSetLiveMode(true) } label: {
                HStack(spacing: 6) {
                    Circle().fill(isLiveMode ? warn : Color(hex: "#B8B2A4")).frame(width: 6, height: 6)
                    Text("LIVE")
                        .font(.system(size: 13, weight: .bold))
                        .tracking(1.0)
                }
                .foregroundColor(isLiveMode ? ink : Color(hex: "#B8B2A4"))
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 10)
        .overlay(Rectangle().fill(hairline).frame(height: 1), alignment: .bottom)
    }

    private func bannerRow(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 13))
            .foregroundColor(ink)
            .padding(.leading, 12)
            .overlay(Rectangle().fill(warn).frame(width: 3), alignment: .leading)
    }

    @ViewBuilder
    private var departuresArea: some View {
        if isLoading {
            ProgressView().tint(ink).frame(maxWidth: .infinity)
        } else if departures.isEmpty && errorMessage == nil {
            Text(isLiveMode ? "No departures" : "No departures in this window")
                .font(.system(size: 13))
                .foregroundColor(muted)
        } else {
            VStack(spacing: 0) {
                if let routeNote {
                    Text(routeNote)
                        .font(.system(size: 12))
                        .foregroundColor(muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 8)
                }
                ForEach(departures) { departure in
                    minimalRow(departure)
                }
            }
        }
    }

    /// Text color for the commuter-route highlight, mirroring the App
    /// board's bold/dim flags onto this board's ink/muted pair.
    private func rowColor(for departure: Departure) -> Color {
        guard settings.boardContentMode == .all else { return ink }
        let onRoute = settings.isOnRoute(departure)
        if settings.dimNonRouteGray,
           RouteFilter.isDimmed(onRoute: onRoute, anyOnRoute: RouteFilter.anyOnRoute(departures, isOnRoute: settings.isOnRoute)) {
            return muted
        }
        return ink
    }

    private func rowWeight(for departure: Departure) -> Font.Weight {
        guard settings.boardContentMode == .all, settings.highlightRouteBold else { return .semibold }
        return settings.isOnRoute(departure) ? .heavy : .semibold
    }

    private func minimalRow(_ departure: Departure) -> some View {
        let due = departure.liveSecondsToArrive(now: AppAmbient.now()) < 60
        let color = rowColor(for: departure)
        return HStack(alignment: .firstTextBaseline) {
            NavigationLink(destination: CountdownView(departure: departure, station: station)) {
                Text(DepartureFormatting.clockTime(fromISO8601: isLiveMode ? departure.expectedAt : departure.scheduledAt))
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 78, alignment: .leading)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                NavigationLink(destination: LineTimelineView(station: station, departure: departure)) {
                    Text(departure.destinationWithDirection)
                        .font(.system(size: 14, weight: rowWeight(for: departure)))
                }
                .buttonStyle(.plain)
                HStack(spacing: 4) {
                    Text(departure.line.uppercased())
                    Text("·")
                    NavigationLink(destination: PlatformBoardView(station: station, platform: departure.platform, departures: departures)) {
                        // Change 131: "STOP M" at a bus or tram stop, never "PLAT M".
                        Text(departure.pointLabel(departure.platform, .short).uppercased())
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 11, design: .monospaced))
                .tracking(0.6)
                .foregroundColor(muted)
            }

            Spacer()
            Text(isLiveMode ? departure.countdownWord(now: AppAmbient.now(), listedAt: AppAmbient.now()) : "PLANNED")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(due ? muted : ink)
        }
        .foregroundColor(color)
        .padding(.vertical, 16)
        .overlay(Rectangle().fill(hairline).frame(height: 1), alignment: .bottom)
    }

    /// Arrival projection — same Journey Planner-backed value the App
    /// board shows, in this board's typographic style.
    ///
    /// Always a tap target into Route Setup, not just in the empty
    /// state — product audit 2026-10-06, fix C: once a destination was
    /// set, this row used to be a plain HStack with nothing to tap,
    /// making this board style (and Split-flap/Widget, same pattern) a
    /// dead end for editing an existing route — the only way back was
    /// switching to the App board style first.
    @ViewBuilder
    private var arrivalRow: some View {
        if settings.route.destination != nil {
            Button(action: onSetDestination) {
                HStack(alignment: .firstTextBaseline) {
                    Text("ARRIVE \(settings.route.destination?.name.uppercased() ?? "")")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundColor(muted)
                    Spacer()
                    Text(projectedArrivalTime)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .foregroundColor(ink)
                }
            }
            .buttonStyle(.plain)
        } else {
            Button(action: onSetDestination) {
                Text("Set a destination to see arrival time")
                    .font(.system(size: 12))
                    .foregroundColor(muted)
            }
            .buttonStyle(.plain)
        }
    }

    private var refreshButton: some View {
        Button(action: onRefresh) {
            Text("REFRESH")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.0)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(ink)
                .cornerRadius(8)
        }
        .disabled(isLoading)
    }
}

#Preview {
    NavigationView {
        MinimalBoardView(
            station: Station(id: "1", name: "Woolwich Arsenal"),
            departures: [
                Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "3", direction: "Westbound",
                          destination: "Liverpool Street", expectedAt: "2026-10-03T08:14:00Z", scheduledAt: "2026-10-03T08:14:00Z",
                          secondsToArrive: 95, operatorName: nil, status: nil)
            ],
            isLoading: false,
            errorMessage: nil,
            isLiveMode: true,
            disruptions: [],
            projectedArrivalTime: "09:14",
            onTapStation: {},
            onRefresh: {},
            onSetLiveMode: { _ in },
            onSetDestination: {}
        )
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
    }
}
