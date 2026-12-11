import Domain
import Foundation
import Observation

// MARK: - Option enums (the raw values are stored: never rename one)

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case auto, day, night, highContrast

    public var id: String { rawValue }
}

public enum AppFont: String, CaseIterable, Identifiable, Sendable {
    // Change 01 (2026-10-09): added arial, courierNew, ebGaramond,
    // montserrat, roboto to the previously-shipped seven, taking the
    // picker to the 12 names JB approved. No removals, no re-ordering
    // of the existing seven's raw values (persisted in `font.choice`).
    // 11 Dec (owner): the seventh row is Avenir Next Condensed, a font of iOS. It replaces Arial Narrow, which iOS never had (the
    // row drew the system face). The stored value stays `arialNarrow`: a rider who chose the narrow row keeps it, and now gets one.
    case system, rounded, serif, atkinson, mono, lexend, avenirNextCondensed = "arialNarrow"
    case arial, courierNew, ebGaramond, montserrat, roboto

    public var id: String { rawValue }
}

/// Settings S1.3 / Glyph spec §4a: how station markers render on the
/// Stations map — the app's own `ModeGlyph`-badged `StationMarker`, or
/// a plain walk-time pill (so JB can field-test both). Persisted key
/// `map.stationMarkers` per HANDOVER_INDEX.md's "decisions already
/// made" table — must match the glyph workstream's key exactly if it
/// lands first.
public enum MapMarkerStyle: String, CaseIterable, Identifiable, Sendable {
    case glyphs, walkPills

    public var id: String { rawValue }
}

/// Which commute is current: the morning's or the evening's.
public enum CommutePeriod: String, CaseIterable, Identifiable, Sendable {
    case morning, evening

    public var id: String { rawValue }
}

/// What the board shows: every departure at the station, or
/// only the ones that match the saved commuter route (destination and/or
/// line — see AppSettings.isOnRoute).
public enum BoardContentMode: String, CaseIterable, Identifiable, Sendable {
    case all, routeOnly

    public var id: String { rawValue }
}

/// One toggleable transportation mode in Settings' new "Transit modes"
/// section. Raw values are the app-level mode tokens the broker's
/// arrivals/journey endpoints accept via their `modes` query param (see
/// internal/arrivals.parseModesParam and internal/planner.appModeToTfL
/// on the broker side) — "rail" covers both Southeastern and Thameslink,
/// which the broker's raildata package treats as one National Rail mode
/// since neither operator is independently selectable through LDBSVWS.
public enum TransitMode: String, CaseIterable, Identifiable, Sendable {
    case underground = "tube"
    case overground = "overground"
    case dlr = "dlr"
    case elizabethLine = "elizabeth-line"
    case tram = "tram"
    case bus = "bus"
    case rail = "rail"

    public var id: String { rawValue }
}

/// How the Journey Planner should rank route options — maps
/// to the broker's `priority` query param (internal/planner.
/// journeyPreferenceFor) one-for-one by rawValue.
public enum JourneyPriority: String, CaseIterable, Identifiable, Sendable {
    case fastest, leastTransfers, shortest, leastExpensive, preferredMode

    public var id: String { rawValue }
}

// MARK: - Persisted settings

/// The rider's settings, kept under v4's keys: each change is written as it is made, and every view that reads one redraws.
/// Their words on screen, and the faces of the fonts, are the views' (`SettingsWords.swift`).
@Observable
@MainActor
public final class AppSettings {
    @ObservationIgnored private let defaults: any KeyValueStore

    public var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: "appearance.theme") }
    }
    public var font: AppFont {
        didSet { defaults.set(font.rawValue, forKey: "appearance.font") }
    }
    /// 85–135, percent. 100 = default. Through `appearanceChoice`, Dynamic Type on every screen.
    public var textScale: Double {
        didSet { defaults.set(textScale, forKey: "appearance.textScale") }
    }
    /// The currently selected station, persisted so the Watch app (via
    /// `PhoneConnectivityManager`'s WatchConnectivity relay) has
    /// something to fetch even on its very first request, before the
    /// phone app's own UI has been touched this launch.
    public var lastStationId: String {
        didSet { defaults.set(lastStationId, forKey: "lastStation.id") }
    }
    public var lastStationName: String {
        didSet { defaults.set(lastStationName, forKey: "lastStation.name") }
    }
    /// Origin coordinates (Apple Maps integration follow-up, 2026-10-06):
    /// previously only `id`/`name` were persisted here, so a station
    /// picked via the Nearby map lost its lat/lon the instant it round-
    /// tripped through `settings.route` and was read back — e.g. on next
    /// launch — silently breaking the
    /// walk-time row and journey map for exactly the station that picked
    /// them up in the first place. nil (key absent) for a station that
    /// never had coordinates (search-only result, or an install from
    /// before this field existed) — `defaults.object(forKey:) as? Double`
    /// distinguishes "never set" from a legitimately-stored 0.0.
    public var lastStationLat: Double? {
        didSet {
            if let lastStationLat { defaults.set(lastStationLat, forKey: "lastStation.lat") }
            else { defaults.removeObject(forKey: "lastStation.lat") }
        }
    }
    public var lastStationLon: Double? {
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
    public var destinationStationId: String {
        didSet { defaults.set(destinationStationId, forKey: "route.destination.id") }
    }
    public var destinationStationName: String {
        didSet { defaults.set(destinationStationName, forKey: "route.destination.name") }
    }
    /// Destination coordinates — same persistence-gap fix as
    /// `lastStationLat`/`lastStationLon` above, for the destination side
    /// of the route.
    public var destinationStationLat: Double? {
        didSet {
            if let destinationStationLat { defaults.set(destinationStationLat, forKey: "route.destination.lat") }
            else { defaults.removeObject(forKey: "route.destination.lat") }
        }
    }
    public var destinationStationLon: Double? {
        didSet {
            if let destinationStationLon { defaults.set(destinationStationLon, forKey: "route.destination.lon") }
            else { defaults.removeObject(forKey: "route.destination.lon") }
        }
    }
    /// The commute's direction as a period (`CommuteChoice.boardPeriodName`): the custom legs are the morning's or the evening's.
    public var commutePeriod: CommutePeriod {
        didSet { defaults.set(commutePeriod.rawValue, forKey: "route.commutePeriod") }
    }
    /// What the board shows — see BoardContentMode.
    public var boardContentMode: BoardContentMode {
        didSet { defaults.set(boardContentMode.rawValue, forKey: "board.contentMode") }
    }
    /// Only in `.all` content mode: the rows on the saved commuter route are drawn bold.
    public var highlightRouteBold: Bool {
        didSet { defaults.set(highlightRouteBold, forKey: "board.highlightRouteBold") }
    }
    /// Only in `.all` content mode: the rows not on the saved commuter route are drawn in grey.
    public var dimNonRouteGray: Bool {
        didSet { defaults.set(dimNonRouteGray, forKey: "board.dimNonRouteGray") }
    }
    /// How the board draws its departures (11 Dec): the theme's own list, or a style. A new key (`BoardStyle.key`).
    public var boardStyle: BoardStyle {
        didSet { defaults.set(boardStyle.rawValue, forKey: BoardStyle.key) }
    }
    /// The line an older build saved for the route (e.g. "Elizabeth line") — empty means none chosen. Feeds
    /// `isOnRoute(_:)`, so "Your commuter route only" can filter by line
    /// as well as by destination.
    public var selectedLineName: String {
        didSet { defaults.set(selectedLineName, forKey: "route.selectedLine") }
    }
    /// The app-wide lock as the settings know it (one lock, `TripRoot` keeps the two as one).
    /// Intentionally not persisted: a fresh launch always starts
    /// unlocked.
    public var isLocked: Bool = false

    /// Which transit modes count toward a departure board and Journey
    /// Planner search (Settings' "Transit modes" toggles). Defaults to
    /// every mode enabled — an existing install that's never seen this
    /// setting gets today's unfiltered behavior, not a board that
    /// suddenly goes empty. Stored as a comma-joined list of rawValues
    /// (UserDefaults has no native Set<String> type); order doesn't
    /// matter since this is used as a Set everywhere.
    public var enabledModes: Set<TransitMode> {
        didSet {
            defaults.set(enabledModes.map(\.rawValue).joined(separator: ","), forKey: "transit.enabledModes")
        }
    }
    /// The Journey Planner's trip priority. Defaults to
    /// `.fastest`, matching the broker's own TfL default when no
    /// `priority` param is sent.
    public var journeyPriority: JourneyPriority {
        didSet { defaults.set(journeyPriority.rawValue, forKey: "journey.priority") }
    }

    // MARK: - My Stations (manual multi-station entry, 2026-10-06)
    //
    // The rider's favourites (Find a board, Near me, landing).
    // Persisted as JSON (UserDefaults has no native array-of-struct
    // type); an unreadable entry is skipped (not the whole list) and the
    // stored data backed up first, rather than crashing the app on launch.
    public var savedStations: [Station] {
        didSet {
            if let data = try? JSONEncoder().encode(savedStations) {
                defaults.set(data, forKey: "savedStations")
            }
        }
    }

    public func removeSavedStations(at offsets: IndexSet) {
        savedStations = savedStations.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
    }

    // Change 02 (2026-10-09): a general list of saved routes, same
    // persistence pattern as `savedStations` just above - independent
    // of the morning/evening commute slots (Commute.swift's
    // `morningRoute`/`eveningRoute`), which stay exactly as they were.
    public var savedRoutes: [SavedRoute] {
        didSet {
            if let data = try? JSONEncoder().encode(savedRoutes) {
                defaults.set(data, forKey: "savedRoutes")
            }
        }
    }

    public func addSavedRoute(_ route: SavedRoute) {
        savedRoutes.insert(route, at: 0)
    }

    public func removeSavedRoutes(at offsets: IndexSet) {
        savedRoutes = savedRoutes.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
    }

    public func renameSavedRoute(_ id: UUID, to name: String) {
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
    public var nearbyRadiusM: Int {
        didSet { defaults.set(nearbyRadiusM, forKey: "nearby.radiusM") }
    }
    public var nearbyIncludeRail: Bool {
        didSet { defaults.set(nearbyIncludeRail, forKey: "nearby.includeRail") }
    }
    public var nearbyIncludeUnderground: Bool {
        didSet { defaults.set(nearbyIncludeUnderground, forKey: "nearby.includeUnderground") }
    }
    public var nearbyIncludeBus: Bool {
        didSet { defaults.set(nearbyIncludeBus, forKey: "nearby.includeBus") }
    }
    public var nearbyIncludeNationalRail: Bool {
        didSet { defaults.set(nearbyIncludeNationalRail, forKey: "nearby.includeNationalRail") }
    }
    /// Route maps (journey and line trackers): a name on every stop, or
    /// only the next one. The start and finish are always named.
    public var routeLabelsAllStops: Bool {
        didSet { defaults.set(routeLabelsAllStops, forKey: "route.labelsAllStops") }
    }
    public var nearbyIncludeRiver: Bool {
        didSet { defaults.set(nearbyIncludeRiver, forKey: "nearby.includeRiver") }
    }
    /// Settings S1.3: Stations map marker style and whether Apple's own
    /// transit POI layer shows underneath the app's markers.
    public var mapMarkerStyle: MapMarkerStyle {
        didSet { defaults.set(mapMarkerStyle.rawValue, forKey: "map.stationMarkers") }
    }
    public var mapAppleTransit: Bool {
        didSet { defaults.set(mapAppleTransit, forKey: "map.appleTransit") }
    }

    /// Settings › Show fares (Change 228): off by default; kept through CommuterData's `FareDisplay` (absent or
    /// corrupt → off). Every route card asks `FareDisplay.shown(_:showFares:)` with this.
    public var showFares: Bool {
        didSet { FareDisplay.write(showFares, to: defaults) }
    }

    /// The broker's `/v1/stations/nearby?types=` value for the current
    /// toggle selection — comma list of "rail","underground","bus",
    /// "national-rail". `nil` when every toggle is off, which the
    /// broker treats the same as "param omitted" (its own documented
    /// default), so turning everything off doesn't 400 the request.
    public var nearbyTypesQueryParam: String? {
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
    public var nearbyStationTypesQueryParam: String {
        (nearbyTypesQueryParam ?? "").split(separator: ",").filter { $0 != "bus" }.joined(separator: ",")
    }

    /// `defaults`: the store the composition root chose (R277: in a QA run, Device's scratch copy of these prefs, never
    /// JB's; `-qaResume` keeps the run's scratch).
    public init(defaults: any KeyValueStore) {
        self.defaults = defaults

        func load<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            guard let raw = defaults.string(forKey: key), let value = T(rawValue: raw) else {
                return fallback
            }
            return value
        }

        theme = load("appearance.theme", AppTheme.auto)
        font = load("appearance.font", AppFont.system)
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
        // The four positions into the storage itself: an optional's didSet would write what was just read.
        _lastStationLat = defaults.object(forKey: "lastStation.lat") as? Double
        _lastStationLon = defaults.object(forKey: "lastStation.lon") as? Double
        destinationStationId = defaults.string(forKey: "route.destination.id") ?? ""
        destinationStationName = defaults.string(forKey: "route.destination.name") ?? ""
        _destinationStationLat = defaults.object(forKey: "route.destination.lat") as? Double
        _destinationStationLon = defaults.object(forKey: "route.destination.lon") as? Double
        commutePeriod = load("route.commutePeriod", CommutePeriod.morning)
        boardContentMode = load("board.contentMode", BoardContentMode.all)
        highlightRouteBold = defaults.object(forKey: "board.highlightRouteBold") as? Bool ?? true
        dimNonRouteGray = defaults.object(forKey: "board.dimNonRouteGray") as? Bool ?? true
        boardStyle = BoardStyle(stored: defaults.string(forKey: BoardStyle.key))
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

    /// Whether a departure belongs to the saved commuter route: matches
    /// the set destination by name, or the saved line, or both when both are set. With neither
    /// set there's no route to match against, so every departure counts
    /// as "on route" — the same departures "All transits" would show,
    /// since there's nothing yet to filter or highlight by.
    /// A line is saved for the route.
    public var hasSavedLine: Bool { !selectedLineName.isEmpty }

    /// There is a route to judge a departure against: a destination, a line, or both.
    public var hasSavedRoute: Bool { hasSavedLine || !destinationStationName.isEmpty }

    /// Whether a departure is on that saved line (the line half of `isOnRoute`).
    public func isOnSavedLine(_ departure: Departure) -> Bool {
        departure.line.caseInsensitiveCompare(selectedLineName) == .orderedSame
    }

    public func isOnRoute(_ departure: Departure) -> Bool {
        let hasDestination = !destinationStationName.isEmpty
        let hasLine = !selectedLineName.isEmpty
        guard hasSavedRoute else { return true }
        var matches = true
        if hasDestination {
            matches = matches && departure.destination.lowercased().contains(destinationStationName.lowercased())
        }
        if hasLine {
            matches = matches && departure.line.caseInsensitiveCompare(selectedLineName) == .orderedSame
        }
        return matches
    }

    /// The current Route (origin always set; destination only when one
    /// has been chosen).
    public var route: Route {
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
    public var enabledModesQueryParam: String? {
        if enabledModes.count == TransitMode.allCases.count { return nil }
        if enabledModes.isEmpty { return "none" }
        return enabledModes.map(\.rawValue).joined(separator: ",")
    }

    /// The Stations lists' mode param (M0-FIX1, P2-M-3): Settings > Transit Modes as `enabledModesQueryParam` says, with Maps >
    /// Underground nearby counted as Underground off for those lists. The lists then never offer a place under an Underground
    /// pill (or as an Underground place) that either switch has turned off. nil = every mode on; "none" = every mode off.
    public var nearMeModesQueryParam: String? {
        ModeSelection.nearbyParam(enabled: enabledModes.map(\.rawValue), undergroundNearby: nearbyIncludeUnderground)
    }

    /// Mode filter for one station's own board, opened on purpose from
    /// the Stations map: the Transit-mode toggles still trim a multi-mode
    /// station, but never empty a board outright - a bus stop or pier
    /// always shows its buses/boats, and a station none of whose modes
    /// are switched on shows everything rather than "No departures".
    public func boardModesQueryParam(for station: Station) -> String? {
        guard let param = enabledModesQueryParam else { return nil }
        if station.kind == "bus-stop" || station.kind == "pier" || station.id.hasPrefix("490") || station.id.hasPrefix("930") {
            return nil
        }
        let enabled = Set(param.split(separator: ",").map(String.init))
        if let modes = station.modes, !modes.isEmpty, !modes.contains(where: enabled.contains) { return nil }
        return param
    }

    /// The journey priority, as the planner is asked.
    public var plannerPreference: PlannerPreference {
        PlannerPreference(enabledModes: enabledModesQueryParam, priority: journeyPriority.rawValue,
                          byPreferredMode: journeyPriority == .preferredMode)
    }
}
