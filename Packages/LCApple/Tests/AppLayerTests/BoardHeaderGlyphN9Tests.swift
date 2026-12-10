@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Lane N9 (K23): the board header's glyph comes from the station when the board has no row to say it. PC7 (20 Oct 02:24): Nadine
// Street, a bus stop with "No departures in the next hour", showed a neutral pin in Convoy and Grid while the same stop with a
// departure showed the red bus. The pin is the model's (every template draws `headerGlyph`), so it is fixed in the model: rows still
// decide when there are some (a hub is called by its leading mode), then the station's own id and modes, then the pin.

@Suite("N9: the board header glyph with no row to say it")
@MainActor
struct BoardHeaderGlyphN9Tests {
    private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
    }

    private func store(_ id: String, _ name: String, modes: String? = nil) throws -> (BoardStore, StubProvider) {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[]}"#
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let p = StubProvider(boards: [.departures: board], caps: .baseline)
        return (BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: modes, gazetteer: StationGazetteer.bundled, now: { Date() }), p)
    }

    @Test func aBusStopWithNoDeparturesStillShowsABus() async throws {
        let (s, _) = try store("490010146N", "Nadine Street", modes: "bus")
        #expect(s.model.headerGlyph == .bus, "loading: the stop's own glyph, not a pin")
        s.start()
        try await waitFor { s.model.freshness != .none }
        #expect(s.model.rows.isEmpty)
        #expect(s.model.headerGlyph == .bus, "No departures in the next hour: still a bus stop")
        #expect(s.model.headerGlyph.symbolName == "bus.fill")
        s.stop()
    }

    @Test func aStopWithoutModesTakesItsGlyphFromItsId() throws {
        #expect(try store("490010146N", "Nadine Street").0.model.headerGlyph == .bus)
        #expect(try store("940GZZLUGPK", "Green Park").0.model.headerGlyph == .tube)
        #expect(try store("940GZZDLWLO", "Woolwich Arsenal").0.model.headerGlyph == .dlr)
    }

    @Test func theGlyphFollowsAStationChange() async throws {
        let (s, _) = try store("CTN", "Charlton")
        #expect(s.model.headerGlyph == .nationalRail)
        s.applyStation(id: "490010146N", name: "Nadine Street", modes: "bus")
        #expect(s.model.headerGlyph == .bus)
        s.applyStation(id: "940GZZLUGPK", name: "Green Park", modes: "tube")
        #expect(s.model.headerGlyph == .tube)
    }

    @Test func aStationNothingRecognisesKeepsTheNeutralPin() throws {
        #expect(try store("ZZTOP9", "Nowhere").0.model.headerGlyph == .neutral)
    }

    // Rows still decide when there are some: the station's id is only the fallback.
    private func made(_ rows: String, hint: StationGlyph?) throws -> BoardModel {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[\#(rows)]}"#
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return BoardModel.make(stationName: "X", isNationalRail: false, state: .loaded(data(board, source: .liveTfL)), capabilities: .baseline,
                               tab: .departures, filter: .all, expandedRowID: nil, stationGlyph: hint)
    }

    @Test func rowsWinOverTheStationsIdAndReplacementBusesKeepTheTrain() throws {
        #expect(try made(jubileeEastbound, hint: .bus).headerGlyph == .tube, "a hub is called by its leading mode")
        #expect(try made(nadine486, hint: .tube).headerGlyph == .bus, "every row a bus: a bus")
        let replacement = #"{"line":"Southeastern","mode":"replacement-bus","platform":"","destination":"Dartford","expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240}"#
        #expect(try made(replacement, hint: .bus).headerGlyph == .nationalRail)
        #expect(try made("", hint: .bus).headerGlyph == .bus)
        #expect(try made("", hint: .neutral).headerGlyph == .neutral)
        #expect(try made("", hint: nil).headerGlyph == .neutral)
    }
}
