import Combine
@testable import Presentation
@testable import Application
@testable import TestSupport
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import ThemeWireframe

// P1-AP-1, P1-AP-2 (L1 click-through, 21 Oct): Settings › Appearance changed only Settings; no template x theme pair followed it.
// JB 21 Oct 02:18: D1 Night / Day looks per theme (separate lane KD; this lane plumbs the choice so a theme's second form
// drops in), D3 Font = every text role. High Contrast and Text size reach every
// new-layer screen. Failure modes (each has a test below, and each failed first):
//  - R1 NaN / infinite / 0 / out-of-range text scale   - R2 unknown or missing stored mode
//  - R4 missing font file (fallback, never a crash)    - R5 a look inside a look scales the text twice (snapshot suite)
//  - R6 Theme Lab's forced High Contrast wins          - R7 light-only / dark-only themes keep their one form
//  - R8 an unrelated settings write redraws every screen (no-op publish)  - R9 the app forgets to hand the choice over

private let pair = AppearanceChoice.highContrastPair

private func roles(_ t: ThemeTypography) -> [TypeRole] { [t.display, t.title, t.body, t.caption, t.numerals, t.board] }

@MainActor
private func allTokens() -> [(tag: String, tokens: ThemeTokens)] {
    TestThemes.entries.flatMap { entry in
        [Appearance.light, .dark].map { ("\(entry.theme.id.rawValue)/\($0)", entry.theme.tokens(for: $0)) }
    }
}

/// A theme with a Day and a Night form (what KD adds to Wayfinder, Convoy and Grid), built from Wireframe's skins.
@MainActor
private func bothFormsTheme() -> Theme {
    let w = ThemeWireframe.theme
    return Theme(id: w.id, light: w.tokens(for: .light), dark: w.tokens(for: .dark), skins: w.skins, maxDynamicType: w.maxDynamicType)
}

@MainActor
private func oneFormTheme(_ appearance: Appearance) -> Theme {
    let w = ThemeWireframe.theme
    return Theme(id: w.id, tokens: w.tokens, skins: w.skins, maxDynamicType: w.maxDynamicType, appearance: appearance)
}

@Suite("P1-AP: text size")
struct AppearanceTextSizeP1APTests {
    @Test("the slider percents land on the right Dynamic Type steps from the default size")
    func table() {
        func size(_ pct: Double) -> DynamicTypeSize { AppearanceChoice(textScale: pct).typeSize(system: .large) }
        #expect(size(85) == .xSmall)
        #expect(size(100) == .large)
        #expect(size(115) == .xLarge)
        #expect(size(130) == .xxxLarge)
        #expect(size(135) == .xxxLarge)
    }

    @Test("100 % is the system size at every Dynamic Type step")
    func identity() {
        for s in DynamicTypeSize.allCases { #expect(AppearanceChoice(textScale: 100).typeSize(system: s) == s) }
    }

    @Test("R1: out of range clamps to the slider; NaN, infinite, zero and negative read as 100 %")
    func broken() {
        #expect(AppearanceChoice(textScale: 10).typeSize(system: .large) == AppearanceChoice(textScale: 85).typeSize(system: .large))
        #expect(AppearanceChoice(textScale: 900).typeSize(system: .large) == AppearanceChoice(textScale: 135).typeSize(system: .large))
        for bad in [Double.nan, .infinity, -.infinity, 0, -5] {
            #expect(AppearanceChoice(textScale: bad).effectiveTextScale == 100)
            #expect(AppearanceChoice(textScale: bad).typeSize(system: .large) == .large)
        }
    }

    @Test("a bigger system size scales from it, not from the default")
    func fromSystemSize() {
        #expect(AppearanceChoice(textScale: 115).typeSize(system: .xLarge) > .xLarge)
        #expect(AppearanceChoice(textScale: 85).typeSize(system: .xxxLarge) < .xxxLarge)
    }
}

@Suite("P1-AP: mode (Day, Night, High Contrast)")
@MainActor
struct AppearanceModeP1APTests {
    private func env(_ look: Look, _ choice: AppearanceChoice, scheme: ColorScheme = .light, forced: SolidContrast? = nil) -> LookEnvironment {
        look.environment(choice: choice, scheme: scheme, typeSize: .large, forced: forced)
    }

    @Test("High Contrast draws the white-on-black pair in the dark scheme for every registered theme, from either system scheme")
    func highContrast() {
        let hc = AppearanceChoice(mode: .highContrast)
        for entry in TestThemes.entries {
            for system in [ColorScheme.light, .dark] {
                let e = env(Look(theme: entry.theme), hc, scheme: system)
                #expect(e.scheme == .dark, "\(entry.theme.id.rawValue) from \(system)")
                #expect(e.forcedSolid == pair)
            }
        }
        #expect(pair.foreground == .white && pair.background == .black)
    }

    @Test("Night and Day pick a both-forms theme's own form; auto follows the system")
    func bothForms() {
        let look = Look(theme: bothFormsTheme())
        #expect(env(look, AppearanceChoice(mode: .night), scheme: .light).scheme == .dark)
        #expect(env(look, AppearanceChoice(mode: .day), scheme: .dark).scheme == .light)
        #expect(env(look, AppearanceChoice(mode: .auto), scheme: .dark).scheme == .dark)
        #expect(env(look, AppearanceChoice(mode: .auto), scheme: .light).scheme == .light)
        #expect(env(look, AppearanceChoice(mode: .day), scheme: .light).forcedSolid == nil)
    }

    @Test("R7: a theme with one form keeps it whatever is asked (Night on a light-only theme, Day on a dark-only one)")
    func oneForm() {
        let lightOnly = Look(theme: oneFormTheme(.light)), darkOnly = Look(theme: oneFormTheme(.dark))
        for mode in AppearanceChoice.Mode.allCases where mode != .highContrast {
            for system in [ColorScheme.light, .dark] {
                #expect(env(lightOnly, AppearanceChoice(mode: mode), scheme: system).scheme == .light)
                #expect(env(darkOnly, AppearanceChoice(mode: mode), scheme: system).scheme == .dark)
            }
        }
    }

    @Test("R6: a solid pair forced above (Theme Lab's High Contrast variant) wins over the rider's choice, and the text size still applies")
    func upstreamForcedWins() {
        let lab = SolidContrast(foreground: .black, background: .white)
        let e = Look(theme: bothFormsTheme()).environment(choice: AppearanceChoice(mode: .highContrast, textScale: 115), scheme: .light,
                                                           typeSize: .large, forced: lab)
        #expect(e.forcedSolid == lab)
        #expect(e.typeSize == .xLarge)
    }

    @Test("R2: an unknown, empty or missing stored mode is auto; the four stored names map")
    func storedMode() {
        #expect(AppearanceChoice(storedMode: "bogus", textScale: 100).mode == .auto)
        #expect(AppearanceChoice(storedMode: "", textScale: 100).mode == .auto)
        #expect(AppearanceChoice(storedMode: nil, textScale: 100).mode == .auto)
        #expect(AppearanceChoice(storedMode: "night", textScale: 100).mode == .night)
        #expect(AppearanceChoice(storedMode: "day", textScale: 100).mode == .day)
        #expect(AppearanceChoice(storedMode: "highContrast", textScale: 100).mode == .highContrast)
        #expect(AppearanceChoice(storedMode: "auto", textScale: 100).mode == .auto)
    }

    @Test("nothing chosen draws exactly the system: scheme, no forced pair, text size")
    func systemIsUnchanged() {
        for entry in TestThemes.entries {
            for system in [ColorScheme.light, .dark] {
                let e = env(Look(theme: entry.theme), .system, scheme: system)
                #expect(e.scheme == entry.theme.scheme(for: system))
                #expect(e.forcedSolid == nil)
                #expect(e.typeSize == .large)
            }
        }
    }

    @Test("R8: updating with the same choice publishes nothing; a real change publishes once")
    func noOpPublish() {
        let shared = ChassisAppearance()
        var seen = 0
        let sub = shared.$choice.sink { _ in seen += 1 }
        #expect(seen == 1)
        shared.update(.system)
        #expect(seen == 1)
        shared.update(AppearanceChoice(mode: .night))
        shared.update(AppearanceChoice(mode: .night))
        #expect(seen == 2)
        sub.cancel()
    }
}

@Suite("P1-AP: a Chassis screen's controls take the theme's own tint")
@MainActor
struct AppearanceControlTintP1APTests {
    @Test("the theme's text-safe accent; High Contrast wins; no theme: the system's")
    func controlTint() {
        for entry in TestThemes.entries {
            for scheme in [ColorScheme.light, .dark] {
                let tokens = entry.theme.tokens(for: Appearance(scheme)), tag = "\(entry.theme.id.rawValue)/\(scheme)"
                #expect(ChassisControlTint.tint(theme: entry.theme, scheme: scheme, solid: nil) == tokens.controlTint, "\(tag)")
                #expect(ChassisControlTint.tint(theme: entry.theme, scheme: scheme, solid: pair) == pair.foreground, "\(tag) High Contrast wins")
                #expect(ChassisControlTint.tint(theme: nil, scheme: scheme, solid: nil) == nil, "\(tag) no theme: the system's tint")
            }
        }
    }
}

@Suite("P1-AP: Font replaces every text role (JB D3)")
@MainActor
struct AppearanceFontP1APTests {
    static let face = AppearanceFont(regular: "Test-Regular", emphasized: "Test-Bold", fallback: .serif)

    @Test("every role takes the face (regular or emphasized by weight), at its own size, weight, case and effect")
    func everyRole() {
        let choice = AppearanceChoice(font: Self.face)
        for (tag, base) in allTokens() {
            let t = base.applying(choice)
            for (before, after) in zip(roles(base.type), roles(t.type)) {
                #expect(after.family == Self.face.family(weight: before.weight), "\(tag)")
                #expect(after.largeTextFamily == nil, "\(tag)")
                #expect(after.weight == before.weight && after.style == before.style && after.uppercase == before.uppercase, "\(tag)")
                #expect(after.effect == before.effect && after.minimumScale == before.minimumScale, "\(tag)")
            }
            #expect(t.colors == base.colors && t.shape == base.shape && t.motion == base.motion, "\(tag): only the type changes")
        }
    }

    @Test("a custom face has no synthesized bold: semibold and heavier take the emphasized file, lighter weights the regular one")
    func weights() {
        let f = Self.face
        for w in [Font.Weight.semibold, .bold, .heavy, .black] { #expect(f.family(weight: w) == .custom("Test-Bold", fallback: .serif)) }
        for w in [Font.Weight.ultraLight, .thin, .light, .regular, .medium] { #expect(f.family(weight: w) == .custom("Test-Regular", fallback: .serif)) }
    }

    @Test("the face holds above the theme's text-size limit (no largeTextFamily swap), and with High Contrast")
    func holdsAtLargeSizeAndHighContrast() {
        let choice = AppearanceChoice(font: Self.face)
        for entry in TestThemes.entries {
            let big = entry.theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: .accessibility5, appearance: choice)
            for r in roles(big.type) { #expect(r.family == Self.face.family(weight: r.weight), "\(entry.theme.id.rawValue)") }
            let hc = entry.theme.drawnTokens(.dark, solid: pair, reduceMotion: false, typeSize: .large,
                                             appearance: AppearanceChoice(mode: .highContrast, font: Self.face))
            for r in roles(hc.type) { #expect(r.family == Self.face.family(weight: r.weight)) }
            #expect(hc.colors.accent == .white)
        }
    }

    @Test("R4: a face that is not installed draws in the system font of the role's design, never a crash")
    func missingFile() {
        let registry = FontRegistry()
        let role = TypeRole(Self.face.family(weight: .regular), .regular, .body)
        _ = role.font(registry: registry)
        #expect(registry.isAvailable("Test-Regular") == false)
    }
}

@Suite("P1-AP: the app hands the choice over (R9)")
struct AppearanceAppWiringP1APTests {
    /// v4 named a path under ios/ (or the kit); LC Next finds the file by name (`SourceTree`).
    private func source(_ relative: String, fromPackage: Bool = false) throws -> String {
        try SourceTree.read((relative as NSString).lastPathComponent)
    }

    @Test("the app root hands over every change of the whole choice: a new setting cannot be left out")
    func appSync() throws {
        let s = try source("LondonCommuter/LondonCommuterApp.swift")
        #expect(s.contains("ChassisAppearance.shared.update(settings.appearanceChoice)"))
        #expect(s.contains(".onChange(of: settings.appearanceChoice)"))
    }

    @Test("AppSettings builds the choice from the stored mode, text size, font and board style")
    func settings() throws {
        let s = try source("LondonCommuter/AppSettings.swift")
        #expect(s.contains("case auto, day, night, highContrast"))
        for needle in ["font: font.appearanceFont", "boardStyle: boardStyle", "var appearanceChoice"] { #expect(s.contains(needle), "\(needle)") }
    }

    @Test("the Appearance page previews the running look on the new layer")
    func preview() throws {
        #expect(try source("LondonCommuter/SettingsPages.swift").contains("AppearanceLookPreview"))
    }

    @Test("Theme Lab and its exports never follow the phone's settings",
          .disabled("J20: not carried (Theme Lab and its export, DEBUG QA tool; P6 C3 cut list)"))
    func labStaysFixed() throws {
        for file in ["ThemeLabExport.swift", "ThemeLabView.swift"] {
            #expect(try source("Sources/CommuterFeatures/ThemeLab/\(file)", fromPackage: true).contains("appearance: .system"), "\(file)")
        }
    }
}

@Suite("P1-AP: a look inside a look starts from what the outer look was given (review LOW 3)")
struct AppearanceNestedBaseP1APTests {
    private let given = AppearanceInputs(scheme: .light, typeSize: .large, forced: nil)
    /// What a Night + 135% look sets below it.
    private let set = AppearanceInputs(scheme: .dark, typeSize: .xxxLarge, forced: nil)

    @Test("nothing between the looks: the inner look starts from what the outer one was given")
    func untouched() {
        #expect(AppearanceInputs.base(here: set, applied: AppliedAppearance(base: given, output: set)) == given)
    }

    @Test("no look above: it starts from what it reads")
    func noOuter() {
        #expect(AppearanceInputs.base(here: set, applied: nil) == set)
    }

    @Test("a colour scheme pinned between the looks does not make the size count as new: the text is scaled once")
    func schemeChangedBetween() {
        let here = AppearanceInputs(scheme: .light, typeSize: .xxxLarge, forced: nil)
        let base = AppearanceInputs.base(here: here, applied: AppliedAppearance(base: given, output: set))
        #expect(base.typeSize == .large, "size base is the outer look's, not its scaled output")
        #expect(base.scheme == .light, "the changed scheme is the new reading")
    }

    @Test("a size fixed between the looks counts as new; the scheme still comes from the outer look")
    func sizeChangedBetween() {
        let here = AppearanceInputs(scheme: .dark, typeSize: .xSmall, forced: nil)
        let base = AppearanceInputs.base(here: here, applied: AppliedAppearance(base: given, output: set))
        #expect(base.typeSize == .xSmall)
        #expect(base.scheme == .light)
    }

    @Test("the forced pair is judged alone: the outer High Contrast pair is not taken for Theme Lab's even if the scheme moved")
    func forcedJudgedAlone() {
        let pair = AppearanceChoice.highContrastPair
        let outerSet = AppearanceInputs(scheme: .dark, typeSize: .large, forced: pair)
        let here = AppearanceInputs(scheme: .light, typeSize: .large, forced: pair)
        let base = AppearanceInputs.base(here: here, applied: AppliedAppearance(base: given, output: outerSet))
        #expect(base.forced == nil)
        // Theme Lab's own forced pair (nothing above set one) stays forced.
        let lab = AppearanceInputs(scheme: .dark, typeSize: .large, forced: pair)
        #expect(AppearanceInputs.base(here: lab, applied: nil).forced == pair)
    }
}
