import SwiftUI

// LC Next (PREP watch rehearsal, 10 Dec): the hex colour helper the Watch and complication views need, cross-platform.
// v4 compiled AppFeature's ColorHex.swift into the Watch targets; Presentation's public `Color(hex:)` cannot be used on
// the Watch because Presentation imports UIKit. A distinct label avoids an ambiguous overload in modules that import
// both. Finding: three hex parsers now exist (Presentation, AppFeature, here); converging them is a separate change.
extension Color {
    /// "#RRGGBB" or "RRGGBB"; magenta on bad input (v4 ColorHex behaviour).
    public init(brandHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: .alphanumerics.inverted)
        guard cleaned.count == 6, let v = UInt64(cleaned, radix: 16) else {
            self.init(.sRGB, red: 1, green: 0, blue: 1, opacity: 1)
            return
        }
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}
