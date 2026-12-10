import AppKit
@testable import Domain
@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import SwiftUI
import Testing
@testable import TemplateCommuter
@testable import TemplateLine
@testable import ThemeWayfinder

// KD-1 drawn (JB, 21 Oct): the board edge a night form declares is drawn round the board panel, and nowhere when undeclared;
// a trip control's label is drawn as large as title3 text in the Commuter renderers (Commuter, Traveler) and in Line.
// Unit side: NightDayFormsKDWiringTests.

@MainActor
enum KDDrawn {
    /// Wayfinder Night with a probe edge colour no theme uses, so its pixels can be counted.
    static let probeEdge = Color(hex: "#00FF00")

    static func nightBoard(edge: Color?) throws -> C149.Image {
        var t = WayfinderTokens.night
        t.colors.extra[.boardEdge] = edge.map { ExtraColor($0, solidRole: .ink) }
        let theme = Theme(id: ThemeID("kd4-edge"), tokens: t, skins: ThemeWayfinder.theme.skins, maxDynamicType: .xxxLarge,
                          trip: ThemeWayfinder.theme.trip, appearance: .dark)
        let board = LabData.model(.f05, now: C149.now)
        let view = BoardScreen(model: board, send: { _ in }, refresh: {}).look(Look(theme: theme, template: .commuter))
        return try C149.hosted(view, appearance: .darkAqua, name: "kd4-board-edge-\(edge == nil ? "none" : "probe")")
    }

    static func count(_ img: C149.Image, _ match: @MainActor ((Double, Double, Double)) -> Bool) -> Int {
        var n = 0
        for y in 0..<img.h { for x in 0..<img.w where match(img.rgb(x, y)) { n += 1 } }
        return n
    }

    /// The height in pixels of the white words inside the Signal Orange pill (nil: no pill found).
    static func labelHeightInOrangePill(_ img: C149.Image) -> Int? {
        func orange(_ p: (Double, Double, Double)) -> Bool { p.0 > 235 && abs(p.1 - 106) < 22 && p.2 < 40 }
        var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        for y in 0..<img.h { for x in 0..<img.w where orange(img.rgb(x, y)) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX > minX, maxY > minY else { return nil }
        // Only inside the capsule: its rounded ends and anti-aliased rim are not words (KD5: the red run measured the
        // whole bounding box, whose corners are ground, and passed on the old label).
        let inset = (maxY - minY) / 2 + 2
        guard maxX - inset > minX + inset, maxY - 3 > minY + 3 else { return nil }
        return whiteHeight(img, x: (minX + inset)...(maxX - inset), y: (minY + 3)...(maxY - 3))
    }

    static func whiteHeight(_ img: C149.Image, x: ClosedRange<Int>, y: ClosedRange<Int>) -> Int? {
        var top = Int.max, bottom = -1
        for yy in y { for xx in x {
            let p = img.rgb(xx, yy)
            if p.0 > 235 && p.1 > 235 && p.2 > 235 { top = min(top, yy); bottom = max(bottom, yy) }
        } }
        return bottom >= top ? bottom - top + 1 : nil
    }

    /// `action`'s words in white title3 semibold on black: the size the pill's words must reach.
    static func referenceHeight(_ action: TripAction) throws -> Int {
        let ref = Text(action.title.text()).font(.system(.title3, weight: .semibold)).foregroundStyle(Color.white)
            .padding(20).background(Color.black).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        let img = try C149.hosted(ref, appearance: .aqua, name: "kd4-pill-reference")
        return try #require(whiteHeight(img, x: 0...(img.w - 1), y: 0...(img.h - 1)))
    }

    static func pill(_ content: some View, name: String) throws -> C149.Image {
        let view = content.padding(20).frame(width: 390).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(white: 0.5)) // a mid-grey ground: no white but the words'
        return try C149.hosted(view, appearance: .aqua, name: name)
    }
}

@Suite("KD-1 drawn: the night board's edge and the trip controls' label size")
@MainActor
struct NightDayFormsKDDrawnTests {
    @Test func aDeclaredBoardEdgeIsDrawnAndAnUndeclaredOneIsNot() throws {
        func green(_ p: (Double, Double, Double)) -> Bool { p.0 < 60 && p.1 > 200 && p.2 < 60 }
        let edged = KDDrawn.count(try KDDrawn.nightBoard(edge: KDDrawn.probeEdge), green)
        let plain = KDDrawn.count(try KDDrawn.nightBoard(edge: nil), green)
        #expect(edged > 200, "the edge round the board panel (\(edged) px)")
        #expect(plain == 0, "no edge where none is declared (\(plain) px)")
    }

    @Test func theCommuterRenderersDrawTheTripControlsLabelAtTitle3() throws {
        let c = SlotContext(tokens: WayfinderTokens.tokens, send: { _ in })
        // The Commuter renderers fill the rider's step (I'm on) in orange; End trip is an outlined pill of the same face.
        let img = try KDDrawn.pill(CommuterTripActions(actions: [.imOn], c: c), name: "kd4-pill-commuter")
        let label = try #require(KDDrawn.labelHeightInOrangePill(img), "the orange I'm on pill and its white words")
        let ref = try KDDrawn.referenceHeight(.imOn)
        #expect(Double(label) >= 0.9 * Double(ref), "label \(label) px, title3 \(ref) px")
    }

    @Test func lineDrawsTheTripControlsLabelAtTitle3() throws {
        let c = SlotContext(tokens: WayfinderTokens.tokens, send: { _ in })
        let img = try KDDrawn.pill(LineActions(actions: [.end], ctx: c), name: "kd4-pill-line")
        let label = try #require(KDDrawn.labelHeightInOrangePill(img), "Line's orange End trip pill (JB's picture) and its white words")
        let ref = try KDDrawn.referenceHeight(.end)
        #expect(Double(label) >= 0.9 * Double(ref), "label \(label) px, title3 \(ref) px")
    }
}
