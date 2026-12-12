@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
@testable import TokenSkins
import Foundation
import SwiftUI
import Testing
import TestSupport

// KP (JB 2026-10-21 00:42): "CHANGE BLACK TEXT ON ORANGE TO WHITE TEXT ON ORANGE." Words on Wayfinder's Signal Orange fill (the
// selected Map/List segment, the map callout, "Open departure board", Line's selected tab / primary action, skins-only's primary
// trip action) are white. This supersedes Change 230 (R350) ink-on-orange; JB's explicit order outranks the 4.5:1 target (2.87:1).
@Suite("KP: white text on the orange accent")
@MainActor
struct WhiteOnOrangeKPTests {
    @Test func wayfinderTextOnAccentIsWhite() {
        let c = TestThemes.theme("wayfinder").tokens.colors
        #expect(c.accent == Color(hex: "#FF6A00"))
        #expect(c.textOnAccent == Color(hex: "#FFFFFF"))
    }

    /// skins-only's primary trip action puts `actionText` on `actionFill` (= accent by default): it must follow `textOnAccent`.
    @Test func skinsOnlyPrimaryActionTextIsWhiteOnOrange() {
        let k = SlotContext(tokens: TestThemes.theme("wayfinder").tokens, send: { _ in })
        #expect(k.actionFill == Color(hex: "#FF6A00"))
        #expect(k.actionText == Color(hex: "#FFFFFF"))
    }

    /// Wherever a theme's text-on-accent sits on the orange fill it is white; other themes' fills are untouched.
    @Test(arguments: ["wayfinder", "wireframe", "convoy", "grid"])
    func noThemeDrawsDarkWordsOnOrange(_ id: String) {
        let c = TestThemes.theme(id).tokens.colors
        guard c.accent == Color(hex: "#FF6A00") else { return }
        #expect(c.textOnAccent == Color(hex: "#FFFFFF"), "\(id)")
    }
}
