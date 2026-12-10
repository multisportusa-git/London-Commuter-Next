import Foundation

/// The ON colour of a Settings switch (KQ, P1-E-3): the palette's accent, unless that accent is too close to the page it sits
/// on to read as "on" (the Monochrome palette's pale grey-olive on white looked disabled).
public enum SwitchTint {
    /// Needed between an ON track and the surface behind it (WCAG 1.4.11, non-text contrast).
    public static let minContrast = 3.0

    /// The greens an unreadable accent is replaced by: a deep one for light pages, a bright one for dark pages.
    private static let greens = ["#1E8E3E", "#30D158"]

    /// The ON track colour as a hex: `accent` when it reads against `surface`, else the green that reads best.
    public static func onHex(accent: String, surface: String) -> String {
        if let c = contrast(accent, surface), c >= minContrast { return accent }
        guard surface.hasPrefix("#") else { return greens[0] }
        return greens.max { (contrast($0, surface) ?? 0) < (contrast($1, surface) ?? 0) } ?? greens[0]
    }

    /// WCAG contrast ratio between two `#RRGGBB` colours; nil when either is not a hex colour.
    public static func contrast(_ a: String, _ b: String) -> Double? {
        guard let la = luminance(a), let lb = luminance(b) else { return nil }
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func luminance(_ hex: String) -> Double? {
        guard hex.count == 7, hex.hasPrefix("#"), let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        func lin(_ c: Int) -> Double {
            let s = Double(c) / 255
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin((v >> 16) & 255) + 0.7152 * lin((v >> 8) & 255) + 0.0722 * lin(v & 255)
    }
}
