@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R21, R22 on the new board (robustness audit P1-4, P1-5): a train that has left is never "Due", and a
// train that is late with no estimate never counts down to its timetable. Each test failed before the fix.

@Suite("Board honesty: left and delayed (R21, R22)")
struct BoardHonestyTests {
    private func rows(lastExpected: [String: Date] = [:]) throws -> [BoardRowModel] {
        let d = BoardData(board: try goldenBoard("board-rail"), source: .liveNationalRail, fetchedAt: fetched, platformChanges: [:],
                          lastExpected: lastExpected)
        return model(.loaded(d)).rows
    }

    @Test func aTrainThatHasLeftIsNotDueAfterTheBoardGoesStale() throws {
        let first = try rows()[0]      // the 08:04 (07:04Z)
        let later = fixtureNow.addingTimeInterval(25 * 60)
        #expect(first.countdown(now: fixtureNow).text() == "3 min")
        #expect(first.countdown(now: later).text() != "Due", "25 minutes after it left, \"Due\" was a lie")
        #expect(first.countdown(now: later).text() == "Left")
        #expect(first.countdown(now: later).text(.spoken) == "Has left")
        // Within the grace it may still be at the platform: never "Left". This board's data is from 08:00 and the 08:04
        // has passed, so it is a guess, said as one (R43, Change 177); on data younger than one refresh it is "Due".
        let inGrace = first.scheduled.value.addingTimeInterval(60)
        #expect(first.countdown(now: inGrace).text() == "Due, checking")
        // The same board fetched 10 s ago with data 10 s old (its own time moved up, as a fresh board's would be).
        let url = TestFixtures.core("broker/board-rail.json")
        let tenSecondsAgo = inGrace.addingTimeInterval(-10)
        let json = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "2026-10-12T08:00:02+01:00", with: ISO8601DateFormatter().string(from: tenSecondsAgo))
        let freshBoard = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let fresh = BoardData(board: freshBoard, source: .liveNationalRail, fetchedAt: tenSecondsAgo, platformChanges: [:])
        let freshRow = try #require(model(.loaded(fresh)).rows.first)
        #expect(freshRow.countdown(now: inGrace).text() == "Due")
    }

    @Test func delayedWithNoEstimateIsNotCountedDownToTheTimetable() throws {
        let row = try #require(try rows().first { $0.serviceId == "202610127100004" })   // timetabled 08:12, no estimate
        #expect(row.expected == nil)
        let afterTimetable = row.scheduled.value.addingTimeInterval(300)
        let text = row.countdown(now: afterTimetable).text()
        #expect(text != "Due" && !text.hasSuffix("min"), "got \(text)")
        #expect(text == "Delayed")
        // Nor does it read as a countdown before the timetable time: nothing is known about when it comes.
        #expect(row.countdown(now: fixtureNow).text() == "Delayed")
        #expect(row.status?.text() == "Delayed")
    }

    @Test func delayedWithAnEarlierEstimateSaysWhatItLastExpected() throws {
        let last = ISO8601DateFormatter().date(from: "2026-10-12T07:09:00Z")!      // 08:09 London
        let row = try #require(try rows(lastExpected: ["202610127100004": last]).first { $0.serviceId == "202610127100004" })
        #expect(row.status?.text() == "Delayed · last expected 08:09")
        #expect(row.status?.text(.spoken) == "Delayed, no estimate yet; last expected 08:09")
        #expect(row.countdown(now: row.scheduled.value.addingTimeInterval(300)).text() == "Delayed")
        #expect(row.lastExpected == last)
    }

    @Test func aRowWithARealEstimateStillCountsDown() throws {
        let divided = try #require(try rows().first { $0.serviceId == "202610127100002" })   // late, exp 08:14
        #expect(divided.countdown(now: fixtureNow).text() == "13 min")
    }

    @Test func aCancelledRowSaysCancelled() throws {
        let cancelled = try #require(try rows().first { $0.isCancelled })
        #expect(cancelled.countdown(now: fixtureNow.addingTimeInterval(3_600)).text() == "Cancelled")
    }

    @Test func theFeedRemembersTheLastEstimateAcrossAPollThatLostIt() throws {
        let board = try goldenBoard("board-rail")
        let estimate = ISO8601DateFormatter().date(from: "2026-10-12T07:09:00Z")!
        let previous = ExpectedMemory.carry(previous: ["202610127100004": estimate], board: board, now: Date())
        #expect(previous["202610127100004"] == estimate, "the row now has no estimate: the old one is kept")
        #expect(previous["202610127100002"] != nil, "a real estimate on the board is remembered")
        #expect(previous["202610127100001"] != nil)
        let gone = ExpectedMemory.carry(previous: ["not-on-board": estimate], board: board, now: Date())
        #expect(gone["not-on-board"] == nil)
    }
}

// R11 on the new board: placeholders in a row are missing values, not words.
@Suite("Board model: placeholders (R11)")
struct BoardPlaceholderTests {
    private func row(_ fields: String) throws -> BoardRowModel {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Lioness","mode":"overground","expectedAt":"2026-10-12T08:04:00+01:00","scheduledAt":"2026-10-12T08:04:00+01:00",
          "secondsToArrive":240,\(fields)}]}
        """
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return try #require(model(.loaded(data(board)), nr: false).rows.first)
    }

    @Test func platformDirectionAndLocationPlaceholdersAreNeverDrawn() throws {
        let r = try row(#""platform":"Platform Unknown","destination":"Euston","direction":"null","currentLocation":"null","serviceId":"null","vehicleId":"null","operator":"null""#)
        #expect(r.platform == nil && r.platformPhrase.text() == "-")
        #expect(r.direction == nil, "no sign word and no estimate: no direction, not \"null\"")
        #expect(r.currentLocation == nil)
        #expect(r.serviceId == nil && r.vehicleId == nil)
        #expect(r.line.value == "Lioness", "an operator of \"null\" falls back to the line")
    }

    @Test func anEmptyOfficialDirectionFallsBackToTheEstimate() throws {
        let r = try row(#""platform":"3","destination":"Euston","direction":"","directionEstimate":"Westbound""#)
        #expect(r.direction?.sign == nil && r.direction?.headingPoint == .w, "an estimate is a worked-out heading, never a sign")
        let none = try row(#""platform":"3","destination":"Euston","direction":"null","directionEstimate":"null""#)
        #expect(none.direction == nil)
    }

    @Test func theWatchGetsMissingValuesNotPlaceholders() throws {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Lioness","mode":"overground","platform":"Platform Unknown","direction":"null","destination":"Euston",
          "expectedAt":"2026-10-12T08:04:00+01:00","scheduledAt":"2026-10-12T08:04:00+01:00","secondsToArrive":240,
          "currentLocation":"null","vehicleId":"null","serviceId":"null","status":"null"}]}
        """
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let w = try #require(data(board).watchDepartures.first)
        #expect(w.platform == "" && w.direction == "" && w.currentLocation == nil && w.vehicleId == nil && w.serviceId == nil && w.status == nil)
        #expect(w.destination == "Euston")
    }

    @Test func aDestinationPlaceholderIsNotWords() throws {
        let r = try row(#""platform":"3","destination":"null""#)
        #expect(r.destination.value == "")
        let multi = try row(#""platform":"3","destination":"null","destinations":[{"name":"null"},{"name":"Euston"}]"#)
        #expect(multi.destination.value == "Euston")
    }
}

// R12 on the new board: whole minutes for rail, seconds for a bus under a minute, and a time that does not flip.
@Suite("Board model: precision and steady times (R12)")
struct BoardPrecisionTests {
    private func board(mode: String, expectedAt: String, vehicle: String = "361") throws -> BoardWire {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Jubilee","mode":"\(mode)","platform":"3","destination":"Stanmore","expectedAt":"\(expectedAt)",
          "scheduledAt":"\(expectedAt)","secondsToArrive":100,"vehicleId":"\(vehicle)"}]}
        """
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }
    private func countdown(_ b: BoardWire, steady: [String: Date] = [:], now: Date) -> String {
        model(.loaded(BoardData(board: b, source: .liveTfL, fetchedAt: fetched, platformChanges: [:], steadyExpected: steady)), nr: false)
            .rows[0].countdown(now: now).text()
    }

    @Test func wholeMinutesForTheTubeSecondsForABusUnderAMinute() throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-12T07:00:00Z")!
        let tube = try board(mode: "tube", expectedAt: "2026-10-12T07:00:45Z")
        #expect(countdown(tube, now: now) == "Due")
        let bus = try board(mode: "bus", expectedAt: "2026-10-12T07:00:45Z", vehicle: "YX61DPF")
        #expect(countdown(bus, now: now) == "45 s")
        let later = try board(mode: "bus", expectedAt: "2026-10-12T07:03:10Z", vehicle: "YX61DPF")
        #expect(countdown(later, now: now) == "3 min")
    }

    @Test func theFeedsSteadyTimeIsWhatIsCountedDownTo() throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-12T07:00:00Z")!
        let flipped = try board(mode: "tube", expectedAt: "2026-10-12T07:05:00Z")      // this poll said 5 min
        let held = ISO8601DateFormatter().date(from: "2026-10-12T07:04:00Z")!           // the steady time is 4
        #expect(countdown(flipped, now: now) == "5 min")
        #expect(countdown(flipped, steady: ["Jubilee/361": held], now: now) == "4 min")
    }
}

// Review of PR-A1, fix 1: one vehicle registration listed twice in a poll (this trip and the next, or the same tram
// number) must not have one time stamped on both rows.
@Suite("Board model: a key listed twice (R12)")
struct BoardDuplicateKeyTests {
    private func twoBuses() throws -> BoardWire {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"486","mode":"bus","platform":"M","destination":"North Greenwich","expectedAt":"2026-10-12T07:03:00Z",
          "scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"YX61DPF"},
         {"line":"486","mode":"bus","platform":"B","destination":"Bexleyheath","expectedAt":"2026-10-12T07:15:00Z",
          "scheduledAt":"2026-10-12T07:15:00Z","secondsToArrive":900,"vehicleId":"YX61DPF"}]}
        """
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    @Test func eachRowKeepsItsOwnTime() throws {
        let now = ISO8601DateFormatter().date(from: "2026-10-12T07:00:00Z")!
        let board = try twoBuses()
        var steady = SteadyBoard()
        let d = BoardData(board: board, source: .liveTfL, fetchedAt: fetched, platformChanges: [:],
                          lastExpected: ExpectedMemory.carry(previous: [:], board: board, now: Date()), steadyExpected: steady.update(board))
        let rows = model(.loaded(d), nr: false).rows
        #expect(rows.map { $0.countdown(now: now).text() } == ["3 min", "15 min"], "the earlier bus must not vanish into the later one's time")
    }

    @Test func aRepeatedKeyIsNotRemembered() throws {
        let board = try twoBuses()
        #expect(ExpectedMemory.carry(previous: [:], board: board, now: Date()).isEmpty)
        var steady = SteadyBoard()
        #expect(steady.update(board).isEmpty)
    }
}

// Review of PR-A1, fix 6.
@Suite("Board model: one Delayed rule")
struct BoardStatusRuleTests {
    @Test func aLowerCaseDelayedWithNoEstimateIsDelayed() throws {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Southeastern","mode":"national-rail","platform":"1","destination":"Cannon Street","expectedAt":"",
          "scheduledAt":"2026-10-12T08:12:00+01:00","secondsToArrive":720,"status":"delayed","serviceId":"R1"}]}
        """
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let row = try #require(model(.loaded(data(board))).rows.first)
        #expect(row.isDelayed && row.status?.text() == "Delayed")
        #expect(row.countdown(now: fixtureNow).text() == "Delayed")
    }
}
