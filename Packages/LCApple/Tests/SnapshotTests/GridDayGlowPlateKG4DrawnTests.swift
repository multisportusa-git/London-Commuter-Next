import AppKit
@testable import Domain
@testable import Presentation
@testable import Application
@testable import TestSupport
import CommuterThemes
import SwiftUI
import Testing
@testable import TemplateLine
@testable import ThemeGrid

// KG4 drawn: Line x Grid Day draws a rail time and a heading on a glowing white plate (JB 21 Oct KD-3, J3 retest 22 Oct: the
// trip screen was flat by day). Counted on the real pixels: pure white only comes from the plate (ground #DCE1E9, words dark).
// Unit side: GridDayGlowPlateKG4Tests.

@MainActor
enum KG4Drawn {
    static func whites(_ tokens: ThemeTokens, heading: Bool, name: String) throws -> Int {
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        let palette = LinePalette(ctx)
        let content: AnyView = heading
            ? AnyView(Text("North Greenwich").lineDisplay(palette).foregroundStyle(palette.ink))
            : AnyView(LineRailTime(text: "05:18", label: "LEAVE", palette: palette, color: palette.ink, ctx: ctx))
        let view = content.padding(24).frame(width: 390).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(tokens.colors.background)
        let img = try C149.hosted(view, appearance: .aqua, name: name)
        return KDDrawn.count(img) { $0.0 > 250 && $0.1 > 250 && $0.2 > 250 }
    }
}

@Suite("KG4 drawn: Grid Day's glow plate in Line")
@MainActor
struct GridDayGlowPlateKG4DrawnTests {
    @Test func aRailTimeSitsOnAWhitePlateByDay() throws {
        let plated = try KG4Drawn.whites(GridTokens.day, heading: false, name: "kg4-time-day")
        var bare = GridTokens.day
        bare.type.numerals.effect = nil
        let flat = try KG4Drawn.whites(bare, heading: false, name: "kg4-time-flat")
        #expect(plated > 400, "the plate behind the time (\(plated) white px)")
        #expect(flat == 0, "no plate, no white (\(flat) px)")
    }

    @Test func aHeadingSitsOnAWhitePlateByDay() throws {
        let plated = try KG4Drawn.whites(GridTokens.day, heading: true, name: "kg4-title-day")
        var bare = GridTokens.day
        bare.type.display.effect = nil
        let flat = try KG4Drawn.whites(bare, heading: true, name: "kg4-title-flat")
        #expect(plated > 2000, "the plate behind the heading (\(plated) white px)")
        #expect(flat == 0, "no plate, no white (\(flat) px)")
    }

    @Test func highContrastDrawsNoPlate() throws {
        let solid = GridTokens.day.resolved(SolidContrast(foreground: .black, background: Color(hex: "#DCE1E9")))
        #expect(try KG4Drawn.whites(solid, heading: false, name: "kg4-time-hc") == 0)
    }
}
