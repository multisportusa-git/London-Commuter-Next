import Foundation
import Testing
@testable import Domain

// Cycle 1 PR-A2 (R23, R24): one bad row never fails a whole board, and a
// rail time with no UTC offset is London local time, never a dropped row.

private func row(_ extra: String = "", platform: String = #""platform":"1""#) -> String {
    """
    {"line":"Southeastern","mode":"national-rail",\(platform),"destination":"London Cannon Street",
     "expectedAt":"2026-10-14T08:04:00+01:00","scheduledAt":"2026-10-14T08:04:00+01:00","secondsToArrive":240\(extra)}
    """
}

private func board(rows: [String], messages: String = "[]") -> Data {
    Data(#"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[\#(rows.joined(separator: ","))],"messages":\#(messages)}"#.utf8)
}

@Suite("Row-tolerant decoding (R23)")
struct RowTolerantDecodingTests {
    // P1-7: a null platform used to throw "Failed to parse response … at [1]" for the whole board.
    @Test func aNullPlatformKeepsTheRow() throws {
        let b = try JSONDecoder().decode(BoardWire.self, from: board(rows: [row(), row(platform: #""platform":null"#), row()]))
        #expect(b.rows.count == 3 && b.droppedRows == 0)
        #expect(b.rows[1].platform == "")
    }

    @Test func aRowThatCannotBeReadIsDroppedAndCounted() throws {
        let bad = #"{"line":"X","mode":7,"destination":"Nowhere"}"#
        let b = try JSONDecoder().decode(BoardWire.self, from: board(rows: [row(), bad, "42", row()]))
        #expect(b.rows.count == 2 && b.droppedRows == 2)
    }

    @Test func nullMessagesAreNoMessages() throws {
        let b = try JSONDecoder().decode(BoardWire.self, from: board(rows: [row()], messages: "null"))
        #expect(b.rows.count == 1 && b.messages.isEmpty)
        let oneBad = try JSONDecoder().decode(BoardWire.self, from: board(rows: [row()], messages: #"[{"category":"x"},{"category":"station","text":"Lift out"}]"#))
        #expect(oneBad.messages.map(\.text) == ["Lift out"])
    }

    @Test func aBadCallingPointKeepsItsRow() throws {
        let cps = #","callingPoints":[{"name":"Westcombe Park"},{"name":null},{"name":"London Bridge","cancelled":"no"}]"#
        let b = try JSONDecoder().decode(BoardWire.self, from: board(rows: [row(cps)]))
        #expect(b.rows.count == 1)
        #expect(b.rows[0].callingPoints?.map(\.name) == ["Westcombe Park"])
    }

    // Missing rows is a malformed answer, not an empty board: it must still throw.
    @Test func aBoardWithNoRowsKeyStillFails() {
        let none = Data(#"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","messages":[]}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(BoardWire.self, from: none) }
        let null = Data(#"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":null,"messages":[]}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(BoardWire.self, from: null) }
    }

    @Test func lossyArrayCountsWhatItDrops() throws {
        let l = try JSONDecoder().decode(LossyArray<Station>.self, from: Data(#"[{"id":"CTN","name":"Charlton"},{"id":5},{"id":"WWA","name":"Woolwich Arsenal"}]"#.utf8))
        #expect(l.elements.map(\.id) == ["CTN", "WWA"] && l.dropped == 1)
    }
}

@Suite("Rail times without an offset (R24)")
struct OffsetlessTimeTests {
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func aLocalTimeIsLondonTime() {
        // BST (UTC+1) in summer, GMT in winter.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-14T08:13:00") == utc("2026-10-14T07:13:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-12-14T08:13:00") == utc("2026-12-14T08:13:00Z"))
    }

    @Test func theClockChangesOfOctober2026() throws {
        // 25 Oct 2026: 02:00 BST becomes 01:00 GMT.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T00:30:00") == utc("2026-10-24T23:30:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T02:30:00") == utc("2026-10-25T02:30:00Z"))
        // The repeated hour has two instants; the one nearest the reference is taken (R209/R251), never a dropped row.
        let repeated = try #require(DepartureFormatting.date(fromISO8601: "2026-10-25T01:30:00", near: utc("2026-10-25T00:20:00Z")))
        #expect(repeated == utc("2026-10-25T00:30:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T01:30:00", near: utc("2026-10-25T01:20:00Z")) == utc("2026-10-25T01:30:00Z"))
        // 29 Mar 2026: 01:00 GMT becomes 02:00 BST; 01:30 does not exist but still parses, in the same hour.
        let skipped = try #require(DepartureFormatting.date(fromISO8601: "2026-03-29T01:30:00"))
        #expect(abs(skipped.timeIntervalSince(utc("2026-03-29T01:30:00Z"))) <= 3600)
    }

    @Test func otherLocalShapesParse() {
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-14T08:13") == utc("2026-10-14T07:13:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-14T08:13:00.000") == utc("2026-10-14T07:13:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-14T08:13:00+01:00") == utc("2026-10-14T07:13:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "") == nil)
        #expect(DepartureFormatting.date(fromISO8601: "soon") == nil)
    }
}
