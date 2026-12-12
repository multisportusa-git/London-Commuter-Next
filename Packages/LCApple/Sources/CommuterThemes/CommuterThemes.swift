import Application
import Presentation
import Domain
import ThemeConvoy
import ThemeGrid
import ThemeWayfinder

/// Every built theme, by stable id (ADR-005, ADR-025). This is the ONLY list of themes: the app, Theme Lab and the
/// tests ask here, and never name a theme's type. Adding a theme is its own `Theme<Name>` target plus one entry in
/// `entries` (F10): the theme and the templates it is built for. Settings › Look lists it from there with no other
/// change (Change 217). An unknown, blank or missing id falls back to `defaultTheme`; a `-themeSafeMode` launch boots
/// the default too (AR10).
public enum ThemeRegistry {
    /// Every built theme with the templates it is built for, in picker order. A pair not listed here is not offered in
    /// Settings › Look, and a stored pair that isn't listed falls back to the default theme (R327). Add a
    /// template to an entry in the PR that builds that pair. The list registers its themes' font files when it is first read, so no one
    /// gets a theme from here whose own faces are not loaded (12 Dec: `all` did, this list did not, and a screen drawn from it took the
    /// system face unless something else had read `all` first).
    @MainActor public static let entries: [ThemeEntry] = registered([
        ThemeEntry(ThemeWayfinder.theme, builtFor: [.line, .traveler]),
        ThemeEntry(ThemeConvoy.theme, builtFor: [.line, .traveler]),
        ThemeEntry(ThemeGrid.theme, builtFor: [.line, .traveler]),
    ])

    @MainActor public static let all: [Theme] = entries.map(\.theme)

    /// Registers every font file of `themes` once (ADR-026; review SHOULD 6), so Theme Lab and any view drawn before a
    /// `Look` is made already have the faces. Missing or refused files fall back, never trap.
    @discardableResult
    public static func registerFonts(_ themes: [Theme], registry: FontRegistry = .shared) -> [String: FontRegistry.Outcome] {
        registry.register(themes.flatMap(\.fonts))
    }

    /// `entries`, with their themes' fonts registered: the list is built once, so this runs once per process.
    private static func registered(_ entries: [ThemeEntry]) -> [ThemeEntry] {
        registerFonts(entries.map(\.theme))
        return entries
    }

    /// The theme of a rider who chose none, and of every fallback (JB, 10 Dec: "Line and Convoy"). The one place it is said;
    /// it does not depend on the order of `entries`.
    @MainActor public static var defaultTheme: Theme { _ = entries; return ThemeConvoy.theme }

    /// The registered ids, in registry order (Theme Lab's picker).
    @MainActor public static var ids: [ThemeID] { all.map(\.id) }

    /// The theme with `id` among `available`; the default for nil, blank or unknown ids.
    @MainActor public static func theme(_ id: String?, in available: [Theme] = all) -> Theme {
        available.first { $0.id.rawValue == id } ?? defaultTheme
    }

    @MainActor public static func theme(_ id: ThemeID, in available: [Theme] = all) -> Theme { theme(id.rawValue, in: available) }

    /// The theme to start in: `-themeSafeMode`, then `-theme <id>` (DEBUG),
    /// then the default.
    @MainActor public static func launch(_ args: DebugLaunch) -> Theme {
        if args.bool(.themeSafeMode) { return defaultTheme }
        #if DEBUG
        if let id = args.string(.theme) { return theme(id) }
        #endif
        return defaultTheme
    }
}
