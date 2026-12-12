import Foundation

/// WCAG contrast, on hex colours ("#RRGGBB"). A colour that cannot be read is never trusted.
public enum ColorContrast: Sendable {
    private static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    private static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    /// 1...21; 1 when either colour cannot be read.
    public static func ratio(_ a: String, _ b: String) -> Double {
        guard let ca = rgb(a), let cb = rgb(b) else { return 1 }
        let la = luminance(ca), lb = luminance(cb)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `hex` when it reads at `minimum`:1 against `background`, else `fallback`.
    public static func readable(_ hex: String, on background: String, fallback: String, minimum: Double) -> String {
        ratio(hex, background) >= minimum ? hex : fallback
    }
}
