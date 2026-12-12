@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// Change 255 (L0 row B). R32: the new board could not take contract-2 shapes: a train TfL lists under two lines
// (`alsoLines`) hid from the other line's chip, and a joined platform ("13/14/15") was one odd chip matched exactly.
// R304: TfL's stand-in destination ("Check Front of Train", flagged `destinationIsPlaceholder`) was drawn as a place.
// R143: a train with no platform yet was grouped under "-"; the heading says it in words.

@Suite("Board model: contract 2 chips (R32)")
struct BoardContract2ChipsR32Tests {
    private func hub() throws -> (all: BoardModel, wire: BoardWire) {
        let wire = try goldenBoard("board-hub")
        return (model(.loaded(data(wire, source: .liveTfL)), nr: false), wire)
    }

    @Test func aTrainListedUnderTwoLinesShowsOnTheOtherLinesChip() throws {
        let (all, wire) = try hub()
        let also = "Hammersmith & City"
        #expect(all.filters.contains(.operatorName(also)))
        let own = wire.rows.filter { $0.line == also }.count
        let shared = wire.rows.filter { $0.line == "District" && $0.destination == "Check Front of Train" }.count
        #expect(shared == 2, "the fixture holds two District rows that TfL also lists under H&C")
        let filtered = model(.loaded(data(wire, source: .liveTfL)), nr: false, filter: .operatorName(also)).rows
        #expect(filtered.count == own + shared, "H&C chip: its own rows plus the shared trains")
        let district = model(.loaded(data(wire, source: .liveTfL)), nr: false, filter: .operatorName("District")).rows
        #expect(district.count == wire.rows.filter { $0.line == "District" }.count, "the shared train stays on its own line's chip too")
    }

    @Test func aChipOnlyForALineSomeRowCarriesAsAlsoLine() throws {
        // A line that appears only as someone's alsoLines still gets a chip (otherwise the shared train is unreachable by it).
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"District","mode":"tube","platform":"1","destination":"Upminster","expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"041","alsoLines":["Metropolitan"]},
         {"line":"Jubilee","mode":"tube","platform":"2","destination":"Stanmore","expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"vehicleId":"361"}]}
        """
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let m = model(.loaded(data(wire, source: .liveTfL)), nr: false)
        #expect(m.filters.contains(.operatorName("Metropolitan")))
        #expect(model(.loaded(data(wire, source: .liveTfL)), nr: false, filter: .operatorName("Metropolitan")).rows.map(\.destination.value) == ["Upminster"])
    }

    @Test func aJoinedPlatformIsOneChipPerPlatformAndMatchesEach() throws {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Southeastern","mode":"national-rail","platform":"13/14/15","destination":"Dartford","expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"serviceId":"A1"},
         {"line":"Thameslink","mode":"national-rail","platform":"2","destination":"Luton","expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"serviceId":"A2"}]}
        """
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let m = model(.loaded(data(wire)))
        #expect(m.filters.contains(.platform("14")) && m.filters.contains(.platform("2")))
        #expect(!m.filters.contains(.platform("13/14/15")), "the joined text is not a platform of its own")
        #expect(model(.loaded(data(wire)), filter: .platform("14")).rows.map(\.destination.value) == ["Dartford"])
        #expect(model(.loaded(data(wire)), filter: .platform("2")).rows.map(\.destination.value) == ["Luton"])
    }
}

@Suite("Board model: a stand-in destination is no place (R304)")
struct BoardPlaceholderDestinationR304Tests {
    @Test func checkFrontOfTrainIsNeverDrawnAsADestination() throws {
        let m = model(.loaded(data(try goldenBoard("board-hub"), source: .liveTfL)), nr: false)
        #expect(!m.rows.isEmpty)
        for r in m.rows {
            #expect(!r.destination.value.localizedCaseInsensitiveContains("Check Front"), "\(r.destination.value)")
            #expect(!r.destination.value.isEmpty, "a row says something about where it goes")
        }
        let shared = m.rows.filter { $0.line.value == "District" && $0.platform?.value == "1" && $0.destination.value.contains("not yet known") }
        #expect(shared.count == 2, "the two flagged rows read \"Destination not yet known\": \(m.rows.map(\.destination.value))")
    }
}

@Suite("Board model: no platform yet is said in words (R143)")
struct BoardPlatformNotYetKnownR143Tests {
    @Test func theUnplacedGroupHeadingIsWordsNotADash() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        let last = try #require(m.platformGroups.last)
        #expect(m.platformGroups.map(\.platform.value) == ["1", "2", "-"], "the group keeps its id")
        #expect(last.heading.text() == "Platform not yet known")
        #expect(last.heading.text(.spoken) == "Platform not yet known")
        #expect(last.spoken() == "Platform not yet known")
    }

    @Test func aBusStopSaysStopNotYetKnown() throws {
        let m = try busBoard("""
        {"line":"486","mode":"bus","platform":"","destination":"North Greenwich","expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"YX61DPF"}
        """)
        let last = try #require(m.platformGroups.last)
        #expect(last.heading.text() == "Stop not yet known")
    }
}

@Suite("Board wire: wrong-typed contract-2 fields draw the row (R32, R304 robustness)")
struct BoardContract2WrongTypesTests {
    private func rows(_ extra: String) throws -> (BoardWire, BoardModel) {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"District","mode":"tube","platform":"1","destination":"Upminster","expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"041",\(extra)}]}
        """
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return (wire, model(.loaded(data(wire, source: .liveTfL)), nr: false))
    }

    @Test func alsoLinesAsAStringIsUnknownAndTheRowDraws() throws {
        let (wire, m) = try rows(#""alsoLines":"District""#)
        #expect(wire.rows.first?.alsoLines == nil)
        #expect(m.rows.count == 1 && m.rows.first?.alsoLines == [])
    }

    @Test func alsoLinesOfNumbersIsUnknownAndTheRowDraws() throws {
        let (wire, m) = try rows(#""alsoLines":[1,2]"#)
        #expect(wire.rows.first?.alsoLines == nil)
        #expect(m.rows.count == 1 && m.rows.first?.alsoLines == [])
    }

    @Test func emptyAlsoLineEntriesNeverMakeAChip() throws {
        let (_, m) = try rows(#""alsoLines":["","Metropolitan",""]"#)
        #expect(m.rows.first?.alsoLines == ["Metropolitan"])
        #expect(!m.filters.contains(.operatorName("")))
        let (_, onlyEmpty) = try rows(#""alsoLines":[""]"#)
        #expect(onlyEmpty.rows.count == 1 && onlyEmpty.rows.first?.alsoLines == [])
        #expect(!onlyEmpty.filters.contains(.operatorName("")))
    }

    @Test func aPlaceholderFlagThatIsNotABoolIsUnknownAndTheRowDraws() throws {
        let (wire, m) = try rows(#""destinationIsPlaceholder":"yes""#)
        #expect(wire.rows.first?.destinationIsPlaceholder == nil)
        #expect(m.rows.count == 1 && m.rows.first?.destination.value == "Upminster", "a real destination stays a place")
    }
}
