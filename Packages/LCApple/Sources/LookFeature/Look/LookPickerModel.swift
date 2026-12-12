import Presentation
import Application
import Domain
import Application
import CommuterThemes
import Foundation
import Combine

/// Settings › Look (Change 217; JB, 16 Oct: "A PICKER FOR TEMPLATES AND A PICKER FOR THEMES"). Offers what
/// `LookCatalogue` offers (the registries, nothing hard-coded), keeps the choice a built pair, and saves it through
/// `LabsLook` only. Change 295 (JB, 22 Oct): a template, theme or glyph colour choice applies at once: every save reloads
/// `live` (the app passes `LiveLook.shared`), which every screen draws through.
@MainActor
public final class LookPickerModel: ObservableObject {
    public struct TemplateOption: Identifiable, Equatable {
        public let id: TemplateID
        public let name: String
        public let isSelected: Bool
        /// The product that opens it, when the rider doesn't own it yet (nil: it is open).
        public let locked: String?
        /// The VoiceOver label: "Line, template".
        public let spoken: String
    }

    public struct ThemeOption: Identifiable {
        public let id: ThemeID
        public let name: String
        public let appearance: String
        public let isSelected: Bool
        public let locked: String?
        public let theme: Theme
        public var spoken: String {
            LookPickerModel.spoken(CopyKey.lookSpokenTheme.text(.full, ["name": LookPickerModel.name(of: id, .spoken), "appearance": appearanceSpoken]), locked)
        }
        let appearanceSpoken: String
    }

    public let catalogue: LookCatalogue
    private let store: LabsLook
    private let glyphStore: GlyphColourStore
    /// The app's live look, reloaded after every save (nil: nothing draws live, as in tests that only read the picker).
    private let live: LiveLook?
    /// What the rider owns (nil: every look is open).
    public let shop: ShopStore?
    /// This run is a `-themeSafeMode` boot: the saved look is kept but the default look draws.
    public let safeMode: Bool

    @Published public private(set) var template: Template
    @Published public private(set) var theme: Theme
    /// Why the shown pair isn't the saved or picked one (nil: it is).
    @Published public private(set) var fallback: LookFallback?
    /// How glyphs and line badges are coloured (Change 262): the theme's own, or the official ones. Saved apart from the pair.
    @Published public private(set) var glyphColours: GlyphColourMode

    public init(catalogue: LookCatalogue = LookCatalogue(), store: LabsLook, glyphStore: GlyphColourStore, shop: ShopStore?,
                args: DebugLaunch, live: LiveLook? = nil) {
        self.catalogue = catalogue
        self.store = store
        self.glyphStore = glyphStore
        self.live = live
        self.shop = shop
        self.glyphColours = glyphStore.read()
        self.safeMode = args.bool(.themeSafeMode)
        let saved = AppLook.resolve(store.read(), in: catalogue, shop: shop)
        self.template = saved.template
        self.theme = saved.theme
        self.fallback = saved.fallback
    }

    /// The registry's templates in order.
    public var templateOptions: [TemplateOption] {
        catalogue.templates.filter { offers(LookID.template($0.id)) }.map { t in
            TemplateOption(id: t.id, name: Self.name(of: t.id), isSelected: t.id == template.id,
                           locked: locked(LookID.template(t.id)),
                           spoken: Self.spoken(CopyKey.lookSpokenTemplate.text(.full, ["name": Self.name(of: t.id, .spoken)]), locked(LookID.template(t.id))))
        }
    }

    /// The themes built for the chosen template, in registry order.
    public var themeOptions: [ThemeOption] {
        catalogue.themes(for: template.id).filter { offers(LookID.theme($0.id)) }.map { t in
            ThemeOption(id: t.id, name: Self.name(of: t.id), appearance: Self.appearance(of: t).text(.full), isSelected: t.id == theme.id,
                        locked: locked(LookID.theme(t.id)), theme: t, appearanceSpoken: Self.appearance(of: t).text(.spoken))
        }
    }

    /// The pair to draw now, as a `Look` (the preview card).
    public var look: Look { Look(theme: theme, template: template, glyphColours: glyphColours) }

    /// "Line · Convoy".
    public var summary: String { Self.summary(template: template.id, theme: theme.id) }

    /// "Line, Convoy" (VoiceOver).
    public var spokenSummary: String { Self.summary(template: template.id, theme: theme.id, .spoken) }

    /// The one line under the theme list explaining a fallback, or nil.
    public var fallbackLine: String? {
        switch fallback {
        case nil: return nil
        case .savedUnavailable: return CopyKey.lookFallbackSaved.text(.full, ["look": summary])
        case .locked(let t, let h): return CopyKey.shopFallback.text(.full, ["look": Self.summary(template: t, theme: h), "shown": summary])
        case .notBuilt(let asked, let onTemplate, let chosen):
            return CopyKey.lookFallbackNotBuilt.text(.full, ["theme": Self.name(of: asked), "template": Self.name(of: onTemplate), "chosen": Self.name(of: chosen)])
        }
    }

    /// Picks `id`. A theme not built for it moves to the default theme and says so (R329). Unknown ids are
    /// ignored, and so is every pick while the app is locked (the lock rule). Saves both halves, so the stored pair is
    /// always one the picker offered.
    public func choose(template id: TemplateID, locked: Bool = false) {
        guard !locked else { return }
        guard let picked = catalogue.template(id), mayPick(LookID.template(id)) else { return }
        let keep = catalogue.isBuilt(theme.id, for: picked.id) && mayPick(LookID.theme(theme.id))
        let next = keep ? theme : catalogue.defaultTheme(for: picked.id)
        fallback = keep ? nil : .notBuilt(theme: theme.id, template: picked.id, chosen: next.id)
        template = picked
        theme = next
        save()
    }

    /// Picks theme `id` for the chosen template; one not built for it (or unknown), or any pick while locked, is ignored.
    public func choose(theme id: ThemeID, locked: Bool = false) {
        guard !locked, catalogue.isBuilt(id, for: template.id), let picked = catalogue.theme(id), mayPick(LookID.theme(id)) else { return }
        theme = picked
        fallback = nil
        save()
    }

    // MARK: What the rider owns (goal 3)

    /// The shop, while this release sells something (nil: no LC Plus on the page).
    public var sellingShop: ShopStore? { shop?.access.onSale == true ? shop : nil }

    private func offers(_ look: String) -> Bool { shop?.offers(look) ?? true }
    private func mayPick(_ look: String) -> Bool { shop?.isOpen(look) ?? true }
    /// The product that opens `look`, for one that is offered and not open yet; nil never means "may be picked" (`mayPick`).
    private func locked(_ look: String) -> String? {
        guard let shop, !shop.isOpen(look) else { return nil }
        return shop.access.product(for: look)
    }

    nonisolated static func spoken(_ words: String, _ locked: String?) -> String {
        locked == nil ? words : CopyKey.shopSpokenLocked.text(.full, ["name": words])
    }

    /// Buys `product`, then picks the look the rider tapped. The App Store's own sheet asks them first.
    public func buy(_ product: String, then pick: @escaping @MainActor (LookPickerModel) -> Void = { _ in }, locked: Bool) async {
        guard !locked, let shop, await shop.buy(product) else { return }
        pick(self)
    }

    /// What is owned changed: shows the saved pair again, as far as it is open.
    public func reload() {
        let saved = AppLook.resolve(store.read(), in: catalogue, shop: shop)
        (template, theme, fallback) = (saved.template, saved.theme, saved.fallback)
    }

    /// "Opens Traveler, Wayfinder, Grid."
    public var plusLine: String? {
        guard let shop else { return nil }
        let names = catalogue.templates.filter { shop.access.plus.contains(LookID.template($0.id)) }.map { Self.name(of: $0.id) }
            + catalogue.entries.filter { shop.access.plus.contains(LookID.theme($0.theme.id)) }.map { Self.name(of: $0.theme.id) }
        return CopyKey.shopPlusOpens.text(.full, ["looks": names.joined(separator: ", ")])
    }

    /// The buy button's words: with the App Store's price once it is known.
    public var plusButton: String {
        guard let shop, let price = shop.prices[shop.access.plusProduct] else { return CopyKey.shopBuyNoPrice.text() }
        return CopyKey.shopBuy.text(.full, ["price": price])
    }

    public var shopNotice: String? {
        switch shop?.notice {
        case nil: return nil
        case .waiting: return CopyKey.shopWaiting.text()
        case .failed: return CopyKey.shopFailed.text()
        case .nothingToRestore: return CopyKey.shopNothingToRestore.text()
        }
    }

    // MARK: Glyph colours (Change 262)

    public struct GlyphOption: Identifiable, Equatable {
        public let id: GlyphColourMode
        public let name: String
        public let detail: String?
        public let isSelected: Bool
        /// The VoiceOver label: "Theme, glyph colours".
        public let spoken: String
    }

    /// Standard (the default), then Theme (the order of `GlyphColourMode.allCases`).
    public var glyphOptions: [GlyphOption] {
        GlyphColourMode.allCases.map { mode in
            let key: (name: CopyKey, detail: CopyKey) = mode == .theme ? (.lookGlyphTheme, .lookGlyphThemeDetail) : (.lookGlyphStandard, .lookGlyphStandardDetail)
            return GlyphOption(id: mode, name: key.name.text(), detail: key.detail.text(), isSelected: mode == glyphColours,
                               spoken: CopyKey.lookGlyphSpoken.text(.full, ["name": key.name.text(.spoken), "detail": key.detail.text(.spoken)]))
        }
    }

    /// Picks how glyphs are coloured; ignored while the app is locked (the lock rule). Saves only the glyph key: the pair is untouched.
    public func choose(glyphColours mode: GlyphColourMode, locked: Bool = false) {
        guard !locked else { return }
        glyphColours = mode
        glyphStore.write(mode)
        live?.reload()
    }

    private func save() {
        store.write(.init(template: template.id.rawValue, theme: theme.id.rawValue))
        live?.reload()
    }

    // MARK: When the choice applies (Change 295)

    /// The footer's line: a pick applies at once. Nil in a safe-mode run (the pick is saved but this run keeps the default
    /// look; the safe-mode line says so, so "apply at once" would contradict it).
    public var appliesLine: String? { safeMode ? nil : CopyKey.lookAppliesNow.text() }

    // MARK: Words (CommuterCopy; an id with no Copy entry yet reads as its title-cased id, never blank)

    nonisolated public static func name(of id: TemplateID, _ variant: CopyVariant = .full) -> String { name("look.template.", id.rawValue, variant) }
    nonisolated public static func name(of id: ThemeID, _ variant: CopyVariant = .full) -> String { name("look.theme.", id.rawValue, variant) }

    nonisolated public static func summary(template: TemplateID, theme: ThemeID, _ variant: CopyVariant = .full) -> String {
        return CopyKey.lookSummary.text(variant, ["template": name(of: template, variant), "theme": name(of: theme, variant)])
    }

    /// The Settings row's value for what is saved now (the hub reads it each time it appears).
    public static func savedSummary(catalogue: LookCatalogue = LookCatalogue(), store: LabsLook, shop: ShopStore?,
                                    _ variant: CopyVariant = .full) -> String {
        let saved = AppLook.resolve(store.read(), in: catalogue, shop: shop)
        return summary(template: saved.template.id, theme: saved.theme.id, variant)
    }

    static func appearance(of theme: Theme) -> CopyKey {
        if theme.supports == .both { return .lookAppearanceBoth }
        return theme.supports.contains(.dark) ? .lookAppearanceDarkOnly : .lookAppearanceLightOnly
    }

    nonisolated private static func name(_ prefix: String, _ raw: String, _ variant: CopyVariant) -> String {
        if let key = CopyKey(rawValue: prefix + raw) { return key.text(variant) }
        let words = raw.split { $0 == "-" || $0 == "_" || $0 == " " }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let titled = words.joined(separator: " ")
        return titled.isEmpty ? raw : titled
    }
}
