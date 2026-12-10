@testable import TestSupport
@testable import Domain
@testable import Presentation
@testable import Application
import Foundation
import SwiftUI
import Testing

// #426 review L1: the Re-centre pill's last-resort ink was white or the near-black #14171C. For a fill of luminance about 0.18 to
// 0.21 neither reaches 4.5:1 (the near-black gives 3.97:1 at 0.18); pure black or white always does (4.58 at worst).

@Suite("P2-M-1 L1: the fallback ink reaches 4.5:1 on any fill")
struct P2M1FallbackInkTests {
    @Test func everyGreyAndTintReadsAt4Point5() {
        var worst = (ratio: 99.0, label: "")
        for v in stride(from: 0, through: 255, by: 1) {
            for tint in [(0, 0, 0), (12, 0, 0), (0, 12, 0), (0, 0, 12), (-12, -12, 12)] {
                func c(_ d: Int) -> Double { Double(min(255, max(0, v + d))) / 255 }
                let fill = Color(.sRGB, red: c(tint.0), green: c(tint.1), blue: c(tint.2))
                let r = CommuterContrast.ratio(MapStyle.readableInk(on: fill), fill)
                if r < worst.ratio { worst = (r, "grey \(v) tint \(tint)") }
            }
        }
        #expect(worst.ratio >= 4.5, "worst fill \(worst.label): \(String(format: "%.2f", worst.ratio)):1")
    }
}
