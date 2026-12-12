@testable import Presentation
@testable import Application
@testable import CommuterThemes
import SwiftUI
import Testing
import TestSupport

// Change 261 (K16, P1): the disruption / service-notice cards drew the theme's `textPrimary` (Ink) on `surfaceRaised`
// (Wayfinder's Night Plate): dark text on a near-black card, unreadable, on the Board tab and the trip screen (phone 953e9068,
// Line x Wayfinder, XXXL). The card's text and ground now come from one pair the theme guarantees (textPrimary and
// textSecondary on `surface`, 4.5:1; `ThemeTokenContrastR94Tests`). The slot is the Chassis's, drawn with the same tokens in
// every template, so every template x theme is the theme's tokens, light and dark, and High Contrast.

@Suite("Change 261 (K16): service notice cards read in every theme")
@MainActor
struct ServiceNoticeContrastChange261Tests {
    /// The card's fill over the screen's background (the card may be translucent), as drawn.
    private func ground(_ fill: Color, over background: Color, _ scheme: ColorScheme) -> Color {
        let g = Pair.over(Pair.rgba(fill, scheme), Pair.over(Pair.rgba(background, scheme), (1, 1, 1, 1)))
        return Color(.sRGB, red: g.r, green: g.g, blue: g.b)
    }

    private func check(_ c: ServiceNoticeColours, background: Color, _ scheme: ColorScheme, _ label: String) {
        let g = ground(c.fill, over: background, scheme)
        for (name, ink, minimum) in [("headline", c.headline, 4.5), ("detail", c.detail, 4.5), ("chevron", c.chevron, 4.5), ("icon", c.icon, 3.0)] {
            let r = Pair.ratio(ink, on: g, scheme)
            #expect(r >= minimum, "\(label) \(name) on its card: \(r):1")
        }
    }

    @Test func everyThemeLightAndDarkReadsOnItsCard() {
        for theme in TestThemes.all {
            for appearance in [Appearance.light, .dark] where theme.supports.contains(appearance) {
                let scheme: ColorScheme = appearance == .light ? .light : .dark
                let tokens = theme.drawnTokens(scheme, solid: nil, reduceMotion: false)
                check(ServiceNoticeColours(tokens, scheme: scheme), background: tokens.colors.background, scheme, "\(theme.id) \(appearance)")
            }
        }
    }

    /// A theme drawn at a large text size takes its large-text tokens: same colours, and the check holds there too.
    @Test func everyThemeAtLargeTextAndInHighContrastReadsOnItsCard() {
        let solid = SolidContrast(foreground: .black, background: .white)
        for theme in TestThemes.all {
            let t = theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: .accessibility3)
            check(ServiceNoticeColours(t), background: t.colors.background, .light, "\(theme.id) large text")
            let s = theme.drawnTokens(.light, solid: solid, reduceMotion: false)
            check(ServiceNoticeColours(s), background: s.colors.background, .light, "\(theme.id) high contrast")
        }
    }

    /// The Chassis's own layout (no theme): the system's text on a 12% grey wash, light and dark.
    @Test func theChassisLayoutReadsOnItsCard() {
        check(ServiceNoticeColours(nil, scheme: .light), background: Pair.white, .light, "chassis light")
        check(ServiceNoticeColours(nil, scheme: .dark), background: Pair.black, .dark, "chassis dark")
    }

    /// The bug itself, stated on the tokens: Wayfinder's text colour is Ink and its raised surface is the Night Plate.
    @Test func theCardDoesNotUseTheRaisedSurfaceUnderThemeText() {
        let w = TestThemes.theme("wayfinder").tokens
        #expect(Pair.ratio(w.colors.textPrimary, on: w.colors.surfaceRaised) < 4.5, "premise: Ink on the Night Plate is the failing pair")
        #expect(ServiceNoticeColours(w).fill != w.colors.surfaceRaised)
    }
}
