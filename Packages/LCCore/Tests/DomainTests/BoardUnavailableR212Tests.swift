import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// R212 app half (L0 phase 3, lane D). The broker's `/arrivals` on a CRS answers `[]` both for "no departures" and when
// Darwin has no board or only replacement buses run; it says which in `X-Board-Unavailable` ("services",
// "replacement-bus"). The legacy BrokerClient reads it and says so instead of an empty board.

@Suite("An unavailable National Rail board says so (R212)")
struct BoardUnavailableR212Tests {
    @Test func theHeaderIsParsedAndWorded() {
        #expect(BoardUnavailable.parse("services") == .services)
        #expect(BoardUnavailable.parse(" Replacement-Bus ") == .replacementBus)
        #expect(BoardUnavailable.parse(nil) == nil)
        #expect(BoardUnavailable.parse("") == nil)
        #expect(BoardUnavailable.parse("something-new") == nil, "an unknown value claims nothing")
        #expect(BoardUnavailable.services.notice == "National Rail has no board for this station right now")
        #expect(BoardUnavailable.replacementBus.notice == "Only rail replacement buses are running")
    }

    @Test func itJoinsTheModesNotice() {
        #expect(BoardUnavailable.joined(.services, "DLR times unavailable") == "National Rail has no board for this station right now; DLR times unavailable")
        #expect(BoardUnavailable.joined(nil, "DLR times unavailable") == "DLR times unavailable")
        #expect(BoardUnavailable.joined(.replacementBus, nil) == "Only rail replacement buses are running")
        #expect(BoardUnavailable.joined(nil, nil) == nil)
    }

    /// The legacy client is in the app target, which `swift test` does not compile: wiring checked in the source.
    @Test func theLegacyClientReadsTheHeader() throws {
        let client = try String(contentsOf: try SourceTree.url("BrokerClient.swift"), encoding: .utf8)
        #expect(client.contains("BoardUnavailable.header"), "the client reads X-Board-Unavailable")
        #expect(client.contains("BoardUnavailable.joined("), "and says so in the notice the screens already show")
    }
}
