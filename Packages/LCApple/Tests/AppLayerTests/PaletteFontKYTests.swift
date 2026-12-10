@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TestSupport

// KY (Change 297; JB decide-r6, 22 Oct): (1) the Font list's first row, stored value `system`, reads "Theme's own fonts" with the
// hint "Each theme's own lettering" (and stays honest on Classic, where `system` is Space Grotesk); (2) a theme that keeps its own
// colours (Hallows, and every theme that fixes its button, selected-tab and mark colours) is left exactly as designed: the Palette
// is greyed out with a one-line reason and the theme takes no Palette accent. Failure modes, each with a test below:
//  - F1 a Palette stored earlier (Monochrome on JB's phone) half-recolours a theme that keeps its own colours
//  - F2 a theme is added that fixes its colours but is not flagged (drift)   - F3 the flag also drops Font, Mode or Text size
//  - F4 the stored font value or the default changes (JB's saved prefs)       - F5 the greyed Palette can still be tapped / has no reason
//  - F6 Classic (no new-layer theme) shows a theme's note or a greyed Palette  - F7 High Contrast stops winning
//  - F8 a broken stored hex on a keeping theme crashes or leaks through        - F9 the Font row says something false on Classic

private let mono = AppearanceChoice(accentHex: "#C9C9C1")
private let keeping = ["convoy", "grid", "obsidian", "hallows"]

@MainActor
private func theme(_ id: String) -> Theme { ThemeRegistry.theme(id) }

@Suite("KY: a theme that keeps its own colours takes no Palette")
@MainActor
struct PaletteKeepsOwnColoursKYTests {
    @Test("F1: Hallows, Convoy, Grid and Obsidian draw exactly as designed under any stored Palette; Wayfinder still takes it")
    func paletteIgnored() {
        for id in keeping {
            let t = theme(id)
            for scheme in [ColorScheme.light, .dark] {
                for hex in ["#E2667A", "#C9A227", "#39B36E", "#C9C9C1"] {
                    let withPalette = t.drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: AppearanceChoice(accentHex: hex))
                    let plain = t.drawnTokens(scheme, solid: nil, reduceMotion: false)
                    #expect(withPalette.colors == plain.colors, "\(id) \(scheme) \(hex)")
                }
            }
        }
        let w = theme("wayfinder")
        #expect(w.drawnTokens(.light, solid: nil, reduceMotion: false, appearance: mono).colors
                != w.drawnTokens(.light, solid: nil, reduceMotion: false).colors, "a theme that takes a Palette still does")
    }

    @Test("the keeping set is exactly the themes that fix their action colour in the theme itself")
    func theSet() {
        for id in keeping { #expect(theme(id).keepsOwnColours, "\(id)") }
        for id in ["wayfinder", "wireframe"] { #expect(!theme(id).keepsOwnColours, "\(id)") }
    }

    @Test("F2: any registered theme that fixes its action colour (commuter.actionFill) is flagged: a new theme cannot drift")
    func noDrift() {
        for entry in ThemeRegistry.entries {
            let t = entry.theme
            let fixes = [Appearance.light, .dark].contains { t.tokens(for: $0).colors.extra[ThemeColorKey("commuter.actionFill")] != nil }
            #expect(t.keepsOwnColours == fixes, "\(t.id.rawValue)")
        }
    }

    @Test("F3: Font, Mode and Text size still apply on a keeping theme; only the accent is dropped")
    func othersStillApply() {
        let face = AppearanceFont(regular: "Test-Regular", emphasized: "Test-Bold", fallback: .serif)
        let t = theme("hallows")
        let c = t.effective(AppearanceChoice(mode: .night, textScale: 120, accentHex: "#39B36E", font: face))
        #expect(c.accentHex == nil && c.font == face && c.mode == .night && c.textScale == 120)
        let drawn = t.drawnTokens(.dark, solid: nil, reduceMotion: false, appearance: AppearanceChoice(accentHex: "#39B36E", font: face))
        #expect(drawn.type.body.family == face.family(weight: drawn.type.body.weight))
        // A theme that takes a Palette is handed the choice unchanged.
        let w = theme("wayfinder")
        let wc = AppearanceChoice(accentHex: "#39B36E", font: face)
        #expect(w.effective(wc) == wc)
    }

    @Test("F8: a broken stored hex on a keeping theme is dropped, never a crash or a colour")
    func brokenHex() {
        for bad in ["", "#12", "zzzzzz", "#GGGGGG"] {
            let t = theme("hallows")
            let drawn = t.drawnTokens(.dark, solid: nil, reduceMotion: false, appearance: AppearanceChoice(accentHex: bad))
            #expect(drawn.colors == t.drawnTokens(.dark, solid: nil, reduceMotion: false).colors, "\(bad)")
        }
    }

    @Test("F7: High Contrast still wins on a keeping theme")
    func highContrast() {
        let t = theme("hallows")
        let d = t.drawnTokens(.dark, solid: AppearanceChoice.highContrastPair, reduceMotion: false,
                              appearance: AppearanceChoice(mode: .highContrast, accentHex: "#39B36E"))
        #expect(d.colors.accent == .white && d.colors.background == .black)
    }

    @Test("the control tint follows the same rule (the tab bar and toggles do not take the Palette on Hallows)")
    func controlTint() {
        let t = theme("hallows")
        let tinted = ChassisControlTint.tint(theme: t, scheme: .dark, choice: mono, solid: nil)
        let plain = ChassisControlTint.tint(theme: t, scheme: .dark, choice: .system, solid: nil)
        #expect(tinted == plain)
    }
}

@Suite("KY: the reason line under a greyed-out Palette")
@MainActor
struct PaletteNoteKYTests {
    @Test("F5: a keeping theme names itself; a theme that takes a Palette has no note")
    func note() {
        #expect(theme("hallows").paletteNote == "Hallows keeps its own colours")
        #expect(theme("obsidian").paletteNote == "Obsidian keeps its own colours")
        #expect(theme("wayfinder").paletteNote == nil)
        for id in keeping { #expect(theme(id).paletteNote != nil, "\(id)") }
    }
}

@Suite("KY: the Settings wiring (source; the pages are app-target views)")
struct PaletteFontWiringKYTests {
    private func source(_ name: String) throws -> String {
        try SourceTree.read(name)
    }

    @Test("Font: the first row reads Theme's own fonts, hint Each theme's own lettering")
    func fontRow() throws {
        let s = try source("AppSettings.swift")
        #expect(s.contains("\"Theme's own fonts\""))
        #expect(s.contains("\"Each theme's own lettering\""))
        #expect(!s.contains("case .system: return \"System\""), "the old label is gone")
        #expect(!s.contains("case .system: return \"The app default\""), "the old hint is gone")
    }

    @Test("F4: the stored value and the default are unchanged")
    func storedValue() throws {
        let s = try source("AppSettings.swift")
        #expect(s.contains("case system, rounded, serif, atkinson, mono, lexend, arialNarrow"))
        #expect(s.contains("font = load(\"appearance.font\", AppFont.system)"))
        #expect(s.contains("guard self != .system else { return nil }"), "D3 is unchanged: system applies nothing")
    }

    @Test("F9: on Classic the row names the face it really is (Space Grotesk), not 'Theme's own fonts'")
    func classicWording() throws {
        let s = try source("AppSettings.swift")
        #expect(s.contains("func label(newLayer: Bool)") && s.contains("func hint(newLayer: Bool)"))
        #expect(s.contains("newLayer ? \"Theme's own fonts\" : \"Space Grotesk\""))
        let sections = try source("SettingsSections.swift")
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(sections.contains("font.label(newLayer: !AppAmbient.labs.isClassicRun)"))
        #expect(sections.contains("font.hint(newLayer: !AppAmbient.labs.isClassicRun)"))
        #expect(try source("LondonCommuterScene.swift").contains("AppAmbient.labs = LabsFlags.shared"))
    }

    @Test("F5/F6: the Palette is disabled, dimmed and explained when the look keeps its own colours; Classic never")
    func paletteWiring() throws {
        let sections = try source("SettingsSections.swift")
        let at = try #require(sections.range(of: "struct SettingsPaletteSection"))
        let end = try #require(sections.range(of: "struct SettingsBoardStyleSection"))
        let body = String(sections[at.lowerBound..<end.lowerBound])
        #expect(body.contains(".disabled(") && body.contains(".opacity("), "not tappable and visibly dimmed")
        #expect(body.contains("lockedNote") && body.contains("tokens.muted"), "the reason, in the secondary text role")
        #expect(body.contains(".accessibilityHint("), "VoiceOver says why")
        let pages = try source("SettingsPages.swift")
        #expect(pages.contains("SettingsPaletteSection(tokens: tokens, lockedNote:"))
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(pages.contains("AppAmbient.labs.isClassicRun ? nil : AppAmbient.liveLook.look.theme.paletteNote"))
        let scene = try source("LondonCommuterScene.swift")
        #expect(scene.contains("AppAmbient.labs = LabsFlags.shared") && scene.contains("AppAmbient.liveLook = LiveLook.shared"))
    }
}
