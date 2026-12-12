import Application
import BrandMark
import Domain
import SwiftUI

// LC Next (PREP watch rehearsal, 10 Dec): v4 LondonCommuterWatch/WatchHomeView.swift as a WatchPresentation view. Changes:
// it observes `WatchHomeModel` (Application) instead of the WCSession client; "now" comes from the model's injected
// clock, never `Date()`; the DEBUG launch-argument hook (`WatchQA`) is handed in by the shell, not read from ProcessInfo
// here.

// Change 10 (2026-10-10): rebuilt for readability and for the phone's
// trip. JB's report from the physical Watch: text too small, board not
// shown, one-off trip from the iPhone not represented.
//
//  - Text is 16 pt and up everywhere (hero times 34-44 pt); the screen
//    scrolls instead of shrinking type to fit.
//  - The top of the screen is the phone's active trip (ONE-OFF TRIP,
//    TO WORK or HOME) with both ends.
//  - Below it: the next planned journeys for that trip (works when the
//    origin station has no departures, e.g. late at night), then the
//    origin station's live board.
//  - Real data only; nothing is fabricated. Change 200 (R224): rows
//    follow the phone's timing rule (`WatchBoard`, `DepartureTiming`): a
//    cancelled train says "Cancelled" and a late one with no estimate
//    "Delayed" in place of a time, and a train that has left is dropped.
//    R225: data older than 20 minutes keeps its rows and says its age.
public struct WatchHomeView: View {
    var client: WatchHomeModel   // @Observable (R-INT): SwiftUI tracks what the body reads
    /// DEBUG launch-argument automation (KW); nil in a release build.
    let qa: WatchQA?

    public init(model: WatchHomeModel, qa: WatchQA? = nil) {
        self.client = model
        self.qa = qa
    }

    private static let ink = Color(brandHex: "#F5F1E8")
    private static let soft = Color(brandHex: "#C9C9C1")
    private static let accent = Color(brandHex: "#FF6A00")
    private static let card = Color(brandHex: "#1C1C1E")

    private var snap: WatchSnapshot { client.snapshot }

    /// Upcoming only: a cached snapshot can be hours old.
    private var journeys: [WatchJourneyPayload] { client.journeys }

    /// The phone's rows with the phone's timing (Change 200, R224): gone trains dropped, status words kept.
    private var board: [WatchBoard.Row] { client.board }

    /// R225: the data is older than 20 minutes (or of unknown age): rows are kept, with their age.
    private var isStale: Bool { client.isStale }

    public var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                tripHeader

                if let errorMessage = client.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(brandHex: "#FF9385"))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !journeys.isEmpty {
                    sectionTitle("NEXT JOURNEY")
                    journeyHero(journeys[0]).id(WatchQA.journeyID(0))
                    ForEach(Array(journeys.enumerated().dropFirst()), id: \.element.id) { i, j in
                        journeyRow(j).id(WatchQA.journeyID(i))
                    }
                }

                sectionTitle(snap.stationName == "—" ? "DEPARTURES" : "FROM \(snap.stationName.uppercased())")
                if isStale {
                    Text("Last update \(WatchBoard.ageWords(dataAsOf: snap.sentAt, now: client.now))")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(brandHex: "#FF9385"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                boardSection

                footer
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .background(Color.black)
        .onAppear { client.refresh() }
        .task {
            // KW: the Watch simulator takes no touch; launch args (DEBUG shell only) reach the lower rows and Refresh.
            // R-INT (10 Dec): a UI wait is Task.sleep (rd's UI closure), not a Dispatch timer.
            guard let qa else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }   // cancelled: the view went away
            if let target = qa.scrollTarget { proxy.scrollTo(target, anchor: .bottom) }
            if qa.tapControl == .refresh { refreshTapped() }
        }
        }
    }

    /// The Refresh button's action (also fired by `-qaWatchTap refresh`).
    private func refreshTapped() { client.refresh() }

    // MARK: Trip

    private var tripHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                CommuterMark(
                    topFill: Color(brandHex: "#FF6A00"),
                    bottomFill: Color(brandHex: "#1C1C1E"),
                    topChevron: Color(brandHex: "#1C1C1E"),
                    bottomChevron: .white,
                    size: 26
                )
                if let label = snap.tripLabel {
                    Text(label)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(label == "ONE-OFF TRIP" ? .black : Self.accent)
                        .padding(.horizontal, label == "ONE-OFF TRIP" ? 7 : 0)
                        .padding(.vertical, 2)
                        .background(label == "ONE-OFF TRIP" ? Self.accent : Color.clear)
                        .clipShape(Capsule())
                } else {
                    Text("LONDON COMMUTER")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(Self.accent)
                }
            }
            if let from = snap.tripFrom, let to = snap.tripTo {
                Text("\(from) → \(to)")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(Self.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .bold, design: .monospaced))
            .foregroundColor(Self.soft)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, 2)
    }

    // MARK: Journeys

    private func journeyHero(_ j: WatchJourneyPayload) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(DepartureFormatting.clockTime(fromISO8601: j.departureTime))
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .foregroundColor(Self.ink)
            Text("arrive \(DepartureFormatting.clockTime(fromISO8601: j.arrivalTime)) · \(j.durationMinutes) min")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Self.ink)
            if !j.summary.isEmpty {
                Text(j.summary)
                    .font(.system(size: 15))
                    .foregroundColor(Self.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !j.changes.isEmpty {
                Text(j.changes)
                    .font(.system(size: 14))
                    .foregroundColor(Self.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Self.card)
        .cornerRadius(12)
    }

    private func journeyRow(_ j: WatchJourneyPayload) -> some View {
        HStack {
            Text(DepartureFormatting.clockTime(fromISO8601: j.departureTime))
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundColor(Self.ink)
            Spacer()
            Text("\(j.durationMinutes) min")
                .font(.system(size: 15))
                .foregroundColor(Self.soft)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Self.card)
        .cornerRadius(10)
    }

    // MARK: Board

    @ViewBuilder
    private var boardSection: some View {
        if client.isLoading && board.isEmpty {
            ProgressView()
        } else if board.isEmpty {
            Text(WatchBoard.emptyBoardText(cached: snap.departures.count, dataAsOf: snap.sentAt))
                .font(.system(size: 15))
                .foregroundColor(Self.soft)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(Array(board.prefix(4).enumerated()), id: \.element.id) { i, row in
                let d = row.departure
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        // A status word ("Cancelled", "Delayed") stands in place of the time, never a timetable time.
                        Text(row.timeText)
                            .font(.system(size: row.statusWord == nil ? 24 : 20, weight: .bold,
                                          design: row.statusWord == nil ? .monospaced : .default))
                            .foregroundColor(row.statusWord == nil ? Self.ink : Color(brandHex: "#FF9385"))
                        Spacer()
                        if !d.platform.isEmpty {
                            Text(d.pointLabel(d.platform, .short))  // Change 131: "Stop M" for a bus
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Self.soft)
                        }
                    }
                    Text(destinationLine(d))
                        .font(.system(size: 15))
                        .foregroundColor(Self.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Self.card)
                .cornerRadius(10)
                .id(WatchQA.boardID(i))
            }
        }
    }

    private func destinationLine(_ d: Departure) -> String {
        if !d.direction.isEmpty { return "\(d.destination) · \(d.direction)" }
        return d.destination
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 6) {
            Button(action: refreshTapped) {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .font(.system(size: 18, weight: .semibold))
            }
            if let sent = snap.sentAt {
                Text(isStale ? "Updated \(DepartureFormatting.clockTime(from: sent)) · \(WatchBoard.ageWords(dataAsOf: sent, now: client.now))"
                             : "Updated \(DepartureFormatting.clockTime(from: sent))")
                    .font(.system(size: 16))
                    .foregroundColor(Self.soft)
            } else {
                Text("Open London Commuter on your iPhone to load your trip")
                    .font(.system(size: 16))
                    .foregroundColor(Self.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .id(WatchQA.endID)
    }
}

#if DEBUG
/// Sample of JB's real one-off trip (Charlton to North Greenwich, N472), so the layout and text size can be checked in
/// the Xcode canvas. No phone and no storage: inert ports.
@MainActor private func previewModel() -> WatchHomeModel {
    let now = Date(timeIntervalSince1970: 4_070_912_400)  // 2099-01-01T01:40Z, before both journeys
    let m = WatchHomeModel(ports: .inert(now: now))
    m.snapshot = WatchSnapshot(
        departures: [], stationName: "Charlton", tripLabel: "ONE-OFF TRIP", tripFrom: "Charlton", tripTo: "North Greenwich",
        journeys: [
            WatchJourneyPayload(departureTime: "2099-01-01T01:41:00Z", arrivalTime: "2099-01-01T01:49:00Z",
                                durationMinutes: 18, summary: "N472", changes: ""),
            WatchJourneyPayload(departureTime: "2099-01-01T01:56:00Z", arrivalTime: "2099-01-01T02:04:00Z",
                                durationMinutes: 18, summary: "N472", changes: ""),
        ],
        sentAt: now)
    return m
}

#Preview("One-off trip, no station trains") {
    WatchHomeView(model: previewModel())
}
#endif
