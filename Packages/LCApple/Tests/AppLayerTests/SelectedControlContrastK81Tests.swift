@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
@testable import TokenSkins
import Testing
import TestSupport

// K81 (JB, P1, Traveler x Wayfinder build 52): "the button contrast is not acceptable. black on gray does not work. the black font
// needs to be changed to white on gray." The selected Map | List segment on Stations (Near Me) drew BLACK words on a mid-grey fill
// (Settings > Appearance > Palette Monochrome: the palette accent #C9C9C1 moved toward the ink to 3:1 as a shape, then black picked
// because it was the better of the two by ratio, about 6:1). Rule (one, in the token layer, `ThemeTokens.applying`): the words on a
// selected fill derive from the fill by contrast and are never black on a mid-tone: white on a fill darkened until it reads 4.5:1,
// or black only on a light fill (7:1). This matrix covers every theme x scheme x High Contrast x palette; each selected control of
// every template reads its words from `textOnAccent` on `accent` (Near Me toggle and chips, Line tabs and primary actions, skins-only's
// primary action) or `selectedText` on `selectedFill` (skins-only's segmented tabs and capsules).
//
// Failure modes, each with its test:
//  F1 black on a mid-tone palette fill (the defect)             -> noBlackOnMidTone, jbDefectWayfinderMonochromeIsWhiteOnDarkGrey
//  F2 any selected pair under 4.5:1 (scheme, HC, palette)        -> everySelectedPairReads
//  F3 darkening the fill loses its 3:1 shape floor on the ground -> theFillStillReadsAsAShape
//  F4 High Contrast keeps its solid pair (white on black)        -> highContrastKeepsItsPair
//  F5 a theme with its own colours takes no palette              -> everySelectedPairReads (native pairs; Signal Orange keeps JB's KP order)
@Suite("K81: selected-control words read on their fill")
@MainActor
struct SelectedControlContrastK81Tests {
    struct Case: CustomStringConvertible {
        let tag: String
        let tokens: ThemeTokens
        let palette: Bool
        let highContrast: Bool
        var description: String { tag }
    }

    static let palettes: [String?] = [nil, "#E2667A", "#C9A227", "#39B36E", "#C9C9C1"]

    static func cases() -> [Case] {
        var out: [Case] = []
        for entry in TestThemes.entries {
            for scheme in [ColorScheme.light, .dark] {
                for solid in [nil, AppearanceChoice.highContrastPair] {
                    for hex in palettes {
                        let choice = AppearanceChoice(accentHex: hex)
                        let t = entry.theme.drawnTokens(scheme, solid: solid, reduceMotion: false, appearance: choice)
                        let palette = entry.theme.effective(choice).accentHex != nil && solid == nil
                        out.append(Case(tag: "\(entry.theme.id.rawValue)/\(scheme)/\(solid == nil ? "std" : "HC")/\(hex ?? "own")",
                                        tokens: t, palette: palette, highContrast: solid != nil))
                    }
                }
            }
        }
        return out
    }

    static func ratio(_ a: Color, _ b: Color) -> Double { WCAGContrast.ratio(a, b) }
    static func isWhite(_ c: Color) -> Bool { ratio(c, .white) < 1.02 }
    static func isBlack(_ c: Color) -> Bool { ratio(c, .black) < 1.2 }

    /// JB's explicit KP order (2026-10-21): white on Wayfinder's own Signal Orange, 2.87:1, the one exception to 4.5:1.
    static func isSignalOrangeNative(_ c: Case) -> Bool {
        !c.palette && !c.highContrast && ratio(c.tokens.colors.accent, Color(hex: "#FF6A00")) < 1.01
    }

    @Test("F2: every selected pair reads 4.5:1 (textOnAccent on accent; selectedText on selectedFill), Signal Orange keeps KP")
    func everySelectedPairReads() {
        for c in Self.cases() {
            let colors = c.tokens.colors
            let floor = Self.isSignalOrangeNative(c) ? 2.8 : 4.5
            let a = Self.ratio(colors.textOnAccent, colors.accent)
            #expect(a >= floor, "\(c.tag): textOnAccent on accent \(String(format: "%.2f", a)):1")
            let k = SlotContext(tokens: c.tokens, send: { _ in })
            let s = Self.ratio(k.selectedText, k.selectedFill)
            #expect(s >= 4.5, "\(c.tag): selectedText on selectedFill \(String(format: "%.2f", s)):1")
        }
    }

    @Test("F1: with a palette the words on the fill are white, or black only on a light fill (7:1): never black on a mid-tone")
    func noBlackOnMidTone() {
        for c in Self.cases() where c.palette {
            let colors = c.tokens.colors
            if Self.isWhite(colors.textOnAccent) { continue }
            #expect(Self.isBlack(colors.textOnAccent), "\(c.tag): words are white or black")
            let r = Self.ratio(.black, colors.accent)
            #expect(r >= 7, "\(c.tag): black words on a fill that is only \(String(format: "%.2f", r)):1 with black")
        }
    }

    @Test("F3: the (darkened or lightened) fill still reads as a shape, 3:1, on the ground and the surface")
    func theFillStillReadsAsAShape() {
        for c in Self.cases() where c.palette {
            let colors = c.tokens.colors
            #expect(Self.ratio(colors.accent, colors.background) >= 3, "\(c.tag) accent on background")
            #expect(Self.ratio(colors.accent, colors.surface) >= 3, "\(c.tag) accent on surface")
        }
    }

    @Test("F4: High Contrast keeps the solid pair (black words on white, 21:1) whatever the palette")
    func highContrastKeepsItsPair() {
        for c in Self.cases() where c.highContrast {
            #expect(Self.ratio(c.tokens.colors.textOnAccent, c.tokens.colors.accent) >= 21 - 0.01, "\(c.tag)")
        }
    }

    @Test("JB's defect: Wayfinder Day with the Monochrome palette is WHITE on a dark grey, 4.5:1 or better")
    func jbDefectWayfinderMonochromeIsWhiteOnDarkGrey() {
        let wayfinder = TestThemes.theme("wayfinder")
        let t = wayfinder.drawnTokens(.light, solid: nil, reduceMotion: false, appearance: AppearanceChoice(accentHex: "#C9C9C1"))
        #expect(Self.isWhite(t.colors.textOnAccent), "the words on the selected Map segment are white")
        #expect(Self.ratio(t.colors.textOnAccent, t.colors.accent) >= 4.5)
        // Still grey (no hue was added) and not near-black: the selection must read against the paper as a shape too.
        let rgb = t.colors.accent.resolve(in: EnvironmentValues())
        #expect(abs(rgb.red - rgb.green) < 0.02 && abs(rgb.green - rgb.blue) < 0.03, "still the Monochrome grey")
        #expect(Self.ratio(t.colors.accent, t.colors.background) >= 3)
    }
}
