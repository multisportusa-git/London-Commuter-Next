import Presentation
import Application
import SwiftUI
import TemplateCommuter

// ThemeObsidian (Group B theme G; docs/design/group-b/obsidian.md): dark command. Gunmetal chamfered slabs and signal red,
// Saira Condensed throughout. Dark only. In every template Obsidian is its tokens and role colours over the shared
// renderers (`CommuterRenderers`, target TemplateCommuter) and Line/Traveler's own token-driven screens: no renderer of its
// own. Presentation only: every word comes from the model's phrases (F2, F3).

extension ThemeID {
    /// Obsidian's id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let obsidian = ThemeID("obsidian")
}

public enum ThemeObsidian {
    /// The fonts the theme ships (ADR-026): Saira Condensed Medium, SemiBold and Bold (SIL OFL 1.1).
    @MainActor public static let fonts: [ThemeFont] = ObsidianTokens.faces.map { ThemeFont($0.postScriptName, file: $0.file, in: .module) }

    /// The layout variants Obsidian names: a cancelled row's time struck through and its reason in the alert colour (sheet 4:
    /// "cancelled boardAlert with the time struck through"); the station on a slab plate and segmented tabs stay Wayfinder's.
    static let variants: CommuterVariants = {
        var v = CommuterVariants()
        v.strikeCancelledTime = true
        v.cancelledDetailInAlert = true
        return v
    }()

    @MainActor public static let theme = Theme(
        id: .obsidian, tokens: ObsidianTokens.tokens, skins: CommuterRenderers.board(variants: variants),
        maxDynamicType: .xxxLarge, trip: CommuterRenderers.trip(variants: variants), appearance: .dark, fonts: fonts,
        maxDynamicTypeInTemplates: ObsidianTokens.maxDynamicTypeInTemplates, keepsOwnColours: true)
}
