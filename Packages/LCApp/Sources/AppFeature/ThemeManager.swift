import Presentation
import Application
import Domain
import LookFeature
import SwiftUI

// Theme token resolution, ported from the Design canvas:
// surfaces from Settings.dc.html's surfaceByTheme, the app shell
// background from Main.dc.html (#1C1C1E), accents from the palette
// table, and the logo mark colors from Logo.dc.html /
// LogoDayNight.dc.html.

struct ThemeTokens {
    /// Full-screen background behind everything.
    let background: Color
    /// Card / board surface.
    let surface: Color
    /// Primary text.
    let ink: Color
    /// Secondary text.
    let muted: Color
    /// Palette accent (orange for Classic).
    let accent: Color
    /// Surface border — only High Contrast draws one.
    let surfaceBorder: Color?
    /// Hairline / track color for dividers, toggle tracks, and chip
    /// borders on chrome screens (Settings, Route Setup) — distinct
    /// from `muted` (a text color) and from `surfaceBorder` (nil
    /// except High Contrast).
    let divider: Color

    /// Logo mark: top-half fill (morning out).
    let markTop: Color
    /// Logo mark: bottom-half fill (evening back).
    let markBottom: Color
    /// Chevron drawn over the top half.
    let markTopChevron: Color
    /// Chevron drawn over the bottom half.
    let markBottomChevron: Color
    /// "Commuter" half of the wordmark.
    let wordmarkAccent: Color
}

extension ThemeTokens {
    /// The fill and the words of a selected control or filled button on these tokens (K81 follow-up): the accent is a TEXT form
    /// in the live look and the raw palette swatch in Classic, so neither can be filled under fixed white words (white on the
    /// pale Monochrome grey, or on a light dark-scheme accent). The pair is derived by contrast, `SelectedControl.pair`.
    /// The one exception is Classic's own Signal Orange, which keeps white words by JB's order (KP, 2026-10-21).
    var fillPair: (fill: Color, text: Color) {
        if CommuterContrast.ratio(accent, Color(hex: "#FF6A00")) < 1.01 { return (accent, .white) }
        return SelectedControl.pair(accent, on: [background, surface])
    }
    /// A selected control's or filled button's fill; its words are `onFill`.
    var fill: Color { fillPair.fill }
    var onFill: Color { fillPair.text }
}

enum ThemeManager {
    /// Which concrete appearance a theme resolves to. Auto follows the
    /// system appearance until the route-window sunrise/sunset logic
    /// exists (per the Day/Night study's note).
    static func resolvedTheme(_ theme: AppTheme, systemScheme: ColorScheme) -> AppTheme {
        guard theme == .auto else { return theme }
        return systemScheme == .dark ? .night : .day
    }

    static func tokens(theme: AppTheme,
                       palette: AppPalette,
                       systemScheme: ColorScheme) -> ThemeTokens {
        let resolved = resolvedTheme(theme, systemScheme: systemScheme)
        let accent = Color(hex: palette.accentHex)

        switch resolved {
        case .day:
            return ThemeTokens(
                background: Color(hex: "#EDF1F4"),
                surface: Color(hex: "#FFFFFF"),
                ink: Color(hex: "#14171C"),
                muted: Color(hex: "#5B6670"),
                accent: accent,
                surfaceBorder: nil,
                divider: Color(hex: "#DCE4EA"),
                markTop: Color(hex: "#FF6A00"),
                markBottom: Color(hex: "#1C1C1E"),
                markTopChevron: Color(hex: "#1C1C1E"),
                markBottomChevron: Color(hex: "#FFFFFF"),
                wordmarkAccent: Color(hex: "#FF6A00")
            )
        case .highContrast:
            return ThemeTokens(
                background: Color(hex: "#000000"),
                surface: Color(hex: "#000000"),
                ink: Color(hex: "#FFFFFF"),
                muted: Color(hex: "#D8D8D8"),
                accent: Color(hex: "#FFFFFF"),
                surfaceBorder: Color(hex: "#FFFFFF"),
                divider: Color(hex: "#FFFFFF"),
                markTop: Color(hex: "#FFFFFF"),
                markBottom: Color(hex: "#000000"),
                markTopChevron: Color(hex: "#000000"),
                markBottomChevron: Color(hex: "#FFFFFF"),
                wordmarkAccent: Color(hex: "#FFFFFF")
            )
        case .night, .auto:
            // Night: grey/black mono mark per LogoDayNight.dc.html.
            return ThemeTokens(
                background: Color(hex: "#1C1C1E"),
                surface: Color(hex: "#242426"),
                ink: Color(hex: "#F5F1E8"),
                muted: Color(hex: "#9B9B93"),
                accent: accent,
                surfaceBorder: nil,
                divider: Color(hex: "#3A3A3C"),
                markTop: Color(hex: "#D9D5C9"),
                markBottom: Color(hex: "#1C1C1E"),
                markTopChevron: Color(hex: "#1C1C1E"),
                markBottomChevron: Color(hex: "#FFFFFF"),
                wordmarkAccent: Color(hex: "#6B6B63")
            )
        }
    }
}

// MARK: - Legacy screens in the live look (M0-K81-theme-1..3)

extension ThemeManager {
    /// What a legacy screen draws with: its tokens, and whether they are dark / High Contrast.
    struct Resolved {
        let tokens: ThemeTokens
        let isDark: Bool
        let isHighContrast: Bool
    }

    /// The tokens a legacy screen (Planner, Find a Station, landing, ...) draws with. Classic (no look) keeps the legacy
    /// Day / Night / High Contrast palette exactly as before. Every other run draws in the LIVE look and the rider's
    /// Appearance choice, the same colours the window's pinned scheme and the new-layer screens use, so a dark-only look
    /// never gets a pale page under dark chrome. Reading the live look inside a view body makes the view redraw when the
    /// look changes. Off the main thread (never in practice: views draw on it) it falls back to the legacy palette.
    static func resolved(settings: AppSettings, scheme: ColorScheme) -> Resolved {
        func legacy() -> Resolved {
            let theme = resolvedTheme(settings.theme, systemScheme: scheme)
            return Resolved(tokens: tokens(theme: settings.theme, palette: settings.palette, systemScheme: scheme),
                            isDark: theme != .day, isHighContrast: theme == .highContrast)
        }
        guard Thread.isMainThread else { return legacy() }
        return MainActor.assumeIsolated {
            guard !AppAmbient.labs.isClassicRun else { return legacy() }
            let c = AppAmbient.liveLook.look.screenColours(choice: settings.appearanceChoice, scheme: scheme)
            let built = ThemeTokens(
                background: c.background, surface: c.surface, ink: c.ink, muted: c.muted, accent: c.accent,
                surfaceBorder: c.border, divider: c.divider,
                markTop: c.accent, markBottom: c.ink, markTopChevron: c.textOnAccent, markBottomChevron: c.background,
                wordmarkAccent: c.accentText)
            return Resolved(tokens: built, isDark: c.isDark, isHighContrast: c.isHighContrast)
        }
    }
}

extension ThemeManager {
    /// The scheme a Settings / legacy page's ground is painted in (its bar and system controls take it): the live look's (and the
    /// rider's Appearance) in every run but Classic, which keeps the legacy Day / Night / Auto rule. K82A: Settings used the legacy
    /// rule alone, so a dark-only look drew a light Settings page.
    static func chromeScheme(settings: AppSettings, scheme: ColorScheme) -> ColorScheme {
        guard Thread.isMainThread, MainActor.assumeIsolated({ !AppAmbient.labs.isClassicRun }) else {
            return SettingsChromeScheme.resolve(themeRaw: settings.theme.rawValue, systemIsDark: scheme == .dark) == .dark ? .dark : .light
        }
        return resolved(settings: settings, scheme: scheme).isDark ? .dark : .light
    }
}

extension View {
    /// Draws this view in the live look (`liveLook()`), except in a Classic run, which has no look and keeps the legacy
    /// Appearance (a look here would pin the window's scheme away from the Classic choice).
    @MainActor @ViewBuilder func liveLookUnlessClassic() -> some View {
        if AppAmbient.labs.isClassicRun { self } else { liveLook(AppAmbient.liveLook) }
    }
}
