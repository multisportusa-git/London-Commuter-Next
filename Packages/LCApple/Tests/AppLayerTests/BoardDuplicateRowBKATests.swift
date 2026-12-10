@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import TestSupport
import Foundation
import Testing

// BKA backlog-notices: a service that appears twice in the broker feed (same serviceId)
// must produce exactly one row on the board.

@Suite("Board duplicate rows (BKA)")
struct BoardDuplicateRowBKATests {
    private func row(_ serviceId: String, destination: String = "Heathrow T4", scheduled: String = "2026-10-12T08:10:00+01:00") -> String {
        #"{"line":"Elizabeth line","mode":"elizabeth-line","destination":"\#(destination)","scheduledAt":"\#(scheduled)","expectedAt":"\#(scheduled)","platform":"4","secondsToArrive":300,"serviceId":"\#(serviceId)"}"#
    }

    private func board(_ rows: [String]) throws -> BoardModel {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[\#(rows.joined(separator: ","))]}"#
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return model(.loaded(data(wire, source: .liveTfL)), nr: false)
    }

    @Test func duplicateServiceIdProducesOneRow() throws {
        // Two rows with the same serviceId must be deduped to one.
        let m = try board([row("EL-04-55-T4"), row("EL-04-55-T4")])
        let ids = m.rows.map(\.id)
        #expect(ids.count == 1, "expected 1 row, got \(ids.count): \(ids)")
        #expect(ids.first == "EL-04-55-T4")
    }

    @Test func differentServiceIdsProduceTwoRows() throws {
        // Sanity check: different serviceIds are not collapsed.
        let m = try board([row("EL-04-55-T4"), row("EL-04-58-T4", destination: "Heathrow T5", scheduled: "2026-10-12T08:11:00+01:00")])
        #expect(m.rows.count == 2)
    }

    @Test func nilServiceIdRowsAreNotDeduped() throws {
        // Rows without a serviceId (TfL vehicles) use line/destination/time identity; two such rows stay as two.
        let noId = #"{"line":"Elizabeth line","mode":"elizabeth-line","destination":"Heathrow T4","scheduledAt":"2026-10-12T08:10:00+01:00","expectedAt":"2026-10-12T08:10:00+01:00","platform":"4","secondsToArrive":300,"vehicleId":"361"}"#
        let noId2 = #"{"line":"Elizabeth line","mode":"elizabeth-line","destination":"Paddington","scheduledAt":"2026-10-12T08:13:00+01:00","expectedAt":"2026-10-12T08:13:00+01:00","platform":"4","secondsToArrive":480,"vehicleId":"362"}"#
        let m = try board([noId, noId2])
        #expect(m.rows.count == 2)
    }
}
