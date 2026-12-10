@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 255 (L0 row B), R150. A row with no service or vehicle id (a DLR train, a rail row without ids) gets its id from
// what the row says, including its time. After a refresh moved that time by a minute the id from the screen the rider
// was looking at was gone, and the tap silently opened nothing. The store now remembers the last boards it showed:
// a tap on an id the current board no longer has is matched to the nearest row of the same line and destination within
// 90 s of the tapped row's time; with none, the board says "That departure has changed" (never nothing).

private func dlrRow(_ dest: String, _ at: String) -> String {
    #"{"line":"DLR","mode":"dlr","platform":"3","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":300}"#
}

private func tubeRow(_ dest: String, _ at: String, vehicle: String) -> String {
    #"{"line":"Victoria","mode":"tube","platform":"1","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":300,"vehicleId":"\#(vehicle)"}"#
}

private func board(_ rows: [String]) throws -> BoardWire {
    let json = #"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":["# + rows.joined(separator: ",") + #"],"messages":[]}"#
    return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
}

@MainActor
private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
}

@Suite("R150: a row tap after a refresh finds its row")
@MainActor
struct BoardRowTapAfterRefreshR150Tests {
    private func started(_ first: [String]) async throws -> (BoardStore, StubProvider, [BoardOpenRequest]) {
        let p = StubProvider(boards: [.departures: try board(first)], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZDLWHM", stationName: "West Ham", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.start()
        try await waitFor { s.model.rows.count == first.count }
        return (s, p, [])
    }

    @Test func aMovedTimeStillOpensTheSameDeparture() async throws {
        let (s, p, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z"), dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z")])
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        let tapped = try #require(s.model.rows.first { $0.destination.value.hasPrefix("Stratford") })

        // The next answer moves the Stratford train by a minute: its id (which holds the time) is a new one.
        await p.replaceBoard(.departures, try board([dlrRow("Stratford International", "2026-10-12T07:06:00Z"), dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.scheduled.value == ISO8601DateFormatter().date(from: "2026-10-12T07:06:00Z") } }
        #expect(!s.model.rows.contains { $0.id == tapped.id }, "the tapped row's id is gone from the new answer")

        s.send(.openRow(id: tapped.id))
        #expect(opened.count == 1, "the tap on the old id still opens the departure")
        #expect(opened.first?.departure.destination == "Stratford International")
        #expect(opened.first?.departure.scheduledAt == "2026-10-12T07:06:00Z", "the new answer's row, not the old one")
        s.stop()
    }

    @Test func theNearestRowWinsAndAFarOneIsNoMatch() async throws {
        let (s, p, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z"), dlrRow("Stratford International", "2026-10-12T07:12:00Z")])
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        let first = try #require(s.model.rows.first)
        await p.replaceBoard(.departures, try board([dlrRow("Stratford International", "2026-10-12T07:05:40Z"), dlrRow("Stratford International", "2026-10-12T07:12:40Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.scheduled.value == ISO8601DateFormatter().date(from: "2026-10-12T07:05:40Z") } }
        s.send(.openRow(id: first.id))
        #expect(opened.last?.departure.scheduledAt == "2026-10-12T07:05:40Z", "the 07:05 train, not the 07:12 one")
        s.stop()
    }

    @Test func aDepartureThatIsGoneSaysSoInsteadOfDoingNothing() async throws {
        let (s, p, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z"), dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z")])
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        let tapped = try #require(s.model.rows.first { $0.destination.value.hasPrefix("Stratford") })
        #expect(s.model.notices.isEmpty)

        // The Stratford train has left the board (the nearest of its line and destination would be 10 minutes away).
        await p.replaceBoard(.departures, try board([dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z"), dlrRow("Stratford International", "2026-10-12T07:20:00Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.scheduled.value == ISO8601DateFormatter().date(from: "2026-10-12T07:20:00Z") } }
        s.send(.openRow(id: tapped.id))
        #expect(opened.isEmpty, "never a different departure")
        let notice = try #require(s.model.notices.first, "the tap is answered")
        #expect(ServiceNoticeRowText(notice, expanded: false).headline == "That departure has changed")

        // The words go with the next thing the rider does.
        s.send(.setFilter(.all))
        #expect(s.model.notices.isEmpty)
        s.stop()
    }

    // B1 (review of #351): a row WITH a vehicle (or service) id has a stable id. If that id is gone, the vehicle is gone,
    // whatever else of the same line and destination is 60-90 s behind it. Opening that one would track a different train.
    @Test func aDepartedVehicleIsNeverReplacedByTheNextTrainOfTheSameLineAndDestination() async throws {
        let first = [tubeRow("Walthamstow Central", "2026-10-12T07:05:00Z", vehicle: "361"),
                     tubeRow("Walthamstow Central", "2026-10-12T07:06:30Z", vehicle: "412")]
        let p = StubProvider(boards: [.departures: try board(first)], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZLUVIC", stationName: "Victoria", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.start()
        try await waitFor { s.model.rows.count == 2 }
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        let tapped = try #require(s.model.rows.first { $0.id == "Victoria/361" })

        // Train 361 has left; train 412 (90 s behind it, same line and destination) is still there.
        await p.replaceBoard(.departures, try board([tubeRow("Walthamstow Central", "2026-10-12T07:06:30Z", vehicle: "412"),
                                                     tubeRow("Walthamstow Central", "2026-10-12T07:08:00Z", vehicle: "530")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.id == "Victoria/530" } }
        s.send(.openRow(id: tapped.id))
        #expect(opened.isEmpty, "never a different train: \(opened.map(\.departure.scheduledAt))")
        let notice = try #require(s.model.notices.first, "the tap is answered")
        #expect(ServiceNoticeRowText(notice, expanded: false).headline == "That departure has changed")
        s.stop()
    }

    // N1: the words stay until the rider's next move, not until the next 10 s poll.
    @Test func theWordsSurviveAPollAndGoWithTheNextMove() async throws {
        let (s, p, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z"), dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z")])
        s.onOpenDeparture = { _ in }
        let tapped = try #require(s.model.rows.first { $0.destination.value.hasPrefix("Stratford") })
        await p.replaceBoard(.departures, try board([dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z"), dlrRow("Stratford International", "2026-10-12T07:20:00Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.scheduled.value == ISO8601DateFormatter().date(from: "2026-10-12T07:20:00Z") } }
        s.send(.openRow(id: tapped.id))
        #expect(s.model.notices.first?.kind == .departureChanged)

        // Another poll arrives with the rider still reading.
        await p.replaceBoard(.departures, try board([dlrRow("Woolwich Arsenal", "2026-10-12T07:11:00Z"), dlrRow("Stratford International", "2026-10-12T07:20:00Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.scheduled.value == ISO8601DateFormatter().date(from: "2026-10-12T07:11:00Z") } }
        #expect(s.model.notices.first?.kind == .departureChanged, "a poll does not take the words away")

        s.send(.setFilter(.all))
        #expect(s.model.notices.isEmpty, "the rider's next move does")
        s.stop()
    }

    @Test func aStationChangeTakesTheWordsAway() async throws {
        let (s, p, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z")])
        s.onOpenDeparture = { _ in }
        let tapped = try #require(s.model.rows.first)
        await p.replaceBoard(.departures, try board([dlrRow("Woolwich Arsenal", "2026-10-12T07:10:00Z")]))
        await s.refresh()
        try await waitFor { s.model.rows.contains { $0.destination.value.hasPrefix("Woolwich") } }
        s.send(.openRow(id: tapped.id))
        #expect(s.model.notices.first?.kind == .departureChanged)
        s.applyStation(id: "940GZZDLSTD", name: "Stratford", modes: nil)
        #expect(s.model.notices.isEmpty, "words about the old board do not follow the rider to another")
        s.stop()
    }

    // N2: an id no remembered board had (a station or tab change cleared them) is answered in words too, never silence.
    @Test func anIdNoBoardEverHadIsAnsweredInWords() async throws {
        let (s, _, _) = try await started([dlrRow("Stratford International", "2026-10-12T07:05:00Z")])
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.send(.openRow(id: "DLR/Nowhere/2026-10-12T07:00:00Z"))
        #expect(opened.isEmpty)
        let notice = try #require(s.model.notices.first, "the tap is answered")
        #expect(ServiceNoticeRowText(notice, expanded: false).headline == "That departure has changed")
        s.stop()
    }
}
