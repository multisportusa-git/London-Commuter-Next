import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
@testable import TemplateCommuter
import Testing
import ThemeWayfinder

// P2-B-3 (J12 phone check, row B05, 2026-10-21): on the Commuter board (Commuter x Wayfinder) tapping a row's Stops toggle
// flips the chevron but nothing appears at that row. Instead a "CALLING AT ..." ticker and a CALLING POINTS card are drawn
// under the whole sign (off-screen on an 8-row board). At first open the ticker ("CALLING AT WOOLWICH ARSENAL") and the card
// (Blackheath ... Cannon Street) belong to DIFFERENT services.
//
// Cause, from the source: `CommuterBoardRow` draws the row and the Stops control and nothing for `expandedRowID`; the
// `callingPoints` slot skin draws a card for the expanded row, and `CommuterBoardPanel` draws a ticker that is always the
// FIRST row's calling points (`m.rows.first`), whichever row is expanded.
//
// The rule the fix must meet: (1) a row's calling points are drawn directly under that row when its toggle is on, so the
// sign grows by them; (2) nothing for other rows: whichever row is expanded, no other row's calling points are drawn
// anywhere on the sign, so a ticker, if drawn, is the expanded service's own.
//
// Measured on the real `CommuterBoardPanel` (the `board` slot) in Wayfinder's tokens, by the height the sign draws at. The
// two tests are built so that nothing else changes the height: every row has a Stops control in both boards compared (a
// control draws for any row with calling points, live or not), so only the calling points themselves can.

@Suite("P2-B-3: the Stops toggle shows that row's calling points under that row (Commuter x Wayfinder board)")
@MainActor
struct P2B3StopsToggleTests {
    private static let width: CGFloat = 358

    private static func tokens() -> ThemeTokens {
        ThemeWayfinder.theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: .large)
    }

    private static func call(_ name: String, _ time: String, cancelled: Bool = false) -> String {
        let flag = cancelled ? ",\"cancelled\":true" : ""
        return #"{"name":"\#(name)","scheduledAt":"2026-10-21T\#(time):00+01:00"\#(flag)}"#
    }

    private static func row(_ id: Int, _ destination: String, at time: String, calls: [String]) -> String {
        #"""
        {"line":"Southeastern","operator":"Southeastern","operatorCode":"SE","mode":"national-rail","platform":"\#(id)",
         "destination":"\#(destination)","scheduledAt":"2026-10-21T\#(time):00+01:00","expectedAt":"2026-10-21T\#(time):00+01:00",
         "secondsToArrive":0,"status":"On time","serviceId":"P2B3-\#(id)","directionEstimate":"Eastbound",
         "destinations":[{"name":"\#(destination)","crs":"XXX"}],"callingPoints":[\#(calls.joined(separator: ","))]}
        """#
    }

    /// A three-row departures board, each row with its own calling points. `firstRow` is row 1's calling points.
    private static func board(firstRow: [String]) throws -> BoardWire {
        let rows = [
            row(1, "Dartford", at: "08:05", calls: firstRow),
            row(2, "London Cannon Street", at: "08:09", calls: [call("Blackheath", "08:15"), call("Lewisham", "08:21"), call("London Bridge", "08:30")]),
            row(3, "Gillingham", at: "08:14", calls: [call("Eltham", "08:20"), call("Sidcup", "08:27"), call("Bexley", "08:33")]),
        ]
        let json = #"{"board":"departures","generatedAt":"2026-10-21T08:00:00+01:00","messages":[],"rows":[\#(rows.joined(separator: ","))]}"#
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    private static func model(_ b: BoardWire, expanded: String?) -> BoardModel {
        BoardModel.make(stationName: "Charlton", isNationalRail: true, state: .loaded(data(b)), capabilities: .baseline,
                        tab: .departures, filter: .all, expandedRowID: expanded)
    }

    /// The height the Commuter board sign (the `board` slot's panel) draws at.
    private static func height(_ m: BoardModel) throws -> CGFloat {
        let view = CommuterBoardPanel(m: m, c: SlotContext(tokens: tokens(), send: { _ in }))
            .frame(width: width)
            .environment(\.chassisClock, .fixed(GoldenRender.now))
            .environment(\.chassisStaticLayout, true)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        var size = CGSize.zero
        renderer.render { s, _ in size = s }
        try #require(size.height > 0, "the sign drew nothing")
        return size.height
    }

    // MARK: (1) the calling points appear at the row

    /// Row 1 has no calling points (so no ticker and no Stops control there); row 2 has three. Toggling row 2 on must put
    /// its calling points under row 2: the sign grows by at least a line of caption text. Today it does not grow at all:
    /// the calling points are only in the slot below the whole sign.
    @Test func togglingARowOnAddsItsCallingPointsToTheSign() throws {
        let b = try Self.board(firstRow: [])
        let closed = Self.model(b, expanded: nil)
        let open = Self.model(b, expanded: "P2B3-2")
        try #require(open.expandedRowID == "P2B3-2" && open.rows.first(where: { $0.id == "P2B3-2" })?.callingPoints.count == 3, "fixture")
        let h0 = try Self.height(closed), h1 = try Self.height(open)
        #expect(h1 >= h0 + 10, "row 2's toggle is on but the sign is \(h1) pt against \(h0) pt closed: nothing was drawn at the row")
    }

    /// The same for the last row of the sign, so the calling points belong to the row toggled and not to the first row.
    @Test func togglingTheLastRowOnAddsItsCallingPointsToTheSign() throws {
        let b = try Self.board(firstRow: [])
        let h0 = try Self.height(Self.model(b, expanded: nil))
        let h1 = try Self.height(Self.model(b, expanded: "P2B3-3"))
        #expect(h1 >= h0 + 10, "row 3's toggle is on but the sign is \(h1) pt against \(h0) pt closed: nothing was drawn at the row")
    }

    // MARK: (2) nothing for other rows; a ticker is the expanded service's own

    /// Row 2 is expanded. Row 1's calling points must not change the sign at all: the same board with row 1's stops all
    /// cancelled (a cancelled stop is not listed, and row 1 keeps its Stops control either way) must draw at the same height.
    /// Today the sign's "CALLING AT ..." ticker is always row 1's, so it is drawn for the live row-1 stops and not for the
    /// cancelled ones: a ticker for a service that is not the one the rider expanded.
    @Test func aRowThatIsNotExpandedHasNoCallingPointsOnTheSign() throws {
        let live = try Self.board(firstRow: [Self.call("Woolwich Arsenal", "08:12"), Self.call("Abbey Wood", "08:18")])
        let gone = try Self.board(firstRow: [Self.call("Woolwich Arsenal", "08:12", cancelled: true), Self.call("Abbey Wood", "08:18", cancelled: true)])
        let withLive = Self.model(live, expanded: "P2B3-2")
        let withGone = Self.model(gone, expanded: "P2B3-2")
        try #require(withLive.rows[0].callingPoints.contains { !$0.cancelled } && withGone.rows[0].callingPoints.allSatisfy(\.cancelled), "fixture")
        try #require(withLive.rows[0].callingPoints.count == withGone.rows[0].callingPoints.count && withLive.expandedRowID == "P2B3-2", "fixture")
        let a = try Self.height(withLive), g = try Self.height(withGone)
        #expect(abs(a - g) < 1, "row 2 is expanded, yet row 1's live calling points change the sign (\(a) pt against \(g) pt): a ticker for the wrong service")
    }
}
