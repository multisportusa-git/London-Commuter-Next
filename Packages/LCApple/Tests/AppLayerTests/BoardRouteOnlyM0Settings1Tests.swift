@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// M0-P1-settings-1 (P2): Settings > Boards "Your commuter route only" had no effect on the new Board. The store now narrows the
// departures board with the legacy boards' own rule (`RouteFilter`, B9) when the host gives it a `BoardRouteScope`.
// Failure modes: setting off (every row), nothing matches (never an empty board while trains run: every row, said),
// saved line only on some rows, saved line absent (empty, as the legacy boards), the setting changed after the board loaded,
// a tap on a kept row (opens that row), the Watch relay (still the whole board).

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }

/// Jubilee to Stanmore and Stratford, Northern to Morden.
private func mixedBoard() throws -> BoardWire {
    func row(_ line: String, _ vehicle: String, _ dest: String, _ at: String) -> String {
        #"{"line":"\#(line)","mode":"tube","platform":"Westbound - Platform 1","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":120,"vehicleId":"\#(vehicle)"}"#
    }
    return try wire(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":["#
        + [row("Jubilee", "312", "Stanmore", "2026-10-12T07:05:00Z"), row("Northern", "500", "Morden", "2026-10-12T07:06:00Z"),
           row("Jubilee", "330", "Stratford", "2026-10-12T07:07:00Z")].joined(separator: ",") + #"],"messages":[]}"#)
}

private func scope(destination: String = "", line: String = "") -> BoardRouteScope {
    BoardRouteScope(
        isOnRoute: { d in
            (destination.isEmpty || d.destination.localizedCaseInsensitiveContains(destination))
                && (line.isEmpty || d.line.localizedCaseInsensitiveCompare(line) == .orderedSame)
        },
        hasSavedLine: !line.isEmpty,
        isOnLine: { $0.line.localizedCaseInsensitiveCompare(line) == .orderedSame })
}

@MainActor
private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
}

@MainActor
private func loaded(_ scope: BoardRouteScope?) async throws -> BoardStore {
    let p = StubProvider(boards: [.departures: try mixedBoard()], caps: .baseline)
    let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZLUWYP", stationName: "Wembley Park", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
    s.routeScope = scope
    s.start()
    try await waitFor { s.model.freshness != .none }
    return s
}

@MainActor
struct BoardRouteOnlyM0Settings1Tests {
    @Test func settingOffShowsEveryRow() async throws {
        let s = try await loaded(nil)
        #expect(s.model.rows.count == 3)
        #expect(!s.model.notices.contains { $0.kind == .routeFallback })
        s.stop()
    }

    @Test func routeOnlyKeepsTheRowsOnTheRoute() async throws {
        let s = try await loaded(scope(destination: "Stratford"))
        #expect(s.model.rows.map(\.id) == ["Jubilee/330"])
        #expect(!s.model.notices.contains { $0.kind == .routeFallback })
        s.stop()
    }

    @Test func nothingMatchingShowsEveryRowAndSaysSo() async throws {
        let s = try await loaded(scope(destination: "Cannon Street"))
        #expect(s.model.rows.count == 3, "never an empty board while trains run")
        let note = try #require(s.model.notices.first { $0.kind == .routeFallback })
        #expect(note.headline == RouteFilter.fallbackNote)
        s.stop()
    }

    @Test func aSavedLineWithNoDestinationMatchShowsThatLinesRowsAndSaysSo() async throws {
        let s = try await loaded(scope(destination: "Cannon Street", line: "Jubilee"))
        #expect(s.model.rows.map(\.id) == ["Jubilee/312", "Jubilee/330"])
        #expect(s.model.notices.first { $0.kind == .routeFallback }?.headline == RouteFilter.lineFallbackNote)
        s.stop()
    }

    @Test func aSavedLineNotOnTheBoardShowsNoRowsAndNoNote() async throws {
        let s = try await loaded(scope(line: "Elizabeth line"))
        #expect(s.model.rows.isEmpty)
        #expect(!s.model.notices.contains { $0.kind == .routeFallback })
        s.stop()
    }

    @Test func changingTheSettingRedrawsTheLoadedBoard() async throws {
        let s = try await loaded(nil)
        #expect(s.model.rows.count == 3)
        s.routeScope = scope(destination: "Morden")
        #expect(s.model.rows.map(\.id) == ["Northern/500"])
        s.routeScope = nil
        #expect(s.model.rows.count == 3)
        s.stop()
    }

    @Test func aTapOnAKeptRowOpensThatRow() async throws {
        let s = try await loaded(scope(destination: "Morden"))
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.send(.openRow(id: "Northern/500"))
        #expect(opened.map(\.departure.vehicleId) == ["500"])
        s.stop()
    }

    @Test func theWatchRelayStillGetsTheWholeBoard() async throws {
        let p = StubProvider(boards: [.departures: try mixedBoard()], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZLUWYP", stationName: "Wembley Park", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.routeScope = scope(destination: "Morden")
        var relayed = 0
        s.onLiveBoard = { d, _ in relayed = d.board.rows.count }
        s.start()
        try await waitFor { relayed > 0 }
        #expect(relayed == 3 && s.model.rows.count == 1)
        s.stop()
    }
}
