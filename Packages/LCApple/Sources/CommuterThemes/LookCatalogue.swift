import Application
import Presentation
import Domain

/// One registered theme and the templates it is built for (Change 217). The pairs are declared here, in the registry,
/// so a new theme or template reaches Settings › Look with no picker change.
public struct ThemeEntry: @unchecked Sendable {
    public let theme: Theme
    /// The templates this theme has been built and checked on, in no particular order.
    public let builtFor: [TemplateID]
    /// A QA skin (Wireframe): offered in Settings › Look only in DEBUG builds.
    public let qaOnly: Bool

    public init(_ theme: Theme, builtFor: [TemplateID], qaOnly: Bool = false) {
        self.theme = theme
        self.builtFor = builtFor
        self.qaOnly = qaOnly
    }
}

/// Why the look that will draw is not the one that was saved or picked (Change 217, R326-R329).
public enum LookFallback: Equatable, Sendable {
    /// The saved value is unreadable, or names a template or theme this build doesn't offer (R326, R328).
    case savedUnavailable
    /// `theme` isn't built for `template` yet, so `chosen` (the template's first theme) draws instead (R327, R329).
    case notBuilt(theme: ThemeID, template: TemplateID, chosen: ThemeID)
}

/// A template and theme to draw, and why they differ from what was asked for (nil: they don't).
public struct LookResolution: @unchecked Sendable {
    public let template: Template
    public let theme: Theme
    public let fallback: LookFallback?

    public init(template: Template, theme: Theme, fallback: LookFallback?) {
        self.template = template
        self.theme = theme
        self.fallback = fallback
    }
}

/// What Settings › Look offers, worked out from `TemplateRegistry.all` and `ThemeRegistry.entries` and nothing else:
/// adding a template or theme is a registry entry, never a picker change (JB, 16 Oct: "DESIGN SHOULD ALLOW FOR EASY
/// UPDATES FOR FUTURE 'TEMPLATES' AND 'THEMES'"). Every answer is a built pair; nothing here traps.
@MainActor
public struct LookCatalogue {
    /// The Classic option's id in the Template picker (Change 222): the original screens, always listed last. Not a
    /// template (there is nothing to draw), so never in `templates` and never passed to `resolve`; saved as
    /// `labs.look.v1` `classic`, not as a template id. A registered template may not take this id (guard test).
    nonisolated public static let classicID = TemplateID("classic")
    /// The offered templates, in registry order: each has at least one offered theme built for it.
    public let templates: [Template]
    /// The offered themes, in registry order (QA skins only in DEBUG builds).
    public let entries: [ThemeEntry]

    /// Registers the offered themes' font files (once per file), so each theme row can show its name in the theme's own
    /// face before it is picked; a missing file falls back to the system face of the same role.
    public init(templates: [Template] = TemplateRegistry.all, entries: [ThemeEntry] = ThemeRegistry.entries,
                includeQA: Bool = LookCatalogue.isDebugBuild, fonts: FontRegistry = .shared) {
        let offered = entries.filter { includeQA || !$0.qaOnly }
        ThemeRegistry.registerFonts(offered.map(\.theme), registry: fonts)
        self.entries = offered
        self.templates = templates.filter { t in offered.contains { $0.builtFor.contains(t.id) } }
    }

    public static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// The offered themes built for `template`, in registry order.
    public func themes(for template: TemplateID) -> [Theme] {
        entries.filter { $0.builtFor.contains(template) }.map(\.theme)
    }

    public func template(_ id: TemplateID) -> Template? { templates.first { $0.id == id } }

    public func theme(_ id: ThemeID) -> Theme? { entries.first { $0.theme.id == id }?.theme }

    public func isBuilt(_ theme: ThemeID, for template: TemplateID) -> Bool {
        entries.contains { $0.theme.id == theme && $0.builtFor.contains(template) }
    }

    /// The theme a template falls back to: its first built theme (Wayfinder today), else the registry's fallback.
    public func firstTheme(for template: TemplateID) -> Theme { themes(for: template).first ?? ThemeRegistry.fallback }

    /// Commuter when offered, else the first offered template, else Commuter.
    public var defaultTemplate: Template { template(.commuter) ?? templates.first ?? .commuter }

    /// The built pair for these saved ids. nil ids take the defaults silently; an id this build doesn't offer, or a
    /// pair not built, takes the defaults and says why. Reading never rewrites what is saved (the caller only reads).
    public func resolve(template: String?, theme: String?) -> LookResolution {
        var fallback: LookFallback?
        var drawnTemplate = defaultTemplate
        if let id = template {
            if let found = self.template(TemplateID(id)) { drawnTemplate = found } else { fallback = .savedUnavailable }
        }
        let first = firstTheme(for: drawnTemplate.id)
        var drawnTheme = first
        if let id = theme {
            if let found = self.theme(ThemeID(id)) {
                if isBuilt(found.id, for: drawnTemplate.id) {
                    drawnTheme = found
                } else if fallback == nil {
                    fallback = .notBuilt(theme: found.id, template: drawnTemplate.id, chosen: first.id)
                }
            } else {
                fallback = .savedUnavailable
            }
        }
        return LookResolution(template: drawnTemplate, theme: drawnTheme, fallback: fallback)
    }
}
