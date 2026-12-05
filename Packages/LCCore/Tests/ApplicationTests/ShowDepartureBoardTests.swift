import XCTest
import Domain
@testable import Application

private struct FixedSource: BoardSource {
    let result: Result<DepartureBoard, Error>
    func board(for station: StationID) async throws -> DepartureBoard { try result.get() }
}
private struct Boom: Error {}

final class ShowDepartureBoardTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func board(_ deps: [Departure]) -> DepartureBoard {
        DepartureBoard(station: StationID("CTN"), generatedAt: t0, departures: deps, messages: ["Lifts out of order"])
    }

    func testLoadedRowsAreWorded() async {
        let deps = [
            Departure(line: "Thameslink", mode: "rail", destination: "Brighton", platform: "2",
                      scheduled: t0.addingTimeInterval(-60), expected: t0.addingTimeInterval(240)),
            Departure(line: "Northern", mode: "tube", destination: "Morden", platform: nil,
                      scheduled: t0.addingTimeInterval(20), expected: t0.addingTimeInterval(20)),
        ]
        let show = ShowDepartureBoard(source: FixedSource(result: .success(board(deps))), now: { [t0] in t0 })
        let state = await show(StationID("CTN"), title: "Camden Road")
        guard case let .loaded(title, rows, messages) = state else { return XCTFail("\(state)") }
        XCTAssertEqual(title, "Camden Road")
        XCTAssertEqual(rows.map(\.due), ["Due", "4 min"])
        XCTAssertEqual(rows[1].status, "Delayed 5 min")
        XCTAssertEqual(rows[0].platform, "")
        XCTAssertEqual(messages, ["Lifts out of order"])
    }

    func testEmptyAndFailedAreDifferent() async {
        let empty = await ShowDepartureBoard(source: FixedSource(result: .success(board([]))), now: { [t0] in t0 })(StationID("CTN"), title: "C")
        XCTAssertEqual(empty, .empty(title: "C"))
        let failed = await ShowDepartureBoard(source: FixedSource(result: .failure(Boom())), now: { [t0] in t0 })(StationID("CTN"), title: "C")
        guard case .failed = failed else { return XCTFail("\(failed)") }
    }
}
