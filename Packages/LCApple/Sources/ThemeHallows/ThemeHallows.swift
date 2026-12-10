import Presentation
import Application
import SwiftUI
import TemplateCommuter

// ThemeHallows (Group B theme BF; docs/design/group-b/hallows.md): midnight purple with a glowing pumpkin orange, Creepster
// display over Nunito. Dark only. In every template Hallows is its tokens and role colours over the shared renderers
// (`CommuterRenderers`, target TemplateCommuter) and Line/Traveler's own token-driven screens: no renderer of its own.
// Presentation only: every word comes from the model's phrases (F2, F3).

extension ThemeID {
    /// Hallows' id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let hallows = ThemeID("hallows")
}

public enum ThemeHallows {
    /// The fonts the theme ships (ADR-026): Creepster, and Nunito SemiBold, Bold and ExtraBold (SIL OFL 1.1).
    @MainActor public static let fonts: [ThemeFont] = HallowsTokens.faces.map { ThemeFont($0.postScriptName, file: $0.file, in: .module) }

    /// The layout variants Hallows names: a cancelled row's time struck through and its reason in the alert colour (sheet 1
    /// `boardAlert`: "cancelled, struck time"); the station card and tabs stay Wayfinder's.
    static let variants: CommuterVariants = {
        var v = CommuterVariants()
        v.strikeCancelledTime = true
        v.cancelledDetailInAlert = true
        return v
    }()

    @MainActor public static let theme = Theme(
        id: .hallows, tokens: HallowsTokens.tokens, skins: CommuterRenderers.board(variants: variants),
        maxDynamicType: .xxxLarge, trip: CommuterRenderers.trip(variants: variants), appearance: .dark, fonts: fonts,
        maxDynamicTypeInTemplates: HallowsTokens.maxDynamicTypeInTemplates, keepsOwnColours: true)
}
