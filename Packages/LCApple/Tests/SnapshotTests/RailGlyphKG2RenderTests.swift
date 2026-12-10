import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// KG2: NearMeGlyphs drawn (the pixels behind RailGlyphKG2Tests' plan). Standard draws each Underground line in its own colour (District
// green at Whitechapel, not Tube red) and never a letter; the muted looks (Theme colours, High Contrast) draw ONE rail plate for a place
// served by two or more of Elizabeth / Overground / National Rail. Plates are counted by their ink (frame, glyph, letters): three plates are three times one plate, one merged plate is one plate and its letters.

@Suite("KG2: rail glyphs drawn")
@MainActor
struct RailGlyphKG2RenderTests {
    private let wayfinder = ThemeRegistry.theme("wayfinder")

    private let district = (r: 0x00, g: 0x78, b: 0x2A)
    private let tubeRed = (r: 0xDC, g: 0x24, b: 0x1F)

    private func hex(_ c: (r: Int, g: Int, b: Int)) -> Color {
        Color(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }

    /// Tube lines in their own colour (District green), the tube mode red, every other mode black.
    private var source: ChassisLineColour {
        let green = hex(district), red = hex(tubeRed)
        return { line, mode in
            switch mode {
            case .tube: line?.name == "District" ? green : red
            default: Color.black
            }
        }
    }

    private func png(_ glyphs: [StationGlyph], tubeLines: [String] = [], look: GlyphColourMode = .standard,
                     variant: GoldenVariant = .normal, scheme: ColorScheme = .light, theme: Theme? = nil) -> Data? {
        let theme = theme ?? wayfinder
        let view = NearMeGlyphs(glyphs: glyphs, tubeLines: tubeLines, tokens: theme.tokens)
            .padding(8)
            .background(scheme == .dark ? Color.black : Color.white)
            .environment(\.chassisGlyphColours, look)
            .chassisLineColour(source)
            .environment(\.theme, theme)
        return GoldenRender.png(view, variant: variant, scheme: scheme)
    }

    private func count(_ data: Data?, _ match: (UInt8, UInt8, UInt8) -> Bool) throws -> Int {
        let px = try #require(data.flatMap(GoldenRender.pixels))
        return PixelScan.count(px.rgba) { r, g, b, a in a > 200 && match(r, g, b) }
    }

    private func isDistrictGreen(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool {
        abs(Int(r) - district.r) < 25 && abs(Int(g) - district.g) < 25 && abs(Int(b) - district.b) < 25
    }
    private func isTubeRed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool {
        abs(Int(r) - tubeRed.r) < 25 && abs(Int(g) - tubeRed.g) < 25 && abs(Int(b) - tubeRed.b) < 25
    }
    /// Ink on the white plate, whatever the look's own text colour is (dark enough to be frame or glyph, not the white fill).
    private func isDark(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { Int(r) + Int(g) + Int(b) < 300 }

    // MARK: line colour (Standard)

    @Test func districtAtWhitechapelIsFramedGreenNotTubeRedInStandard() throws {
        let data = png([.tube], tubeLines: ["District"])
        #expect(try count(data, isDistrictGreen) > 40, "the District plate has no green frame")
        #expect(try count(data, isTubeRed) == 0, "the District plate still has the Tube red frame")
    }

    @Test func aTubeStationWithNoKnownLineStillDrawsTheModeColour() throws {
        let data = png([.tube])
        #expect(try count(data, isTubeRed) > 40)
        #expect(try count(data, isDistrictGreen) == 0)
    }

    // MARK: D in the muted looks

    private let rail: [StationGlyph] = [.elizabethLine, .overground, .nationalRail]

    /// One plain plate's ink (frame and glyph), the yardstick: the merged plate is that plus the letters, well under two plates' worth,
    /// where three separate plates are three times it.
    private func assertOneFrameWithLetters(look: GlyphColourMode, variant: GoldenVariant, _ tag: String) throws {
        let one = try count(png([.nationalRail], look: look, variant: variant), isDark)
        let merged = try count(png(rail, look: look, variant: variant), isDark)
        #expect(one > 40, "\(tag): the plain plate drew no ink")
        #expect(merged > one + one / 20, "\(tag): no letters on the merged plate (\(merged) vs one plain plate \(one))")
        #expect(merged < one * 2, "\(tag): still more than one frame (\(merged) vs one plain plate \(one))")
    }

    @Test func threeRailServicesAreOneFrameWithLettersInThemeColours() throws {
        try assertOneFrameWithLetters(look: .theme, variant: .normal, "theme colours light")
    }

    @Test func threeRailServicesAreOneFrameWithLettersInHighContrast() throws {
        try assertOneFrameWithLetters(look: .standard, variant: .highContrast, "high contrast")
    }

    @Test func charltonsSingleRailServiceHasNoLetterInTheMutedLooks() throws {
        // A plain plate is the same ink muted as in Standard: a letter would add to it.
        let standard = try count(png([.nationalRail]), isDark)
        let muted = try count(png([.nationalRail], look: .theme), isDark)
        #expect(abs(muted - standard) <= max(12, standard / 10), "a lone rail plate changed when muted (\(muted) vs \(standard))")
        let withBus = try count(png([.nationalRail, .bus], look: .theme), isDark)
        let busAlone = try count(png([.bus], look: .theme), isDark)
        #expect(abs(withBus - muted - busAlone) <= max(12, muted / 10), "Charlton's rail plate gained a letter next to its bus plate")
    }

    // MARK: Standard: no letters

    @Test func standardRailPlatesAreThreePlainPlates() throws {
        let one = try count(png([.nationalRail]), isDark)
        let three = try count(png(rail), isDark)
        #expect(abs(three - 3 * one) <= max(12, one / 10), "Standard plates are not three plain plates (\(three) vs 3 x \(one))")
    }

    // MARK: review of #441: the plate cap, drawn

    /// P2-2: a hub's three Underground lines plus Elizabeth and Overground used to draw five plates in Standard. The tube plates give way
    /// so no more than four are drawn: two tube plates (Tube red each), not three.
    @Test func standardDrawsAtMostFourPlatesAtAHubOfThreeTubeLines() throws {
        let one = try count(png([.tube], tubeLines: ["Central"]), isTubeRed)
        let hub = try count(png([.tube, .elizabethLine, .overground], tubeLines: ["Central", "Northern", "Victoria"]), isTubeRed)
        #expect(one > 40, "the plain tube plate drew no red")
        #expect(hub <= one * 2 + one / 5, "more than two tube plates beside Elizabeth and Overground (\(hub) red vs one plate \(one))")
        #expect(hub >= one * 2 - one / 5, "fewer than two tube plates (\(hub) red vs one plate \(one))")
    }

    // MARK: review of #441: a dark theme, the full rail set

    /// P2-3: Convoy in dark mode: the District frame is still green, and the merged plate of a hub (all three rail services, the
    /// letters worked out before any cap) is still one frame with its letters.
    @Test func convoyDarkDrawsDistrictGreenAndOneMergedPlateWithLetters() throws {
        let convoy = ThemeRegistry.theme("convoy")
        let district = png([.tube], tubeLines: ["District"], scheme: .dark, theme: convoy)
        #expect(try count(district, isDistrictGreen) > 40, "dark: the District plate has no green frame")
        #expect(try count(district, isTubeRed) == 0, "dark: the District plate has the Tube red frame")
        let one = try count(png([.nationalRail], look: .theme, scheme: .dark, theme: convoy), isDark)
        let hub = try count(png([.tube, .elizabethLine, .overground, .nationalRail], tubeLines: ["Central"], look: .theme, scheme: .dark, theme: convoy), isDark)
        let tubeAlone = try count(png([.tube], look: .theme, scheme: .dark, theme: convoy), isDark)
        let merged = hub - tubeAlone
        #expect(merged > one + one / 20, "dark: no letters on the merged plate (\(merged) vs one plain plate \(one))")
        #expect(merged < one * 2, "dark: more than one rail frame (\(merged) vs one plain plate \(one))")
    }
}
