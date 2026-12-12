@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// Change 177: two P1 rows on the West Ham leg of JB's commute (night testing, 14 Oct).
//
// R51. The West Ham board left out the only westbound Jubilee train TfL listed (362 to Wembley Park, Platform 5,
//      20:50:31) while TfL also listed eastbound 326 to Stratford at the SAME second. A row's identity is its vehicle
//      and its direction/platform, never its line and time: both rows are on the board.
// R43. At West Ham the new board showed "17:36 Due" for about a minute while TfL already said 17:38:43, under a header
//      "Live · TfL · 17:37" (the phone's fetch clock, not the data's age). The header now says how old the data is (as
//      of TfL's own timestamp, the board's `generatedAt`), and a row whose time has passed while the data is older
//      than one refresh says "Due, checking", never a plain "Due".

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }
nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private func t(_ s: String) -> Date { iso.date(from: s)! }

private func tubeRow(_ vehicle: String, _ dest: String, _ platform: String, _ at: String) -> String {
    #"{"line":"Jubilee","mode":"tube","platform":"\#(platform)","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":100,"vehicleId":"\#(vehicle)"}"#
}

/// West Ham, 14 Oct 20:48:50 (19:48:50Z): TfL's two Jubilee trains at the same second, opposite directions.
private func westHamSameSecond() throws -> BoardWire {
    try wire(#"{"board":"departures","generatedAt":"2026-10-14T19:48:49Z","rows":["#
        + [tubeRow("326", "Stratford", "3", "2026-10-14T19:50:31Z"),
           tubeRow("362", "Wembley Park", "5", "2026-10-14T19:50:31Z")].joined(separator: ",")
        + #"],"messages":[]}"#)
}

private func tflModel(_ d: BoardData) -> BoardModel {
    BoardModel.make(stationName: "West Ham", isNationalRail: false, state: .loaded(d), capabilities: .baseline,
                    tab: .departures, filter: .all, expandedRowID: nil)
}

@Suite("R51: same-line rows at the same second (new board)")
struct BoardSameSecondRowsTests {
    @Test func bothDirectionsAtTheSameSecondAreOnTheBoard() throws {
        let b = try westHamSameSecond()
        let d = BoardData(board: b, source: .liveTfL, fetchedAt: t("2026-10-14T19:48:50Z"), platformChanges: [:])
        let m = tflModel(d)
        #expect(m.rows.count == 2)
        #expect(Set(m.rows.map(\.destination.value)) == ["Stratford", "Wembley Park"])
        let west = try #require(m.rows.first { $0.vehicleId == "362" })
        #expect(west.destination.value == "Wembley Park" && west.platform?.value == "5")
        #expect(Set(m.rows.map(\.id)).count == 2, "each row its own id")
        #expect(BoardRowIdentity.keyed(b.rows).map(\.id) == m.rows.map(\.id))
        // Both are in the Platforms tab, each under its own platform.
        #expect(m.platformGroups.map(\.platform.value).sorted() == ["3", "5"])
    }

    @Test func rowsWithNoVehicleAtTheSameSecondStayApart() throws {
        // A DLR-like feed with no vehicle ids: the same line and second, two destinations; neither is dropped.
        func row(_ dest: String, _ platform: String) -> String {
            #"{"line":"DLR","mode":"dlr","platform":"\#(platform)","destination":"\#(dest)","expectedAt":"2026-10-14T19:50:31Z","scheduledAt":"2026-10-14T19:50:31Z","secondsToArrive":100}"#
        }
        let b = try wire(#"{"board":"departures","generatedAt":"2026-10-14T19:48:49Z","rows":["#
            + [row("Stratford International", "Platform 1"), row("Woolwich Arsenal", "Platform 2"), row("Woolwich Arsenal", "Platform 2")]
                .joined(separator: ",") + #"],"messages":[]}"#)
        let m = tflModel(BoardData(board: b, source: .liveTfL, fetchedAt: t("2026-10-14T19:48:50Z"), platformChanges: [:]))
        #expect(m.rows.count == 3 && Set(m.rows.map(\.id)).count == 3)
    }
}

/// West Ham, 14 Oct 17:37 (16:37Z): the phone fetched at 17:37:10, but TfL's data was from 17:35:40.
private func westHamAged(generatedAt: String = "2026-10-14T16:35:40Z", fetchedAt: String = "2026-10-14T16:37:10Z") throws -> BoardData {
    let b = try wire(#"{"board":"departures","generatedAt":"\#(generatedAt)","rows":["#
        + [tubeRow("303", "Stanmore", "5", "2026-10-14T16:36:50Z"),
           tubeRow("330", "Stratford", "3", "2026-10-14T16:40:30Z")].joined(separator: ",")
        + #"],"messages":[]}"#)
    return BoardData(board: b, source: .liveTfL, fetchedAt: t(fetchedAt), platformChanges: [:])
}

@Suite("R43: board freshness says the data's age")
struct BoardDataAgeTests {
    let now = t("2026-10-14T16:37:14Z")

    @Test func theHeaderSaysHowOldTheDataIsNotTheClock() throws {
        let m = tflModel(try westHamAged())
        let header = try #require(m.sourceLine(now: now))
        // 94 s old (TfL's 17:35:40 to 17:37:14), never "17:37" (the fetch clock).
        #expect(header.text() == "Live · TfL · 1\u{00A0}min\u{00A0}ago")
        #expect(!header.text().contains("17:37"))
        #expect(header.text(.short) == "Live · 1m\u{00A0}ago")
        #expect(header.text(.spoken) == "Live from T f L, data from 1 minute ago")
        #expect(m.updated(now: now)?.text() == "Updated 1\u{00A0}min", "the footer counts from the data too")
        // It ticks: ten seconds later it is still the same data, now older.
        #expect(m.sourceLine(now: now.addingTimeInterval(40))?.text() == "Live · TfL · 2\u{00A0}min\u{00A0}ago")
    }

    @Test func dataAsOfIsTheOlderOfTheFetchAndTheBoardsOwnTime() throws {
        #expect(try westHamAged().dataAsOf == t("2026-10-14T16:35:40Z"))
        // A board time after the fetch (a clock a few seconds apart) never makes the data look newer than the fetch.
        #expect(try westHamAged(generatedAt: "2026-10-14T16:37:20Z").dataAsOf == t("2026-10-14T16:37:10Z"))
        // An unreadable board time: the fetch time.
        #expect(try westHamAged(generatedAt: "not a time").dataAsOf == t("2026-10-14T16:37:10Z"))
        #expect(try westHamAged(generatedAt: "").dataAsOf == t("2026-10-14T16:37:10Z"))
    }

    @Test func aPassedRowOnOldDataSaysDueChecking() throws {
        let m = tflModel(try westHamAged())
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        // Its 17:36:50 has passed and the data is 94 s old (older than one refresh): not a plain "Due".
        let c = stanmore.countdown(now: now)
        #expect(c.text() == "Due, checking")
        #expect(c.text(.short) == "Checking")
        #expect(c.text(.spoken) == "Due, checking for a newer time")
        #expect(stanmore.spokenLabel(now: now, source: m.provider).contains("Due, checking for a newer time"))
        // A row still ahead keeps its countdown.
        let stratford = try #require(m.rows.first { $0.vehicleId == "330" })
        #expect(stratford.countdown(now: now).text() == "3 min")
    }

    @Test func aPassedRowOnFreshDataIsStillDue() throws {
        // TfL's data from 17:37:05 (9 s old): the train is at the platform; "Due" is the honest word.
        let m = tflModel(try westHamAged(generatedAt: "2026-10-14T16:37:05Z"))
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: now).text() == "Due")
    }

    @Test func aRowNotYetDueOnOldDataIsNotChecking() throws {
        // Due in 20 s by the data, old data: the countdown has not passed, so it is "Due" (under a minute), not checking.
        let m = tflModel(try westHamAged())
        let stanmore = try #require(m.rows.first { $0.vehicleId == "303" })
        #expect(stanmore.countdown(now: t("2026-10-14T16:36:30Z")).text() == "Due")
    }
}
