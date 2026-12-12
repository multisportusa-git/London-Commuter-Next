import Application
import Presentation
import Domain
import TemplateLine
import TemplateTraveler

/// Every built template, by stable id (ADR-032), like `ThemeRegistry`: each joins from its own target with one line below.
/// JB, 10 Dec: Line and Traveler (Commuter is dropped). An unknown id falls back to `defaultTemplate`.
public enum TemplateRegistry {
    @MainActor public static let all: [Template] = [TemplateLine.template, TemplateTraveler.template]

    /// The template of a rider who chose none, and of every fallback (JB, 10 Dec: Line). The one place it is said.
    @MainActor public static var defaultTemplate: Template { TemplateLine.template }

    /// The template with `id` among `available`; the default for nil, blank or unknown ids.
    @MainActor public static func template(_ id: String?, in available: [Template] = all) -> Template {
        available.first { $0.id.rawValue == id } ?? defaultTemplate
    }

    /// The template to start in, read once at launch: `-themeSafeMode` → the default, whatever is stored (AR10);
    /// `-template <id>` (DEBUG; spec 10.4); else the persisted `labs.look.v1` value the composition root read through
    /// CommuterData (`stored`); else the default. Unknown or unreadable → the default. Never traps.
    @MainActor public static func launch(_ args: DebugLaunch, stored: String?, available: [Template] = all) -> Template {
        if args.bool(.themeSafeMode) { return defaultTemplate }
        #if DEBUG
        if let id = args.string(.template) { return template(id, in: available) }
        #endif
        return template(stored, in: available)
    }
}
