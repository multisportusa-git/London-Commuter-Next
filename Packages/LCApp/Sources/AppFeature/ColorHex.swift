import Presentation
import Application
import Domain
import SwiftUI

// Hex → Color helper so theme tokens can be declared with the exact
// values from the Design canvas (Logo.dc.html / Settings.dc.html).

extension Color {
    /// Create a Color from a hex string like "#FF6A00" or "FF6A00".
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)

        let r, g, b: Double
        switch cleaned.count {
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
        default:
            // Fail loud-ish in dev: render magenta rather than crash.
            r = 1; g = 0; b = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    /// Same parsing as `init(hex:)`, returned as raw 0…1 components
    /// rather than a Color — for luminance math (TransitPalette), which
    /// needs the numbers, not a renderable value. Magenta (1,0,1) on bad
    /// input, matching `init(hex:)`'s own fail-loud-ish behaviour.
    static func rgbComponents(hex: String) -> (Double, Double, Double) {
        let cleaned = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        guard cleaned.count == 6 else { return (1, 0, 1) }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }
}

extension Color {
    /// "#RRGGBB" of this colour (sRGB), for contrast checks; nil when the colour cannot be converted (never a
    /// made-up black).
    var hexString: String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a),
              r.isFinite, g.isFinite, b.isFinite else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
