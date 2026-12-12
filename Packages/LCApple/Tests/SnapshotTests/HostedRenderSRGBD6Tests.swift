@testable import TestSupport
import AppKit
import Foundation
import SwiftUI
import Testing

// D6 (K38, 20 Oct). The NSHostingView renders read back by LightContrastR94Tests, WayfinderTripTests, GridThemeTests and
// DarkGroundChange149Tests took the colours of the Mac's main display profile: after the display layout changed at
// 15:46 a #FF6A00 mark read #EC6833 and 29 contrast checks failed on every commit. `C149.hosted` now pins the window
// and the read-back to sRGB, so a flat sRGB fill reads back as itself whatever display the runner has.

@MainActor
@Suite("D6: a hosted render reads back in sRGB, not in the display's profile")
struct HostedRenderSRGBD6Tests {
    private func flat(_ r: Int, _ g: Int, _ b: Int) -> some View {
        Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

    private func expectPixel(_ img: C149.Image, is want: (Int, Int, Int), _ label: String) {
        let got = img.rgb(img.w / 2, img.h / 2)
        #expect(abs(got.0 - Double(want.0)) <= 2 && abs(got.1 - Double(want.1)) <= 2 && abs(got.2 - Double(want.2)) <= 2,
                "\(label): read \(got), wanted \(want)")
    }

    @Test(arguments: [false, true])
    func theAccentOrangeReadsBackAsItself(dark: Bool) throws {
        let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
        let img = try C149.hosted(flat(0xFF, 0x6A, 0x00), appearance: appearance, name: "d6-accent-\(appearance.rawValue)")
        expectPixel(img, is: (0xFF, 0x6A, 0x00), "accent \(appearance.rawValue)")
    }

    @Test(arguments: [false, true])
    func theLiveGreenAndWhiteGroundReadBackAsThemselves(dark: Bool) throws {
        let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
        expectPixel(try C149.hosted(flat(0x1E, 0x9E, 0x5A), appearance: appearance, name: "d6-live-\(appearance.rawValue)"),
                    is: (0x1E, 0x9E, 0x5A), "live \(appearance.rawValue)")
        expectPixel(try C149.hosted(flat(0xFF, 0xFF, 0xFF), appearance: appearance, name: "d6-white-\(appearance.rawValue)"),
                    is: (0xFF, 0xFF, 0xFF), "white \(appearance.rawValue)")
    }
}
