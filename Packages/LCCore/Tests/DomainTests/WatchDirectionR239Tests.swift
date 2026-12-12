import Domain
import Foundation
import Testing

// R239 (L0 phase 3, lane D). The Watch row carried only the platform sign word, so a bus, DLR, Elizabeth line, Overground or
// National Rail row showed no direction at all. It now carries what the board shows: the sign (or a bus stop flag's
// "towards"), alone; with neither, the bound the broker worked out ("NB"). The row opened on the phone keeps the sign
// word alone (the trip reads it as signage).

@Suite("The Watch row carries the board's direction (R239)")
struct WatchDirectionR239Tests {
    static func data(_ rowJSON: String) throws -> BoardData {
        let json = #"{"board":"departures","generatedAt":"2026-10-20T08:00:00Z","rows":[\#(rowJSON)],"messages":[]}"#
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return BoardData(board: wire, source: .liveTfL, fetchedAt: Date(), platformChanges: [:])
    }

    static func row(mode: String, extra: String) -> String {
        #"{"line":"486","mode":"\#(mode)","platform":"M","destination":"North Greenwich","expectedAt":"2026-10-20T08:05:00Z","scheduledAt":"2026-10-20T08:05:00Z","secondsToArrive":300\#(extra)}"#
    }

    @Test func aWorkedOutBoundIsSentWhenThereIsNoSign() throws {
        let d = try Self.data(Self.row(mode: "bus", extra: #","directionLabel":{"sign":null,"heading":"NE","headingBasis":"destination","bearingDeg":40}"#))
        #expect(d.watchDepartures.first?.direction == "NEB")
    }

    @Test func theSignWordStaysAlone() throws {
        let d = try Self.data(Self.row(mode: "tube", extra: #","directionLabel":{"sign":"Eastbound","heading":"E","headingBasis":"destination","bearingDeg":90}"#))
        #expect(d.watchDepartures.first?.direction == "Eastbound", "a sign is never beside a worked-out bound")
    }

    @Test func nothingTrueMeansNothing() throws {
        let d = try Self.data(Self.row(mode: "national-rail", extra: ""))
        #expect(d.watchDepartures.first?.direction == "")
    }

    @Test func theRowOpenedOnThePhoneKeepsTheSignWordOnly() throws {
        let d = try Self.data(Self.row(mode: "bus", extra: #","directionLabel":{"sign":null,"heading":"NE","headingBasis":"destination","bearingDeg":40}"#))
        #expect(d.board.rows.first?.departure.direction == "", "a worked-out bound is not signage")
    }
}
