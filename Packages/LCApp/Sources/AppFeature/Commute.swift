import Presentation
import Application
import Domain
import SwiftUI

// MARK: - Shared look for the build-10 screens

/// Theme-aware style handed to the commute-first screens, so they follow
/// Settings' Theme / Palette / Font / Text size.
struct LCStyle {
    let tokens: ThemeTokens
    let isDark: Bool
    /// True when the resolved theme is High Contrast — glyph system
    /// (TransitGlyph.swift) and anything else that must drop to
    /// white-outline-on-black reads this rather than re-deriving it.
    let isHighContrast: Bool
    let font: AppFont
    let scale: CGFloat

    @MainActor init(settings: AppSettings, scheme: ColorScheme) {
        let resolved = ThemeManager.resolved(settings: settings, scheme: scheme)
        tokens = resolved.tokens
        isDark = resolved.isDark
        isHighContrast = resolved.isHighContrast
        font = settings.font
        scale = CGFloat(settings.textScale / 100)
    }

    func f(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        font.font(size: size * scale, weight: weight)
    }

    /// X4: the face `f(size, weight)` draws, named for the worked-out bound's slant.
    func boundFace(_ size: CGFloat, _ weight: Font.Weight = .regular) -> LegacyBoundFace {
        font.boundFace(size: size * scale, weight: weight)
    }

    /// The leave-by hero is always a dark slab with light text, in every
    /// theme - it has to be the first thing the eye lands on.
    var heroBackground: Color { isDark ? Color(hex: "#0E0E10") : Color(hex: "#14171C") }
    var heroInk: Color { .white }
    var heroTime: Color { Color(hex: "#FF9A4D") }
    var good: Color { isDark ? Color(hex: "#8FC97A") : Color(hex: "#15803D") }
    var warn: Color { isDark ? Color(hex: "#FFB07A") : Color(hex: "#9A3412") }
    var bad: Color { isDark ? Color(hex: "#F08A9B") : Color(hex: "#B42338") }
    var highlightRow: Color { isDark ? Color(hex: "#3A2A1C") : Color(hex: "#FFF4EC") }
}

// MARK: - A saved leg's words

extension CommuteLeg {
    var lineLabel: String { line.isEmpty ? ModeBadge.forMode(mode).name : line }
}

extension CommuteRoute {
    var summary: String { legs.map(\.lineLabel).joined(separator: " › ") }
}

extension View {
    /// X4: the original screens set text in a bundled face with no italic; say which, and the direction label's worked-out
    /// bound is drawn in a slant of it.
    func legacyBoundFace(_ style: LCStyle, _ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        environment(\.legacyBoundFace, style.boundFace(size, weight))
    }
}
