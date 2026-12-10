import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// KS L-1 (J22, a1-night-light.png): the Appearance preview's caption "Sample departures, not live" was drawn in the system's
// `.secondary`, dark grey on Night's black page when the phone is light. The page hands the preview its own secondary text
// role, drawn here on Night's black ground with the system scheme LIGHT (the failing case).

@Suite("KS L-1: the Appearance preview caption reads on the page's ground")
@MainActor
struct AppearanceCaptionKSTests {
    private let look = Look(theme: ThemeRegistry.theme("wayfinder"), template: TemplateRegistry.all[0])

    /// Pixels of the caption band: the bottom 12 pt of a card + caption drawn over `ground`, in the SYSTEM scheme `scheme`.
    /// Pixels in the band brighter than `above` (a caption drawn in a colour that reads on a black page).
    private func captionBand(captionColor: Color?, ground: Color, scheme: ColorScheme, above: Int = 120) throws -> (light: Int, total: Int) {
        let view = AppearanceLookPreview(look: look, captionColor: captionColor)
            .background(ground)
        let png = try #require(GoldenRender.png(view, scheme: scheme))
        let px = try #require(GoldenRender.pixels(png))
        let rows = 24                                   // 12 pt at 2x
        var light = 0, total = 0
        for y in (px.h - rows)..<px.h {
            for x in 0..<px.w {
                let i = (y * px.w + x) * 4
                total += 1
                if Int(px.rgba[i]) > above && Int(px.rgba[i + 1]) > above && Int(px.rgba[i + 2]) > above { light += 1 }
            }
        }
        return (light, total)
    }

    @Test func nightsCaptionIsLightOnBlackWhenThePhoneIsLight() throws {
        let band = try captionBand(captionColor: Color(red: 155 / 255, green: 155 / 255, blue: 147 / 255), ground: .black, scheme: .light)
        #expect(band.light > 20, "the caption (Night's muted #9B9B93) is drawn in the band: \(band.light) light pixels of \(band.total)")
    }

    @Test func dayCaptionIsDarkOnLightWhenThePhoneIsDark() throws {
        let day = Color(red: 0x5B / 255, green: 0x66 / 255, blue: 0x70 / 255)
        let png = try #require(GoldenRender.png(AppearanceLookPreview(look: look, captionColor: day).background(Color(red: 0xED / 255, green: 0xF1 / 255, blue: 0xF4 / 255)), scheme: .dark))
        let px = try #require(GoldenRender.pixels(png))
        var dark = 0
        for y in (px.h - 24)..<px.h {
            for x in 0..<px.w {
                let i = (y * px.w + x) * 4
                if Int(px.rgba[i]) < 120 && Int(px.rgba[i + 1]) < 120 && Int(px.rgba[i + 2]) < 120 { dark += 1 }
            }
        }
        #expect(dark > 20, "Day's muted caption is drawn on the light page: \(dark) dark pixels")
    }

    @Test func noCaptionColourKeepsTheSystemSecondary() throws {
        // The default is unchanged for any other host: on a black ground in a DARK system scheme the system's secondary is light.
        let band = try captionBand(captionColor: nil, ground: .black, scheme: .dark, above: 90)
        #expect(band.light > 20, "the system's own secondary still draws: \(band.light)")
    }
}
