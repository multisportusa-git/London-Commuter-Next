@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import ThemeWireframe

// M0-K81-theme-1/2/3 (device, build 49, Obsidian = a dark-only look): the Planner tab stayed LIGHT (white fields, pale ground)
// with its nav title white on pale; the Find a Station sheet it opens was a light page with dark system controls; the landing page
// likewise. Cause: those pre-Look screens drew with the legacy Day/Night palette (`LCStyle`, `StationSearchView`) while the
// window was pinned to the look's scheme. `Look.screenColours(choice:scheme:)` is the palette they now draw with.
// Failure modes, each below:
//  - F1 a dark-only look draws a dark ground under every system scheme and Appearance mode; a light-only look a light one
//  - F2 every theme x Appearance mode x system scheme x palette: ink, secondary text and accent text read (4.5:1) on ground and surface
//  - F3 the ground is the scheme the look pins for the window (no light page under a dark chrome, no dark page under a light one)
//  - F4 High Contrast is the solid white-on-black pair with a border; F5 broken Appearance values (NaN size, bad accent) still read
//  - F7 a theme whose secondary text or accent does not read on its own ground falls back to primary text (never an unreadable word)
//  - F6 the app wiring: PlannerView draws in the live look, the sheet and LCStyle take the look's colours (source checks)

@MainActor
private func lookOf(_ id: String) -> Look { Look(theme: ThemeRegistry.theme(id)) }

private let allModes = AppearanceChoice.Mode.allCases
private let schemes: [ColorScheme] = [.light, .dark]

@Suite("M0-K81: pre-Look screens follow the look")
@MainActor
struct PlannerFollowsLookK81Tests {
    @Test("F1: a dark-only look draws a dark ground and a light-only look a light one, from either system scheme")
    func oneFormLooks() {
        for entry in ThemeRegistry.entries {
            let look = Look(theme: entry.theme)
            let light = entry.theme.supports.contains(Appearance.light), dark = entry.theme.supports.contains(Appearance.dark)
            guard light != dark else { continue }
            for mode in allModes where mode != .highContrast {
                for system in schemes {
                    let c = look.screenColours(choice: AppearanceChoice(mode: mode), scheme: system)
                    #expect(c.isDark == dark, "\(entry.theme.id.rawValue) \(mode) from \(system)")
                    #expect((CommuterContrast.luminance(c.background) < 0.179) == dark, "\(entry.theme.id.rawValue) \(mode) from \(system)")
                }
            }
        }
    }

    /// No registered theme is dark only any more: Grid's Night tokens as a one-form dark theme stand for one.
    @Test("F1: a dark-only look is dark under Day, Night and Auto on a light phone")
    func aDarkOnlyLookIsDark() {
        let grid = ThemeRegistry.theme("grid")
        let darkOnly = Theme(id: ThemeID("dark-only"), tokens: grid.tokens(for: .dark), skins: grid.skins, maxDynamicType: grid.maxDynamicType, appearance: .dark)
        let c = Look(theme: darkOnly, template: TemplateRegistry.all[0]).screenColours(choice: AppearanceChoice(mode: .day), scheme: .light)
        #expect(c.isDark)
        #expect(CommuterContrast.luminance(c.background) < 0.179)
        #expect(CommuterContrast.ratio(c.ink, c.background) >= 4.5)
    }

    struct Case: Sendable { let theme: String; let mode: AppearanceChoice.Mode; let dark: Bool; let hex: String? }
    nonisolated static let cases: [Case] = ["wayfinder", "convoy", "grid", "wireframe"].flatMap { t in
        AppearanceChoice.Mode.allCases.flatMap { m in
            [false, true].flatMap { d in [nil, "#E2667A", "#C9A227", "#39B36E", "#C9C9C1"].map { Case(theme: t, mode: m, dark: d, hex: $0) } }
        }
    }

    @Test("F2/F3: text reads on ground and surface, and the ground agrees with the pinned scheme", arguments: cases)
    func reads(_ k: Case) {
        let look = lookOf(k.theme)
        let system: ColorScheme = k.dark ? .dark : .light
        let choice = AppearanceChoice(mode: k.mode, accentHex: k.hex)
        let c = look.screenColours(choice: choice, scheme: system)
        let tag = "\(k.theme) \(k.mode) \(system) \(k.hex ?? "-")"
        for (name, fg) in [("ink", c.ink), ("muted", c.muted), ("accentText", c.accentText), ("accent", c.accent)] {
            #expect(CommuterContrast.ratio(fg, c.background) >= 4.5, "\(name) on ground, \(tag)")
            #expect(CommuterContrast.ratio(fg, c.surface) >= 4.5, "\(name) on surface, \(tag)")
        }
        if let pinned = look.pinnedScheme(choice: choice) {
            #expect(c.isDark == (pinned == .dark), "ground vs pinned scheme, \(tag)")
        } else {
            #expect(c.isDark == (system == .dark) || !look.theme.supports.contains(Appearance(system)), "ground vs system scheme, \(tag)")
        }
    }

    @Test("F4: High Contrast is white on black with a border, in every theme")
    func highContrast() {
        for entry in ThemeRegistry.entries {
            for system in schemes {
                let c = Look(theme: entry.theme).screenColours(choice: AppearanceChoice(mode: .highContrast), scheme: system)
                #expect(c.isHighContrast && c.isDark, "\(entry.theme.id.rawValue)")
                #expect(c.background == .black && c.ink == .white && c.border != nil, "\(entry.theme.id.rawValue)")
            }
        }
    }

    @Test("F5: broken Appearance values (NaN size, bad accent) still give a readable palette")
    func brokenChoices() {
        let broken = AppearanceChoice(mode: .night, textScale: .nan, accentHex: "not-a-colour")
        for entry in ThemeRegistry.entries {
            let c = Look(theme: entry.theme).screenColours(choice: broken, scheme: .light)
            #expect(CommuterContrast.ratio(c.ink, c.background) >= 4.5, "\(entry.theme.id.rawValue)")
            #expect(CommuterContrast.ratio(c.muted, c.surface) >= 4.5, "\(entry.theme.id.rawValue)")
        }
    }

    @Test("F7: secondary text that fails 4.5:1 on the ground falls back to primary text")
    func mutedFallsBack() {
        let w = ThemeWireframe.theme
        var tokens = w.tokens(for: .light)
        tokens.colors.textSecondary = tokens.colors.background
        let theme = Theme(id: w.id, tokens: tokens, skins: w.skins, maxDynamicType: w.maxDynamicType, appearance: .light)
        let c = Look(theme: theme).screenColours(choice: AppearanceChoice(mode: .day), scheme: .light)
        #expect(c.muted == c.ink)
        #expect(CommuterContrast.ratio(c.muted, c.background) >= 4.5)
    }

    // MARK: app wiring (source checks: the app target is not importable by the package tests)

    private static func app(_ file: String) throws -> String {
        try SourceTree.read(file)
    }

    @Test("F6: the Planner tab is drawn in the live look, so its nav chrome and its colours agree")
    func plannerTabIsLive() throws {
        let content = try Self.app("ContentView.swift")
        let line = content.components(separatedBy: "\n").first { $0.contains("private var plannerPlaceholder") } ?? ""
        #expect(line.contains(".liveLook(AppAmbient.liveLook)"), "plannerPlaceholder: \(line)")
    }

    @Test("F6: LCStyle and the station sheet take the look's colours through ThemeManager.resolved, not the legacy palette")
    func legacyScreensTakeTheLook() throws {
        let commute = try Self.app("Commute.swift")
        let style = commute.components(separatedBy: "struct LCStyle")[1].components(separatedBy: "func f(")[0]
        #expect(style.contains("ThemeManager.resolved(") && !style.contains("ThemeManager.tokens("))
        let search = try Self.app("StationSearchView.swift")
        let head = search.components(separatedBy: "struct StationSearchView")[1].components(separatedBy: "var body: some View")[0]
        #expect(head.contains("ThemeManager.resolved(") && !head.contains("ThemeManager.tokens(") && !head.contains("ThemeManager.resolvedTheme("))
        let planner = try Self.app("CommuteRoutes.swift").components(separatedBy: "struct PlannerView")[1]
        #expect(planner.contains("StationSearchView") && planner.contains(".liveLook(AppAmbient.liveLook)"), "the sheet is presented in the live look")
        let theme = try Self.app("ThemeManager.swift")
        #expect(theme.contains("AppAmbient.liveLook.look.screenColours("), "ThemeManager.resolved asks the live look")
    }
}
