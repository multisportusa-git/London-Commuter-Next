import Foundation
import Testing
@testable import Domain

// CLK clock-change audit (P1 D-11, 27 Oct 2026). JB saw Elizabeth line trip
// times read ~1 h late on 27 Oct, two days after the 25 Oct BST->GMT change
// (Abbey Wood 04:55 board, a Woolwich call at ~05:57 shown an hour late). The
// app's one time parser, DepartureFormatting.date(fromISO8601:near:), turns
// every broker string into an instant, whether it carries an offset/Z
// (contract 2, R251) or is an offset-less London local time (legacy clients and
// Darwin times the broker could not re-encode). This pins that path on all four
// day types the audit covers — the two clock-change Sundays (25 Oct 2026
// fall-back, 29 Mar 2026 spring-forward) and an ordinary GMT and BST day — for
// the unambiguous morning-after times in the report.
//
// The repeated/skipped hours themselves are ClockChangeTimesTests; this guards
// the symptom's own case, a plain time away from the change reading an hour out.
//
// Failure modes each row guards:
//   - a GMT-day London-local time read as if BST (an hour early);
//   - a BST-day London-local time read as if GMT (an hour late — the symptom);
//   - a UTC "Z" time drifting by an hour on any day type.

@Suite("Clock audit: every day type parses faithfully (CLK)")
struct ClockAuditEveryDayTests {
    nonisolated(unsafe) private static let iso = ISO8601DateFormatter()
    private func utc(_ s: String) -> Date { Self.iso.date(from: s)! }

    private struct Day {
        let name: String
        let now: String          // a broker "now", ~5 min before the 04:55 board
        let bst: Bool            // is the morning after the change on BST?
        let localWall: String    // offset-less London local, e.g. a Darwin STA
        let wireUTC: String      // the same instant as the broker sends it (contract 2)
    }

    private let days = [
        Day(name: "ordinary GMT day (27 Oct 2026)",
            now: "2026-10-27T04:50:00Z", bst: false,
            localWall: "2026-10-27T05:57:00", wireUTC: "2026-10-27T05:57:00Z"),
        Day(name: "ordinary BST day (1 Jul 2026)",
            now: "2026-07-01T03:50:00Z", bst: true,
            localWall: "2026-07-01T05:57:00", wireUTC: "2026-07-01T04:57:00Z"),
        Day(name: "fall-back Sunday after the change (25 Oct 2026)",
            now: "2026-10-25T04:50:00Z", bst: false,
            localWall: "2026-10-25T05:57:00", wireUTC: "2026-10-25T05:57:00Z"),
        Day(name: "spring-forward Sunday after the change (29 Mar 2026)",
            now: "2026-03-29T03:50:00Z", bst: true,
            localWall: "2026-03-29T05:57:00", wireUTC: "2026-03-29T04:57:00Z"),
    ]

    @Test func legacyOffsetLessLocalResolvesToTheRightInstant() {
        for d in days {
            let want = utc(d.wireUTC)
            let got = DepartureFormatting.date(fromISO8601: d.localWall, near: utc(d.now))
            #expect(got == want, "\(d.name): offset-less \(d.localWall) = \(String(describing: got)), want \(want)")
        }
    }

    @Test func contractTwoUTCWireIsExactOnEveryDay() {
        for d in days {
            let want = utc(d.wireUTC)
            let got = DepartureFormatting.date(fromISO8601: d.wireUTC, near: utc(d.now))
            #expect(got == want, "\(d.name): \(d.wireUTC) must round-trip exactly")
        }
    }

    // The morning-after wall minute reads the same in Europe/London whichever
    // form the broker uses: no hour is added or dropped on any day type.
    @Test func wallMinuteIsStableAcrossBothWireForms() {
        for d in days {
            let fromLocal = DepartureFormatting.date(fromISO8601: d.localWall, near: utc(d.now))
            let fromUTC = DepartureFormatting.date(fromISO8601: d.wireUTC, near: utc(d.now))
            #expect(fromLocal == fromUTC, "\(d.name): the two wire forms must name the same instant")
            if let fromUTC {
                let c = Clock.calendar.dateComponents([.hour, .minute], from: fromUTC)
                #expect(c.hour == 5 && c.minute == 57, "\(d.name): London clock should read 05:57, got \(c)")
            }
        }
    }
}
