import Foundation
import Testing
@testable import Domain

// DST fixtures (S2 acceptance 1). London, Sun 25 Oct 2026: clocks go back at
// 02:00 BST, so 01:00-01:59 happens twice (00:00-00:59 UTC, then 01:00-01:59 UTC).
// Sun 28 Mar 2027: clocks go forward at 01:00 GMT, so 01:00-01:59 never happens.

private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

private func departure(at iso: String) -> Departure {
    Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "1", direction: "Westbound",
              destination: "Paddington", expectedAt: iso, scheduledAt: iso, secondsToArrive: 0,
              operatorName: nil, status: nil)
}

private func reach(_ d: Departure, walkSeconds: Int, now: Date) -> LeaveBy.Row.Reach {
    LeaveBy.rows(departures: [d], plan: .empty, hasDestination: false,
                 walk: WalkEstimate(seconds: walkSeconds, metres: 800, routed: true),
                 earliest: nil, showAll: false, now: now).rows[0].reach
}

@Suite("Clock: repeated hour, Sun 25 Oct 2026")
struct RepeatedHourTests {
    @Test func bothPassesReadTheSameClockTime() {
        #expect(Clock.minuteOfDay(utc("2026-10-25T00:30:00Z")) == 90)   // 01:30 BST
        #expect(Clock.minuteOfDay(utc("2026-10-25T01:30:00Z")) == 90)   // 01:30 GMT
        #expect(Clock.hour(of: utc("2026-10-25T01:30:00Z")) == 1)
    }

    @Test func wallClockTimeResolvesToTheFirstPass() {
        #expect(Clock.date(minuteOfDay: 90, on: utc("2026-10-25T12:00:00Z")) == utc("2026-10-25T00:30:00Z"))
    }

    @Test func windowMatchesBothPasses() {
        #expect(Clock.isWithin(window: 60, 119, at: utc("2026-10-25T00:15:00Z")))
        #expect(Clock.isWithin(window: 60, 119, at: utc("2026-10-25T01:45:00Z")))
        #expect(!Clock.isWithin(window: 60, 119, at: utc("2026-10-25T02:00:00Z")))   // 02:00 GMT
    }

    @Test func leaveByCrossesTheFallBack() {
        // The 01:10 GMT train, a 10-minute walk: leave by 01:59 BST (00:59 UTC),
        // i.e. after the "01:10" on the board's face, an hour of real time earlier.
        let d = departure(at: "2026-10-25T01:10:00Z")
        guard case .leave(let leaveBy) = reach(d, walkSeconds: 600, now: utc("2026-10-25T00:40:00Z")) else {
            Issue.record("expected a leave-by time"); return
        }
        #expect(leaveBy == utc("2026-10-25T00:59:00Z"))
        #expect(Clock.minuteOfDay(leaveBy) == 119)
        // At 01:58:30 BST the train is still catchable: leave now.
        guard case .leaveNow = reach(d, walkSeconds: 600, now: utc("2026-10-25T00:58:30Z")) else {
            Issue.record("expected leave now"); return
        }
        guard case .tooTight = reach(d, walkSeconds: 600, now: utc("2026-10-25T01:00:30Z")) else {
            Issue.record("expected too tight after the fall back"); return
        }
    }

    @Test func plannedWindowDayStringIsLondonDate() {
        // 23:30 UTC on the 24th is 00:30 BST on the 25th.
        #expect(Clock.dayString(utc("2026-10-24T23:30:00Z")) == "20261025")
        let w = Clock.plannedWindow(now: utc("2026-10-25T01:30:00Z"), start: 60, end: 119)
        #expect(w.isToday && w.startMinute == 90)
    }
}

@Suite("Clock: skipped hour, Sun 28 Mar 2027")
struct SkippedHourTests {
    @Test func clockJumpsFrom0059To0200() {
        #expect(Clock.minuteOfDay(utc("2027-03-28T00:59:00Z")) == 59)    // 00:59 GMT
        #expect(Clock.minuteOfDay(utc("2027-03-28T01:00:00Z")) == 120)   // 02:00 BST
    }

    @Test func missingWallClockTimeMovesForward() {
        // 01:30 does not exist: the next time that does, keeping the minutes (02:30 BST).
        #expect(Clock.date(minuteOfDay: 90, on: utc("2027-03-28T12:00:00Z")) == utc("2027-03-28T01:30:00Z"))
    }

    @Test func windowInsideTheGapMatchesNothing() {
        for minute in stride(from: 0, through: 120, by: 5) {
            let instant = utc("2027-03-28T00:00:00Z").addingTimeInterval(Double(minute) * 60)
            #expect(!Clock.isWithin(window: 60, 119, at: instant))
        }
    }

    @Test func leaveByAcrossTheSpringForward() {
        // The 02:05 BST train (01:05 UTC) with a 10-minute walk: leave by
        // 00:54 GMT, 25 real minutes after 00:40, not 85 as the clock faces suggest.
        let d = departure(at: "2027-03-28T01:05:00Z")
        guard case .leave(let leaveBy) = reach(d, walkSeconds: 600, now: utc("2027-03-28T00:40:00Z")) else {
            Issue.record("expected a leave-by time"); return
        }
        #expect(leaveBy == utc("2027-03-28T00:54:00Z"))
        #expect(Clock.minuteOfDay(leaveBy) == 54)
    }

    @Test func directionUsesLondonHour() {
        // 02:00 UTC is 03:00 BST: already the morning way in.
        #expect(CommuteResolver.autoDirection(now: utc("2027-03-28T02:00:00Z"), location: nil, home: nil, work: nil).0 == .toWork)
        // 01:30 GMT on the fall-back night is still the small hours.
        let late = CommuteResolver.autoDirection(now: utc("2026-10-25T01:30:00Z"), location: nil, home: nil, work: nil)
        #expect(late.0 == .toHome && late.1 == "Late night")
    }
}

@Suite("Clock")
struct ClockTests {
    @Test func fixedAndHourOverride() {
        let fixed = utc("2026-10-11T13:45:00Z")   // 14:45 BST
        #expect(Clock(fixed: fixed).now() == fixed)
        let moved = Clock(fixed: fixed, hourOverride: 18).now()
        #expect(Clock.hour(of: moved) == 18 && Clock.dayString(moved) == "20261011")
        #expect(abs(Clock(source: { Date() }).now().timeIntervalSinceNow) < 5)
    }

    @Test func plannedWindowRollsToTomorrow() {
        let evening = utc("2026-10-11T19:00:00Z")   // 20:00 BST, after a 07:45-09:45 window
        let w = Clock.plannedWindow(now: evening, start: 465, end: 585)
        #expect(!w.isToday && w.startMinute == 465 && Clock.dayString(w.day) == "20261012")
        let before = Clock.plannedWindow(now: utc("2026-10-11T05:00:00Z"), start: 465, end: 585)
        #expect(before.isToday && before.startMinute == 465)
    }
}
