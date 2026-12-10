import Application
import Presentation
import Domain
import ThemeConvoy
import ThemeGrid
import ThemeHallows
import ThemeObsidian
import ThemeWayfinder
import ThemeWireframe

/// Every built theme, by stable id (ADR-005, ADR-025). This is the ONLY list of themes: the app, Theme Lab and the
/// tests ask here, and never name a theme's type. Adding a theme is its own `Theme<Name>` target plus one entry in
/// `entries` (F10): the theme and the templates it is built for. Settings › Look lists it from there with no other
/// change (Change 217). An unknown, blank or missing id falls back to Wayfinder; a `-themeSafeMode` launch boots
/// Wireframe (AR10).
public enum ThemeRegistry {
    /// Every built theme with the templates it is built for, in picker order. A pair not listed here is not offered in
    /// Settings › Look, and a stored pair that isn't listed falls back to the template's first theme (R327). Add a
    /// template to an entry in the PR that builds that pair (P5 Commuter × Convoy, P6 Commuter × Grid, P7-P9 Traveler).
    @MainActor public static let entries: [ThemeEntry] = [
        ThemeEntry(ThemeWayfinder.theme, builtFor: [.commuter, .line, .traveler]),
        ThemeEntry(ThemeWireframe.theme, builtFor: [.commuter, .line], qaOnly: true),
        ThemeEntry(ThemeConvoy.theme, builtFor: [.commuter, .line, .traveler]),
        ThemeEntry(ThemeGrid.theme, builtFor: [.commuter, .line, .traveler]),
        ThemeEntry(ThemeObsidian.theme, builtFor: [.commuter, .line, .traveler]),
        ThemeEntry(ThemeHallows.theme, builtFor: [.commuter, .line, .traveler]),
    ]

    @MainActor public static let all: [Theme] = registered(entries.map(\.theme))

    /// Registers every font file of `themes` once (ADR-026; review SHOULD 6), so Theme Lab and any view drawn before a
    /// `Look` is made already have the faces. Missing or refused files fall back, never trap.
    @discardableResult
    public static func registerFonts(_ themes: [Theme], registry: FontRegistry = .shared) -> [String: FontRegistry.Outcome] {
        registry.register(themes.flatMap(\.fonts))
    }

    /// `themes`, with their fonts registered: the list is built once, so this runs once per process.
    private static func registered(_ themes: [Theme]) -> [Theme] {
        registerFonts(themes)
        return themes
    }

    /// The theme an unknown id gets (D-L: the first theme).
    @MainActor public static var fallback: Theme { ThemeWayfinder.theme }

    /// The registered ids, in registry order (Theme Lab's picker).
    @MainActor public static var ids: [ThemeID] { all.map(\.id) }

    /// The theme with `id` among `available`; Wayfinder for nil, blank or unknown ids.
    @MainActor public static func theme(_ id: String?, in available: [Theme] = all) -> Theme {
        guard let id else { return fallback }
        return available.first { $0.id.rawValue == id } ?? fallback
    }

    @MainActor public static func theme(_ id: ThemeID, in available: [Theme] = all) -> Theme { theme(id.rawValue, in: available) }

    /// The theme to start in: `-themeSafeMode`, then `-theme <id>` (DEBUG),
    /// then Wayfinder (D-L: the first theme).
    @MainActor public static func launch(_ args: DebugLaunch) -> Theme {
        if args.bool(.themeSafeMode) { return ThemeWireframe.theme }
        #if DEBUG
        if let id = args.string(.theme) { return theme(id) }
        #endif
        return fallback
    }
}
