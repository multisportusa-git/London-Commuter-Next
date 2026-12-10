import Application
import Presentation
import Domain
import TemplateLine
import TemplateTraveler

/// Every built template, by stable id (ADR-032), like `ThemeRegistry`. P0 built only Commuter (no renderers); Line (P1)
/// joined from its own target (one line below), Traveler (P7) joins the same way. An unknown id falls back to Commuter.
public enum TemplateRegistry {
    @MainActor public static let all: [Template] = [.commuter, TemplateLine.template, TemplateTraveler.template]

    /// The template with `id` among `available`; Commuter for nil, blank or unknown ids.
    @MainActor public static func template(_ id: String?, in available: [Template] = all) -> Template {
        guard let id else { return .commuter }
        return available.first { $0.id.rawValue == id } ?? .commuter
    }

    /// The template to start in, read once at launch: `-themeSafeMode` → Commuter (AR10: the safe boot runs today's
    /// path); `-template <id>` (DEBUG; spec 10.4); else the persisted `labs.look.v1` value the composition root read
    /// through CommuterData (`stored`); else Commuter. Unknown or unreadable → Commuter. Never traps.
    @MainActor public static func launch(_ args: DebugLaunch, stored: String?, available: [Template] = all) -> Template {
        if args.bool(.themeSafeMode) { return .commuter }
        #if DEBUG
        if let id = args.string(.template) { return template(id, in: available) }
        #endif
        return template(stored, in: available)
    }
}
