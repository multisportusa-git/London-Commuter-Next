@testable import Presentation
@testable import Application
@testable import CommuterThemes
import SwiftUI
import Testing
import TestSupport

// Change 157 (R94): every colour pair the fix declares reads at 4.5:1 or better, computed from the tokens (no drawing).
// `LightContrastR94Tests` measures the same on the drawn screens.

@MainActor
enum Pair {
    typealias RGBA = (r: Double, g: Double, b: Double, a: Double)

    static func rgba(_ color: Color, _ scheme: ColorScheme = .light) -> RGBA {
        var env = EnvironmentValues()
        env.colorScheme = scheme
        let c = color.resolve(in: env)
        return (Double(c.red), Double(c.green), Double(c.blue), Double(c.opacity))
    }

    /// `top` composited over the opaque `bottom` (sRGB components, as the screen blends them).
    static func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        (top.r * top.a + bottom.r * (1 - top.a), top.g * top.a + bottom.g * (1 - top.a), top.b * top.a + bottom.b * (1 - top.a), 1)
    }

    static func contrast(_ a: RGBA, _ b: RGBA) -> Double {
        func lin(_ s: Double) -> Double { s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGBA) -> Double { 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) }
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Contrast of `ink` (composited over `ground` if translucent) on `ground`.
    static func ratio(_ ink: Color, on ground: Color, _ scheme: ColorScheme = .light) -> Double {
        let g = over(rgba(ground, scheme), (1, 1, 1, 1))
        return contrast(over(rgba(ink, scheme), g), g)
    }

    static let white = Color(.sRGB, red: 1, green: 1, blue: 1)
    static let black = Color(.sRGB, red: 0, green: 0, blue: 0)
    /// The On board pill's light `.regularMaterial`, as drawn (measured #F1F1F1 in `LightContrastR94Tests`).
    static let lightMaterial = Color(.sRGB, red: 0xF1 / 255.0, green: 0xF1 / 255.0, blue: 0xF1 / 255.0)
}

@Suite("Change 157 (R94): the text colour pairs declare and meet 4.5:1")
@MainActor
struct ThemeTokenContrastR94Tests {
    /// Every registered theme, in every appearance it has: each text role reads on the theme's background and surface.
    @Test func everyThemesTextRolesReadOnItsGrounds() {
        for theme in TestThemes.all {
            for appearance in [Appearance.light, .dark] where theme.supports.contains(appearance) {
                let c = theme.tokens(for: appearance).colors
                let text: [(String, Color)] = [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary),
                                               ("accentText", c.accentText), ("liveText", c.liveText), ("warningText", c.warningText)]
                for (name, ink) in text {
                    for (groundName, ground) in [("background", c.background), ("surface", c.surface)] {
                        let r = Pair.ratio(ink, on: ground)
                        #expect(r >= 4.5, "\(theme.id) \(appearance) \(name) on \(groundName): \(r):1")
                    }
                }
            }
        }
    }

    /// The control tint (the trip screen's Back, the default layouts' buttons) reads on the system ground those are
    /// drawn on (white in light, black in dark), on the theme's own ground, and on a bordered button's tinted fill (the
    /// tint at 15% over the ground, iOS's bordered style).
    @Test func theControlTintReadsWhereControlsAreDrawn() {
        for theme in TestThemes.all {
            for appearance in [Appearance.light, .dark] where theme.supports.contains(appearance) {
                let t = theme.tokens(for: appearance)
                let system = appearance == .light ? Pair.white : Pair.black
                let fill = t.controlTint.opacity(0.15)
                let filled = Pair.over(Pair.rgba(fill), Pair.rgba(system))
                let onFill = Pair.contrast(Pair.rgba(t.controlTint), filled)
                #expect(Pair.ratio(t.controlTint, on: system) >= 4.5, "\(theme.id) \(appearance) tint on the system ground")
                #expect(Pair.ratio(t.controlTint, on: t.colors.background) >= 4.5, "\(theme.id) \(appearance) tint on its ground")
                #expect(onFill >= 4.5, "\(theme.id) \(appearance) tint on a bordered fill: \(onFill):1")
            }
        }
    }

    /// The fix touches words only: Wayfinder's brand fills are unchanged, and its text variants are separate colours.
    @Test func wayfindersFillsAreUnchangedAndItsWordsHaveTheirOwnColours() {
        let c = TestThemes.theme("wayfinder").tokens.colors
        #expect(c.accent == Color(hex: "#FF6A00"))
        #expect(c.live == Color(hex: "#1E9E5A"))
        #expect(c.warning == Color(hex: "#B35A00"))
        #expect(c.textOnAccent == Color(hex: "#FFFFFF"), "KP: white on Signal Orange by JB's order (supersedes Change 230)")
        #expect(c.accentText != c.accent && c.liveText != c.live && c.warningText != c.warning)
        // Before: Signal Orange, the live green and the warning amber as words on Paper.
        #expect(Pair.ratio(c.accent, on: c.background) < 4.5)
        #expect(Pair.ratio(c.live, on: c.background) < 4.5)
        #expect(Pair.ratio(c.warning, on: c.background) < 4.5)
    }

    /// A theme that sets no text variant gets the role's own colour; High Contrast makes the variants solid.
    @Test func textVariantsDefaultToTheRoleAndGoSolid() {
        let c = TestThemes.theme("wireframe").tokens.colors
        #expect(c.accentText == c.accent && c.liveText == c.live && c.warningText == c.warning)
        let solid = SolidContrast(foreground: .black, background: .white)
        for theme in TestThemes.all {
            let s = theme.tokens.resolved(solid).colors
            #expect(s.accentText == .black && s.liveText == .black && s.warningText == .black)
        }
    }

    /// The Chassis's own system-style text: the quieter text reads on white (light) and black (dark), and on the pill's
    /// light material; the pill's warning line reads on the light material and on white. (System `.secondary` and
    /// system orange, which they replace, do not.)
    @Test func theChassisSystemTextReads() {
        #expect(Pair.ratio(.secondary, on: Pair.white) < 4.5)
        #expect(Pair.ratio(.orange, on: Pair.lightMaterial) < 4.5)
        let secondaryLight = Pair.ratio(ChassisSystemText.secondary, on: Pair.white)
        let secondaryDark = Pair.ratio(ChassisSystemText.secondary, on: Pair.black, .dark)
        let secondaryPill = Pair.ratio(ChassisSystemText.secondary, on: Pair.lightMaterial)
        #expect(secondaryLight >= 4.5, "\(secondaryLight):1")
        #expect(secondaryDark >= 4.5, "\(secondaryDark):1")
        #expect(secondaryPill >= 4.5, "\(secondaryPill):1")
        let warning = ChassisSystemText.warning(.light)
        #expect(Pair.ratio(warning, on: Pair.lightMaterial) >= 4.5)
        #expect(Pair.ratio(warning, on: Pair.white) >= 4.5)
        #expect(ChassisSystemText.warning(.dark) == .orange)
    }
}
