import Foundation

/// The colour scheme a Settings page's navigation bar (title, back chevron, buttons) is drawn in (KR7, P2-A-1): the page's own
/// ground follows the rider's Theme (Night is black, High Contrast is black) while the bar followed the SYSTEM scheme, so on a
/// light phone Night drew a dark title and chevron on black. The bar takes the scheme of the ground the page paints.
public enum SettingsChromeScheme: String, Equatable, Sendable {
    case light, dark

    /// `themeRaw` is the stored Appearance theme ("auto", "day", "night", "highContrast"); `systemIsDark` is the phone's scheme.
    /// Auto follows the system; Day is light; Night and High Contrast are dark; anything unknown or missing follows the system
    /// (never a broken bar).
    public static func resolve(themeRaw: String?, systemIsDark: Bool) -> SettingsChromeScheme {
        switch themeRaw {
        case "night", "highContrast": return .dark
        case "day": return .light
        default: return systemIsDark ? .dark : .light
        }
    }
}
