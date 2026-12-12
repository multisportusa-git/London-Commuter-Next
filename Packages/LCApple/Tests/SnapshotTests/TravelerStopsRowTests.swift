@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// JB round 5 [KS-STOPS-ROW] A: on the Traveler board the stops show under the tapped row only; no card below. Traveler places
// the slot views the Chassis built in the theme's skins, so "no card below" is "the Chassis builds no callingPoints slot view
// for the board skins that open the stops at the row", and "stops at the row" is "the drawn board still reports the stops".

@Suite("Traveler: the open row's stops show under that row only, no card below the sheet (KS-STOPS-ROW)")
@MainActor
struct TravelerStopsRowTests {
    @Test(arguments: [LabFixture.f05, .f06, .f20])
    func theChassisBuildsNoStopsCardBelowTheBoard(_ f: LabFixture) throws {
        // Shipping themes only: Wireframe is the internal test skin (CLAUDE.md) and draws its own stops slot.
        for (name, theme) in LineProbe.themes where name != "wireframe" {
            let m = LabData.model(f, now: LineProbe.now, tab: .departures, expanded: true)
            try #require(m.expandedRowID != nil, "\(f.rawValue): a row is open")
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let v = BoardScreen.slotViews(m, skins: theme.skins, ctx: ctx, now: LineProbe.now)
            #expect(v.callingPoints == nil && !v.slots.contains(.callingPoints), "\(f.rawValue) \(name): a stops card below the sheet")
        }
    }

    @Test func theTravelerBoardStillDrawsTheStopsAtTheRow() throws {
        let m = LabData.model(.f05, now: LineProbe.now, tab: .departures, expanded: true)
        let open = try #require(m.rows.first { $0.id == m.expandedRowID })
        try #require(!open.callingPoints.isEmpty, "fixture: the open row has stops")
        for (name, theme) in LineProbe.themes {
            let closed = TravelerProbe.draw(LineProbe.boardScreen(LabData.model(.f05, now: LineProbe.now, tab: .departures, expanded: false)), theme: theme)
            let opened = TravelerProbe.draw(LineProbe.boardScreen(m), theme: theme)
            #expect(!closed.slots.contains(.callingPoints), "\(name): no stops with no row open")
            #expect(opened.slots.contains(.callingPoints), "\(name): the open row's stops are drawn (at the row)")
            #expect(!LineProbe.isBlank(opened.png))
        }
    }
}
