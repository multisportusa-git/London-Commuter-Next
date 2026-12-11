import Presentation
import Domain
import Application
import CommuterThemes

/// The look the app starts in (ADR-032): the template AND theme saved in `labs.look.v1` (read through CommuterData's
/// `LabsLook`), resolved by `LookCatalogue` to a built pair (Change 217: Settings › Look writes both). Change 295:
/// `LiveLook` works it out again after every save, and the app's window and the overlay window both draw through that
/// one live value, so they can never differ and a pick applies at once.
///
/// Order: `-themeSafeMode` → the default look, whatever is stored (AR10); the saved pair, resolved; then, in DEBUG, `-theme <id>` and
/// `-template <id>` each replace their half as given (QA may draw a pair that isn't built yet; unknown → the
/// registries' fallbacks). Unknown, unreadable or unbuilt saved values fall back, never trap.
@MainActor
public enum AppLook {
    /// The look for these launch arguments and this store (tests pass their own).
    public static func make(args: DebugLaunch, store: LabsLook, glyphStore: GlyphColourStore, shop: ShopStore?,
                            templates: [Template] = TemplateRegistry.all,
                            entries: [ThemeEntry] = ThemeRegistry.entries) -> Look {
        if args.bool(.themeSafeMode) {
            return Look(theme: ThemeRegistry.launch(args), template: TemplateRegistry.launch(args, stored: nil, available: templates))
        }
        // Change 262: the glyph colour choice (Theme unless the rider picked Standard) rides on the look; safe mode is the default look.
        let glyphColours = glyphStore.read()
        let saved = resolve(store.read(), in: LookCatalogue(templates: templates, entries: entries), shop: shop)
        var theme = saved.theme
        var template = saved.template
        #if DEBUG
        if let id = args.string(.theme) { theme = ThemeRegistry.theme(id) }
        if let id = args.string(.template) { template = TemplateRegistry.template(id, in: templates) }
        #endif
        return Look(theme: theme, template: template, glyphColours: glyphColours)
    }

    /// The built pair for what `labs.look.v1` holds: absent → the defaults; unreadable → the defaults, saying so (R328);
    /// a value → `LookCatalogue.resolve` (R326, R327). A half the rider doesn't own (refunded) draws the free one and says so;
    /// what is saved stays, so owning it again brings it back. `shop` nil: every look is open (tests of the looks alone).
    public static func resolve(_ read: LabsLook.Read, in catalogue: LookCatalogue, shop: ShopStore?) -> LookResolution {
        let saved = resolve(read, in: catalogue)
        guard let shop else { return saved }
        let template = shop.draws(LookID.template(saved.template.id)) ? saved.template : catalogue.defaultTemplate
        let keeps = shop.draws(LookID.theme(saved.theme.id)) && catalogue.isBuilt(saved.theme.id, for: template.id)
        let theme = keeps ? saved.theme : catalogue.defaultTheme(for: template.id)
        guard template.id != saved.template.id || theme.id != saved.theme.id else { return saved }
        return LookResolution(template: template, theme: theme, fallback: .locked(template: saved.template.id, theme: saved.theme.id))
    }

    private static func resolve(_ read: LabsLook.Read, in catalogue: LookCatalogue) -> LookResolution {
        switch read {
        case .absent:
            return catalogue.resolve(template: nil, theme: nil)
        case .unreadable:
            let defaults = catalogue.resolve(template: nil, theme: nil)
            return LookResolution(template: defaults.template, theme: defaults.theme, fallback: .savedUnavailable)
        case .value(let choice):
            return catalogue.resolve(template: choice.template, theme: choice.theme)
        }
    }
}

/// A look's name in `LookAccess`.
public enum LookID {
    public static func template(_ id: TemplateID) -> String { "template." + id.rawValue }
    public static func theme(_ id: ThemeID) -> String { "theme." + id.rawValue }
}
