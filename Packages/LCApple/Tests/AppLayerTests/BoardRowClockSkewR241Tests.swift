@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// L0 phase 3, lane D (review K27-D3, B1). R241: the board's age was moved onto the phone's clock, but the row countdowns still
// compared the broker's `expectedAt` with the phone's `now`: a fast phone read "Due"/"Left" early, a slow one late, under a
// header that said "Live". The rows are counted on the broker's clock too (the same offset, applied once).

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }
nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private func t(_ s: String) -> Date { iso.date(from: s)! }

/// The broker's clock reads 17:37:00Z; a tube row is due 5 min 10 s later (17:42:10Z), another 60 s later (17:38:00Z).
private let brokerNow = t("2026-10-14T17:37:00Z")

private func board() throws -> BoardWire {
    func row(_ vehicle: String, _ dest: String, _ at: String) -> String {
        #"{"line":"Jubilee","mode":"tube","platform":"5","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":100,"vehicleId":"\#(vehicle)"}"#
    }
    return try wire(#"{"board":"departures","generatedAt":"2026-10-14T17:36:30Z","rows":["#
        + [row("303", "Stanmore", "2026-10-14T17:42:10Z"), row("330", "Stratford", "2026-10-14T17:38:00Z")].joined(separator: ",")
        + #"],"messages":[]}"#)
}

/// The board as the phone holds it: fetched at the phone's reading of the broker's 17:37:00, which is `skew` seconds out
/// (positive: the phone is fast). `offset` is what the provider read from the Date header (broker minus phone).
private func model(skew: TimeInterval, unknown: Bool = false) throws -> (BoardModel, phoneNow: Date) {
    let phoneNow = brokerNow.addingTimeInterval(skew)
    var d = BoardData(board: try board(), source: .liveTfL, fetchedAt: phoneNow, platformChanges: [:])
    d.clockOffset = unknown ? 0 : -skew
    d.clockUnknown = unknown
    let m = BoardModel.make(stationName: "West Ham", isNationalRail: false, state: .loaded(d), capabilities: .baseline,
                            tab: .departures, filter: .all, expandedRowID: nil)
    return (m, phoneNow)
}

@Suite("R241: row countdowns are on the broker's clock (review B1)")
struct BoardRowClockSkewR241Tests {
    @Test func aPhoneThreeMinutesFastStillCountsFiveMinutes() throws {
        let (m, now) = try model(skew: 180)
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: now).text() == "5 min", "a fast phone shortened the countdown")
    }

    @Test func aPhoneFourMinutesSlowStillCountsFiveMinutes() throws {
        let (m, now) = try model(skew: -240)
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: now).text() == "5 min", "a slow phone lengthened the countdown")
    }

    @Test func aTrainOneMinuteAwayIsNotLeftOnAFastPhone() throws {
        // 30 s after the fetch on a phone 3 min fast: the phone reads 17:40:30, the broker's clock 17:37:30. The 17:38:00
        // train is 30 s away; read against the phone's clock it left 2.5 min ago.
        let (m, fetched) = try model(skew: 180)
        let stratford = try #require(m.rows.first { $0.vehicleId == "330" })
        let now = fetched.addingTimeInterval(30)
        #expect(stratford.countdown(now: now).text() != "Left", "a train 30 s away was shown as left")
        #expect(stratford.timing(now: now).countdownTarget != nil)
    }

    @Test func aGoneTrainIsLeftOnASlowPhoneOnlyWhenItIsGone() throws {
        // Phone 4 min slow, 160 s after the fetch: the broker's clock reads 17:39:40, the 17:38:00 train is over 90 s gone and the
        // board fetched at 17:37:00 (before its time) does not list it as still there.
        let (m, fetched) = try model(skew: -240)
        let stratford = try #require(m.rows.first { $0.vehicleId == "330" })
        let now = fetched.addingTimeInterval(160)
        #expect(stratford.countdown(now: now).text() == "Left", "a departed train stayed due on a slow phone")
    }

    @Test func theHeaderStaysTheDataAgeAndIsNotCorrectedTwice() throws {
        let (m, now) = try model(skew: 180)
        // Data from 17:36:30 broker time, the phone reads 17:40:00 at the fetch: 30 s old, not 3 min 30 s, not -2 min 30 s.
        let header = try #require(m.sourceLine(now: now))
        #expect(header.text() == "Live · TfL · 30\u{00A0}s\u{00A0}ago", "the age was corrected twice or not at all")
    }

    @Test func aTrueClockChangesNothing() throws {
        let (m, now) = try model(skew: 0)
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: now).text() == "5 min")
    }

    @Test func aClockPastTheLimitSaysItDoesNotKnow() throws {
        let (m, now) = try model(skew: 3 * 3600, unknown: true)
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: now).text() == Phrase(.boardPlatformNotShown).text(), "a clock nobody can trust still counted down")
    }
}
