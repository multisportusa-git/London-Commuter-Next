@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// Change 190 (R160, gate B→C criterion 2 "never stale as live"). The new board said "Live" whenever the fetch
// answered, however old the data in it was: a TfL feed that stops updating while the broker still answers read
// "Live · TfL · 6\u{00A0}min\u{00A0}ago" and kept counting rows down from old estimates. And a sentinel board time (1970, year 1)
// read "Live · TfL · 29000000\u{00A0}min\u{00A0}ago". Measured (14 Oct recordings): TfL's own timestamp lags the fetch by 20-72 s,
// so a hub's data is normally 20 s to a little over a minute old; 120 s is past the worst healthy feed.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()

private func t(_ s: String) -> Date { iso.date(from: s)! }

/// West Ham, fetched at 16:37:10Z, its data from `generatedAt`.
private func westHam(generatedAt: String, fetchedAt: String = "2026-10-14T16:37:10Z") throws -> BoardData {
    let row = #"{"line":"Jubilee","mode":"tube","platform":"5","destination":"Stanmore","expectedAt":"2026-10-14T16:39:50Z","#
        + #""scheduledAt":"2026-10-14T16:39:50Z","secondsToArrive":160,"vehicleId":"303"}"#
    let json = #"{"board":"departures","generatedAt":"\#(generatedAt)","rows":[\#(row)],"messages":[]}"#
    let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    return BoardData(board: b, source: .liveTfL, fetchedAt: t(fetchedAt), platformChanges: [:])
}

private func model(_ d: BoardData) -> BoardModel {
    BoardModel.make(stationName: "West Ham", isNationalRail: false, state: .loaded(d), capabilities: .baseline,
                    tab: .departures, filter: .all, expandedRowID: nil)
}

@Suite("R160: a board whose data is old is stale, never live")
struct BoardDataAgeR160Tests {
    let now = t("2026-10-14T16:37:14Z")

    @Test func dataMoreThanTwoMinutesOldAtTheFetchIsStale() throws {
        // TfL's data from 16:34:00, fetched 16:37:10: 190 s old when it arrived. The fetch answered; the data didn't move.
        let d = try westHam(generatedAt: "2026-10-14T16:34:00Z")
        let m = model(d)
        #expect(m.freshness == .stale(fetchedAt: t("2026-10-14T16:34:00Z")))
        #expect(m.sourceLine(now: now) == nil, "no \"Live\" over data three minutes old")
        let state = try #require(m.stateLine(now: now))
        #expect(state.text().contains("3\u{00A0}min"), "the state line says how old: \(state.text())")
        #expect(m.updated(now: now)?.text() == "Updated 3\u{00A0}min")
    }

    @Test func aHealthyFeedStaysLive() throws {
        // 90 s and exactly 120 s old at the fetch: inside the measured healthy range (20-72 s + the broker's 15 s share).
        for generated in ["2026-10-14T16:35:40Z", "2026-10-14T16:35:10Z"] {
            let m = model(try westHam(generatedAt: generated))
            #expect(m.freshness == .live(fetchedAt: t(generated)), "\(generated)")
            #expect(m.sourceLine(now: now)?.text().hasPrefix("Live · TfL") == true)
        }
    }

    @Test func aSentinelBoardTimeIsUnreadableNotAncient() throws {
        // 1970 and year 1 are not times the data is from: the board time is unreadable, so the age counts from the fetch.
        for sentinel in ["1970-01-01T00:00:00Z", "0001-01-01T00:00:00Z", "2026-10-13T16:37:09Z"] {
            let d = try westHam(generatedAt: sentinel)
            #expect(d.dataAsOf == t("2026-10-14T16:37:10Z"), "\(sentinel)")
            let header = try #require(model(d).sourceLine(now: now), "\(sentinel)")
            #expect(header.text() == "Live · TfL · 4\u{00A0}s\u{00A0}ago", "\(sentinel): \(header.text())")
        }
        // Just inside a day it is a real (if very old) time: stale with its age, never live.
        let dayOld = try westHam(generatedAt: "2026-10-13T16:37:11Z")
        #expect(dayOld.dataAsOf == t("2026-10-13T16:37:11Z"))
        #expect(model(dayOld).sourceLine(now: now) == nil)
        // Above an hour the age is in hours, not "1440 min" (review).
        #expect(model(dayOld).updated(now: now)?.text() == "Updated 24\u{00A0}h")
    }

    @Test func agesAboveAnHourAreInHours() {
        #expect(BoardFormat.age(59 * 60 + 59).text() == "59\u{00A0}min")
        #expect(BoardFormat.age(3_600).text() == "1\u{00A0}h")
        #expect(BoardFormat.age(23 * 3_600 + 59 * 60).text() == "23\u{00A0}h")
        #expect(BoardFormat.age(2 * 3_600).text(.short) == "2h")
        #expect(BoardFormat.age(2 * 3_600).text(.spoken) == "2 hours")
        #expect(BoardFormat.age(.nan).text() == "0\u{00A0}s", "never a trap on a value that isn't a number")
    }

    @Test func aStaleByAgeBoardIsLiveAgainOnTheNextFreshFetch() throws {
        let old = model(try westHam(generatedAt: "2026-10-14T16:34:00Z"))
        #expect(old.sourceLine(now: now) == nil)
        // Ten seconds later the feed moves again: TfL data from 16:37:00, fetched 16:37:20.
        let fresh = model(try westHam(generatedAt: "2026-10-14T16:37:00Z", fetchedAt: "2026-10-14T16:37:20Z"))
        #expect(fresh.freshness == .live(fetchedAt: t("2026-10-14T16:37:00Z")))
        #expect(fresh.sourceLine(now: t("2026-10-14T16:37:24Z"))?.text() == "Live · TfL · 20\u{00A0}s\u{00A0}ago")
        #expect(fresh.stateLine(now: t("2026-10-14T16:37:24Z")) == nil)
    }
}
