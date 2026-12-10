import Presentation
import Application
import Domain
import SwiftUI

// Settings model ported from the Design canvas's Settings.dc.html
// (Appearance screen). Keys, options, labels, and descriptions match
// the mockup's defs one-for-one; values persist via @AppStorage.

// MARK: - Option enums (keys match the mockup's data-props)

enum AppTheme: String, CaseIterable, Identifiable {
    case auto, day, night, highContrast

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "AUTO"
        case .day: return "DAY"
        case .night: return "NIGHT"
        case .highContrast: return "HIGH CONTRAST"
        }
    }

    var detail: String {
        switch self {
        case .auto: return "Follows sunrise/sunset for the route's time window."
        case .day: return "Light surfaces, vibrant orange / black mark."
        case .night: return "True-black surfaces for low-light platforms and lock screens."
        case .highContrast: return "Pure black/white with no mid-tones, for maximum legibility in bright sun or low vision."
        }
    }
}

enum AppPalette: String, CaseIterable, Identifiable {
    case classic, heritage, thames, verdigris, monochrome

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: return "Classic"
        case .heritage: return "Heritage"
        case .thames: return "Thames"
        case .verdigris: return "Verdigris"
        case .monochrome: return "Monochrome"
        }
    }

    /// Accent hex, from Settings.dc.html's accentByPalette.
    var accentHex: String {
        switch self {
        case .classic: return "#FF6A00"
        case .heritage: return "#E2667A"
        case .thames: return "#C9A227"
        case .verdigris: return "#39B36E"
        case .monochrome: return "#C9C9C1"
        }
    }

    /// The new layer's Palette (JB D2, 21 Oct): the accent replaces the theme's accent colour only. Classic is the default, so
    /// it applies nothing (nil): the theme keeps its own accent.
    var appearanceAccentHex: String? { self == .classic ? nil : accentHex }

    /// Swatch dot hex (the palette picker circles use slightly
    /// different chips than the applied accent for two palettes).
    var swatchHex: String {
        switch self {
        case .heritage: return "#A6192E"
        case .verdigris: return "#1C8F52"
        case .monochrome: return "#9B9B93"
        default: return accentHex
        }
    }
}

enum AppFont: String, CaseIterable, Identifiable {
    // Change 01 (2026-10-09): added arial, courierNew, ebGaramond,
    // montserrat, roboto to the previously-shipped seven, taking the
    // picker to the 12 names JB approved. No removals, no re-ordering
    // of the existing seven's raw values (persisted in `font.choice`).
    case system, rounded, serif, atkinson, mono, lexend, arialNarrow
    case arial, courierNew, ebGaramond, montserrat, roboto

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Theme's own fonts"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .atkinson: return "Atkinson Hyperlegible"
        case .mono: return "Terminal Mono"
        case .lexend: return "Lexend"
        case .arialNarrow: return "Arial Narrow"
        case .arial: return "Arial"
        case .courierNew: return "Courier New"
        case .ebGaramond: return "EB Garamond"
        case .montserrat: return "Montserrat"
        case .roboto: return "Roboto"
        }
    }

    var hint: String {
        switch self {
        case .system: return "Each theme's own lettering"
        case .rounded: return "Softer, friendlier numerals"
        case .serif: return "Printed-timetable feel"
        case .atkinson: return "Designed for low vision"
        case .mono: return "Literal departure-board feel"
        case .lexend: return "Tuned for reading proficiency"
        case .arialNarrow: return "Compact condensed classic"
        case .arial: return "Familiar, neutral sans"
        case .courierNew: return "Typewriter monospace"
        case .ebGaramond: return "Classic old-style serif"
        case .montserrat: return "Geometric, poster-style sans"
        case .roboto: return "Android's default sans"
        }
    }

    /// The Font list's rows. `.system` is "the theme's own fonts" on the new layer, but on Classic (no new-layer theme) it is the
    /// app's face, Space Grotesk, so there the row names that instead of claiming a theme (KY, JB 22 Oct). The stored value is
    /// `system` either way.
    func label(newLayer: Bool) -> String { self == .system ? (newLayer ? "Theme's own fonts" : "Space Grotesk") : label }
    func hint(newLayer: Bool) -> String { self == .system ? (newLayer ? "Each theme's own lettering" : "The app default") : hint }

    /// PostScript name of this font's bundled Regular-weight file
    /// (Fonts/*.ttf, registered via Info.plist's UIAppFonts) — the
    /// exact web fonts the canvas named (Space Grotesk, Nunito, Source
    /// Serif 4, Atkinson Hyperlegible, Space Mono, Lexend, in that
    /// order), not a system-design approximation. `.system` ("the app
    /// default") is Space Grotesk, the canvas's own base typeface —
    /// not iOS's San Francisco.
    ///
    /// Note: a font's PostScript name (what SwiftUI's `Font.custom`
    /// matches on) isn't always its file name — Space Grotesk's and
    /// Nunito's static exports carry odd internal family names
    /// (`SpaceGroteskLight-*`, `NunitoExtraLight-*`) left over from
    /// their source variable fonts. Verified with fontTools against
    /// the actual bundled files, not assumed from the file name.
    ///
    /// Change 01's five additions follow the same rule: `.arial` and
    /// `.courierNew` are built-in iOS system fonts (no bundled file,
    /// same as `.arialNarrow`); `.ebGaramond` and `.roboto` bundle
    /// clean Regular/SemiBold files; `.montserrat`'s static export
    /// carries the same kind of leftover variable-font family name as
    /// Space Grotesk/Nunito (`MontserratThin-*`), verified with
    /// fontTools against the actual bundled file, not assumed.
    fileprivate var regularPostScriptName: String {
        switch self {
        case .system: return "SpaceGroteskLight-Regular"
        case .rounded: return "NunitoExtraLight-Regular"
        case .serif: return "SourceSerif4-Regular"
        case .atkinson: return "AtkinsonHyperlegible-Regular"
        case .mono: return "SpaceMono-Regular"
        case .lexend: return "Lexend-Regular"
        // Not bundled files — these four ship as built-in iOS system
        // fonts, so these PostScript names resolve against the system
        // font catalog instead of Info.plist's UIAppFonts, same
        // Font.custom call either way.
        case .arialNarrow: return "ArialNarrow"
        case .arial: return "ArialMT"
        case .courierNew: return "CourierNewPSMT"
        case .ebGaramond: return "EBGaramond-Regular"
        case .montserrat: return "MontserratThin-Regular"
        case .roboto: return "Roboto-Regular"
        }
    }

    /// PostScript name of the bundled emphasized-weight file (SemiBold
    /// where available, Bold for the families that only ship
    /// Regular/Bold: Atkinson Hyperlegible, Space Mono, and — among
    /// Change 01's additions — Arial and Courier New, both built-in
    /// system fonts with no SemiBold weight).
    fileprivate var emphasizedPostScriptName: String {
        switch self {
        case .system: return "SpaceGroteskLight-SemiBold"
        case .rounded: return "NunitoExtraLight-SemiBold"
        case .serif: return "SourceSerif4-SemiBold"
        case .atkinson: return "AtkinsonHyperlegible-Bold"
        case .mono: return "SpaceMono-Bold"
        case .lexend: return "Lexend-SemiBold"
        case .arialNarrow: return "ArialNarrow-Bold"
        case .arial: return "Arial-BoldMT"
        case .courierNew: return "CourierNewPS-BoldMT"
        case .ebGaramond: return "EBGaramond-SemiBold"
        case .montserrat: return "MontserratThin-SemiBold"
        case .roboto: return "Roboto-SemiBold"
        }
    }

    /// Weights at or above this are rendered with the bundled
    /// emphasized file rather than the regular one — custom
    /// (non-variable) fonts don't synthesize bold the way system
    /// fonts do, so the weight has to pick an actual bundled file.
    private static let emphasizedWeights: Set<Font.Weight> = [.semibold, .bold, .heavy, .black]

    /// Resolves this font choice to a concrete bundled `Font` at the
    /// given size/weight — regular or emphasized file depending on
    /// `weight`. Every case (including `.system`) uses a bundled
    /// custom font; there is no system-font fallback branch.
    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let name = Self.emphasizedWeights.contains(weight) ? emphasizedPostScriptName : regularPostScriptName
        return .custom(name, size: size)
    }

    /// X4: the bundled face `font(size:weight:)` draws, named, so the worked-out bound can be drawn in a slant of it (the bundled
    /// files have no italic).
    func boundFace(size: CGFloat, weight: Font.Weight = .regular) -> LegacyBoundFace {
        let name = Self.emphasizedWeights.contains(weight) ? emphasizedPostScriptName : regularPostScriptName
        return LegacyBoundFace(postScriptName: name, size: size)
    }

    /// Same bundled face as `font(size:weight:)`, as a UIFont — used to
    /// measure text widths (see `WordSafeText`).
    func uiFont(size: CGFloat, weight: Font.Weight = .regular) -> UIFont {
        let emphasized = Self.emphasizedWeights.contains(weight)
        let name = emphasized ? emphasizedPostScriptName : regularPostScriptName
        return UIFont(name: name, size: size)
            ?? .systemFont(ofSize: size, weight: emphasized ? .semibold : .regular)
    }

    /// The new layer's Font (JB D3, 21 Oct): this face replaces every text role of the theme. `.system` is "the app default",
    /// which on the new layer is the theme's own faces, so it applies nothing (nil). The fallback design is the system font
    /// the role is drawn in if the bundled face cannot be loaded.
    var appearanceFont: AppearanceFont? {
        guard self != .system else { return nil }
        let design: Font.Design
        switch self {
        case .serif, .ebGaramond: design = .serif
        case .rounded: design = .rounded
        case .mono, .courierNew: design = .monospaced
        default: design = .default
        }
        return AppearanceFont(regular: regularPostScriptName, emphasized: emphasizedPostScriptName, fallback: design)
    }
}

enum BoardStyle: String, CaseIterable, Identifiable {
    case app, literal, minimal, widget

    var id: String { rawValue }

    var name: String {
        switch self {
        case .app: return "App (Dark)"
        case .literal: return "Split-flap"
        case .minimal: return "Minimal (Daylight)"
        case .widget: return "Widget (Compact)"
        }
    }

    var detail: String {
        switch self {
        case .app: return "Rounded cards, segmented toggle, lock button"
        case .literal: return "Literal black-and-amber departure board"
        case .minimal: return "Clean typographic board, high contrast"
        case .widget: return "One glanceable card, no scrolling"
        }
    }

    var swatchBackgroundHex: String {
        switch self {
        case .app: return "#242426"
        case .literal: return "#000000"
        case .minimal: return "#FAF8F3"
        case .widget: return "#EDF1F4"
        }
    }

    var swatchForegroundHex: String {
        switch self {
        case .app: return "#FF6A00"
        case .literal: return "#FFB400"
        case .minimal: return "#14171C"
        case .widget: return "#1C1C1E"
        }
    }
}

enum BoardColor: String, CaseIterable, Identifiable {
    case amber, green, white, blue

    var id: String { rawValue }

    var name: String {
        switch self {
        case .amber: return "AMBER"
        case .green: return "GREEN"
        case .white: return "WHITE"
        case .blue: return "BLUE"
        }
    }

    var hex: String {
        switch self {
        case .amber: return "#FFB400"
        case .green: return "#33FF66"
        case .white: return "#F5F1E8"
        case .blue: return "#6FD3FF"
        }
    }

    /// Secondary/tertiary shades for the Split-flap board, from
    /// BoardLiteral.dc.html's `palettes` table (dim text, double-rule,
    /// and row-divider colors per board color).
    var dimHex: String {
        switch self {
        case .amber: return "#8A6300"
        case .green: return "#1A8033"
        case .white: return "#8A8680"
        case .blue: return "#3D7A99"
        }
    }

    var ruleHex: String {
        switch self {
        case .amber: return "#4A3400"
        case .green: return "#0F3317"
        case .white: return "#3A3832"
        case .blue: return "#163142"
        }
    }

    var rowBorderHex: String {
        switch self {
        case .amber: return "#241900"
        case .green: return "#07190B"
        case .white: return "#201F1C"
        case .blue: return "#0B1A21"
        }
    }
}

/// Settings S1.3 / Glyph spec §4a: how station markers render on the
/// Stations map — the app's own `ModeGlyph`-badged `StationMarker`, or
/// a plain walk-time pill (so JB can field-test both). Persisted key
/// `map.stationMarkers` per HANDOVER_INDEX.md's "decisions already
/// made" table — must match the glyph workstream's key exactly if it
/// lands first.
enum MapMarkerStyle: String, CaseIterable, Identifiable {
    case glyphs, walkPills

    var id: String { rawValue }

    var label: String {
        switch self {
        case .glyphs: return "Glyph markers"
        case .walkPills: return "Walk pills"
        }
    }

    var detail: String {
        switch self {
        case .glyphs: return "Each stop shows its transit mode and line."
        case .walkPills: return "A plain walk-time pill, closer to Apple's own style."
        }
    }
}

/// Which commute the App board's route chip is showing — toggling this
/// swaps the window chip between the morning and evening commute
/// windows (Route Setup's own WINDOW FROM/TO always edits whichever
/// period is currently active).
enum CommutePeriod: String, CaseIterable, Identifiable {
    case morning, evening

    var id: String { rawValue }

    var label: String {
        switch self {
        case .morning: return "Morning commute"
        case .evening: return "Evening commute"
        }
    }
}

/// What the App board's table shows: every departure at the station, or
/// only the ones that match the saved commuter route (destination and/or
/// line — see AppSettings.isOnRoute).
enum BoardContentMode: String, CaseIterable, Identifiable {
    case all, routeOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All transits & platforms"
        case .routeOnly: return "Your commuter route only"
        }
    }

    var detail: String {
        switch self {
        case .all: return "Shows every departure at the station."
        case .routeOnly: return "Shows only departures on your saved route."
        }
    }
}

enum BoardDensity: String, CaseIterable, Identifiable {
    case compact, comfortable, spacious

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: return "COMPACT"
        case .comfortable: return "COMFORTABLE"
        case .spacious: return "SPACIOUS"
        }
    }

    var detail: String {
        switch self {
        case .compact: return "Tighter rows — see more departures without scrolling."
        case .comfortable: return "The default balance of spacing and row count."
        case .spacious: return "Generous spacing and bigger touch targets."
        }
    }

    var rowPadding: CGFloat {
        switch self {
        case .compact: return 12
        case .comfortable: return 16
        case .spacious: return 22
        }
    }

    var rowGap: CGFloat {
        switch self {
        case .compact: return 6
        case .comfortable: return 10
        case .spacious: return 14
        }
    }
}

/// One toggleable transportation mode in Settings' new "Transit modes"
/// section. Raw values are the app-level mode tokens the broker's
/// arrivals/journey endpoints accept via their `modes` query param (see
/// internal/arrivals.parseModesParam and internal/planner.appModeToTfL
/// on the broker side) — "rail" covers both Southeastern and Thameslink,
/// which the broker's raildata package treats as one National Rail mode
/// since neither operator is independently selectable through LDBSVWS.
enum TransitMode: String, CaseIterable, Identifiable {
    case underground = "tube"
    case overground = "overground"
    case dlr = "dlr"
    case elizabethLine = "elizabeth-line"
    case tram = "tram"
    case bus = "bus"
    case rail = "rail"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .underground: return "Underground"
        case .overground: return "Overground"
        case .dlr: return "DLR"
        case .elizabethLine: return "Elizabeth line"
        case .tram: return "Tram"
        case .bus: return "Bus"
        case .rail: return "National Rail"
        }
    }

    var detail: String {
        switch self {
        case .underground: return "Tube lines"
        case .overground: return "London Overground"
        case .dlr: return "Docklands Light Railway"
        case .elizabethLine: return "Elizabeth line"
        case .tram: return "London Trams"
        case .bus: return "TfL bus routes"
        case .rail: return "Southeastern & Thameslink"
        }
    }
}

/// How Route Setup's Journey Planner should rank route options — maps
/// to the broker's `priority` query param (internal/planner.
/// journeyPreferenceFor) one-for-one by rawValue.
enum JourneyPriority: String, CaseIterable, Identifiable {
    case fastest, leastTransfers, shortest, leastExpensive, preferredMode

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fastest: return "Fastest"
        case .leastTransfers: return "Fewest changes"
        case .shortest: return "Shortest walking"
        case .leastExpensive: return "Cheapest"
        case .preferredMode: return "Preferred mode"
        }
    }

    var detail: String {
        switch self {
        case .fastest: return "TfL's quickest route by total time."
        case .leastTransfers: return "Minimizes the number of changes."
        case .shortest: return "Minimizes walking between stops."
        // TfL's public Journey Planner API has no fare-comparison
        // parameter, so this can't actually rank by cost — stated
        // plainly here rather than silently substituting another
        // ranking and calling it "cheapest" (see the broker's
        // journeyPreferenceFor doc comment for the same limitation on
        // that side).
        case .leastExpensive: return "Not available from TfL's public API — falls back to Fastest."
        case .preferredMode: return "Restricts routes to your enabled transit modes above, falling back to all modes if none is found."
        }
    }
}

// MARK: - Persisted settings

/// Persisted via UserDefaults with @Published mirrors (an @AppStorage
/// property inside an ObservableObject would not publish changes, so
/// observing views would never refresh).
public final class AppSettings: ObservableObject {
    private let defaults: any KeyValueStore

    /// Settings › Appearance as the new layer takes it (`ChassisAppearance.shared.update`): High Contrast / Day / Night, Text
    /// size, Palette (accent only) and Font (every role).
public     var appearanceChoice: AppearanceChoice {
        AppearanceChoice(storedMode: theme.rawValue, textScale: textScale, accentHex: palette.appearanceAccentHex,
                         font: font.appearanceFont)
    }

    @Published var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: "appearance.theme") }
    }
    @Published var palette: AppPalette {
        didSet { defaults.set(palette.rawValue, forKey: "appearance.palette") }
    }
    @Published var font: AppFont {
        didSet { defaults.set(font.rawValue, forKey: "appearance.font") }
    }
    @Published var boardStyle: BoardStyle {
        didSet { defaults.set(boardStyle.rawValue, forKey: "appearance.boardStyle") }
    }
    @Published var boardColor: BoardColor {
        didSet { defaults.set(boardColor.rawValue, forKey: "appearance.boardColor") }
    }
    @Published var density: BoardDensity {
        didSet { defaults.set(density.rawValue, forKey: "appearance.density") }
    }
    /// 85–135, percent. 100 = default. Feeds the Settings preview card and, through `appearanceChoice`, Dynamic Type on every
    /// new-layer screen.
    @Published var textScale: Double {
        didSet { defaults.set(textScale, forKey: "appearance.textScale") }
    }
    /// The currently selected station, persisted so the Watch app (via
    /// `PhoneConnectivityManager`'s WatchConnectivity relay) has
    /// something to fetch even on its very first request, before the
    /// phone app's own UI has been touched this launch.
    @Published var lastStationId: String {
        didSet { defaults.set(lastStationId, forKey: "lastStation.id") }
    }
    @Published var lastStationName: String {
        didSet { defaults.set(lastStationName, forKey: "lastStation.name") }
    }
    /// Origin coordinates (Apple Maps integration follow-up, 2026-10-06):
    /// previously only `id`/`name` were persisted here, so a station
    /// picked via the Nearby map lost its lat/lon the instant it round-
    /// tripped through `settings.route` and was read back — e.g. on next
    /// launch, or re-opening Route Setup — silently breaking the
    /// walk-time row and journey map for exactly the station that picked
    /// them up in the first place. nil (key absent) for a station that
    /// never had coordinates (search-only result, or an install from
    /// before this field existed) — `defaults.object(forKey:) as? Double`
    /// distinguishes "never set" from a legitimately-stored 0.0.
    @Published var lastStationLat: Double? {
        didSet {
            if let lastStationLat { defaults.set(lastStationLat, forKey: "lastStation.lat") }
            else { defaults.removeObject(forKey: "lastStation.lat") }
        }
    }
    @Published var lastStationLon: Double? {
        didSet {
            if let lastStationLon { defaults.set(lastStationLon, forKey: "lastStation.lon") }
            else { defaults.removeObject(forKey: "lastStation.lon") }
        }
    }
    /// The route's destination (Planner.dc.html's "TO" field) — optional:
    /// empty means no fixed destination is set, in which case the App
    /// board shows all departures from the origin rather than a single
    /// route's arrival projection. `lastStationId`/`lastStationName`
    /// above remain the origin, unrenamed to avoid touching the Watch
    /// relay's existing contract.
    @Published var destinationStationId: String {
        didSet { defaults.set(destinationStationId, forKey: "route.destination.id") }
    }
    @Published var destinationStationName: String {
        didSet { defaults.set(destinationStationName, forKey: "route.destination.name") }
    }
    /// Destination coordinates — same persistence-gap fix as
    /// `lastStationLat`/`lastStationLon` above, for the destination side
    /// of the route.
    @Published var destinationStationLat: Double? {
        didSet {
            if let destinationStationLat { defaults.set(destinationStationLat, forKey: "route.destination.lat") }
            else { defaults.removeObject(forKey: "route.destination.lat") }
        }
    }
    @Published var destinationStationLon: Double? {
        didSet {
            if let destinationStationLon { defaults.set(destinationStationLon, forKey: "route.destination.lon") }
            else { defaults.removeObject(forKey: "route.destination.lon") }
        }
    }
    /// Morning commute window, minutes after midnight (Route Setup's
    /// WINDOW FROM/TO while the route chip is set to "Morning commute";
    /// shown on the App board's window chip). Keys unchanged from
    /// before the AM/PM toggle existed, so this is the one persisted
    /// window every earlier build already had.
    @Published var windowStartMinutes: Int {
        didSet { defaults.set(windowStartMinutes, forKey: "route.window.start") }
    }
    @Published var windowEndMinutes: Int {
        didSet { defaults.set(windowEndMinutes, forKey: "route.window.end") }
    }
    /// Evening commute window — same idea as windowStartMinutes/
    /// EndMinutes above, but for when the route chip is toggled to
    /// "Evening commute".
    @Published var eveningWindowStartMinutes: Int {
        didSet { defaults.set(eveningWindowStartMinutes, forKey: "route.eveningWindow.start") }
    }
    @Published var eveningWindowEndMinutes: Int {
        didSet { defaults.set(eveningWindowEndMinutes, forKey: "route.eveningWindow.end") }
    }
    /// Which commute the route chip/window chip currently show. Not
    /// about which window is being *edited* in Route Setup — that's
    /// always whichever period is active here.
    @Published var commutePeriod: CommutePeriod {
        didSet { defaults.set(commutePeriod.rawValue, forKey: "route.commutePeriod") }
    }
    /// What the App board's table shows — see BoardContentMode.
    @Published var boardContentMode: BoardContentMode {
        didSet { defaults.set(boardContentMode.rawValue, forKey: "board.contentMode") }
    }
    /// Only meaningful in `.all` content mode: bold the rows that match
    /// the saved commuter route.
    @Published var highlightRouteBold: Bool {
        didSet { defaults.set(highlightRouteBold, forKey: "board.highlightRouteBold") }
    }
    /// Only meaningful in `.all` content mode: gray out the rows that
    /// don't match the saved commuter route.
    @Published var dimNonRouteGray: Bool {
        didSet { defaults.set(dimNonRouteGray, forKey: "board.dimNonRouteGray") }
    }
    /// The line chosen for the route under Route Setup's Manual Legs tab
    /// (e.g. "Elizabeth line") — empty means none chosen. Also feeds
    /// `isOnRoute(_:)`, so "Your commuter route only" can filter by line
    /// as well as by destination.
    @Published var selectedLineName: String {
        didSet { defaults.set(selectedLineName, forKey: "route.selectedLine") }
    }
    /// Shared lock state for every board/drill-down screen (App board,
    /// Split-flap, Minimal, Widget, Line Timeline, Platform board,
    /// Countdown) — one lock, not per-screen, so locking on one board
    /// style stays locked if the person switches styles mid-commute.
    /// Intentionally not persisted: a fresh launch always starts
    /// unlocked.
    @Published var isLocked: Bool = false

    /// Which transit modes count toward a departure board and Journey
    /// Planner search (Settings' "Transit modes" toggles). Defaults to
    /// every mode enabled — an existing install that's never seen this
    /// setting gets today's unfiltered behavior, not a board that
    /// suddenly goes empty. Stored as a comma-joined list of rawValues
    /// (UserDefaults has no native Set<String> type); order doesn't
    /// matter since this is used as a Set everywhere.
    @Published var enabledModes: Set<TransitMode> {
        didSet {
            defaults.set(enabledModes.map(\.rawValue).joined(separator: ","), forKey: "transit.enabledModes")
        }
    }
    /// Route Setup's trip-priority picker (Journey Planner). Defaults to
    /// `.fastest`, matching the broker's own TfL default when no
    /// `priority` param is sent.
    @Published var journeyPriority: JourneyPriority {
        didSet { defaults.set(journeyPriority.rawValue, forKey: "journey.priority") }
    }

    // MARK: - My Stations (manual multi-station entry, 2026-10-06)
    //
    // Everything else in this file is built around ONE origin station
    // (lastStationId/Name/Lat/Lon) — a deliberate single-station
    // product scope. This adds a *list* the person can build up by
    // hand via Station Search's "Add" mode (StationSearchView's
    // `dismissesOnSelect: false`), so someone with more than one
    // regular commuter station (morning line vs. evening line, two
    // changes of office, etc.) doesn't have to re-search from scratch
    // every time — they pick one from this list instead, which then
    // becomes `lastStationId`/Name/Lat/Lon via the usual onSelect path.
    // Persisted as JSON (UserDefaults has no native array-of-struct
    // type); an unreadable entry is skipped (not the whole list) and the
    // stored data backed up first, rather than crashing the app on launch.
    @Published var savedStations: [Station] {
        didSet {
            if let data = try? JSONEncoder().encode(savedStations) {
                defaults.set(data, forKey: "savedStations")
            }
        }
    }

    /// Adds `station` to the saved list if it isn't already there
    /// (matched by id), most-recently-added first. Safe to call
    /// repeatedly for the same station — used as Station Search's
    /// "Add" callback, which can be tapped several times in one visit.
    func addSavedStation(_ station: Station) {
        guard !savedStations.contains(where: { $0.id == station.id }) else { return }
        savedStations.insert(station, at: 0)
    }

    func removeSavedStations(at offsets: IndexSet) {
        savedStations.remove(atOffsets: offsets)
    }

    // Change 02 (2026-10-09): a general list of saved routes, same
    // persistence pattern as `savedStations` just above - independent
    // of the morning/evening commute slots (Commute.swift's
    // `morningRoute`/`eveningRoute`), which stay exactly as they were.
    @Published var savedRoutes: [SavedRoute] {
        didSet {
            if let data = try? JSONEncoder().encode(savedRoutes) {
                defaults.set(data, forKey: "savedRoutes")
            }
        }
    }

    func addSavedRoute(_ route: SavedRoute) {
        savedRoutes.insert(route, at: 0)
    }

    func removeSavedRoutes(at offsets: IndexSet) {
        savedRoutes.remove(atOffsets: offsets)
    }

    func renameSavedRoute(_ id: UUID, to name: String) {
        guard let index = savedRoutes.firstIndex(where: { $0.id == id }) else { return }
        savedRoutes[index].name = name
    }

    // MARK: - Nearby map customization (product audit 2026-10-06, item K)
    //
    // The Nearby-stations map (Station Search's Map tab) used to have a
    // fixed, code-only transit-type filter (rail + Underground, bus
    // deliberately excluded — internal/stations.handler.go's
    // `nearbyStopTypes`) and a fixed default radius. These settings let
    // the person change both from Settings; `nil`/default values mean
    // "ask the broker for its own defaults", so an app that's never
    // touched these settings behaves exactly as before.
    @Published var nearbyRadiusM: Int {
        didSet { defaults.set(nearbyRadiusM, forKey: "nearby.radiusM") }
    }
    @Published var nearbyIncludeRail: Bool {
        didSet { defaults.set(nearbyIncludeRail, forKey: "nearby.includeRail") }
    }
    @Published var nearbyIncludeUnderground: Bool {
        didSet { defaults.set(nearbyIncludeUnderground, forKey: "nearby.includeUnderground") }
    }
    @Published var nearbyIncludeBus: Bool {
        didSet { defaults.set(nearbyIncludeBus, forKey: "nearby.includeBus") }
    }
    @Published var nearbyIncludeNationalRail: Bool {
        didSet { defaults.set(nearbyIncludeNationalRail, forKey: "nearby.includeNationalRail") }
    }
    /// Route maps (journey and line trackers): a name on every stop, or
    /// only the next one. The start and finish are always named.
    @Published var routeLabelsAllStops: Bool {
        didSet { defaults.set(routeLabelsAllStops, forKey: "route.labelsAllStops") }
    }
    @Published var nearbyIncludeRiver: Bool {
        didSet { defaults.set(nearbyIncludeRiver, forKey: "nearby.includeRiver") }
    }
    /// Settings S1.3: Stations map marker style and whether Apple's own
    /// transit POI layer shows underneath the app's markers.
    @Published var mapMarkerStyle: MapMarkerStyle {
        didSet { defaults.set(mapMarkerStyle.rawValue, forKey: "map.stationMarkers") }
    }
    @Published var mapAppleTransit: Bool {
        didSet { defaults.set(mapAppleTransit, forKey: "map.appleTransit") }
    }

    /// Settings › Show fares (Change 228): off by default; kept through CommuterData's `FareDisplay` (absent or
    /// corrupt → off). Every route card asks `FareDisplay.shown(_:showFares:)` with this.
    @Published var showFares: Bool {
        didSet { FareDisplay.write(showFares, to: defaults) }
    }

    /// The broker's `/v1/stations/nearby?types=` value for the current
    /// toggle selection — comma list of "rail","underground","bus",
    /// "national-rail". `nil` when every toggle is off, which the
    /// broker treats the same as "param omitted" (its own documented
    /// default), so turning everything off doesn't 400 the request.
    var nearbyTypesQueryParam: String? {
        var parts: [String] = []
        if nearbyIncludeRail { parts.append("rail") }
        if nearbyIncludeUnderground { parts.append("underground") }
        if nearbyIncludeBus { parts.append("bus") }
        if nearbyIncludeNationalRail { parts.append("national-rail") }
        // Interchanges (Woolwich Arsenal, North Greenwich...) and bus
        // stations are stations in their own right; piers have their own
        // toggle. A broker older than 2026-10-07 ignores these values.
        if nearbyIncludeRail || nearbyIncludeUnderground || nearbyIncludeNationalRail { parts.append("interchange") }
        parts.append("bus-station")
        if nearbyIncludeRiver { parts.append("river") }
        return parts.isEmpty ? nil : parts.joined(separator: ",")
    }

    /// The same selection without bus stops - the wide-radius stations
    /// request on the Stations map. Never nil (bus stations are always
    /// asked for), so it never falls back to the broker's own default.
    var nearbyStationTypesQueryParam: String {
        (nearbyTypesQueryParam ?? "").split(separator: ",").filter { $0 != "bus" }.joined(separator: ",")
    }

    /// `defaults`: the store the composition root chose (R277: in a QA run, Device's scratch copy of these prefs, never
    /// JB's; `-qaResume` keeps the run's scratch).
public     init(defaults: any KeyValueStore) {
        self.defaults = defaults
        // Everything below reads and writes that store, never the parameter.
        let defaults = self.defaults

        func load<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            guard let raw = defaults.string(forKey: key), let value = T(rawValue: raw) else {
                return fallback
            }
            return value
        }

        theme = load("appearance.theme", AppTheme.auto)
        palette = load("appearance.palette", AppPalette.classic)
        font = load("appearance.font", AppFont.system)
        boardStyle = load("appearance.boardStyle", BoardStyle.app)
        boardColor = load("appearance.boardColor", BoardColor.amber)
        density = load("appearance.density", BoardDensity.comfortable)
        let storedScale = defaults.double(forKey: "appearance.textScale")
        textScale = storedScale == 0 ? 100 : storedScale
        let storedId = defaults.string(forKey: "lastStation.id") ?? "940GZZLUEUS"
        lastStationId = storedId
        // 940GZZLUEUS is Euston Underground Station; earlier builds
        // labelled it "Ealing Broadway" (default and persisted value), so
        // the board showed Euston's Northern line trains under the wrong
        // name. Correct the stored label for that id.
        let storedName = defaults.string(forKey: "lastStation.name") ?? "Euston"
        lastStationName = (storedId == "940GZZLUEUS" && storedName == "Ealing Broadway") ? "Euston" : storedName
        lastStationLat = defaults.object(forKey: "lastStation.lat") as? Double
        lastStationLon = defaults.object(forKey: "lastStation.lon") as? Double
        destinationStationId = defaults.string(forKey: "route.destination.id") ?? ""
        destinationStationName = defaults.string(forKey: "route.destination.name") ?? ""
        destinationStationLat = defaults.object(forKey: "route.destination.lat") as? Double
        destinationStationLon = defaults.object(forKey: "route.destination.lon") as? Double
        windowStartMinutes = defaults.object(forKey: "route.window.start") as? Int ?? 8 * 60
        windowEndMinutes = defaults.object(forKey: "route.window.end") as? Int ?? 10 * 60
        eveningWindowStartMinutes = defaults.object(forKey: "route.eveningWindow.start") as? Int ?? 17 * 60
        eveningWindowEndMinutes = defaults.object(forKey: "route.eveningWindow.end") as? Int ?? 19 * 60
        commutePeriod = load("route.commutePeriod", CommutePeriod.morning)
        boardContentMode = load("board.contentMode", BoardContentMode.all)
        highlightRouteBold = defaults.object(forKey: "board.highlightRouteBold") as? Bool ?? true
        dimNonRouteGray = defaults.object(forKey: "board.dimNonRouteGray") as? Bool ?? true
        selectedLineName = defaults.string(forKey: "route.selectedLine") ?? ""
        if storedId == "940GZZLUEUS" && storedName == "Ealing Broadway" {
            defaults.set("Euston", forKey: "lastStation.name")
        }
        if let storedModes = defaults.string(forKey: "transit.enabledModes") {
            // Empty string (every mode explicitly unticked, then saved)
            // must stay empty, not fall back to "every mode" — only a
            // genuinely absent key (first launch, or an older build
            // that predates this setting) means "no preference yet".
            enabledModes = Set(storedModes.split(separator: ",").compactMap { TransitMode(rawValue: String($0)) })
        } else {
            enabledModes = Set(TransitMode.allCases)
        }
        journeyPriority = load("journey.priority", JourneyPriority.fastest)
        // One unreadable entry no longer empties the list (and the next add
        // used to write over all of them): the readable ones load, and the
        // original is copied to "<key>.backup" first (robustness ledger R19).
        savedStations = SavedPrefs.readList(Station.self, key: "savedStations", in: defaults)
        savedRoutes = SavedPrefs.readList(SavedRoute.self, key: "savedRoutes", in: defaults)
        let storedRadius = defaults.object(forKey: "nearby.radiusM") as? Int
        nearbyRadiusM = storedRadius ?? 1500
        nearbyIncludeRail = defaults.object(forKey: "nearby.includeRail") as? Bool ?? true
        nearbyIncludeUnderground = defaults.object(forKey: "nearby.includeUnderground") as? Bool ?? true
        // Bus stops on by default (Change 17, field test 2026-10-10: the
        // nearest bus stop didn't appear). One-time switch-on for installs
        // that stored the old default; the Settings toggle still works after.
        if !defaults.bool(forKey: "nearby.busDefaultOn.v1") {
            defaults.set(true, forKey: "nearby.includeBus")
            defaults.set(true, forKey: "nearby.busDefaultOn.v1")
        }
        nearbyIncludeBus = defaults.object(forKey: "nearby.includeBus") as? Bool ?? true
        nearbyIncludeNationalRail = defaults.object(forKey: "nearby.includeNationalRail") as? Bool ?? true
        nearbyIncludeRiver = defaults.object(forKey: "nearby.includeRiver") as? Bool ?? true
        routeLabelsAllStops = defaults.object(forKey: "route.labelsAllStops") == nil ? true : defaults.bool(forKey: "route.labelsAllStops")
        mapMarkerStyle = load("map.stationMarkers", MapMarkerStyle.glyphs)
        mapAppleTransit = defaults.object(forKey: "map.appleTransit") as? Bool ?? true
        showFares = FareDisplay.read(defaults)
    }

    /// "08:00–10:00"
    var windowLabel: String {
        "\(Self.clock(windowStartMinutes))–\(Self.clock(windowEndMinutes))"
    }

    /// Start/end/label of whichever window `commutePeriod` currently
    /// selects — what the App board's WINDOW chip and route chip show,
    /// and what Route Setup edits.
    var activeWindowStartMinutes: Int {
        get { commutePeriod == .morning ? windowStartMinutes : eveningWindowStartMinutes }
        set {
            if commutePeriod == .morning { windowStartMinutes = newValue } else { eveningWindowStartMinutes = newValue }
        }
    }
    var activeWindowEndMinutes: Int {
        get { commutePeriod == .morning ? windowEndMinutes : eveningWindowEndMinutes }
        set {
            if commutePeriod == .morning { windowEndMinutes = newValue } else { eveningWindowEndMinutes = newValue }
        }
    }
    var activeWindowLabel: String {
        "\(Self.clock(activeWindowStartMinutes))–\(Self.clock(activeWindowEndMinutes))"
    }

    /// Whether a departure belongs to the saved commuter route: matches
    /// the set destination by name, or the line picked under Route
    /// Setup's Manual Legs tab, or both when both are set. With neither
    /// set there's no route to match against, so every departure counts
    /// as "on route" — the same departures "All transits" would show,
    /// since there's nothing yet to filter or highlight by.
    /// A line was picked under Route Setup's Manual Legs tab.
    var hasSavedLine: Bool { !selectedLineName.isEmpty }

    /// Whether a departure is on that saved line (the line half of `isOnRoute`).
    func isOnSavedLine(_ departure: Departure) -> Bool {
        departure.line.localizedCaseInsensitiveCompare(selectedLineName) == .orderedSame
    }

    func isOnRoute(_ departure: Departure) -> Bool {
        let hasDestination = !destinationStationName.isEmpty
        let hasLine = !selectedLineName.isEmpty
        guard hasDestination || hasLine else { return true }
        var matches = true
        if hasDestination {
            matches = matches && departure.destination.localizedCaseInsensitiveContains(destinationStationName)
        }
        if hasLine {
            matches = matches && departure.line.localizedCaseInsensitiveCompare(selectedLineName) == .orderedSame
        }
        return matches
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    /// The current Route (origin always set; destination only when one
    /// has been chosen in Route Setup).
    var route: Route {
        get {
            let origin = Station(id: lastStationId, name: lastStationName, lat: lastStationLat, lon: lastStationLon)
            let destination = destinationStationId.isEmpty ? nil : Station(id: destinationStationId, name: destinationStationName, lat: destinationStationLat, lon: destinationStationLon)
            return Route(origin: origin, destination: destination)
        }
        set {
            lastStationId = newValue.origin.id
            lastStationName = newValue.origin.name
            lastStationLat = newValue.origin.lat
            lastStationLon = newValue.origin.lon
            destinationStationId = newValue.destination?.id ?? ""
            destinationStationName = newValue.destination?.name ?? ""
            destinationStationLat = newValue.destination?.lat
            destinationStationLon = newValue.destination?.lon
        }
    }

    var textScaleLabel: String {
        let scale = Int(textScale.rounded())
        if scale == 100 { return "Default" }
        return scale > 100 ? "+\(scale - 100)%" : "−\(100 - scale)%"
    }

    /// Value for the broker's `modes` query param (arrivals and journey
    /// endpoints), or nil to omit the param entirely when every mode is
    /// enabled — the broker's own "no filter" behavior (see
    /// internal/arrivals.parseModesParam) — rather than sending a
    /// redundant comma list of every mode on every request.
    ///
    /// When every mode has been explicitly disabled, sends the sentinel
    /// "none" rather than an empty string: an empty query value
    /// (`modes=`) is indistinguishable from the param being absent once
    /// it reaches `r.URL.Query().Get("modes")` broker-side, which would
    /// be read as "no filter — show everything" instead of the "show
    /// nothing" the person actually asked for. "none" matches no real
    /// mode, so the broker's filter still correctly excludes everything.
    var enabledModesQueryParam: String? {
        if enabledModes.count == TransitMode.allCases.count { return nil }
        if enabledModes.isEmpty { return "none" }
        return enabledModes.map(\.rawValue).joined(separator: ",")
    }

    /// The Stations lists' mode param (M0-FIX1, P2-M-3): Settings > Transit Modes as `enabledModesQueryParam` says, with Maps >
    /// Underground nearby counted as Underground off for those lists. The lists then never offer a place under an Underground
    /// pill (or as an Underground place) that either switch has turned off. nil = every mode on; "none" = every mode off.
    var nearMeModesQueryParam: String? {
        ModeSelection.nearbyParam(enabled: enabledModes.map(\.rawValue), undergroundNearby: nearbyIncludeUnderground)
    }

    /// Mode filter for one station's own board, opened on purpose from
    /// the Stations map: the Transit-mode toggles still trim a multi-mode
    /// station, but never empty a board outright - a bus stop or pier
    /// always shows its buses/boats, and a station none of whose modes
    /// are switched on shows everything rather than "No departures".
    func boardModesQueryParam(for station: Station) -> String? {
        guard let param = enabledModesQueryParam else { return nil }
        if station.kind == "bus-stop" || station.kind == "pier" || station.id.hasPrefix("490") || station.id.hasPrefix("930") {
            return nil
        }
        let enabled = Set(param.split(separator: ",").map(String.init))
        if let modes = station.modes, !modes.isEmpty, !modes.contains(where: enabled.contains) { return nil }
        return param
    }
}
