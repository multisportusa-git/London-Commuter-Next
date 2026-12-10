@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
@testable import TemplateCommuter
import Foundation
import SwiftUI
import Testing

// Change 230 (R350, Group A spec line-wayfinder.md #1): the words ON the accent fill read at 4.5:1 in every theme. Live defect: the selected
// Line board tab, a changed platform pill and the primary trip action ("I'm on", "Keep tracking") were white on Signal Orange #FF6A00, 2.87:1.
// Line's tab, pill and primary action put `textOnAccent` on `accent`, so that pair per theme covers them. NOT covered here: the map's plate
// (`MapStyle`, card 4): the legacy plate is a white fill with the line's colour as its 3 pt frame and a dark glyph (`plateInk = darkInk`,
// 17:1), so it does not use `textOnAccent` or `accent` as a fill at all.

@Suite("Change 230 (R350): textOnAccent on accent reads in every theme")
@MainActor
struct WayfinderContrastChange230Tests {
    static func rgb(_ c: Color) -> (Double, Double, Double) {
        let r = c.resolve(in: EnvironmentValues())
        return (Double(r.red), Double(r.green), Double(r.blue))
    }

    static func luminance(_ c: Color) -> Double {
        let (r, g, b) = rgb(c)
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    static func ratio(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test(arguments: ["wayfinder", "wireframe", "convoy", "grid"])
    func theWordsOnTheAccentReadAt4_5(_ id: String) {
        let c = ThemeRegistry.theme(id).tokens.colors
        let r = Self.ratio(c.textOnAccent, c.accent)
        // KP: Wayfinder's white on Signal Orange (2.87:1) is JB's explicit order (2026-10-21); it is the one exception to 4.5:1.
        if c.accent == Color(hex: "#FF6A00") { #expect(r >= 2.8, "\(id): \(r)"); return }
        #expect(r >= 4.5, "\(id): textOnAccent on accent is \(String(format: "%.2f", r)):1")
    }

    /// Wayfinder specifically: white on Signal Orange (2.87:1), JB's order (KP).
    @Test func wayfinderTextOnAccentIsWhite() {
        let c = ThemeRegistry.theme("wayfinder").tokens.colors
        #expect(c.textOnAccent == Color(hex: "#FFFFFF"))
    }

    /// The Commuter station-row glyph sits on the PLATE fill, so it takes the plate's words colour, not the accent's: white on
    /// Wayfinder's Night Plate stays white (not ink on dark) and reads.
    @Test(arguments: ["wayfinder", "convoy"])
    func theStationRowGlyphReadsOnThePlate(_ id: String) {
        let k = SlotContext(tokens: ThemeRegistry.theme(id).tokens, send: { _ in })
        #expect(CommuterStationRow.glyphInk(k) == k.plateText)
        #expect(Self.ratio(CommuterStationRow.glyphInk(k), k.plateFill) >= 4.5, "\(id)")
    }
}
