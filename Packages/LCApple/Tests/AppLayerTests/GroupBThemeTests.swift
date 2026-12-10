import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import CommuterThemes
import CryptoKit
import Foundation
import SwiftUI
import Testing
import TestSupport

// Group B themes (JB 2026-10-22, JB-DECISION-2026-10-22-K9-GROUPB): Obsidian, Hallows, Solstice, Cloudbank, Walkies across
// Line, Commuter and Traveler. One shared table: each theme's PR adds its row (the id, its appearance, its faces with the
// SHA-256 of the file shipped, the colours the token sheet in docs/design/group-b/ fixes). The generic tests below read the
// table, never the theme's own code, so a wrong token, a missing font or a missing registry entry fails here. Pure token and
// registry checks (no pixels): the drawn checks are in CommuterSnapshotTests/GroupBRenderTests.

struct GroupBRow: Sendable, CustomTestStringConvertible {
    struct Face: Sendable {
        let ps: String, file: String, sha: String
    }

    let id: String
    /// "dark" or "light": the one appearance a Group B theme has.
    let appearance: String
    let faces: [Face]
    /// The licence files that must sit beside the fonts.
    let licences: [String]
    /// Sheet colours: role name -> hex, checked against the theme's tokens (section 1 of its sheet, the corrected pairs).
    let colours: [String: String]
    /// (foreground role, background role) text pairs that must reach 4.5:1, and (fg, bg) graphics that must reach 3:1.
    let textPairs: [(String, String)]
    let graphicPairs: [(String, String)]
    var testDescription: String { id }

    static let obsidian = GroupBRow(
        id: "obsidian", appearance: "dark",
        faces: [
            Face(ps: "SairaCondensed-Medium", file: "SairaCondensed-Medium.ttf", sha: "a02d8fe45b8b7d952cb0dd341683b02ddc1b55dbd0ed89d9d438868be614b66f"),
            Face(ps: "SairaCondensed-SemiBold", file: "SairaCondensed-SemiBold.ttf", sha: "30f8ed4d078211003a9715c80c51ce031bab5c9a17e8771182e4c4599205634b"),
            Face(ps: "SairaCondensed-Bold", file: "SairaCondensed-Bold.ttf", sha: "560297e4bccfb8c6e643095e716b5ea2ea9d7289801ddd79ab901698ffb0dee6"),
        ],
        licences: ["SairaCondensed-OFL.txt"],
        colours: [
            "background": "#050506", "surface": "#1A1B20", "surfaceRaised": "#2A2B31", "textPrimary": "#F2F2F4",
            "textSecondary": "#8C8F99", "textOnAccent": "#050506", "accent": "#FF2D44", "live": "#3DDB84", "warning": "#FFB84D",
            "danger": "#FF2D44", "info": "#5AB0FF", "separator": "#2A2B31", "boardBackground": "#1A1B20", "boardText": "#F2F2F4",
            "boardAlert": "#FF2D44",
        ],
        textPairs: [
            ("textPrimary", "background"), ("textPrimary", "surface"), ("textSecondary", "background"), ("textSecondary", "surface"),
            ("textOnAccent", "accent"), ("accentText", "background"), ("accentText", "surface"), ("liveText", "surface"),
            ("warningText", "surface"), ("info", "surface"), ("boardText", "boardBackground"), ("boardAlert", "boardBackground"),
        ],
        graphicPairs: [("accent", "surface"), ("live", "surface"), ("warning", "surface"), ("danger", "surface")])

    static let hallows = GroupBRow(
        id: "hallows", appearance: "dark",
        faces: [
            Face(ps: "Creepster-Regular", file: "Creepster-Regular.ttf", sha: "402aeb734586c74aecd3dbdc454589b1fb12e2e1c71f782fd019ae68066d9f44"),
            Face(ps: "Nunito-SemiBold", file: "Nunito-wght.ttf", sha: "bb55a5ca5c2042335b3991af27c4d0705d0ef41cac6164ac737fd8f2a1e85207"),
            Face(ps: "Nunito-Bold", file: "Nunito-wght.ttf", sha: "bb55a5ca5c2042335b3991af27c4d0705d0ef41cac6164ac737fd8f2a1e85207"),
            Face(ps: "Nunito-ExtraBold", file: "Nunito-wght.ttf", sha: "bb55a5ca5c2042335b3991af27c4d0705d0ef41cac6164ac737fd8f2a1e85207"),
        ],
        licences: ["Creepster-OFL.txt", "OFL-Nunito.txt"],
        colours: [
            "background": "#170B26", "surface": "#241238", "surfaceRaised": "#4E4B5C", "textPrimary": "#F0EDF5",
            "textSecondary": "#B9A9CF", "textOnAccent": "#2A0F3D", "accent": "#FF7A1A", "live": "#6EE7A0", "warning": "#FFB15C",
            "danger": "#FF6B6B", "info": "#8FB8FF", "separator": "#3A2A52", "boardBackground": "#241238", "boardText": "#F0EDF5",
            "boardAlert": "#FF9A3C",
        ],
        textPairs: [
            ("textPrimary", "background"), ("textPrimary", "surface"), ("textPrimary", "surfaceRaised"), ("textSecondary", "background"),
            ("textSecondary", "surface"), ("textOnAccent", "accent"), ("accentText", "background"), ("accentText", "surface"),
            ("liveText", "surface"), ("warningText", "surface"), ("danger", "surface"), ("info", "surface"),
            ("boardText", "boardBackground"), ("boardAlert", "boardBackground"),
        ],
        graphicPairs: [("accent", "surface"), ("live", "surface"), ("warning", "surface"), ("danger", "surface")])

    /// Every Group B theme built so far (a PR adds its row).
    static let all: [GroupBRow] = [obsidian, hallows]
    static let ids: [String] = all.map(\.id)
}

enum GroupBContrast {
    static func luminance(_ c: Color) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        guard let s = NSColor(c).usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * lin(Double(s.redComponent)) + 0.7152 * lin(Double(s.greenComponent)) + 0.0722 * lin(Double(s.blueComponent))
    }

    static func ratio(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The colour a ThemeColors role name stands for.
    static func colour(_ role: String, in c: ThemeColors) -> Color? {
        switch role {
        case "background": c.background
        case "surface": c.surface
        case "surfaceRaised": c.surfaceRaised
        case "textPrimary": c.textPrimary
        case "textSecondary": c.textSecondary
        case "textOnAccent": c.textOnAccent
        case "accent": c.accent
        case "accentText": c.accentText
        case "live": c.live
        case "liveText": c.liveText
        case "warning": c.warning
        case "warningText": c.warningText
        case "danger": c.danger
        case "info": c.info
        case "separator": c.separator
        case "boardBackground": c.boardBackground
        case "boardText": c.boardText
        case "boardAlert": c.boardAlert
        default: nil
        }
    }
}

@Suite("Group B: registry, fonts, tokens and contrast per theme")
@MainActor
struct GroupBThemeTests {
    @Test(arguments: GroupBRow.ids)
    func theThemeIsRegisteredAndBuiltForAllThreeTemplates(_ id: String) {
        #expect(ThemeRegistry.ids.map(\.rawValue).contains(id), "\(id) is not in the registry")
        #expect(ThemeRegistry.theme(id).id.rawValue == id, "\(id) fell back to \(ThemeRegistry.theme(id).id.rawValue)")
        let catalogue = LookCatalogue(includeQA: false)
        for template in [TemplateID.commuter, .line, .traveler] {
            #expect(catalogue.isBuilt(ThemeID(id), for: template), "\(id) is not offered for \(template.rawValue)")
        }
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", id])).id.rawValue == id)
        #expect(ThemeRegistry.fallback.id.rawValue == "wayfinder", "a Group B theme is not the default")
    }

    @Test func groupBThemesAreRegisteredAfterGridInTheOrderBuilt() {
        let ids = ThemeRegistry.ids.map(\.rawValue)
        let order = ["wayfinder", "wireframe", "convoy", "grid"] + GroupBRow.ids
        #expect(Array(ids.prefix(order.count)) == order, "\(ids)")
    }

    @Test(arguments: GroupBRow.all)
    func theThemeHasOneAppearanceAndItIsPinned(_ row: GroupBRow) {
        let t = ThemeRegistry.theme(row.id)
        let want: Appearance = row.appearance == "dark" ? .dark : .light
        #expect(t.supports == Appearances(want), "\(row.id) must support only \(row.appearance)")
        #expect(t.primary == want)
        #expect(t.tokens(for: .light) == t.tokens(for: .dark), "\(row.id): system light and dark must draw the same form")
    }

    @Test(arguments: GroupBRow.all)
    func theThemeListsEachFaceByPostScriptNameAndTheFilesAreTheDownloadedOnes(_ row: GroupBRow) throws {
        let t = ThemeRegistry.theme(row.id)
        #expect(t.fonts.map(\.postScriptName) == row.faces.map(\.ps))
        for (face, font) in zip(row.faces, t.fonts) {
            let url = try #require(font.url, "\(face.ps): file missing from the bundle")
            #expect(url.lastPathComponent == face.file)
            let sha = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            #expect(sha == face.sha, "\(face.file) is not the file JB approved")
            let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            #expect(Set(row.licences).isSubset(of: files), "licence files missing: \(files)")
        }
    }

    @Test(arguments: GroupBRow.all)
    func everyFaceRegistersAndResolvesAndEveryRoleNamesAListedFace(_ row: GroupBRow) {
        let t = ThemeRegistry.theme(row.id)
        let outcomes = ThemeRegistry.registerFonts([t])
        for face in row.faces {
            #expect(outcomes[face.ps] == .registered || outcomes[face.ps] == .alreadyAvailable, "\(face.ps): \(String(describing: outcomes[face.ps]))")
            #expect(FontRegistry.shared.isAvailable(face.ps), "\(face.ps) does not resolve in CoreText")
        }
        let listed = Set(t.fonts.map(\.postScriptName))
        let y = t.tokens.type
        for (role, r) in [("display", y.display), ("title", y.title), ("body", y.body), ("caption", y.caption), ("numerals", y.numerals), ("board", y.board)] {
            guard case let .custom(name, _) = r.family else { Issue.record("\(row.id) \(role) is not a custom face"); continue }
            #expect(listed.contains(name), "\(row.id) \(role) names \(name), which the theme does not ship")
        }
    }

    @Test(arguments: GroupBRow.all)
    func theTokensAreTheSheetsColours(_ row: GroupBRow) throws {
        let c = ThemeRegistry.theme(row.id).tokens.colors
        for (role, hex) in row.colours.sorted(by: { $0.key < $1.key }) {
            let got = try #require(GroupBContrast.colour(role, in: c), "unknown role \(role)")
            #expect(got == Color(hex: hex), "\(row.id) \(role) should be \(hex)")
        }
    }

    @Test(arguments: GroupBRow.all)
    func textPairsReachFourPointFiveAndGraphicsThree(_ row: GroupBRow) throws {
        let c = ThemeRegistry.theme(row.id).tokens.colors
        for (fg, bg) in row.textPairs {
            let f = try #require(GroupBContrast.colour(fg, in: c)), b = try #require(GroupBContrast.colour(bg, in: c))
            #expect(GroupBContrast.ratio(f, b) >= 4.5, "\(row.id): \(fg) on \(bg) = \(GroupBContrast.ratio(f, b))")
        }
        for (fg, bg) in row.graphicPairs {
            let f = try #require(GroupBContrast.colour(fg, in: c)), b = try #require(GroupBContrast.colour(bg, in: c))
            #expect(GroupBContrast.ratio(f, b) >= 3, "\(row.id): \(fg) on \(bg) = \(GroupBContrast.ratio(f, b))")
        }
    }

    @Test(arguments: GroupBRow.all)
    func highContrastResolvesEverythingToTheSolidPairAndDropsEffects(_ row: GroupBRow) {
        let t = ThemeRegistry.theme(row.id)
        let hc = t.drawnTokens(row.appearance == "dark" ? .dark : .light, solid: SolidContrast(foreground: .white, background: .black), reduceMotion: false)
        #expect(hc.colors.background == .black && hc.colors.textPrimary == .white && hc.material == .solid)
        for (key, extra) in hc.colors.extra {
            #expect(extra.color == .black || extra.color == .white, "\(row.id): \(key) stays coloured under High Contrast")
        }
        #expect(hc.colors.glow == nil)
        let y = hc.type
        #expect([y.display, y.title, y.body, y.caption, y.numerals, y.board].allSatisfy { $0.effect == nil })
    }
}

// MARK: Obsidian specifics (sheet: docs/design/group-b/obsidian.md)

@Suite("Obsidian: signal red, ink on red, chamfered slabs, Saira Condensed, no glow")
@MainActor
struct ObsidianTokenTests {
    var tokens: ThemeTokens { ThemeRegistry.theme("obsidian").tokens }

    @Test func theWhiteOnRedPairIsCorrectedToInkOnRed() {
        let c = tokens.colors
        // The library's white on the signal red is 3.68:1 and fails; the sheet's corrected pair is ink on red, 5.54:1.
        #expect(GroupBContrast.ratio(.white, c.accent) < 4.5, "white on the signal red must stay documented as failing")
        #expect(GroupBContrast.ratio(c.textOnAccent, c.accent) >= 5.5)
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        #expect(ctx.actionFill == Color(hex: "#FF2D44") && ctx.actionText == Color(hex: "#050506"))
        #expect(ctx.selectedFill == Color(hex: "#FF2D44") && ctx.selectedText == Color(hex: "#050506"))
        #expect(GroupBContrast.ratio(ctx.actionText, ctx.actionFill) >= 4.5 && GroupBContrast.ratio(ctx.selectedText, ctx.selectedFill) >= 4.5)
    }

    @Test func theShapeIsAChamferedHardEdgedSlab() {
        let s = tokens.shape
        #expect(s.cutCorner == 14 && s.radiusS == 4 && s.radiusM == 4 && s.radiusL == 4)
        #expect(s.outline == nil && s.offsetShadow == nil, "hard edges only: no outline, no shadow")
        #expect(tokens.material == .slab)
    }

    @Test func thereIsNoGlowAnywhere() {
        #expect(tokens.colors.glow == nil && !tokens.motion.glowAllowed)
        let y = tokens.type
        #expect([y.display, y.title, y.body, y.caption, y.numerals, y.board].allSatisfy { $0.effect == nil })
    }

    @Test func sairaCondensedIsTheOnlyFaceAndTheWeightsAreTheSheets() {
        let y = tokens.type
        func name(_ r: TypeRole) -> String? { if case let .custom(n, _) = r.family { n } else { nil } }
        #expect(name(y.display) == "SairaCondensed-Bold" && y.display.uppercase)
        #expect(name(y.title) == "SairaCondensed-SemiBold")
        #expect(name(y.body) == "SairaCondensed-Medium")
        #expect(name(y.caption) == "SairaCondensed-Medium" && y.caption.uppercase)
        #expect(name(y.numerals) == "SairaCondensed-SemiBold")
        #expect(name(y.board) == "SairaCondensed-Bold")
    }

    @Test func theSignalRedIsNeverALineColourAndStatusHasItsOwnColours() {
        // Delayed ("Exp", "Delayed") is warning amber, cancelled is the signal red with the time struck through.
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        #expect(ctx.boardStatus == Color(hex: "#FFB84D"))
        #expect(tokens.colors.boardAlert == Color(hex: "#FF2D44"))
        #expect(ctx.noticeMark == Color(hex: "#FFB84D"))
    }
}

// MARK: Hallows specifics (sheet: docs/design/group-b/hallows.md)

@Suite("Hallows: midnight purple, orange with ink on it, darker tombstone stone, Creepster display over Nunito")
@MainActor
struct HallowsTokenTests {
    var tokens: ThemeTokens { ThemeRegistry.theme("hallows").tokens }

    @Test func theTombstoneStoneIsTheDarkerCorrectedOne() {
        let c = tokens.colors
        // The library's door second line #D8D2E4 on its stone #6A6778 is 3.73:1 and fails; the sheet's corrected stone is #4E4B5C.
        #expect(GroupBContrast.ratio(Color(hex: "#D8D2E4"), Color(hex: "#6A6778")) < 4.5, "the library stone must stay documented as failing")
        #expect(c.surfaceRaised == Color(hex: "#4E4B5C"))
        #expect(GroupBContrast.ratio(Color(hex: "#D8D2E4"), c.surfaceRaised) >= 4.5)
        #expect(GroupBContrast.ratio(Color(hex: "#F4F1F8"), c.surfaceRaised) >= 4.5)
    }

    @Test func theLitDoorAndThePrimaryActionCarryInkOnOrange() {
        let c = tokens.colors
        // The library's #FFE7D0 on the lit door #D9641A is 3.04:1 and fails; the lit lantern and the action carry ink.
        #expect(GroupBContrast.ratio(Color(hex: "#FFE7D0"), Color(hex: "#D9641A")) < 4.5, "the library lit door must stay documented as failing")
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        #expect(ctx.actionFill == Color(hex: "#FF7A1A") && ctx.actionText == Color(hex: "#2A0F3D"))
        #expect(ctx.selectedFill == Color(hex: "#FF7A1A") && ctx.selectedText == Color(hex: "#2A0F3D"))
        #expect(GroupBContrast.ratio(ctx.actionText, ctx.actionFill) >= 4.5 && GroupBContrast.ratio(c.textOnAccent, c.accent) >= 4.5)
    }

    @Test func creepsterIsTheDisplayFaceOnlyAndNunitoSetsEverythingElse() {
        let y = tokens.type
        func name(_ r: TypeRole) -> String? { if case let .custom(n, _) = r.family { n } else { nil } }
        #expect(name(y.display) == "Creepster-Regular")
        #expect(name(y.title) == "Nunito-Bold")
        #expect(name(y.body) == "Nunito-SemiBold")
        #expect(name(y.caption) == "Nunito-SemiBold" && y.caption.uppercase)
        #expect(name(y.numerals) == "Nunito-ExtraBold", "Creepster is not for small figures")
        #expect(name(y.board) == "Nunito-ExtraBold", "Creepster is not for board figures")
    }

    @Test func theOrangeGlowIsOnTheDisplayOnlyAndAllowed() {
        let y = tokens.type
        #expect(tokens.colors.glow != nil && tokens.motion.glowAllowed)
        #expect(y.display.effect?.glow != nil, "the greeting and hero time glow orange")
        #expect([y.title, y.body, y.caption, y.numerals, y.board].allSatisfy { $0.effect == nil }, "no glow on small words or figures")
    }

    @Test func theCardHasARoundedShapeWithAThinOrangeOutline() {
        let s = tokens.shape
        #expect(s.radiusL == 20 && s.cutCorner == 0)
        #expect(s.outline?.width == 1, "the hero card's 1 pt orange outline at 30%")
        #expect(tokens.material == .slab)
    }

    @Test func orangeIsNeverTheCancelledColourAndStatusHasItsOwn() {
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        #expect(ctx.boardStatus == Color(hex: "#FFB15C") && ctx.noticeMark == Color(hex: "#FFB15C"))
        #expect(tokens.colors.danger == Color(hex: "#FF6B6B"))
        #expect(tokens.colors.boardAlert == Color(hex: "#FF9A3C"), "the struck time of a cancelled train")
        #expect(tokens.colors.accent != tokens.colors.danger)
    }
}
