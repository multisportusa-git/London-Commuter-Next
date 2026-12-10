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
import ThemeWayfinder

// TemplateCommuter (P5 refactor, Change 218): the Commuter template's renderers are token-driven, so a new theme is its
// tokens plus, where tokens cannot say the look, a per-slot override: no renderer is edited (JB: "design should allow
// for easy updates for future templates and themes"). The pixel proof that Wayfinder did not move is
// `CommuterProofTests` and the P0/P4 goldens; these tests prove the seams a later theme uses.

@MainActor
enum RenderersSupport {
    static let now = TripFixtures.referenceNow
    static let wayfinder = ThemeWayfinder.theme

    /// A theme that is only tokens over the shared renderers (what every later Commuter theme is).
    static func tokensOnly(_ tokens: ThemeTokens, id: String = "tokens-only") -> Theme {
        Theme(id: ThemeID(id), tokens: tokens, skins: CommuterRenderers.board, maxDynamicType: .xxLarge, trip: CommuterRenderers.trip)
    }

    static func png(_ screen: some View, _ theme: Theme, _ variant: GoldenVariant = .normal) -> Data? {
        GoldenRender.png(screen.environment(\.theme, theme), variant: variant, scheme: GoldenRender.scheme(for: theme))
    }

    static var board: some View { BoardScreen(model: LabData.model(.f05, now: now), send: { _ in }, refresh: {}) }
    static var trip: some View { TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: now)), send: { _ in }) }

    /// Wayfinder's tokens with the shape of a sticker theme (outline and offset shadow).
    static var stickerTokens: ThemeTokens {
        var t = wayfinder.tokens
        t.shape.outline = ShapeOutline(width: 2.5, color: t.colors.textPrimary)
        t.shape.offsetShadow = OffsetShadow(x: 0, y: 3, color: t.colors.textPrimary)
        return t
    }

    /// Wayfinder's tokens without the plate roles (a theme that declares none).
    static var noPlateRoles: ThemeTokens {
        var t = wayfinder.tokens
        t.colors.extra = [:]
        return t
    }
}

@Suite("TemplateCommuter: a theme is tokens (+ optional overrides) over the shared renderers (Change 218)")
@MainActor
struct CommuterRenderersTests {
    typealias S = RenderersSupport

    /// The renderers cover every slot the Commuter screens ask for, so a theme drawing them never falls to a blank slot.
    @Test func theRenderersDrawEveryCommuterSlot() {
        let drawn = CommuterRenderers.board.drawn.union(CommuterRenderers.trip.drawn)
        #expect(drawn == Set(SlotID.allCases))
    }

    /// Wayfinder IS the renderers over its tokens: its skins draw what a tokens-only theme with the same tokens draws.
    @Test func wayfinderIsTheRenderersOverItsTokens() throws {
        let plain = S.tokensOnly(S.wayfinder.tokens, id: "wayfinder")
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let a = try #require(S.png(screen, S.wayfinder)), b = try #require(S.png(screen, plain))
            #expect(a == b)
        }
    }

    /// A per-slot override replaces that slot and nothing else, with no edit to the renderers (the variant seam): an
    /// override that draws exactly what the shared slot draws leaves the whole screen byte-identical (nothing else moved),
    /// and one that draws something else changes it.
    @Test func aPerSlotOverrideReplacesOnlyThatSlot() throws {
        let base = S.tokensOnly(S.wayfinder.tokens)
        let sharedFooter = CommuterRenderers.board.boardFooter, sharedTripFooter = CommuterRenderers.trip.tripFooter
        func theme(_ edit: (inout BoardSkins, inout TripSkins) -> Void) -> Theme {
            var board = CommuterRenderers.board, trip = CommuterRenderers.trip
            edit(&board, &trip)
            return Theme(id: ThemeID("variant"), tokens: S.wayfinder.tokens, skins: board, maxDynamicType: .xxLarge, trip: trip)
        }
        let same = theme { b, t in
            b.boardFooter = { m, c in AnyView(VStack { sharedFooter(m, c) }) }
            t.tripFooter = { m, c in AnyView(VStack { sharedTripFooter(m, c) }) }
        }
        let other = theme { b, t in
            b.boardFooter = { _, _ in AnyView(Color.red.frame(height: 30)) }
            t.tripFooter = { _, _ in AnyView(Color.red.frame(height: 30)) }
        }
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let a = try #require(S.png(screen, base)), b = try #require(S.png(screen, same)), c = try #require(S.png(screen, other))
            #expect(a == b, "wrapping the shared slot moved something else")
            #expect(a != c, "the overridden slot did not draw")
        }
    }

    /// A theme that declares a sticker outline or offset shadow gets token plates on every card and plate (Convoy, and
    /// every sticker theme after it); one that declares none draws Wayfinder's flat plates. No renderer is edited.
    @Test func shapeTokensDecideTheStickerOrFlatPlate() throws {
        let flat = S.tokensOnly(S.wayfinder.tokens), sticker = S.tokensOnly(S.stickerTokens)
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let a = try #require(S.png(screen, flat)), b = try #require(S.png(screen, sticker))
            #expect(a != b, "shape tokens changed nothing")
        }
    }

    /// High Contrast: a sticker's outline is kept (in the solid foreground) and its offset shadow dropped. So the High
    /// Contrast render of an outline-and-shadow theme equals that of an outline-only one, and differs from a flat theme's.
    @Test func stickerPlatesSurviveHighContrast() throws {
        var outlineOnly = S.stickerTokens
        outlineOnly.shape.offsetShadow = nil
        let sticker = S.tokensOnly(S.stickerTokens), outline = S.tokensOnly(outlineOnly), flat = S.tokensOnly(S.wayfinder.tokens)
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let withShadow = try #require(S.png(screen, sticker, .highContrast))
            let withoutShadow = try #require(S.png(screen, outline, .highContrast))
            let flatHC = try #require(S.png(screen, flat, .highContrast))
            #expect(withShadow == withoutShadow, "the offset shadow survived High Contrast")
            #expect(withShadow != flatHC, "the sticker outline vanished under High Contrast")
        }
    }

    /// Chamfered or arched cards with no sticker outline keep their hairline edge (High Contrast has no other edge): the
    /// same chamfered plate drawn with and without `hairline` differs.
    @Test func aChamferedCardKeepsItsHairline() throws {
        var chamfer = S.wayfinder.tokens
        chamfer.shape.cutCorner = 10
        let tokens = chamfer.resolved(SolidContrast(foreground: .black, background: .white))
        func plate(hairline: Bool) -> Data? {
            GoldenRender.png(Color.clear.frame(width: 120, height: 60).commuterPlate(tokens, size: .m, fill: .white, hairline: hairline).padding(8))
        }
        let with = try #require(plate(hairline: true)), without = try #require(plate(hairline: false))
        #expect(with != without, "the chamfered plate has no edge")
    }

    /// Plate words: a theme's own roles, else its text colours; solid under High Contrast.
    @Test func plateWordsFollowTheRolesAndFallBack() {
        let own = SlotContext(tokens: S.wayfinder.tokens, send: { _ in })
        #expect(own.plateText == WayfinderPlate.text && own.plateSecondary == WayfinderPlate.secondary)
        let bare = SlotContext(tokens: S.noPlateRoles, send: { _ in })
        #expect(bare.plateText == S.noPlateRoles.colors.textPrimary && bare.plateSecondary == S.noPlateRoles.colors.textSecondary)
        let solid = SolidContrast(foreground: .black, background: .white)
        let hc = SlotContext(tokens: S.wayfinder.tokens.resolved(solid), send: { _ in })
        #expect(hc.plateText == .black && hc.plateSecondary == .black && hc.isSolid)
    }

    /// The other roles: a theme's own colour when it declares one (a fill, or ink), the base token otherwise, and the
    /// solid pair under High Contrast (a declared fill becomes the solid background, ink the foreground).
    @Test func plateAndActionRolesFollowTheThemeAndFallBack() {
        let bare = SlotContext(tokens: S.noPlateRoles, send: { _ in })
        let c = S.noPlateRoles.colors
        #expect(bare.plateFill == c.surfaceRaised && bare.plateAccent == c.boardText && bare.actionFill == c.accent && bare.actionText == c.textOnAccent)
        // Change 219: the board's accent, and the selected tab's fill and label, fall back to accent / surface / textPrimary.
        #expect(bare.boardAccent == c.accent && bare.selectedFill == c.surface && bare.selectedText == c.textPrimary)
        var t = S.wayfinder.tokens
        t.colors.extra[.plateFill] = ExtraColor(.blue, solidRole: .fill)
        t.colors.extra[.plateAccent] = ExtraColor(.yellow, solidRole: .ink)
        t.colors.extra[.actionFill] = ExtraColor(.green, solidRole: .fill)
        t.colors.extra[.actionText] = ExtraColor(.white, solidRole: .ink)
        t.colors.extra[.boardAccent] = ExtraColor(.orange, solidRole: .ink)
        t.colors.extra[.selectedFill] = ExtraColor(.purple, solidRole: .fill)
        t.colors.extra[.selectedText] = ExtraColor(.pink, solidRole: .ink)
        let own = SlotContext(tokens: t, send: { _ in })
        #expect(own.plateFill == .blue && own.plateAccent == .yellow && own.actionFill == .green && own.actionText == .white)
        #expect(own.boardAccent == .orange && own.selectedFill == .purple && own.selectedText == .pink)
        let solid = SolidContrast(foreground: .black, background: .white)
        let hc = SlotContext(tokens: t.resolved(solid), send: { _ in })
        #expect(hc.plateFill == .white && hc.plateAccent == .black && hc.actionFill == .white && hc.actionText == .black)
        #expect(hc.boardAccent == .black && hc.selectedFill == .white && hc.selectedText == .black)
    }

    /// The roles reach the screen: a theme that declares a plate fill, plate numerals or an action fill draws them, with no
    /// renderer edit (the trip's plate, arrival time and primary action; the board's station plate).
    @Test func declaredRolesAreDrawn() throws {
        let base = S.tokensOnly(S.wayfinder.tokens)
        for (key, fill) in [(ThemeColorKey.plateFill, ExtraColor.SolidRole.fill), (.plateAccent, .ink), (.actionFill, .fill), (.actionText, .ink), (.plateText, .ink), (.plateSecondary, .ink),
                            (.boardAccent, .ink), (.selectedFill, .fill), (.selectedText, .ink)] {
            var t = S.wayfinder.tokens
            t.colors.extra[key] = ExtraColor(Color(red: 0.1, green: 0.8, blue: 0.3), solidRole: fill)
            let themed = S.tokensOnly(t)
            let atStop = TripScreen(model: TripScreenModel.make(TripFixtures.make(.atStop, now: S.now)), send: { _ in })
            // The board's F05 has a changed platform ("Now platform 5") and a Stops control, so `boardAccent` shows there.
            let screen: AnyView = key == .plateFill || key == .plateText || key == .boardAccent || key == .selectedFill || key == .selectedText ? AnyView(S.board) : key == .actionFill || key == .actionText ? AnyView(atStop) : AnyView(S.trip)
            let a = try #require(S.png(screen, base)), b = try #require(S.png(screen, themed))
            #expect(a != b, "\(key.rawValue) changed nothing")
        }
    }

    /// The edge helpers: a theme's sticker outline (colour and width) wins on small controls and keeps the primary action's
    /// edge; with no outline the caller's fallback is used and the primary action stays edgeless; High Contrast makes the
    /// outline the solid foreground.
    @Test func edgeHelpersFollowTheStickerOutline() {
        let flat = SlotContext(tokens: S.wayfinder.tokens, send: { _ in })
        #expect(flat.edgeColor(.red) == .red && flat.edgeWidth(1.5) == 1.5 && !flat.primaryHasEdge)
        let sticker = SlotContext(tokens: S.stickerTokens, send: { _ in })
        #expect(sticker.edgeColor(.red) == S.stickerTokens.shape.outline?.color && sticker.edgeWidth(1) == 2.5 && sticker.primaryHasEdge)
        let hc = SlotContext(tokens: S.stickerTokens.resolved(SolidContrast(foreground: .black, background: .white)), send: { _ in })
        #expect(hc.edgeColor(.red) == .black)
    }

    /// The renderers name no theme and hold no colour of their own (F2 covers hex literals; this covers the words).
    @Test func theRenderersNameNoTheme() throws {
        let folder = try SourceTree.layer("TemplateCommuter")   // rk: shared locator
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for banned in ["WayfinderTokens", "ConvoyTokens", "GridTokens", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", ".wayfinder", ".convoy"] {
                #expect(!code.contains(banned), "\(file) names a theme: \(banned)")
            }
        }
    }
}

/// Wayfinder's plate words, as `WayfinderTokens` declares them (the renderers read them through the plate roles).
enum WayfinderPlate {
    static let text = Color(hex: "#FFFFFF")
    static let secondary = Color(hex: "#B8BCC4")
}
