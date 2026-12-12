@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 133: each find-a-board row shows its own mode's glyph (not one train glyph for every station).

@Suite("Find a board row glyphs")
struct FindRowGlyphTests {
    private func glyph(_ id: String, modes: [String]? = nil, kind: String? = nil) -> StationGlyph {
        var s = Station(id: id, name: "X", modes: modes)
        s.kind = kind
        let m = FindBoardModel.make(query: "x", results: .loaded([s]), favourites: [], nearby: [], favouriteIDs: [], now: Date())
        return m.sections[0].rows[0].glyph
    }

    @Test func busOnlyStopShowsABus() {
        #expect(glyph("490010146N", modes: ["bus"]) == .bus)
        #expect(glyph("490010146N", modes: ["bus"]).symbolName == "bus.fill")
        #expect(glyph("490010146N", modes: nil) == .bus)
        #expect(glyph("490010146N", modes: []) == .bus)
        #expect(glyph("whatever", modes: nil, kind: "bus-stop") == .bus)
        #expect(glyph("whatever", modes: nil, kind: "bus-station") == .bus)
    }

    @Test func tramStopShowsATram() {
        #expect(glyph("940GZZCRBGN", modes: ["tram"]) == .tram)
        #expect(glyph("940GZZCRBGN", modes: nil) == .tram)
        #expect(glyph("940GZZCRBGN").symbolName == "tram.fill")
    }

    @Test func tubeStationShowsTheTube() {
        #expect(glyph("940GZZLUBMY", modes: ["tube"]) == .tube)
        #expect(glyph("940GZZLUBMY", modes: nil) == .tube)
        #expect(glyph("940GZZLUBMY").symbolName == "tram.fill.tunnel")
    }

    @Test func railDlrPierAndOthersShowTheirOwn() {
        #expect(glyph("CTN", modes: ["national-rail"]) == .nationalRail)
        #expect(glyph("CTN", modes: nil) == .nationalRail)
        #expect(glyph("910GCHARLTN", modes: nil) == .nationalRail)
        #expect(glyph("940GZZDLWLO", modes: ["dlr"]) == .dlr)
        #expect(glyph("940GZZDLWLO", modes: nil) == .dlr)
        #expect(glyph("x", modes: ["elizabeth-line"]) == .elizabethLine)
        #expect(glyph("x", modes: ["overground"]) == .overground)
        #expect(glyph("x", modes: ["river-bus"]) == .riverBus)
        #expect(glyph("930GWOP", modes: nil) == .riverBus)
        #expect(glyph("x", modes: nil, kind: "pier") == .riverBus)
        #expect(glyph("x", modes: ["cable-car"]) == .cableCar)
    }

    @Test func hubShowsItsMostImportantModeAndOnlyAllBusIsABus() {
        // The rule the board header uses: a hub keeps the train; the place is called by its leading mode.
        #expect(glyph("x", modes: ["bus", "national-rail"]) == .nationalRail)
        #expect(glyph("x", modes: ["bus", "dlr"]) == .dlr)
        #expect(glyph("x", modes: ["bus", "national-rail", "tube"]) == .tube)
        #expect(glyph("x", modes: ["bus", "tram"]) == .tram)
        #expect(glyph("x", modes: ["bus", "bus"]) == .bus)
        // Modes win over the id when both are there.
        #expect(glyph("490010146N", modes: ["tram"]) == .tram)
    }

    @Test func busStopsAlsoStartWith400() {
        #expect(glyph("400000001234", modes: nil) == .bus)
        #expect(glyph("400000001234", modes: []) == .bus)
    }

    @Test func theRailAliasAndDisagreeingKindsAreSettled() {
        #expect(glyph("x", modes: ["rail"]) == .nationalRail)
        #expect(glyph("x", modes: ["rail", "bus"]) == .nationalRail)
        // Modes beat the kind, and the kind beats the id.
        #expect(glyph("490010146N", modes: ["tube"], kind: "bus-stop") == .tube)
        #expect(glyph("940GZZLUBMY", modes: nil, kind: "bus-stop") == .bus)
        #expect(glyph("490010146N", modes: nil, kind: "pier") == .riverBus)
        #expect(glyph("490010146N", modes: nil, kind: "garbage") == .bus)
    }

    @Test func theRowIsSpokenWithItsMode() {
        func label(_ s: Station) -> String {
            FindBoardModel.make(query: "x", results: .loaded([s]), favourites: [], nearby: [], favouriteIDs: [], now: Date()).sections[0].rows[0].accessibilityLabel
        }
        #expect(label(Station(id: "490010146N", name: "Nadine Street", modes: ["bus"])) == "Nadine Street, Bus stop")
        #expect(label(Station(id: "940GZZCRBGN", name: "Beddington Lane", modes: ["tram"])) == "Beddington Lane, Tram stop")
        #expect(label(Station(id: "940GZZLUBMY", name: "Barkingside", modes: ["tube"])) == "Barkingside, Underground station")
        #expect(label(Station(id: "940GZZDLWLO", name: "Woolwich Arsenal", modes: ["dlr"])).hasPrefix("Woolwich Arsenal, DLR station"))
        #expect(label(Station(id: "x", name: "A", modes: ["elizabeth-line"])).hasPrefix("A, Elizabeth line station"))
        #expect(label(Station(id: "x", name: "A", modes: ["overground"])).hasPrefix("A, Overground station"))
        #expect(label(Station(id: "CTN", name: "Charlton", modes: ["national-rail"])).hasPrefix("Charlton, Rail station"))
        #expect(label(Station(id: "930GWOP", name: "Woolwich Pier", modes: ["river-bus"])).hasPrefix("Woolwich Pier, Pier"))
        #expect(label(Station(id: "x", name: "A", modes: ["cable-car"])).hasPrefix("A, Cable car"))
        // The lines value stays when it says more than the mode, and goes only when it repeats it.
        #expect(label(Station(id: "CTN", name: "Charlton", modes: ["national-rail"])) == "Charlton, Rail station")
        #expect(label(Station(id: "LBG", name: "London Bridge", modes: ["national-rail", "tube"])) == "London Bridge, Underground station, National Rail · Underground")
        #expect(label(Station(id: "490010146N", name: "Nadine Street", modes: ["bus", "bus"])) == "Nadine Street, Bus stop")
        let walking = Station(id: "490010146N", name: "Nadine Street", modes: ["bus"], distanceM: 320)
        let nearby = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [], nearby: [walking], favouriteIDs: [], now: Date())
        #expect(nearby.sections[0].rows[0].accessibilityLabel == "Nadine Street, Bus stop, 4 minute walk, 320 metres")
        // Neutral says nothing about a mode rather than guessing one.
        #expect(label(Station(id: "ZZTOP9", name: "Nowhere", modes: nil)) == "Nowhere")
        #expect(StationGlyph.allCases.filter { $0 != .neutral }.allSatisfy { $0.phrase?.text(.spoken).isEmpty == false })
        #expect(StationGlyph.neutral.phrase == nil)
    }

    @Test func theBoardHeaderAgreesWithTheFindRow() throws {
        #expect(try busBoard(nadine486 + "," + nadine380).headerGlyph == .bus)
        #expect(try busBoard(jubileeEastbound).headerGlyph == .tube)
        #expect(try busBoard(jubileeEastbound).headerGlyph.symbolName == "tram.fill.tunnel")
        // A hub is called by its leading mode, never a bus.
        #expect(try busBoard(jubileeEastbound + "," + nadine486).headerGlyph == .tube)
        let tram = #"{"line":"Tram","mode":"tram","platform":"2","destination":"Wimbledon","expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240}"#
        #expect(try busBoard(tram).headerGlyph == .tram)
        // Replacement buses are the station's own service: the train stays.
        let replacement = #"{"line":"Southeastern","mode":"replacement-bus","platform":"","destination":"Dartford","expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240}"#
        #expect(try busBoard(replacement).headerGlyph == .nationalRail)
        #expect(try busBoard(replacement + "," + nadine486).headerGlyph == .nationalRail)
        // No rows: a National Rail board keeps the train, anything else shows no guessed mode.
        let empty = try JSONDecoder().decode(BoardWire.self, from: Data(#"{"board":"departures","generatedAt":"x","messages":[],"rows":[]}"#.utf8))
        #expect(model(.loaded(data(empty, source: .liveTfL)), nr: true).headerGlyph == .nationalRail)
        #expect(model(.loaded(data(empty, source: .liveTfL)), nr: false).headerGlyph == .neutral)
        #expect(model(.loading, nr: false).headerGlyph == .neutral)
    }

    @Test func unknownOrEmptyNeverCrashesAndIsNeutral() {
        #expect(glyph("ZZTOP9", modes: nil) == .neutral)
        #expect(glyph("ZZTOP9", modes: []) == .neutral)
        #expect(glyph("", modes: nil) == .neutral)
        #expect(glyph("ZZTOP9", modes: ["hovercraft"]) == .neutral)
        #expect(glyph("ZZTOP9", modes: [""]) == .neutral)
        #expect(glyph("ZZTOP9", modes: ["hovercraft", "bus"]) == .bus)
        #expect(glyph("ZZTOP9", modes: nil, kind: "interchange") == .neutral)
        #expect(StationGlyph.allCases.allSatisfy { !$0.symbolName.isEmpty })
    }
}
