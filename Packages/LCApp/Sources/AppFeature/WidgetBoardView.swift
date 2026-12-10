import Presentation
import Domain
import Application
import SwiftUI

// Compact "widget" board — one glanceable hero card plus a short
// "THEN" strip, ported from the Design canvas's BoardWidget.dc.html
// (read this session). The mockup's fixed terminus-arrival row assumed
// delay/ETA data the broker doesn't provide; this uses the same
// Journey Planner-backed projection the App board shows instead.
//
// Feature parity with the App board (JB, 2026-10-05): Planned/Live,
// disruption awareness, commuter-route highlighting, arrival
// projection, and drill-down all apply here too, condensed to fit a
// one-card glanceable layout — in this board's own fixed palette
// (ThemeManager's tokens remain App-board-only, Phase 6).
struct WidgetBoardView: View {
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
    private let muted = Color(hex: "#8992A0")
    private let hairline = Color(hex: "#DCE4EA")
    private let accent = Color(hex: "#FF6A00")
    private let warn = Color(hex: "#E2667A")

    private var next: Departure? { departures.first }
    private var thenRows: [Departure] { Array(departures.dropFirst().prefix(3)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                brandRow
                routeHeading
                modeToggle
                if isLiveMode, let disruption = disruptions.first {
                    disruptionBadge(disruption)
                }
                if let routeNote {
                    Text(routeNote)
                        .font(.system(size: 12))
                        .foregroundColor(muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                heroCard
                arrivalRow
                thenStrip
                refreshButton
                Text("Widget view — glanceable, one card, no scrolling")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color(hex: "#B8B2A4"))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: "#EDF1F4").ignoresSafeArea())
    }

    private var brandRow: some View {
        Button(action: onTapStation) {
            HStack(spacing: 9) {
                BrandMark(size: 20)
                (Text("London").fontWeight(.medium) + Text("Commuter").fontWeight(.bold).foregroundColor(accent))
                    .font(.system(size: 13))
                    .foregroundColor(ink)
            }
        }
        .buttonStyle(.plain)
    }

    private var routeHeading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(station.name)
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(ink)
            Text("LIVE DEPARTURES")
                .font(.system(size: 10.5, design: .monospaced))
                .tracking(0.6)
                .foregroundColor(muted)
        }
    }

    /// Real PLANNED/LIVE control, wired to the same state the App board
    /// uses — this used to be two capsules with LIVE hardcoded selected.
    private var modeToggle: some View {
        HStack(spacing: 6) {
            Button { onSetLiveMode(false) } label: {
                Text("PLANNED")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(isLiveMode ? muted : .white)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(isLiveMode ? Color.clear : ink)
                    .overlay(Capsule().stroke(hairline, lineWidth: isLiveMode ? 1 : 0))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            Button { onSetLiveMode(true) } label: {
                HStack(spacing: 5) {
                    Circle().fill(Color(hex: "#8FC97A")).frame(width: 6, height: 6)
                    Text("LIVE").font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(isLiveMode ? .white : muted)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(isLiveMode ? ink : Color.clear)
                .overlay(Capsule().stroke(hairline, lineWidth: isLiveMode ? 0 : 1))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func disruptionBadge(_ disruption: Disruption) -> some View {
        HStack(spacing: 6) {
            Circle().fill(warn).frame(width: 6, height: 6)
            Text(disruption.category)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(warn)
                .lineLimit(1)
        }
    }

    /// Hero text color for the commuter-route highlight — dimmed when
    /// the next departure isn't on the saved route (same flags as the
    /// App board), full strength otherwise.
    private var heroEmphasized: Bool {
        guard let next, settings.boardContentMode == .all else { return true }
        return !settings.dimNonRouteGray || !RouteFilter.isDimmed(
            onRoute: settings.isOnRoute(next), anyOnRoute: RouteFilter.anyOnRoute(departures, isOnRoute: settings.isOnRoute))
    }

    @ViewBuilder
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().tint(.white)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
            } else if let next {
                NavigationLink(destination: LineTimelineView(station: station, departure: next)) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 7) {
                            Circle().fill(accent).frame(width: 9, height: 9)
                            Text(next.line.uppercased())
                                .font(.system(size: 11, design: .monospaced))
                                .tracking(0.8)
                                .foregroundColor(Color(hex: "#9B9B93"))
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text(DepartureFormatting.clockTime(fromISO8601: isLiveMode ? next.expectedAt : next.scheduledAt))
                                .font(.system(size: 40, weight: .bold, design: .monospaced))
                                .foregroundColor(heroEmphasized ? Color(hex: "#F5F1E8") : Color(hex: "#6B6B63"))
                            Spacer()
                            if isLiveMode {
                                Text(next.countdownWord(now: AppAmbient.now(), listedAt: AppAmbient.now()))
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(accent)
                            } else {
                                Text("PLANNED")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color(hex: "#9B9B93"))
                            }
                        }
                        Text("\(next.pointLabel(next.platform)) · \(next.destinationWithDirection)")
                            .font(.system(size: 14))
                            .foregroundColor(Color(hex: "#B8B8B0"))
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text("No departures")
                    .font(.system(size: 13))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#1C1C1E"))
        .cornerRadius(20)
    }

    /// Arrival projection — same Journey Planner-backed value the App
    /// board shows, as a compact row under the hero card.
    ///
    /// Always a tap target into Route Setup, not just in the empty
    /// state — product audit 2026-10-06, fix C: once a destination was
    /// set, this row used to be a plain HStack with nothing to tap,
    /// making this board style (and Split-flap/Minimal, same pattern) a
    /// dead end for editing an existing route — the only way back was
    /// switching to the App board style first.
    @ViewBuilder
    private var arrivalRow: some View {
        if settings.route.destination != nil {
            Button(action: onSetDestination) {
                HStack {
                    Text("ARRIVE \(settings.route.destination?.name.uppercased() ?? "")")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(0.5)
                        .foregroundColor(muted)
                    Spacer()
                    Text(projectedArrivalTime)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(ink)
                }
            }
            .buttonStyle(.plain)
        } else {
            Button(action: onSetDestination) {
                Text("Set a destination to see arrival time")
                    .font(.system(size: 11.5))
                    .foregroundColor(muted)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var thenStrip: some View {
        if !thenRows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("THEN")
                    .font(.system(size: 10, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(muted)
                HStack(spacing: 8) {
                    ForEach(thenRows) { departure in
                        // Two sibling NavigationLinks, not one nested in the
                        // other's label (that makes the inner link
                        // untappable — the same bug just caught and fixed
                        // in MinimalBoardView.minimalRow).
                        VStack(spacing: 2) {
                            NavigationLink(destination: CountdownView(departure: departure, station: station)) {
                                Text(DepartureFormatting.clockTime(fromISO8601: isLiveMode ? departure.expectedAt : departure.scheduledAt))
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundColor(ink)
                            }
                            .buttonStyle(.plain)
                            NavigationLink(destination: PlatformBoardView(station: station, platform: departure.platform, departures: departures)) {
                                Text(departure.pointLabel(departure.platform, .short).uppercased())
                                    .font(.system(size: 9.5))
                                    .foregroundColor(muted)
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(hairline, lineWidth: 1))
                        .cornerRadius(12)
                    }
                }
            }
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
        WidgetBoardView(
            station: Station(id: "1", name: "Woolwich Arsenal"),
            departures: [
                Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "3", direction: "Westbound",
                          destination: "Liverpool Street", expectedAt: "2026-10-03T08:14:00Z", scheduledAt: "2026-10-03T08:14:00Z",
                          secondsToArrive: 95, operatorName: nil, status: nil),
                Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "3", direction: "Westbound",
                          destination: "Liverpool Street", expectedAt: "2026-10-03T08:19:00Z", scheduledAt: "2026-10-03T08:19:00Z",
                          secondsToArrive: 420, operatorName: nil, status: nil)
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
