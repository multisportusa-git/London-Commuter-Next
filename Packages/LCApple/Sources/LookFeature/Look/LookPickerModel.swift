import Presentation
import Application
import Domain
import Application
import CommuterThemes
import Foundation

/// Settings › Look (Change 217; JB, 16 Oct: "A PICKER FOR TEMPLATES AND A PICKER FOR THEMES"). Offers what
/// `LookCatalogue` offers (the registries, nothing hard-coded), keeps the choice a built pair, and saves it through
/// `LabsLook` only. Change 295 (JB, 22 Oct): a template, theme or glyph colour choice applies at once: every save reloads
/// `live` (the app passes `LiveLook.shared`), which every new-layer screen draws through. Going into or out of Classic
/// still applies at the next launch (it decides which screens exist: `LabsFlags.isClassicRun`); `appliesLine(flags:)` says so.
///
/// Change 222 (JB, 17 Oct: "put the legacy screen in the picker as an option ... not front and center"): the Template
/// picker ends with Classic, the original screens. Choosing it keeps the saved pair (for any new screen Labs still turns
/// on) and hides the Theme picker; leaving it returns to that pair.
@MainActor
public final class LookPickerModel: ObservableObject {
    public struct TemplateOption: Identifiable, Equatable {
        public let id: TemplateID
        public let name: String
        /// A second line under the name ("The original screens" for Classic), or nil.
        public let detail: String?
        public let isSelected: Bool
        /// The VoiceOver label: "Line, template".
        public let spoken: String
    }

    public struct ThemeOption: Identifiable {
        public let id: ThemeID
        public let name: String
        public let appearance: String
        public let isSelected: Bool
        public let theme: Theme
        public var spoken: String {
            CopyKey.lookSpokenTheme.text(.full, ["name": LookPickerModel.name(of: id, .spoken), "appearance": appearanceSpoken])
        }
        let appearanceSpoken: String
    }

    public let catalogue: LookCatalogue
    private let store: LabsLook
    private let glyphStore: GlyphColourStore
    /// The app's live look, reloaded after every save (nil: nothing draws live, as in tests that only read the picker).
    private let live: LiveLook?
    /// This run is a `-themeSafeMode` boot: the saved look is kept but Wireframe draws.
    public let safeMode: Bool

    @Published public private(set) var template: Template
    @Published public private(set) var theme: Theme
    /// Why the shown pair isn't the saved or picked one (nil: it is).
    @Published public private(set) var fallback: LookFallback?
    /// Classic is chosen (Change 222): the original screens; `template` and `theme` are the pair kept for the way back.
    @Published public private(set) var isClassic: Bool

    /// How glyphs and line badges are coloured (Change 262): the theme's own, or the official ones. Saved apart from the pair.
    @Published public private(set) var glyphColours: GlyphColourMode

    public init(catalogue: LookCatalogue = LookCatalogue(), store: LabsLook, glyphStore: GlyphColourStore,
                args: DebugLaunch, live: LiveLook? = nil) {
        self.catalogue = catalogue
        self.store = store
        self.glyphStore = glyphStore
        self.live = live
        self.glyphColours = glyphStore.read()
        self.safeMode = args.bool(.themeSafeMode)
        let saved = AppLook.resolve(store.read(), in: catalogue)
        self.template = saved.template
        self.theme = saved.theme
        self.fallback = saved.fallback
        self.isClassic = store.isClassic
    }

    /// The registry's templates in order, then Classic, last and once (Change 222).
    public var templateOptions: [TemplateOption] {
        let built = catalogue.templates.map { t in
            TemplateOption(id: t.id, name: Self.name(of: t.id), detail: nil, isSelected: !isClassic && t.id == template.id,
                           spoken: CopyKey.lookSpokenTemplate.text(.full, ["name": Self.name(of: t.id, .spoken)]))
        }
        let classic = TemplateOption(id: LookCatalogue.classicID, name: Self.name(of: LookCatalogue.classicID),
                                     detail: CopyKey.lookClassicDetail.text(), isSelected: isClassic,
                                     spoken: CopyKey.lookSpokenClassic.text(.spoken))
        return built + [classic]
    }

    /// The themes built for the chosen template, in registry order; none under Classic (the list is hidden).
    public var themeOptions: [ThemeOption] {
        guard !isClassic else { return [] }
        return catalogue.themes(for: template.id).map { t in
            ThemeOption(id: t.id, name: Self.name(of: t.id), appearance: Self.appearance(of: t).text(.full), isSelected: t.id == theme.id,
                        theme: t, appearanceSpoken: Self.appearance(of: t).text(.spoken))
        }
    }

    /// The pair to draw now, as a `Look` (the preview card).
    public var look: Look { Look(theme: theme, template: template, glyphColours: glyphColours) }

    /// "Line · Convoy", or "Classic".
    public var summary: String { Self.summary(template: template.id, theme: theme.id, classic: isClassic) }

    /// "Line, Convoy" (VoiceOver).
    public var spokenSummary: String { Self.summary(template: template.id, theme: theme.id, classic: isClassic, .spoken) }

    /// The one line under the theme list explaining a fallback, or nil (always nil under Classic: no theme list).
    public var fallbackLine: String? {
        if isClassic { return nil }
        switch fallback {
        case nil: return nil
        case .savedUnavailable: return CopyKey.lookFallbackSaved.text(.full, ["look": summary])
        case .notBuilt(let asked, let onTemplate, let chosen):
            return CopyKey.lookFallbackNotBuilt.text(.full, ["theme": Self.name(of: asked), "template": Self.name(of: onTemplate), "chosen": Self.name(of: chosen)])
        }
    }

    /// Picks `id`. A theme not built for it moves to the template's first theme and says so (R329). Unknown ids are
    /// ignored, and so is every pick while the app is locked (the lock rule). Saves both halves, so the stored pair is
    /// always one the picker offered. Classic keeps the pair as it is and saves `classic` (R343).
    public func choose(template id: TemplateID, locked: Bool = false) {
        guard !locked else { return }
        if id == LookCatalogue.classicID {
            isClassic = true
            fallback = nil
            save()
            return
        }
        guard let picked = catalogue.template(id) else { return }
        isClassic = false
        let keep = catalogue.isBuilt(theme.id, for: picked.id)
        let next = keep ? theme : catalogue.firstTheme(for: picked.id)
        fallback = keep ? nil : .notBuilt(theme: theme.id, template: picked.id, chosen: next.id)
        template = picked
        theme = next
        save()
    }

    /// Picks theme `id` for the chosen template; one not built for it (or unknown), any pick under Classic (no theme
    /// list) or while locked, is ignored.
    public func choose(theme id: ThemeID, locked: Bool = false) {
        guard !locked, !isClassic, catalogue.isBuilt(id, for: template.id), let picked = catalogue.theme(id) else { return }
        theme = picked
        fallback = nil
        save()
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
        store.write(.init(template: template.id.rawValue, theme: theme.id.rawValue, classic: isClassic))
        live?.reload()
    }

    // MARK: When the choice applies (Change 295)

    /// The footer's first line: what applies at once and what waits for the next launch. Template, theme and glyph
    /// colours apply at once; going into or out of Classic waits (this run's screens are fixed by `flags.isClassicRun`).
    /// Nil when Classic is chosen in a Classic run (nothing to apply, nothing waits), and in a safe-mode run (the pick is
    /// saved but this run keeps the plain look; the safe-mode line says so, so "apply at once" would contradict it).
    public func appliesLine(flags: LabsFlags, _ variant: CopyVariant = .full) -> String? {
        switch (isClassic, flags.isClassicRun) {
        case (true, false): return CopyKey.lookAppliesClassicNext.text(variant)
        case (false, true): return CopyKey.lookAppliesLeaveClassicNext.text(variant)
        case (true, true): return nil
        case (false, false): return safeMode ? nil : CopyKey.lookAppliesNow.text(variant)
        }
    }

    // MARK: Which screens the look reaches (Change 222: the footer names the screens not themed yet)

    /// The footer line for the next launch, from the rider's Labs choices and the Classic choice shown.
    public func screensLine(flags: LabsFlags, _ variant: CopyVariant = .full) -> String {
        let classic = isClassic
        return Self.screensLine(classic: classic, isOn: { flags.onAtLaunch($0, classic: classic) }, variant)
    }

    /// "Uses this look: Board. Not themed yet: Navigation, Trip, …" — a journey uses the look when its new screens are
    /// built (`LabsFlag.built`) and on. Under Classic: "Classic uses the original look." (the next launch has every flag off; the
    /// "except …" wording only applies to a caller that passes flags on, e.g. a `-labs` QA run). Every journey comes from `LabsFlag.allCases`, so a new one is listed with no change here.
    nonisolated public static func screensLine(classic: Bool, isOn: (LabsFlag) -> Bool, _ variant: CopyVariant = .full) -> String {
        let themed = LabsFlag.allCases.filter { LabsFlag.built.contains($0) && isOn($0) }
        if classic {
            return themed.isEmpty ? CopyKey.lookClassicNote.text(variant)
                : CopyKey.lookClassicExcept.text(variant, ["screens": list(themed.map { screenName($0, variant) }, variant)])
        }
        guard !themed.isEmpty else { return CopyKey.lookNewScreensOnly.text(variant) }
        let rest = LabsFlag.allCases.filter { !themed.contains($0) }
        let uses = list(themed.map { screenName($0, variant) }, variant)
        if rest.isEmpty { return CopyKey.lookScreensAllThemed.text(variant, ["themed": uses]) }
        return CopyKey.lookScreensThemed.text(variant, ["themed": uses, "rest": list(rest.map { screenName($0, variant) }, variant)])
    }

    nonisolated static func screenName(_ flag: LabsFlag, _ variant: CopyVariant = .full) -> String { name("look.screen.", flag.rawValue, variant) }

    /// "Board", "Board and Trip", "Navigation, Trip and Settings".
    nonisolated private static func list(_ names: [String], _ variant: CopyVariant) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return CopyKey.lookListAnd.text(variant, ["first": names.dropLast().joined(separator: ", "), "last": last])
    }

    // MARK: Words (CommuterCopy; an id with no Copy entry yet reads as its title-cased id, never blank)

    nonisolated public static func name(of id: TemplateID, _ variant: CopyVariant = .full) -> String { name("look.template.", id.rawValue, variant) }
    nonisolated public static func name(of id: ThemeID, _ variant: CopyVariant = .full) -> String { name("look.theme.", id.rawValue, variant) }

    nonisolated public static func summary(template: TemplateID, theme: ThemeID, classic: Bool = false, _ variant: CopyVariant = .full) -> String {
        if classic { return name(of: LookCatalogue.classicID, variant) }
        return CopyKey.lookSummary.text(variant, ["template": name(of: template, variant), "theme": name(of: theme, variant)])
    }

    /// The Settings row's value for what is saved now (the hub reads it each time it appears).
    public static func savedSummary(catalogue: LookCatalogue = LookCatalogue(), store: LabsLook,
                                    _ variant: CopyVariant = .full) -> String {
        let saved = AppLook.resolve(store.read(), in: catalogue)
        return summary(template: saved.template.id, theme: saved.theme.id, classic: store.isClassic, variant)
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
