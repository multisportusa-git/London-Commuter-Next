@testable import Presentation
@testable import Application
@testable import Domain
@testable import Composition
import CommuterThemes

// The theme's skins in the Chassis's own one-column order: what a Traveler rider sees above the theme's text limit, and what
// the hosts draw with no template. Test-only (it was the Commuter template, dropped on 10 Dec): the tests and v4 goldens of
// the shared skins (`TokenSkins`) and of the Chassis hosts draw on it, so the skins stay proved at every size and state.

extension Template {
    public static let skinsOnly = Template(id: TemplateID("skins-only"), placesMap: true)
}

extension TemplateRegistry {
    /// The registered template with `id`, or the skins alone for "skins-only" (parameterised tests take literal ids).
    @MainActor public static func orSkinsOnly(_ id: String) -> Template { id == Template.skinsOnly.id.rawValue ? .skinsOnly : template(id) }
}

extension Look {
    /// `theme`'s skins in the Chassis's column (a test about the theme or the host, not about a template).
    public init(theme: Theme, glyphColours: GlyphColourMode = .standard) { self.init(theme: theme, template: .skinsOnly, glyphColours: glyphColours) }
}

extension TripRoot {
    @MainActor static func tripScreenView(_ now: NowModel?, theme: Theme, send: @escaping @MainActor (Intent) -> Void,
                                          close: @escaping @MainActor () -> Void) -> WiredTripScreen {
        tripScreenView(now, look: Look(theme: theme), send: send, close: close)
    }

    @MainActor public static func wired(services: AppServices, theme: Theme) -> TripRootWiring {
        wired(services: services, look: Look(theme: theme), launch: .current)
    }
}
