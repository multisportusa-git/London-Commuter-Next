import Application
import Presentation
import SwiftUI
import TemplateCommuter

// ThemeConvoy (theme H, Change 155; Commuter template Change 219): friendly sticker plates on a light-blue ground. In the
// Line template, Line draws every screen itself from Convoy's tokens (colours, Baloo 2 + Nunito, rounder corners, a
// 2.5 pt stroke). In the Commuter template Convoy is its tokens and role colours over the shared renderers
// (`CommuterRenderers`, target TemplateCommuter): navy board and plates with white words, yellow numerals and primary
// action, sticker outlines and offset shadows from the shape tokens. No renderer of its own: a look the tokens cannot say
// is a per-slot override on the shared skins, not code here. Presentation only: every word comes from the model's
// phrases (F2, F3); High Contrast and a missing font resolve in the Chassis.

extension ThemeID {
    /// Convoy's id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let convoy = ThemeID("convoy")
}

public enum ThemeConvoy {
    /// The layout variants Convoy names (the deck's): the station as a title on the ground, each tab its own capsule,
    /// rounded platform chips, a changed platform on a yellow pill, a cancelled row's time struck through.
    static let variants: CommuterVariants = {
        var v = CommuterVariants()
        v.stationHeader = .titleOnGround
        v.tabs = .capsules
        v.chips = .rounded
        v.platformChangePill = true
        v.strikeCancelledTime = true
        v.cancelledDetailInAlert = true
        v.focusTimePlain = true
        return v
    }()

    @MainActor public static let theme = Theme(
        id: .convoy, light: ConvoyTokens.tokens, dark: ConvoyTokens.night, skins: CommuterRenderers.board(variants: variants), maxDynamicType: .xxxLarge,
        trip: CommuterRenderers.trip(variants: variants), fonts: ConvoyTokens.fonts, keepsOwnColours: true)
}
