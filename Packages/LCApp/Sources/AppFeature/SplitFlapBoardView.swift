import BrandMark
import Presentation
import Domain
import Application
import SwiftUI

// Literal split-flap departure board, ported from the Design canvas's
// BoardLiteral.dc.html (read this session). `boardColor` recolors it
// per AppSettings.boardColor, which SettingsView already restricts to
// this board style only (the mockup's own note). The broker gives no
// delay/status signal (see DepartureFormatting.swift), so every row
// renders in the board's single main color rather than the mockup's
// mocked-up red "late" row.
//
// Feature parity with the App board (JB, 2026-10-05): Planned/Live,
// disruption awareness, commuter-route highlighting, arrival
// projection, and the same three-way drill-down (time/platform/
// destination) all apply here too — rendered in this board's own
// fixed amber/mono palette, never in ThemeManager's tokens (Theme/
// Palette remain App-board-only, per the Phase 6 decision).
struct SplitFlapBoardView: View {
    let station: Station
    let departures: [Departure]
    let isLoading: Bool
    let errorMessage: String?
    let boardColor: BoardColor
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

    private var main: Color { Color(hex: boardColor.hex) }
    private var dim: Color { Color(hex: boardColor.dimHex) }
    private var rule: Color { Color(hex: boardColor.ruleHex) }
    private var rowBorder: Color { Color(hex: boardColor.rowBorderHex) }

    private var destinationLine: String? {
        departures.first?.destinationWithDirection
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            doubleRule
            liveModeRow
            if isLiveMode, let disruption = disruptions.first {
                disruptionRow(disruption)
            }
            columnHeaders
            rows
            arrivalRow
            footer
            refreshRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: onTapStation) {
                    HStack(spacing: 8) {
                        CommuterMark(topFill: main, bottomFill: dim, topChevron: .black, bottomChevron: .black, size: 18)
                        Text(station.name.uppercased())
                            .font(.system(size: 23, weight: .bold))
                            .foregroundColor(main)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Text("NOW \(DepartureFormatting.clockTime(from: AppAmbient.now()))")
                    .font(.system(size: 13, design: .monospaced))
                    .tracking(0.6)
                    .foregroundColor(main)
            }
            if let destinationLine {
                Text("DEPARTURES TO \(destinationLine.uppercased())")
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(1.0)
                    .foregroundColor(dim)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
    }

    private var doubleRule: some View {
        VStack(spacing: 3) {
            Rectangle().fill(main).frame(height: 3)
            Rectangle().fill(main).frame(height: 1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
    }

    /// Real PLANNED/LIVE control — this board had none before; it only
    /// ever showed live times. Matches the App board's source of truth
    /// (ContentView's `isLiveMode`) so switching board styles mid-commute
    /// keeps the same mode.
    private var liveModeRow: some View {
        HStack(spacing: 0) {
            Button { onSetLiveMode(false) } label: {
                Text("PLANNED")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.0)
                    .foregroundColor(isLiveMode ? dim : .black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(isLiveMode ? Color.clear : main)
            }
            .buttonStyle(.plain)
            Button { onSetLiveMode(true) } label: {
                HStack(spacing: 6) {
                    Circle().fill(isLiveMode ? main : dim).frame(width: 6, height: 6)
                    Text("LIVE")
                        .font(.system(size: 12, weight: .bold))
                        .tracking(1.0)
                }
                .foregroundColor(isLiveMode ? main : dim)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
        }
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(rule, lineWidth: 1))
        .padding(.horizontal, 18)
        .padding(.top, 12)
    }

    private func disruptionRow(_ disruption: Disruption) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(disruption.category.uppercased())
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                Text(disruption.description.uppercased())
                    .font(.system(size: 10.5, design: .monospaced))
                    .lineLimit(2)
            }
        }
        .foregroundColor(Color(hex: "#FF4D4D"))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private var columnHeaders: some View {
        HStack(spacing: 0) {
            Text("TIME").frame(width: 64, alignment: .leading)
            Text("DESTINATION")
                .padding(.leading, 12)
                .overlay(Rectangle().fill(rule).frame(width: 1), alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Change 131: "STOP" at a bus or tram stop, never "PLAT".
            let point = departures.pointColumnHeading
            Text(point.text)
                .accessibilityLabel(point.spoken)
                .frame(width: 50, alignment: .center)
                .overlay(Rectangle().fill(rule).frame(width: 1), alignment: .leading)
            Text("EXPECTED")
                .frame(width: 100, alignment: .trailing)
                .overlay(Rectangle().fill(rule).frame(width: 1), alignment: .leading)
        }
        .font(.system(size: 12, weight: .semibold))
        .tracking(1.0)
        .foregroundColor(main)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(rule).frame(height: 2), alignment: .bottom)
    }

    @ViewBuilder
    private var rows: some View {
        if isLoading {
            Spacer()
            ProgressView().tint(main)
            Spacer()
        } else if let errorMessage {
            Spacer()
            Text(errorMessage.uppercased())
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(Color(hex: "#FF3B30"))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        } else if departures.isEmpty {
            Spacer()
            Text("NO DEPARTURES")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(dim)
            Spacer()
        } else {
            if let routeNote {
                Text(routeNote.uppercased())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(dim)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(departures) { departure in
                        splitFlapRow(departure)
                    }
                }
            }
        }
    }

    /// Row color for the commuter-route highlight (Settings' "Highlight
    /// my route" / "Dim other rows"), same flags and logic as the App
    /// board's `boardRow`, just mapped onto this board's main/dim pair
    /// instead of ink/muted.
    private func rowColor(for departure: Departure) -> Color {
        guard settings.boardContentMode == .all else { return main }
        let onRoute = settings.isOnRoute(departure)
        if onRoute && settings.highlightRouteBold { return main }
        if RouteFilter.isDimmed(onRoute: onRoute, anyOnRoute: RouteFilter.anyOnRoute(departures, isOnRoute: settings.isOnRoute)),
           settings.dimNonRouteGray { return dim }
        return main
    }

    private func splitFlapRow(_ departure: Departure) -> some View {
        let color = rowColor(for: departure)
        return HStack(spacing: 0) {
            NavigationLink(destination: CountdownView(departure: departure, station: station)) {
                Text(DepartureFormatting.clockTime(fromISO8601: departure.expectedAt))
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 64, alignment: .leading)
            }
            .buttonStyle(.plain)

            NavigationLink(destination: LineTimelineView(station: station, departure: departure)) {
                Text(departure.destinationWithDirection.uppercased())
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            NavigationLink(destination: PlatformBoardView(station: station, platform: departure.platform, departures: departures)) {
                Text(departure.platform)
                    .font(.system(size: 17, design: .monospaced))
                    .frame(width: 50, alignment: .center)
            }
            .buttonStyle(.plain)

            Text(departure.countdownWord(now: AppAmbient.now(), listedAt: AppAmbient.now()))
                .font(.system(size: 15, weight: .bold))
                .tracking(0.3)
                .frame(width: 100, alignment: .trailing)
        }
        .foregroundColor(color)
        .padding(.horizontal, 18)
        .frame(height: 40)
        .overlay(Rectangle().fill(rowBorder).frame(height: 1), alignment: .bottom)
    }

    /// Arrival projection, same source as the App board's card
    /// (ContentView's Journey Planner-backed `projectedArrivalTime`) —
    /// rendered as a split-flap-style readout instead of a card.
    ///
    /// Always a tap target into Route Setup, not just in the empty
    /// state — product audit 2026-10-06, fix C: once a destination was
    /// set, this row used to be a plain HStack with nothing to tap,
    /// making this board style (and Minimal/Widget, same pattern) a
    /// dead end for editing an existing route — the only way back was
    /// switching to the App board style first.
    @ViewBuilder
    private var arrivalRow: some View {
        if settings.route.destination != nil {
            Button(action: onSetDestination) {
                HStack {
                    Text("ARR \(settings.route.destination?.name.uppercased() ?? "")")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundColor(dim)
                    Spacer()
                    Text(projectedArrivalTime)
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(main)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 10)
        } else {
            Button(action: onSetDestination) {
                Text("SET A DESTINATION TO SEE ARRIVAL TIME")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .tracking(0.5)
                    .foregroundColor(dim)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }
    }

    private var footer: some View {
        HStack {
            Text("LONDON COMMUTER · LIVE TFL DATA")
                .font(.system(size: 10, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(dim)
            Spacer()
            if let line = departures.first?.line {
                Text(line.uppercased())
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(dim)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(rule).frame(height: 2), alignment: .top)
    }

    private var refreshRow: some View {
        Button(action: onRefresh) {
            Text("REFRESH")
                .font(.system(size: 12, weight: .bold))
                .tracking(1.0)
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(main)
        }
        .disabled(isLoading)
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }
}

#Preview {
    NavigationView {
        SplitFlapBoardView(
            station: Station(id: "1", name: "Woolwich Arsenal"),
            departures: [
                Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "3", direction: "Westbound",
                          destination: "Liverpool Street", expectedAt: "2026-10-03T08:14:00Z", scheduledAt: "2026-10-03T08:14:00Z",
                          secondsToArrive: 95, operatorName: nil, status: nil)
            ],
            isLoading: false,
            errorMessage: nil,
            boardColor: .amber,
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
