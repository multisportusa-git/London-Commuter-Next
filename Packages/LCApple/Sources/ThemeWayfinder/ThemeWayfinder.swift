import Application
import Presentation
import SwiftUI
import TemplateCommuter

// ThemeWayfinder (theme A): the board "as if you were standing under it" (r2 p.8, r3 s12): paper and night plates, the
// amber LED mirror of the board, then tap through to the platform indicator. Since the P5 refactor (Change 218) the
// Commuter screens are the Commuter template's token-driven renderers (`CommuterRenderers`, target TemplateCommuter):
// this theme is its tokens (`WayfinderTokens`) and nothing else. Presentation only: every word comes from the model's
// phrases (F2, F3).

extension ThemeID {
    /// Wayfinder's id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let wayfinder = ThemeID("wayfinder")
}

public enum ThemeWayfinder {
    @MainActor public static let theme = Theme(
        id: .wayfinder, light: WayfinderTokens.tokens, dark: WayfinderTokens.night, skins: skins, maxDynamicType: .xxxLarge, trip: tripSkins)

    @MainActor static var skins: BoardSkins { CommuterRenderers.board }
    @MainActor static var tripSkins: TripSkins { CommuterRenderers.trip }
}
