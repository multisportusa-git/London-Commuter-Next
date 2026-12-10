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
@testable import TemplateCommuter

// Commuter × Convoy, the rest of the Group A spec (Change 219b, docs/design/group-a/commuter-convoy.md): more role colours
// and a few layout VARIANTS in the Commuter template that a theme names, so Convoy stays tokens + roles + variants and no
// theme carries view code. Every default is Wayfinder's: the 125-state Wayfinder manifest and the P0/P4 goldens prove it.

@MainActor
private enum B {
    typealias S = RenderersSupport
    static let green = Color(red: 0.1, green: 0.8, blue: 0.3)

    static func theme(_ tokens: ThemeTokens = S.wayfinder.tokens, variants: CommuterVariants = CommuterVariants()) -> Theme {
        Theme(id: ThemeID("b"), tokens: tokens, skins: CommuterRenderers.board(variants: variants), maxDynamicType: .xxLarge,
              trip: CommuterRenderers.trip(variants: variants))
    }

    /// The platform board of the platform that has the cancelled train (hero rows in alert colour).
    static var cancelledPlatform: AnyView {
        let board = LabData.model(.f05, now: S.now, tab: .platforms)
        let group = board.platformGroups.first { g in board.platformView(g.platform.value)?.rows.contains { $0.isCancelled } == true }
        guard let g = group, let p = board.platformView(g.platform.value) else { return AnyView(EmptyView()) }
        return AnyView(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}))
    }

    static var firstPlatform: AnyView {
        let board = LabData.model(.f05, now: S.now, tab: .platforms)
        guard let p = board.platformGroups.first.flatMap({ board.platformView($0.platform.value) }) else { return AnyView(EmptyView()) }
        return AnyView(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}))
    }

    static var find: AnyView { AnyView(FindBoardScreen(model: LabData.find(now: S.now), send: { _ in })) }
    static var board: AnyView { AnyView(S.board) }
    static var trip: AnyView { AnyView(S.trip) }
}

@Suite("Change 219b: new roles fall back, resolve under High Contrast and reach the screen")
@MainActor
struct ConvoyRolesChange219bTests {
    typealias S = RenderersSupport

    /// Undeclared, each role is the base token the renderers used before (so a theme that names none is unchanged).
    @Test func undeclaredRolesFallBackToTheOldColours() {
        let k = SlotContext(tokens: S.noPlateRoles, send: { _ in }), c = S.noPlateRoles.colors
        #expect(k.boardStatus == c.boardText && k.noticeMark == c.accent && k.markFill == c.accent)
        #expect(k.heroFill == c.boardBackground && k.heroText == c.boardText && k.heroAlert == c.boardAlert)
        #expect(k.declared(.boardRule) == nil && k.declared(.boardSecondary) == nil)
        #expect(k.boardSecondary(dim: 0.65) == c.boardText.opacity(S.noPlateRoles.dim(0.65)))
    }

    /// A declared role is the theme's colour; under High Contrast fills become the solid background, ink the foreground.
    @Test func declaredRolesAreTheThemesAndResolveSolid() {
        var t = S.wayfinder.tokens
        let fills: [ThemeColorKey] = [.boardRule, .heroFill, .markFill], inks: [ThemeColorKey] = [.boardSecondary, .boardStatus, .noticeMark, .heroText, .heroAlert]
        for key in fills { t.colors.extra[key] = ExtraColor(.purple, solidRole: .fill) }
        for key in inks { t.colors.extra[key] = ExtraColor(.pink, solidRole: .ink) }
        let own = SlotContext(tokens: t, send: { _ in })
        for key in fills + inks { #expect(own.declared(key) != nil, "\(key.rawValue)") }
        #expect(own.boardStatus == .pink && own.heroFill == .purple && own.boardSecondary(dim: 0.5) == .pink)
        let hc = SlotContext(tokens: t.resolved(SolidContrast(foreground: .black, background: .white)), send: { _ in })
        for key in fills { #expect(hc.declared(key) == .white, "\(key.rawValue) is a fill") }
        for key in inks { #expect(hc.declared(key) == .black, "\(key.rawValue) is ink") }
    }

    /// The search hint is the theme's secondary text role in every theme (JB, 17 Oct: "darken as appropriate in the themes' color"):
    /// it reads at 4.5:1 or better on the field's surface.
    @Test(arguments: ["wayfinder", "convoy"])
    func theSearchHintReadsOnTheField(_ id: String) {
        let c = ThemeRegistry.theme(id).tokens.colors
        #expect(CommuterContrast.ratio(c.textSecondary, c.surface) >= 4.5, "\(id)")
    }

    /// Each role reaches the screen it belongs to: Wayfinder's tokens with that one role declared draw differently.
    @Test func eachRoleIsDrawn() throws {
        let cases: [(ThemeColorKey, ExtraColor.SolidRole, AnyView)] = [
            (.boardSecondary, .ink, B.board), (.boardRule, .fill, B.board), (.boardStatus, .ink, B.board), (.noticeMark, .ink, B.board),
            (.heroFill, .fill, B.firstPlatform), (.heroText, .ink, B.firstPlatform), (.heroAlert, .ink, B.cancelledPlatform),
            (.markFill, .fill, B.trip),
        ]
        for (key, role, screen) in cases {
            var t = S.wayfinder.tokens
            t.colors.extra[key] = ExtraColor(B.green, solidRole: role)
            let a = try #require(S.png(screen, B.theme())), b = try #require(S.png(screen, B.theme(t)))
            #expect(a != b, "\(key.rawValue) changed nothing")
        }
    }
}

@Suite("Change 219b: layout variants a theme names")
@MainActor
struct ConvoyVariantsChange219bTests {
    typealias S = RenderersSupport

    // That naming no variant is the old renderers is proved by the Wayfinder manifest (125 states) and the P0/P4 goldens, not here.

    /// Each variant changes the screen it belongs to (and with the others off, nothing else).
    @Test func eachVariantIsDrawn() throws {
        var header = CommuterVariants(), tabs = CommuterVariants(), chips = CommuterVariants(), pill = CommuterVariants(), strike = CommuterVariants()
        header.stationHeader = .titleOnGround
        tabs.tabs = .capsules
        chips.chips = .rounded
        pill.platformChangePill = true
        strike.strikeCancelledTime = true
        // The pill needs a changed-platform row's colours to differ: give the theme a status colour.
        var t = S.wayfinder.tokens
        t.colors.extra[.boardStatus] = ExtraColor(B.green, solidRole: .ink)
        var detail = CommuterVariants(), focus = CommuterVariants()
        detail.cancelledDetailInAlert = true
        focus.focusTimePlain = true
        for (name, v) in [("stationHeader", header), ("tabs", tabs), ("chips", chips), ("platformChangePill", pill), ("strikeCancelledTime", strike),
                          ("cancelledDetailInAlert", detail)] {
            let a = try #require(S.png(B.board, B.theme(t))), b = try #require(S.png(B.board, B.theme(t, variants: v)))
            #expect(a != b, "variant \(name) changed nothing")
        }
        let a = try #require(S.png(B.trip, B.theme(t))), b = try #require(S.png(B.trip, B.theme(t, variants: focus)))
        #expect(a != b, "variant focusTimePlain changed nothing")
    }

    /// Under High Contrast the variants still draw (the capsule tabs, the title header and the pill are not dropped with the
    /// colours): the same theme with every variant named differs from itself with none, in the solid pair.
    @Test func variantsDrawUnderHighContrast() throws {
        var v = CommuterVariants()
        v.stationHeader = .titleOnGround; v.tabs = .capsules; v.chips = .rounded; v.platformChangePill = true; v.strikeCancelledTime = true
        let convoy = ThemeRegistry.theme("convoy").tokens
        let a = try #require(S.png(B.board, B.theme(convoy), .highContrast)), b = try #require(S.png(B.board, B.theme(convoy, variants: v), .highContrast))
        #expect(a != b)
    }
}

@Suite("Change 219b: the changed-platform pill reads in High Contrast")
@MainActor
struct PillHighContrastChange219bTests {
    /// Normally the pill is the status colour with the action's ink; under High Contrast both resolve to the solid foreground,
    /// so the pill has no fill and its number is outlined (never ink on its own fill).
    @Test func thePillNeverDrawsInkOnItsOwnFill() {
        let solid = SolidContrast(foreground: .black, background: .white)
        for id in ["wayfinder", "convoy"] {
            let tokens = ThemeRegistry.theme(id).tokens
            let normal = CommuterBoardRow.pill(SlotContext(tokens: tokens, send: { _ in }))
            #expect(normal.fill != nil && normal.fill != normal.ink, "\(id) normal")
            let hc = CommuterBoardRow.pill(SlotContext(tokens: tokens.resolved(solid), send: { _ in }))
            #expect(hc.fill == nil && hc.ink == .black, "\(id) High Contrast")
        }
    }
}

@Suite("Change 219b: the selected capsule tab reads in High Contrast")
@MainActor
struct TabHighContrastChange219bTests {
    /// The selected capsule has no outline, so under High Contrast it is filled with the solid foreground (not the solid
    /// background, which would make it indistinguishable from the ground), with its words in the background.
    @Test func theSelectedCapsuleIsFilledInHighContrast() {
        let solid = SolidContrast(foreground: .black, background: .white)
        for id in ["wayfinder", "convoy"] {
            let tokens = ThemeRegistry.theme(id).tokens
            let normal = CommuterTabs.selected(SlotContext(tokens: tokens, send: { _ in }))
            #expect(normal.fill != normal.ink, "\(id) normal")
            let hc = CommuterTabs.selected(SlotContext(tokens: tokens.resolved(solid), send: { _ in }))
            #expect(hc.fill == .black && hc.ink == .white, "\(id) High Contrast")
        }
    }
}

@Suite("R405: the mode glyphs stay visible under High Contrast")
@MainActor
struct GlyphHighContrastR405Tests {
    typealias S = RenderersSupport

    /// The station plate's glyph sits on a square of the `background`, the station row's on the plate fill; under High Contrast
    /// both grounds are the solid background, so the glyph must be the solid foreground (it was background on background).
    @Test(arguments: ["wayfinder", "convoy"])
    func theGlyphIsNotItsOwnGround(_ id: String) {
        let solid = SolidContrast(foreground: .black, background: .white)
        let hc = SlotContext(tokens: ThemeRegistry.theme(id).tokens.resolved(solid), send: { _ in })
        #expect(CommuterStationPlate.glyphInk(hc) == .black && hc.tokens.colors.background == .white, "\(id) header glyph")
        #expect(CommuterStationRow.glyphInk(hc) == .black && hc.plateFill == .white, "\(id) row glyph")
        // Not High Contrast: the glyph is as it always was.
        let normal = SlotContext(tokens: ThemeRegistry.theme(id).tokens, send: { _ in })
        #expect(CommuterStationPlate.glyphInk(normal) == normal.plateFill)
        #expect(CommuterStationRow.glyphInk(normal) == normal.plateText)
    }
}
