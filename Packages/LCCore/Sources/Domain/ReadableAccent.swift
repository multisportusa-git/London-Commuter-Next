import Foundation

/// The colour of an accent-coloured text control (a plain Button's words) on a Settings page (KS, L-2): the palette's accent,
/// unless that accent is too close to the page it sits on to read as text (Monochrome's pale grey #C9C9C1 on Day's #EDF1F4 is
/// 1.4:1, so "Use as morning commute" looked disabled). The page's own ink then.
public enum ReadableAccent {
    /// Needed between text and the ground behind it (WCAG 1.4.3).
    public static let minContrast = 4.5

    /// `accent` when it reads at `minContrast` on `surface`, else `ink`. A hex that is not `#RRGGBB` has no contrast, so the ink is
    /// returned (never a colour that may be invisible).
    public static func hex(accent: String, surface: String, ink: String) -> String {
        if let c = SwitchTint.contrast(accent, surface), c >= minContrast { return accent }
        return ink
    }
}
