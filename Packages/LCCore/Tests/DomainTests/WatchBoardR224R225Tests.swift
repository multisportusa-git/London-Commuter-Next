import Foundation
import Testing
@testable import Domain

// Change 200 (R224, R225, P1): the Watch board and complication (audits L2-1, L2-2, L3-1).
// Charlton's National Rail board at 08:03: the 08:02 to Cannon Street is Cancelled (broker: secondsToArrive 0), the
// 08:05 is "Delayed" with no estimate (the phone sends its timetable time as expectedAt, secondsToArrive 0), the 08:10
// is on time. The Watch drew the first two as ordinary trains, and the complication's min(secondsToArrive) chose the
// cancelled one. The complication also measured staleness from its own save, which every Watch app open repeated.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 16 Oct 2026 08:00 London (07:00 UTC).
private let base = iso.date(from: "2026-10-16T07:00:00Z")!
private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
private func stamp(_ minutes: Double) -> String { iso.string(from: at(minutes)) }

private func rail(_ destination: String, scheduled: Double, expected: Double?, seconds: Int, status: String?) -> Departure {
    Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "", destination: destination,
              expectedAt: expected.map(stamp) ?? "", scheduledAt: stamp(scheduled), secondsToArrive: seconds,
              operatorName: "Southeastern", status: status)
}

/// The L2-1 board, as the phone sends it at 08:03 (`BoardRowWire.departure` fills an empty estimate with the timetable).
private let cancelled = rail("London Cannon Street", scheduled: 2, expected: 2, seconds: 0, status: "Cancelled")
private let delayed = rail("London Cannon Street", scheduled: 5, expected: 5, seconds: 0, status: "Delayed")
private let onTime = rail("Dartford", scheduled: 10, expected: 10, seconds: 420, status: "On time")
private let now = at(3)

@Suite("The Watch shows what the phone shows: status words, no gone trains, the data's own age (R224, R225, Change 200)")
struct WatchBoardR224R225Tests {
    @Test func theComplicationNeverPicksACancelledOrDelayedWithoutEstimateTrain() {
        let picks = WatchBoard.complicationPicks([cancelled, delayed, onTime], now: now, listedAt: now)
        #expect(picks.map(\.destination) == ["Dartford"], "picked \(picks.map(\.destination))")
    }

    @Test func cancelledAndDelayedRowsAreNeverPlainWatchRows() {
        let rows = WatchBoard.rows([onTime, delayed, cancelled], now: now, listedAt: now)
        #expect(rows.count == 3)
        let byDestination = rows.map { ($0.departure.scheduledAt, $0.timeText, $0.statusWord) }
        #expect(byDestination.map(\.0) == [stamp(2), stamp(5), stamp(10)], "in timetable order")
        #expect(rows[0].statusWord == "Cancelled" && rows[0].timeText == "Cancelled")
        #expect(rows[1].statusWord == "Delayed" && rows[1].timeText == "Delayed", "never its timetable time as an estimate")
        #expect(rows[2].statusWord == nil && rows[2].timeText == DepartureFormatting.clockTime(from: at(10)))
    }

    /// L3-1: the delayed row was dropped a minute after its timetable time although the train was still to come.
    @Test func aDelayedTrainStaysOnTheBoardPastItsTimetableTime() {
        let rows = WatchBoard.rows([delayed], now: at(9), listedAt: at(9))
        #expect(rows.map(\.statusWord) == ["Delayed"])
    }

    @Test func aTrainThatHasLeftIsDroppedFromTheBoardAndTheComplication() {
        let gone = rail("Dartford", scheduled: 1, expected: 1, seconds: 0, status: "On time")
        // Data from 08:00, looked at 08:03: the 08:01 is not listed by anything fetched after its time.
        #expect(WatchBoard.rows([gone, onTime], now: now, listedAt: at(0)).map(\.departure.scheduledAt) == [stamp(10)])
        #expect(WatchBoard.complicationPicks([gone, onTime], now: now, listedAt: at(0)).map(\.scheduledAt) == [stamp(10)])
    }

    @Test func theComplicationKeepsTheNextFewSoonestFirst() {
        let later = (1...6).map { rail("Dartford", scheduled: 10 + Double($0) * 10, expected: 10 + Double($0) * 10,
                                      seconds: 420 + $0 * 600, status: nil) }
        let picks = WatchBoard.complicationPicks(later.reversed() + [onTime], now: now, listedAt: now)
        #expect(picks.count == WatchBoard.complicationLimit)
        #expect(picks.map(\.scheduledAt) == [stamp(10), stamp(20), stamp(30), stamp(40)])
    }

    /// Review 1 (O, should-fix 1): a pick whose time came from the timetable (no `expectedAt`) keeps that time for the
    /// face, so it is never skipped as "no time".
    @Test func aPickWithNoEstimateKeepsItsTimetableTimeForTheFace() {
        let timetableOnly = rail("Dartford", scheduled: 10, expected: nil, seconds: 420, status: nil)
        let payload = WatchBoard.complicationPayload(departures: [timetableOnly], sentAt: now.timeIntervalSince1970, now: now)
        #expect(payload.picks.count == 1)
        #expect(payload.times == [at(10)], "the countdown target, not the empty expectedAt")
    }

    // MARK: R225

    @Test func theAgeIsTheDatasNotTheSaves() {
        let sent = at(0).timeIntervalSince1970
        // The Watch app opens at 08:30 and at 09:10 and re-applies the 08:00 context: the age stays the data's.
        let first = WatchBoard.complicationPayload(departures: [onTime], sentAt: sent, now: at(30))
        let again = WatchBoard.complicationPayload(departures: [onTime], sentAt: sent, now: at(70))
        #expect(first.dataAsOf == at(0) && again.dataAsOf == at(0))
        #expect(WatchBoard.isStale(dataAsOf: again.dataAsOf, now: at(70)))
        #expect(!WatchBoard.isStale(dataAsOf: at(0), now: at(19)))
        #expect(WatchBoard.isStale(dataAsOf: at(0), now: at(21)))
    }

    @Test func aContextWithoutItsTimeHasAnUnknownAgeAndIsStale() {
        let payload = WatchBoard.complicationPayload(departures: [onTime], sentAt: nil, now: now)
        #expect(payload.dataAsOf == nil)
        #expect(WatchBoard.isStale(dataAsOf: nil, now: now))
        #expect(WatchBoard.complicationPayload(departures: [onTime], sentAt: "08:00", now: now).dataAsOf == nil)
        #expect(WatchBoard.complicationPayload(departures: [onTime], sentAt: Double.nan, now: now).dataAsOf == nil)
    }

    /// J: stale data keeps the last good rows and says how old they are.
    @Test func staleDataSaysHowOld() {
        #expect(WatchBoard.ageWords(dataAsOf: at(0), now: at(35)) == "35 min old")
        #expect(WatchBoard.ageWords(dataAsOf: at(0), now: at(185)) == "3 h old")
        #expect(WatchBoard.ageWords(dataAsOf: nil, now: now) == "age unknown")
        #expect(WatchBoard.ageWords(dataAsOf: at(10), now: now) == "0 min old", "a phone clock ahead never reads negative")
    }

    @Test func theComplicationMovesOnWhenItsTrainLeavesAndNeverShowsAGoneOne() {
        let times: [Date?] = [at(10), at(20)]
        #expect(WatchBoard.shownIndex(times: times, at: now) == 0)
        #expect(WatchBoard.shownIndex(times: times, at: at(11)) == 0, "within the grace: still at the platform")
        #expect(WatchBoard.shownIndex(times: times, at: at(12)) == 1)
        #expect(WatchBoard.shownIndex(times: times, at: at(22)) == nil, "all gone: show none, never a gone train")
        #expect(WatchBoard.shownIndex(times: [nil, at(20)], at: now) == 1, "a pick with no time is skipped")
        let entries = WatchBoard.entryDates(times: times, now: now)
        #expect(entries.first == now)
        #expect(entries.dropFirst().allSatisfy { $0 > now })
        #expect(entries.count == 3, "now, after the 08:10 leaves, after the 08:20 leaves")
    }
}
