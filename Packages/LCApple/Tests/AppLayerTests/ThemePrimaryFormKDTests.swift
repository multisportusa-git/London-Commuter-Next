@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
import SwiftUI
import Testing
@testable import ThemeWireframe

// KD (21 Oct): a Day and Night theme says which form is its own (`Theme.primary`). Previews, the Look swatch, Theme Lab's
// normal renders and the goldens draw that form; Theme Lab's `dark` variant draws the other one, so both forms are seen.
// Failure modes: a night-first theme (Grid with a Day form) shown in its Day form in previews and goldens; Theme Lab never
// drawing a theme's second form; a one-form theme changing at all.

@MainActor
enum KDProbe {
    static let day = ThemeWireframe.theme.tokens
    static let night: ThemeTokens = {
        var t = ThemeWireframe.theme.tokens
        t.colors.background = Color(hex: "#101113")
        return t
    }()

    static func theme(primary: Appearance) -> Theme {
        Theme(id: ThemeID("kd3-probe"), light: day, dark: night, skins: ThemeWireframe.theme.skins, maxDynamicType: .xxLarge,
              primary: primary)
    }
}

@Suite("KD: a Day and Night theme's primary form")
@MainActor
struct ThemePrimaryFormKDTests {
    @Test func aNightFirstThemeShowsItsNightFormWhereNoSchemeIsAsked() {
        let t = KDProbe.theme(primary: .dark)
        #expect(t.supports == .both)
        #expect(t.tokens == KDProbe.night, "previews and the Look swatch show the night form")
        #expect(t.primaryScheme == .dark)
        #expect(t.tokens(for: .light) == KDProbe.day && t.tokens(for: .dark) == KDProbe.night, "the scheme still picks the form")
        #expect(t.scheme(for: .light) == .light && t.scheme(for: .dark) == .dark, "Day / Night still reach both forms")
    }

    @Test func aDayFirstThemeAndAOneFormThemeAreUnchanged() {
        let t = KDProbe.theme(primary: .light)
        #expect(t.tokens == KDProbe.day && t.primaryScheme == .light)
        let unspecified = Theme(id: ThemeID("kd3-probe"), light: KDProbe.day, dark: KDProbe.night,
                                skins: ThemeWireframe.theme.skins, maxDynamicType: .xxLarge)
        #expect(unspecified.primary == .light, "a Day and Night theme is light-first unless it says otherwise")
        let nightOnly = Theme(id: ThemeID("kd3-probe"), tokens: KDProbe.night, skins: ThemeWireframe.theme.skins,
                              maxDynamicType: .xxLarge, appearance: .dark)
        #expect(nightOnly.primary == .dark && nightOnly.tokens == KDProbe.night && nightOnly.primaryScheme == .dark)
        for theme in ThemeRegistry.all where theme.supports != .both {
            #expect(theme.tokens(for: theme.primary) == theme.tokens, "\(theme.id)")
        }
    }

    @Test func themeLabDrawsThePrimaryFormNormallyAndTheOtherFormAsItsDarkVariant() {
        let nightFirst = KDProbe.theme(primary: .dark), dayFirst = KDProbe.theme(primary: .light)
        for v in LabVariant.allCases where v != .dark {
            #expect(v.scheme(for: nightFirst) == .dark, "\(v) draws a night-first theme's own form")
            #expect(v.scheme(for: dayFirst) == .light, "\(v)")
        }
        #expect(LabVariant.dark.scheme(for: nightFirst) == .light, "the night-first theme's Day form is drawn too")
        #expect(LabVariant.dark.scheme(for: dayFirst) == .dark)
        // A one-form theme: the look pins it to its own form whichever scheme the variant asks for.
        for theme in ThemeRegistry.all where theme.supports != .both {
            for v in LabVariant.allCases {
                #expect(theme.scheme(for: v.scheme(for: theme)) == theme.primaryScheme, "\(theme.id) \(v)")
            }
        }
    }
}
