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

// P2-B-3 companions to `P2B3StopsToggleTests` (the red tests are at .large, rail): the same rule at JB's text size
// (xxxLarge) and at an accessibility size, on a bus board (no calling points), and the host adding no second copy of the
// calling points below the sign.

@Suite("P2-B-3: Stops toggle at JB's text size, on a bus board, and no second copy under the sign")
@MainActor
struct P2B3StopsToggleSizesTests {
    private static let width: CGFloat = 358

    private static func call(_ name: String, _ time: String) -> String {
        #"{"name":"\#(name)","scheduledAt":"2026-10-21T\#(time):00+01:00"}"#
    }

    private static func rail(_ id: Int, _ destination: String, at time: String, calls: [String]) -> String {
        #"""
        {"line":"Southeastern","operator":"Southeastern","operatorCode":"SE","mode":"national-rail","platform":"\#(id)",
         "destination":"\#(destination)","scheduledAt":"2026-10-21T\#(time):00+01:00","expectedAt":"2026-10-21T\#(time):00+01:00",
         "secondsToArrive":0,"status":"On time","serviceId":"P2B3S-\#(id)","directionEstimate":"Eastbound",
         "destinations":[{"name":"\#(destination)","crs":"XXX"}],"callingPoints":[\#(calls.joined(separator: ","))]}
        """#
    }

    /// A bus board: TfL rows carry no calling points (hence no Stops control).
    private static func bus(_ id: Int, _ destination: String, at time: String) -> String {
        #"""
        {"line":"486","operator":"TfL","mode":"bus","platform":"K","destination":"\#(destination)",
         "scheduledAt":"2026-10-21T\#(time):00+01:00","expectedAt":"2026-10-21T\#(time):00+01:00","secondsToArrive":120,
         "status":"On time","vehicleId":"LK\#(id)","directionEstimate":"Northbound"}
        """#
    }

    private static func wire(_ rows: [String]) throws -> BoardWire {
        let json = #"{"board":"departures","generatedAt":"2026-10-21T08:00:00+01:00","messages":[],"rows":[\#(rows.joined(separator: ","))]}"#
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    private static func railBoard() throws -> BoardWire {
        try wire([
            rail(1, "Dartford", at: "08:05", calls: [call("Woolwich Arsenal", "08:12"), call("Abbey Wood", "08:18")]),
            rail(2, "London Cannon Street", at: "08:09", calls: [call("Blackheath", "08:15"), call("Lewisham", "08:21"), call("London Bridge", "08:30")]),
            rail(3, "Gillingham", at: "08:14", calls: [call("Eltham", "08:20"), call("Sidcup", "08:27"), call("Bexley", "08:33")]),
        ])
    }

    private static func model(_ b: BoardWire, nr: Bool, expanded: String?) -> BoardModel {
        BoardModel.make(stationName: nr ? "Charlton" : "Nadine Street", isNationalRail: nr, state: .loaded(data(b, source: nr ? .liveNationalRail : .liveTfL)), capabilities: .baseline,
                        tab: .departures, filter: .all, expandedRowID: expanded)
    }

    private static func height(_ m: BoardModel, size: DynamicTypeSize) throws -> CGFloat {
        let tokens = ThemeWayfinder.theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: size)
        let view = CommuterBoardPanel(m: m, c: SlotContext(tokens: tokens, send: { _ in }))
            .frame(width: width)
            .environment(\.chassisClock, .fixed(GoldenRender.now))
            .environment(\.chassisStaticLayout, true)
            .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        var s = CGSize.zero
        renderer.render { sz, _ in s = sz }
        try #require(s.height > 0, "the sign drew nothing")
        return s.height
    }

    /// Toggling a row on grows the sign by its calling points at JB's size (xxxLarge) and at accessibility3, for the first,
    /// a middle and the last row; each row adds the same stops it owns (three stops: more than a line of text).
    @Test(arguments: [DynamicTypeSize.xxxLarge, .accessibility3], ["P2B3S-1", "P2B3S-2", "P2B3S-3"])
    func theToggledRowOpensItsStopsAtLargeSizes(size: DynamicTypeSize, id: String) throws {
        let b = try Self.railBoard()
        let h0 = try Self.height(Self.model(b, nr: true, expanded: nil), size: size)
        let open = Self.model(b, nr: true, expanded: id)
        try #require(open.expandedRowID == id, "fixture")
        let h1 = try Self.height(open, size: size)
        #expect(h1 >= h0 + 20, "\(id) at \(size): sign \(h1) pt against \(h0) pt closed")
    }

    /// Opening row 1 or row 3 adds that row's stops and no more: the first row's three-stop neighbour adds at least as
    /// much as its own two stops (nothing else is drawn for the other rows).
    @Test func eachRowAddsOnlyItsOwnStops() throws {
        let b = try Self.railBoard()
        let h0 = try Self.height(Self.model(b, nr: true, expanded: nil), size: .xxxLarge)
        let one = try Self.height(Self.model(b, nr: true, expanded: "P2B3S-1"), size: .xxxLarge) - h0
        let two = try Self.height(Self.model(b, nr: true, expanded: "P2B3S-2"), size: .xxxLarge) - h0
        let three = try Self.height(Self.model(b, nr: true, expanded: "P2B3S-3"), size: .xxxLarge) - h0
        #expect(two > one, "row 2 has three stops, row 1 two: \(two) pt against \(one) pt")
        #expect(abs(two - three) < 1, "rows 2 and 3 have three stops each: \(two) pt against \(three) pt")
    }

    /// A bus board: no row carries calling points, so there is no Stops control and nothing is drawn for an expanded id
    /// (no ticker either), at any size.
    @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility3])
    func aBusBoardDrawsNoCallingPoints(size: DynamicTypeSize) throws {
        let b = try Self.wire([Self.bus(1, "North Greenwich", at: "08:05"), Self.bus(2, "Charlton Station", at: "08:09")])
        let closed = Self.model(b, nr: false, expanded: nil)
        try #require(!closed.rows.isEmpty && closed.rows.allSatisfy { $0.callingPoints.isEmpty }, "fixture")
        let open = Self.model(b, nr: false, expanded: closed.rows[0].id)
        let a = try Self.height(closed, size: size), o = try Self.height(open, size: size)
        #expect(abs(a - o) < 1, "a bus board at \(size): \(a) pt closed against \(o) pt with a row expanded")
    }

    /// The host adds no `callingPoints` slot under the sign for the Commuter skins: the calling points are at the row.
    @Test func theCommuterBoardAddsNoCallingPointsSlotBelowTheSign() throws {
        let b = try Self.railBoard()
        let open = Self.model(b, nr: true, expanded: "P2B3S-2")
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        for skins in [CommuterRenderers.board, ThemeWayfinder.theme.skins] {
            let v = BoardScreen.slotViews(open, skins: skins, ctx: ctx, now: GoldenRender.now)
            #expect(v.callingPoints == nil && !v.slots.contains(.callingPoints), "a second copy of the stops below the sign")
        }
        // The skin itself stays: Theme Lab draws the card on its own.
        #expect(CommuterRenderers.board.callingPoints != nil)
    }

    /// The expanded F05 board (Commuter x Wayfinder, Convoy, Grid; light and dark) drawn and kept in the package's
    /// `.build/golden-failures` for JB's review (the stops now open at the row); it always passes.
    @Test(arguments: ["wayfinder", "convoy", "grid"], [ColorScheme.light, .dark])
    func theExpandedBoardIsKeptForReview(theme id: String, scheme: ColorScheme) throws {
        let view = BoardScreen(model: LabData.model(.f05, now: GoldenRender.now, expanded: true), send: { _ in }, refresh: {})
            .environment(\.theme, GoldenRender.theme(id))
        let png = try #require(GoldenRender.png(view, scheme: scheme))
        GoldenRender.keepRecorded(png, as: "p2b3-after-\(id)-\(scheme == .dark ? "dark" : "light").png")
    }
}
