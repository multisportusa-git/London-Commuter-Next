@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
@testable import TokenSkins
import Testing
import TestSupport

// K81 (JB, P1, Traveler x Wayfinder build 52): "the button contrast is not acceptable. black on gray does not work." The words on a
// selected fill must read on it in every theme x scheme x High Contrast: `textOnAccent` on `accent` (Near Me toggle and chips, Line
// tabs and primary actions) and `selectedText` on `selectedFill` (the skins' tabs). The colour palettes that caused the defect
// are gone (owner, 11 Dec); the rule that derived their pair, `SelectedControl.pair`, is judged by ContrastFollowupK81Tests F7.
//  F2 any selected pair under 4.5:1 -> everySelectedPairReads    F4 High Contrast keeps its solid pair -> highContrastKeepsItsPair
@Suite("K81: selected-control words read on their fill")
@MainActor
struct SelectedControlContrastK81Tests {
    struct Case: CustomStringConvertible {
        let tag: String
        let tokens: ThemeTokens
        let highContrast: Bool
        var description: String { tag }
    }

    static func cases() -> [Case] {
        var out: [Case] = []
        for entry in TestThemes.entries {
            for scheme in [ColorScheme.light, .dark] {
                for solid in [nil, AppearanceChoice.highContrastPair] {
                    out.append(Case(tag: "\(entry.theme.id.rawValue)/\(scheme)/\(solid == nil ? "std" : "HC")",
                                    tokens: entry.theme.drawnTokens(scheme, solid: solid, reduceMotion: false), highContrast: solid != nil))
                }
            }
        }
        return out
    }

    static func ratio(_ a: Color, _ b: Color) -> Double { WCAGContrast.ratio(a, b) }

    /// JB's explicit KP order (2026-10-21): white on Wayfinder's own Signal Orange, 2.87:1, the one exception to 4.5:1.
    static func isSignalOrangeNative(_ c: Case) -> Bool {
        !c.highContrast && ratio(c.tokens.colors.accent, Color(hex: "#FF6A00")) < 1.01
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

    @Test("F4: High Contrast keeps the solid pair (black words on white, 21:1) ")
    func highContrastKeepsItsPair() {
        for c in Self.cases() where c.highContrast {
            #expect(Self.ratio(c.tokens.colors.textOnAccent, c.tokens.colors.accent) >= 21 - 0.01, "\(c.tag)")
        }
    }
}
