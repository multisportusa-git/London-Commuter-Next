@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import ThemeConvoy
@testable import ThemeGrid
@testable import ThemeWayfinder

// X2 (JB, 20 Oct 08:42, decision 6, "B SLANTED"): the worked-out bound ("NB") is drawn in a slanted copy of the current
// font in Convoy (Nunito) and Grid (Titillium Web), whose variable/regular files have no italic face; no font files are
// added. Wayfinder (system type) keeps the system italic. Failure modes: X2-1 a custom face has no italic, so the bound
// is drawn upright and reads as the app's sign; X2-2 a missing face (file not registered) crashes or draws a slant of
// nothing; X2-3 a sign word or plain run gets the slant; X2-4 a screen that draws the bound itself keeps a plain `.italic()`.

private let allFaces = { FontRegistry(register: { _ in .init(ok: true, alreadyRegistered: false) }, lookup: { _ in true }) }()
private let noFaces = { FontRegistry(register: { _ in .init(ok: false, alreadyRegistered: false) }, lookup: { _ in false }) }()

private func source(_ path: String) -> String {
    // v4 named a path under the kit; LC Next finds the file by name (a missing or ambiguous name reads as "").
    (try? SourceTree.read((path as NSString).lastPathComponent)) ?? ""
}

@Suite("X2: the worked-out bound is a slanted copy of the theme's font (JB decision 6)")
@MainActor
struct BoundSlantX2Tests {
    @Test func convoyAndGridDrawTheBoundInASlantedCopyOfTheirOwnBodyFace() throws {
        for (name, role) in [("Convoy", ConvoyProbeX2.body), ("Grid", ThemeGrid.theme.tokens.type.body)] {
            let face = try #require(role.boundFace(registry: allFaces), "\(name): a custom face has no italic, so it is slanted")
            #expect(face.base == role.font(registry: allFaces), "\(name): the slant is of the role's own font")
            #expect(face.slanted != face.base, "\(name): the slanted font differs")
        }
        #expect(BoundSlant.slant > 0.15 && BoundSlant.slant < 0.35, "a believable oblique (Chrome and Skia: 0.25)")
    }

    /// K32 review of X2, finding 1: Convoy's and Grid's board rows, hero, find and commute draw the direction under `.font(caption.font)`
    /// beneath another role, and the bound stayed upright. The slant is found from the theme's own roles by the font in use.
    @Test func everyCustomRoleFontOfTheThemeFindsItsSlantWhereverItIsSet() throws {
        for (name, theme) in [("Convoy", ThemeConvoy.theme), ("Grid", ThemeGrid.theme)] {
            _ = FontRegistry.shared.register(theme.fonts)
            let t = theme.tokens.type
            var found = 0
            for (roleName, role) in [("display", t.display), ("title", t.title), ("body", t.body), ("caption", t.caption), ("numerals", t.numerals), ("board", t.board)] {
                guard case .custom = role.family else { continue }
                let face = try #require(theme.boundFace(forFont: role.font, dynamicTypeSize: .large), "\(name) \(roleName)")
                #expect(face.base == role.font && face.slanted != face.base)
                found += 1
            }
            #expect(found == 6, "\(name): every role is a custom face")
            #expect(theme.boundFace(forFont: .system(.body), dynamicTypeSize: .large) == nil, "a font that is no role's: the plain italic")
            #expect(theme.boundFace(forFont: nil, dynamicTypeSize: .large) == nil)
        }
        let w = ThemeWayfinder.theme
        for role in [w.tokens.type.body, w.tokens.type.caption] { #expect(w.boundFace(forFont: role.font, dynamicTypeSize: .large) == nil) }
    }

    @Test func wayfinderKeepsTheSystemItalic() {
        let t = ThemeWayfinder.theme.tokens.type
        for role in [t.display, t.title, t.body, t.caption, t.numerals, t.board] {
            #expect(role.boundFace(registry: allFaces) == nil, "system type has a real italic: nothing to slant")
        }
    }

    @Test func aFaceThatIsNotThereIsNeverSlantedAndNeverCrashes() {
        #expect(ConvoyProbeX2.body.boundFace(registry: noFaces) == nil, "the role falls back to system type, whose italic is real")
        #expect(ThemeGrid.theme.tokens.type.body.boundFace(registry: noFaces) == nil)
    }

    @Test func onlyTheWorkedOutRunTakesTheSlant() throws {
        let slanted = Font.custom("Nunito-Regular", size: 15)
        let runs = [TripTextRun("On board \u{00B7} 486 to North Greenwich \u{00B7} ", .plain), TripTextRun("Northbound", .sign),
                    TripTextRun("NB", .computed, point: .n)]
        let a = TripText.attributed(runs, slanted: slanted)
        let fonts = a.runs.filter { $0.font != nil }.map { String(a[$0.range].characters) }
        #expect(fonts == ["NB"], "X2-3: \(fonts)")
        #expect(a.runs.allSatisfy { $0.inlinePresentationIntent == nil }, "the slanted font replaces the emphasis, it does not stack on it")
    }

    @Test func withNoSlantedFontTheBoundIsEmphasisAsBefore() throws {
        let runs = [TripTextRun("NB", .computed, point: .n), TripTextRun("Northbound", .sign)]
        let a = TripText.attributed(runs)
        let emphasised = a.runs.filter { $0.inlinePresentationIntent == .emphasized }.map { String(a[$0.range].characters) }
        #expect(emphasised == ["NB"])
    }

    @Test func everyScreenThatDrawsTheBoundGoesThroughTheOneModifier() {
        for path in ["Sources/CommuterChassis/Trip/TripText.swift", "Sources/TemplateCommuter/CommuterBoardSkins.swift"] {
            let s = source(path)
            #expect(!s.isEmpty, "\(path) read")
            #expect(!s.contains("Text(heading.text()).italic()") && !s.contains("Text(h.text()).italic()"), "X2-4: \(path) keeps a plain italic")
            #expect(s.contains("boundItalic()"), "\(path) draws the bound with boundItalic()")
        }
        #expect(source("Sources/CommuterChassis/Theme/BoundSlant.swift").contains("theme?.boundFace(forFont:"), "the slant is found from the theme by the font in use")
    }
}

/// Convoy's body role: its tokens are internal to the theme, so read it from the theme.
@MainActor
enum ConvoyProbeX2 {
    static var body: TypeRole { ThemeConvoy.theme.tokens.type.body }
}
