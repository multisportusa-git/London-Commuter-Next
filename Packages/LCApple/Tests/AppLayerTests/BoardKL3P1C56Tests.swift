@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KL3, L1 findings P1-C-5 and P1-C-6 (Line x Wayfinder, JB's phone, 20 Oct).
//
// P1-C-5: a refused, empty or still-loading board showed the footer hint "Tap a train to follow it" with no trains to tap.
// The hint is for a board that has departures; with none, `hint` is nil (nothing is drawn, nothing is spoken).
// P1-C-6: a bus board's "All" chip was spoken "All trains" (the chip draws "All"); a bus board says "All buses", a hub keeps
// "All trains".

@Suite("P1-C-5: no follow hint on a board with no departures")
struct BoardHintOnlyWithDeparturesTests {
    private func emptyWire() throws -> BoardWire {
        try JSONDecoder().decode(BoardWire.self, from: Data(#"{"board":"departures","generatedAt":"x","messages":[],"rows":[]}"#.utf8))
    }

    /// `hint` read as an optional, so this compiles whether the model holds a phrase or an optional one.
    private func hint(_ m: BoardModel) -> Phrase? { m.hint }

    @Test func anEmptyBoardHasNoHint() throws {
        let m = model(.loaded(data(try emptyWire(), source: .liveTfL)), nr: false)
        guard case .empty = m.content else { Issue.record("expected the empty content"); return }
        #expect(hint(m) == nil, "nothing to tap: no instruction to tap it")
    }

    @Test func aRefusedBoardHasNoHint() {
        let m = model(.failed(Reason("upstream")), nr: false)
        guard case .failed = m.content else { Issue.record("expected the failed content"); return }
        #expect(hint(m) == nil)
    }

    @Test func aBoardWithNothingEverLoadedOfflineHasNoHint() {
        let m = model(.offline(lastGood: nil, since: fetched), nr: false)
        #expect(hint(m) == nil)
    }

    @Test func aLoadingBoardHasNoHint() {
        #expect(hint(model(.loading, nr: false)) == nil)
    }

    @Test func aBoardWithDeparturesKeepsItsHint() throws {
        let buses = try busBoard(nadine486 + "," + nadine380)
        #expect(hint(buses)?.key == .boardHintBusFollow)
        let trains = try busBoard(jubileeEastbound)
        #expect(hint(trains)?.key == .boardHintFollow)
    }
}

@Suite("P1-C-6: a bus board's All chip says buses")
struct BoardAllChipWordsTests {
    @Test func aBusBoardsAllChipIsSpokenAllBuses() throws {
        let m = try busBoard(nadine486 + "," + nadine380)
        #expect(m.filterText(.all, .spoken) == "All buses")
        #expect(m.filterText(.all) == "All", "the chip still draws All")
    }

    @Test func aHubKeepsAllTrains() throws {
        let m = try busBoard(jubileeEastbound + "," + nadine486)
        #expect(m.filterText(.all, .spoken) == "All trains")
    }
}
