import XCTest
import Domain

final class DepartureTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func dep(_ line: String, in seconds: TimeInterval, late: TimeInterval = 0) -> Departure {
        Departure(line: line, mode: "tube", destination: "X", platform: "1",
                  scheduled: t0.addingTimeInterval(seconds - late), expected: t0.addingTimeInterval(seconds))
    }

    func testMinutesAwayNeverNegative() {
        XCTAssertEqual(dep("A", in: -120).minutesAway(from: t0), 0)
        XCTAssertEqual(dep("A", in: 299).minutesAway(from: t0), 4)
    }

    func testDelay() {
        XCTAssertFalse(dep("A", in: 60, late: 59).isDelayed)
        XCTAssertTrue(dep("A", in: 600, late: 180).isDelayed)
    }

    func testUpcomingSortsDropsGoneAndLimits() {
        let board = DepartureBoard(station: StationID("CTN"), generatedAt: t0,
                                   departures: [dep("C", in: 600), dep("gone", in: -300), dep("A", in: 60), dep("B", in: 300)])
        XCTAssertEqual(board.upcoming(after: t0).map(\.line), ["A", "B", "C"])
        XCTAssertEqual(board.upcoming(after: t0, limit: 2).map(\.line), ["A", "B"])
    }
}
