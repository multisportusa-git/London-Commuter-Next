@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// KO / P1-B-1 (J6, 21 Oct 00:2x): the Commute "Next departures" row spoke "in 1 minutes" (486, Stop M). One minute and one
// second are singular when spoken, exactly as R189 did for the board's age; the written forms are unchanged.

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }
nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private func t(_ s: String) -> Date { iso.date(from: s)! }

private let now = t("2026-10-21T00:20:00Z")

private func commuteRow(mode: WireMode, line: String, secondsAhead: TimeInterval) -> CommuteScreenModel.Row {
    CommuteScreenModel.Row(id: "r", line: line, mode: mode, lineID: nil, destination: "North Greenwich", direction: nil,
                           point: nil, time: now.addingTimeInterval(secondsAhead), timing: .due(now.addingTimeInterval(secondsAhead)),
                           reach: nil, isCatchable: true, isHero: false, canTrack: false, rides: 0)
}

@Suite("KO P1-B-1: one minute is singular when spoken (Commute screen)")
struct CommuteCountdownSingularKOTests {
    @Test func aBusOneMinuteAwaySpeaksInOneMinute() {
        let p = CommuteScreenModel.countdown(commuteRow(mode: .bus, line: "486", secondsAhead: 75), now: now)
        #expect(p.text(.spoken) == "in 1 minute")
        #expect(p.text() == "1 min")
        #expect(p.text(.short) == "1m")
    }

    @Test func aTubeOneMinuteAwaySpeaksInOneMinute() {
        let p = CommuteScreenModel.countdown(commuteRow(mode: .tube, line: "Jubilee", secondsAhead: 60), now: now)
        #expect(p.text(.spoken) == "in 1 minute")
    }

    @Test func twoMinutesStillPlural() {
        let p = CommuteScreenModel.countdown(commuteRow(mode: .bus, line: "486", secondsAhead: 125), now: now)
        #expect(p.text(.spoken) == "in 2 minutes")
        #expect(p.text() == "2 min")
    }

    @Test func theWholeSpokenRowSaysOneMinuteNeverOneMinutes() {
        let s = CommuteScreenModel.spoken(commuteRow(mode: .bus, line: "486", secondsAhead: 75), now: now)
        #expect(s.contains("in 1 minute"))
        #expect(!s.contains("1 minutes"))
    }

    @Test func aBusOneSecondFromDueSpeaksSingularSecond() {
        // Seconds are shown only above the 10 s "Due" threshold, so no real countdown reaches 1 s; the key itself is singular.
        #expect(CopyKey.boardSecondOne.text(.spoken, ["sec": "1"]) == "1 second")
        #expect(CopyKey.boardSecondOne.text(.full, ["sec": "1"]) == "1 s")
        #expect(Phrase(.boardSeconds, text: ["sec": "40"]).text(.spoken) == "40 seconds")
    }
}

@Suite("KO P1-B-1: one minute is singular when spoken (Board)")
struct BoardCountdownSingularKOTests {
    @Test func aTubeRowOneMinuteAwaySpeaksSingular() throws {
        let at = "2026-10-21T00:21:00Z"
        let w = try wire(#"{"board":"departures","generatedAt":"2026-10-21T00:19:55Z","rows":[{"line":"Jubilee","mode":"tube","platform":"5","destination":"Stratford","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":60,"vehicleId":"330"}],"messages":[]}"#)
        let d = BoardData(board: w, source: .liveTfL, fetchedAt: now, platformChanges: [:])
        let m = BoardModel.make(stationName: "West Ham", isNationalRail: false, state: .loaded(d), capabilities: .baseline,
                                tab: .departures, filter: .all, expandedRowID: nil)
        let row = try #require(m.rows.first)
        let c = row.countdown(now: now)
        #expect(c.text(.spoken) == "in 1 minute")
        #expect(c.text() == "1 min")
        #expect(!row.spokenLabel(now: now, source: m.provider).contains("1 minutes"))
    }
}
