@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// Change 255 (L0 row B). R235: "Live" had no time bound at render: with the feed paused and the board still on screen
// (scene inactive, a stalled loop) the header read "Live · TfL · 3\u{00A0}min\u{00A0}ago". The board model is built once per state,
// so the words are bounded when they are drawn: against `now`, a minute after the last good answer (the feed polls every 10 s).
// R237: a TfL row's time column was the raw prediction while the countdown counted to the steadied time, so the clock
// flipped a minute every poll and disagreed with the countdown beside it.

@Suite("Board model: Live is bounded at render (R235)")
struct BoardLiveBoundAtRenderR235Tests {
    private func liveTfL() throws -> BoardModel {
        model(.loaded(data(try goldenBoard("board-tfl"), source: .liveTfL)), nr: false)
    }

    @Test func liveReadsLiveInsideAMinute() throws {
        let m = try liveTfL()
        #expect(m.sourceLine(now: fetched.addingTimeInterval(30))?.text() == "Live · TfL · 30\u{00A0}s\u{00A0}ago")
        #expect(m.sourceLine(now: fetched.addingTimeInterval(60))?.text().hasPrefix("Live · TfL") == true, "60 s is still inside")
        #expect(m.stateLine(now: fetched.addingTimeInterval(60)) == nil)
    }

    @Test func aPausedFeedIsStaleNotLiveWhenDrawn() throws {
        let m = try liveTfL()
        let later = fetched.addingTimeInterval(190)
        #expect(m.sourceLine(now: later) == nil, "no \"Live\" a minute after the last answer at render")
        let state = try #require(m.stateLine(now: later))
        #expect(state.text().contains("3\u{00A0}min"), "the state line says how old: \(state.text())")
        #expect(m.updated(now: later)?.text() == "Updated 3\u{00A0}min", "the age keeps counting")
    }

    @Test func offlineAndFailedAreNotChangedByTheBound() throws {
        let d = data(try goldenBoard("board-tfl"), source: .liveTfL)
        let off = model(.offline(lastGood: d, since: fetched), nr: false)
        let later = fetched.addingTimeInterval(600)
        #expect(off.stateLine(now: later)?.text() == "Offline · last updated 08:00", "offline keeps its own words")
        #expect(off.sourceLine(now: later) == nil && off.updated(now: later) == nil)
        #expect(model(.failed(Reason("x")), nr: false).stateLine(now: later)?.text() == "Couldn't reach TfL")
    }
}

@Suite("Board model: the time column is the steadied time (R237)")
struct BoardSteadyTimeColumnR237Tests {
    private func board(expectedAt: String, status: String? = nil) throws -> BoardWire {
        let st = status.map { #","status":"\#($0)""# } ?? ""
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Jubilee","mode":"tube","platform":"3","destination":"Stanmore","expectedAt":"\(expectedAt)",
          "scheduledAt":"\(expectedAt)","secondsToArrive":100,"vehicleId":"361"\(st)}]}
        """
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    private func row(_ b: BoardWire, steady: [String: Date]) -> BoardRowModel {
        model(.loaded(BoardData(board: b, source: .liveTfL, fetchedAt: fetched, platformChanges: [:], steadyExpected: steady)), nr: false).rows[0]
    }

    private let iso = ISO8601DateFormatter()

    @Test func theColumnAndTheCountdownUseTheSameTime() throws {
        let raw = try board(expectedAt: "2026-10-12T07:05:00Z")           // this poll said 07:05
        let held = iso.date(from: "2026-10-12T07:04:00Z")!                // the steady time is 07:04
        let r = row(raw, steady: ["Jubilee/361": held])
        #expect(r.scheduled.value == held, "the clock beside the row is the time the countdown counts to")
        #expect(r.expected?.value == held)
        #expect(BoardFormat.clock(r.scheduled.value) == BoardFormat.clock(held))
    }

    @Test func aSteadyTimeLaterThanTheRawOneDoesNotMakeTheRowLate() throws {
        let raw = try board(expectedAt: "2026-10-12T07:05:00Z")
        let held = iso.date(from: "2026-10-12T07:06:00Z")!                // held one minute after this poll's raw time
        let r = row(raw, steady: ["Jubilee/361": held])
        #expect(!r.isDelayed, "TfL gives predictions, not a timetable: a smoothed time is never \"late\"")
    }

    @Test func aRowWithoutASteadyTimeIsUnchanged() throws {
        let raw = try board(expectedAt: "2026-10-12T07:05:00Z")
        let r = row(raw, steady: [:])
        #expect(r.scheduled.value == iso.date(from: "2026-10-12T07:05:00Z")!)
    }

    @Test func aTimetabledRowKeepsItsTimetableTime() throws {
        // A National Rail row has a status and a real timetable: the column stays the timetable time, the estimate is the status.
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Southeastern","mode":"national-rail","platform":"1","destination":"Dartford","expectedAt":"2026-10-12T07:09:00Z",
          "scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":540,"status":"Delayed","serviceId":"S1"}]}
        """
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let r = row(b, steady: [:])
        #expect(r.scheduled.value == iso.date(from: "2026-10-12T07:05:00Z")!)
        #expect(r.isDelayed)
    }
}
