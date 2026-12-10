import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// R286 (L0 phase 3, lane D). When every row the phone sent has left, the Watch said "No trains from here right now": a
// claim about the station, from data that is only old. It says there is no recent data, and as of when.

@Suite("An empty Watch board says why (R286)")
struct WatchEmptyBoardR286Tests {
    @Test func rowsThatAllLeftAreNoRecentData() {
        let at = Date(timeIntervalSince1970: 1_760_600_000)
        #expect(WatchBoard.emptyBoardText(cached: 3, dataAsOf: at) == "No recent data (as of \(DepartureFormatting.clockTime(from: at)))")
    }

    @Test func rowsThatAllLeftWithNoDataTimeIsNoRecentData() {
        #expect(WatchBoard.emptyBoardText(cached: 3, dataAsOf: nil) == "No recent data")
    }

    @Test func aBoardTheStationSentEmptyIsNoTrains() {
        #expect(WatchBoard.emptyBoardText(cached: 0, dataAsOf: Date()) == "No trains from here right now")
    }

    /// The Watch target is not compiled by `swift test`: the view's wiring is checked in the source.
    @Test func theWatchViewUsesIt() throws {
        let watch = try SourceTree.url("WatchHomeView.swift")
        let source = try String(contentsOf: watch, encoding: .utf8)
        #expect(source.contains("WatchBoard.emptyBoardText(cached: snap.departures.count, dataAsOf: snap.sentAt)"))
    }
}
