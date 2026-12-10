import Application
import SwiftUI

/// The colours a pre-Look ("legacy") screen draws with, worked out from the live look (M0-K81-theme-1..3).
///
/// The Planner, the Find a Station sheet and the landing page are legacy screens: they drew with the legacy Day / Night
/// palette (`ThemeManager`), while the window and its sheets are pinned to the LOOK's colour scheme (`Look.pinnedScheme`).
/// On a dark-only look (Obsidian) that gave a pale page under white nav titles and dark system controls. These colours come
/// from the same tokens the new-layer screens draw with (`Theme.drawnTokens`), for the same Appearance choice and system
/// scheme, so a legacy page and the chrome round it always agree.
public struct LookScreenColours: Equatable, Sendable {
    /// The page ground and the card / field / row surface on it.
    public var background, surface: Color
    /// Primary text, and secondary text (the theme's own where it reads at 4.5:1 on both ground and surface, else primary).
    public var ink, muted: Color
    /// The accent in its text-safe form (4.5:1 on ground and surface): icons, links, wordmark, tints, and fills whose label
    /// is chosen against them. `textOnAccent` is the theme's label colour for the raw accent.
    public var accent, accentText, textOnAccent: Color
    public var divider: Color
    /// High Contrast draws a hairline round surfaces; nil otherwise.
    public var border: Color?
    public var isDark: Bool
    public var isHighContrast: Bool
}

extension Look {
    /// The legacy-screen colours this look draws in for `choice`, given the scheme the screen reads from its environment.
    /// Never traps: broken Appearance values are corrected by the same paths the new-layer screens use.
    public func screenColours(choice: AppearanceChoice, scheme: ColorScheme) -> LookScreenColours {
        let env = environment(choice: choice, scheme: scheme, typeSize: .large, forced: nil)
        let t = theme.drawnTokens(env.scheme, solid: env.forcedSolid, reduceMotion: false, appearance: choice)
        let c = t.colors
        let readsEverywhere: (Color) -> Bool = {
            CommuterContrast.ratio($0, c.background) >= 4.5 && CommuterContrast.ratio($0, c.surface) >= 4.5
        }
        let muted = readsEverywhere(c.textSecondary) ? c.textSecondary : c.textPrimary
        let accent = readsEverywhere(c.accentText) ? c.accentText : c.textPrimary
        return LookScreenColours(
            background: c.background, surface: c.surface, ink: c.textPrimary, muted: muted,
            accent: accent, accentText: accent, textOnAccent: c.textOnAccent, divider: c.separator,
            border: env.forcedSolid == nil ? nil : c.textPrimary,
            isDark: env.scheme == .dark, isHighContrast: env.forcedSolid != nil)
    }
}
