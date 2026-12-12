import Presentation
import Application
import Domain
import LookFeature
import SwiftUI

// Theme token resolution, ported from the Design canvas:
// surfaces from Settings.dc.html's surfaceByTheme, the app shell
// background from Main.dc.html (#1C1C1E), accents from the look, and the logo mark colors from Logo.dc.html /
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
    /// The look's accent in its text-safe form (4.5:1 on ground and surface: `LookScreenColours`).
    let accent: Color
    /// Surface border — only High Contrast draws one.
    let surfaceBorder: Color?
    /// Hairline / track color for dividers, toggle tracks, and chip
    /// borders on chrome screens (Settings) — distinct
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
    /// in the live look, so it can't be filled under fixed white words (white on a light dark-scheme accent). The pair is derived by contrast, `SelectedControl.pair`.
    /// The one exception is Signal Orange, which keeps white words by JB's order (KP, 2026-10-21).
    var fillPair: (fill: Color, text: Color) {
        if WCAGContrast.ratio(accent, Color(hex: "#FF6A00")) < 1.01 { return (accent, .white) }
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
}

// MARK: - The app's own screens in the live look (M0-K81-theme-1..3)

extension ThemeManager {
    /// What one of the app's own screens draws with: its tokens, and whether they are dark / High Contrast.
    struct Resolved {
        let tokens: ThemeTokens
        let isDark: Bool
        let isHighContrast: Bool
    }

    /// The tokens the app's own screens (Planner, Find a Station, landing, Settings...) draw with: the LIVE look and the
    /// rider's Appearance choice, the same colours the window's pinned scheme and the package's screens use, so a dark-only
    /// look never gets a pale page under dark chrome. Reading the live look inside a view body makes the view redraw when
    /// the look changes.
    @MainActor static func resolved(settings: AppSettings, scheme: ColorScheme) -> Resolved {
        let c = ambient.liveLook.look.screenColours(choice: settings.appearanceChoice, scheme: scheme)
        let tokens = ThemeTokens(
            background: c.background, surface: c.surface, ink: c.ink, muted: c.muted, accent: c.accent,
            surfaceBorder: c.border, divider: c.divider,
            markTop: c.accent, markBottom: c.ink, markTopChevron: c.textOnAccent, markBottomChevron: c.background,
            wordmarkAccent: c.accentText)
        return Resolved(tokens: tokens, isDark: c.isDark, isHighContrast: c.isHighContrast)
    }

    /// The scheme a page's ground is painted in (its bar and system controls take it): the live look's and the rider's Appearance.
    @MainActor static func chromeScheme(settings: AppSettings, scheme: ColorScheme) -> ColorScheme {
        resolved(settings: settings, scheme: scheme).isDark ? .dark : .light
    }
}
