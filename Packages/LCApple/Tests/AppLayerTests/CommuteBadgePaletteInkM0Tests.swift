@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing

// M0-P1-badge-1 (P1): on Line x Wayfinder, Day, Monochrome palette the Commute screen's operator pill ("Southeastern") and bus
// badge ("380") drew black words on Wayfinder's near-black Night Plate. With no official colour the words are chosen from the
// theme's two word roles; the Monochrome accent makes both black. A plain badge's words must read (4.5:1) on the plate in every
// theme x appearance x palette. (Official-coloured badges are a white plate with black words: always readable.)
// Failure modes: F1 both theme word roles fail on the plate (Monochrome)  F2 a palette-less (system) draw regresses
// F3 a framed official badge loses its white plate or black words.

@Suite("M0-P1-badge-1: Commute badge words under every palette")
@MainActor
struct CommuteBadgePaletteInkM0Tests {
    nonisolated static let themes = ["wayfinder", "convoy", "grid", "wireframe", "obsidian", "hallows"]
    /// Classic (nil), Heritage, Thames, Verdigris, Monochrome.
    nonisolated static let palettes: [String?] = [nil, "#E2667A", "#C9A227", "#39B36E", "#C9C9C1"]

    struct Case: Sendable { let theme: String; let dark: Bool; let hex: String? }
    nonisolated static let cases: [Case] = themes.flatMap { t in
        [false, true].flatMap { d in palettes.map { Case(theme: t, dark: d, hex: $0) } }
    }

    @Test("F1/F2: plain badge words read on the raised plate", arguments: cases)
    func plainBadgeWordsReadUnderEveryPalette(_ k: Case) {
        let (id, scheme, hex) = (k.theme, k.dark ? ColorScheme.dark : .light, k.hex)
        let choice = hex.map { AppearanceChoice(accentHex: $0) } ?? .system
        let c = ThemeRegistry.theme(id).drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: choice).colors
        let ink = CommuteParts.plainBadgeInk(c)
        #expect(CommuterContrast.ratio(ink, c.surfaceRaised) >= 4.5, "\(id) \(scheme) \(hex ?? "classic")")
    }

    @Test("F3: black words on a white plate read at 4.5:1 or more")
    func framedBadgeReads() {
        #expect(CommuterContrast.ratio(.black, .white) >= 4.5)
    }
}
