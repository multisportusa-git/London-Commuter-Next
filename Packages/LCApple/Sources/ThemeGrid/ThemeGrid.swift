import Presentation
import Application
import SwiftUI
import TemplateCommuter

// ThemeGrid (spec 10.2 J, Volume 3 p.12, presentation briefs P3 and P6, Changes 156 and 220): the F1 pit-wall look. A
// charcoal panel wall with light seams, Michroma's wide neon-outline headings and numerals, Titillium Web body, rounded
// buttons in F1 red. Dark only. Line draws its screens from the tokens (TemplateLine); in the Commuter template Grid is
// its tokens and role colours over the shared renderers (`CommuterRenderers`, target TemplateCommuter), plus one
// per-slot override (`GridCommuter`): no renderer of its own. Presentation only: every word comes from the model's
// phrases (F2, F3).

extension ThemeID {
    /// Grid's id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let grid = ThemeID("grid")
}

public enum ThemeGrid {
    /// The fonts the theme ships (ADR-026). Michroma is very wide: it is drawn only up to `maxDynamicTypeInTemplates`;
    /// above that Grid's Michroma roles take its narrow Titillium Web (`largeTextFamily`, Change 248), so nothing overlaps.
    @MainActor public static let fonts: [ThemeFont] = GridTokens.faces.map { ThemeFont($0.postScriptName, file: $0.file, in: .module) }

    /// The layout variants Grid names (the deck's, group-a/commuter-grid.md): the station as a Michroma title on the ground,
    /// each tab its own capsule (the selected one F1 Red), a cancelled row's time struck through and its reason in the alert
    /// colour. No platform-change pill: the shared pill draws the primary action's white label on `boardStatus`, which is
    /// amber here (1.8:1), so a changed platform stays the accent-pink word (4.86:1) of the shared renderer.
    static let variants: CommuterVariants = {
        var v = CommuterVariants()
        v.stationHeader = .titleOnGround
        v.tabs = .capsules
        v.strikeCancelledTime = true
        v.cancelledDetailInAlert = true
        return v
    }()

    /// Day and Night (KD-4, JB 21 Oct: Grid on Auto): Night is the original Grid and stays its own form (previews, the Look
    /// swatch and goldens); Day is the daylight neon (KD-3b).
    @MainActor public static let theme = Theme(
        id: .grid, light: GridTokens.day, dark: GridTokens.tokens, skins: CommuterRenderers.board(variants: variants),
        maxDynamicType: .xxxLarge, trip: GridCommuter.trip, fonts: fonts,
        maxDynamicTypeInTemplates: GridTokens.maxDynamicTypeInTemplates, primary: .dark, keepsOwnColours: true)
}

/// The one thing Grid's tokens cannot say in the Commuter template (group-a/commuter-grid.md 2, items 3 and 13): Michroma
/// is for short, known lines (the screen's name, a time, the next stop's name), and the trip's instructions and the
/// destination the vehicle shows are sentences or names that change with the data, so those two slots are drawn with the
/// `title` role in Titillium Web Bold at the same size (a per-slot override that wraps the shared skin, as the template
/// documents; no view of its own).
enum GridCommuter {
    /// A sentence: Titillium Web bold at Michroma `title`'s own size (subheadline).
    static let sentence = TypeRole(.custom(GridTokens.titilliumBold, fallback: .default), .bold, .subheadline)

    /// `skin` with its `title` role replaced by the sentence role.
    static func sentences(_ skin: @escaping TripSkins.Skin<TripScreenModel>) -> TripSkins.Skin<TripScreenModel> {
        { m, c in
            var tokens = c.tokens
            tokens.type.title = sentence
            return skin(m, SlotContext(tokens: tokens, send: c.send))
        }
    }

    @MainActor static var trip: TripSkins {
        var skins = CommuterRenderers.trip(variants: ThemeGrid.variants)
        skins.tripNow = sentences(skins.tripNow)
        skins.tripVehicle = sentences(skins.tripVehicle)
        return skins
    }
}
