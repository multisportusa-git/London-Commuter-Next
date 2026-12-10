@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// K61 review of #438 (P1, F1): which modes are a line or route (they get a plate in the official colour) and which are an
// operator's service (plain text) is decided in the Chassis, once, for every template: a row's `lineBadgeKey`.

@Suite("KL5: a board row says whether it names a line (lineBadgeKey)")
@MainActor
struct BoardRowLineBadgeKeyKL5Tests {
    @Test func aTubeRowNamesItsLine() throws {
        let row = try #require(try busBoard(jubileeEastbound).rows.first)
        let key = try #require(row.lineBadgeKey, "a tube row names a line")
        #expect(key.mode == .tube)
        #expect(key.lineName == row.line.value)
    }

    @Test func aBusRowNamesItsRoute() throws {
        let row = try #require(try busBoard(nadine486).rows.first)
        let key = try #require(row.lineBadgeKey, "a bus row names a route")
        #expect(key.mode == .bus)
        #expect(key.lineName == row.line.value)
    }

    @Test func aNationalRailOrReplacementBusOperatorNamesNoLine() {
        let rows = LabData.model(.f05, now: fixtureNow).rows
        #expect(rows.contains { $0.mode == .nationalRail } && rows.contains { $0.mode == .replacementBus }, "fixture has both")
        for r in rows { #expect(r.lineBadgeKey == nil, "\(r.mode) '\(r.line.value)' is an operator, not a line") }
    }
}
