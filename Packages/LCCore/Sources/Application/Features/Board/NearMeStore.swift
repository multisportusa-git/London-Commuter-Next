import Domain
import Foundation
import Observation

/// The state behind the Stations tab's Near me (Change 252a, lane N): the legacy Stations map's reach and behaviour
/// (NearbyView.swift) on the new data and application layers. It holds what the screen draws: the stations around the
/// rider or a dropped pin, the selected one, and its next departures. Search, Saved and Recents stay with
/// `FindBoardStore` (`find`). Drawing is the Chassis's; nothing here knows a theme.
///
/// Honesty rules (CLAUDE.md, robustness; R284, R285): a failed lookup keeps the last list and says how old it is; a list
/// that is not where the rider is never reads "near you" and carries no walk minutes; a failed departures fetch keeps
/// the last list with its age and is never "no live departures".
@MainActor
@Observable
public final class NearMeStore {
    // MARK: Inputs

    /// What the host knows from Settings (the store reads no preferences, F2).
    public struct Settings: Equatable, Sendable {
        public var radiusM: Int
        public var includeBus: Bool
        /// The broker's `types` list for the stations search (no bus stops).
        public var stationTypes: String

        public init(radiusM: Int = 1500, includeBus: Bool = true, stationTypes: String = "") {
            self.radiusM = radiusM
            self.includeBus = includeBus
            self.stationTypes = stationTypes
        }
    }

    /// The waits between tries; tests make them short.
    public struct Timing: Sendable {
        public var wideRetry: Duration
        public var busRetry: Duration
        public var emptyRetry: Duration
        public var poll: Duration

        public init(wideRetry: Duration, busRetry: Duration, emptyRetry: Duration, poll: Duration) {
            self.wideRetry = wideRetry
            self.busRetry = busRetry
            self.emptyRetry = emptyRetry
            self.poll = poll
        }

        /// A slow uncached 3 km TfL search is covered by one retry after a second; the bus search gets two tries
        /// 1.5 s apart; an empty screen is tried once more after 4 s; departures refresh every 20 s (Change 97).
        public static let live = Timing(wideRetry: .seconds(1), busRetry: .milliseconds(1500), emptyRetry: .seconds(4), poll: .seconds(20))
    }

    public struct Fix: Equatable, Sendable {
        public let lat: Double
        public let lon: Double
        /// Metres; nil when unknown.
        public let accuracy: Double?
        public let at: Date?

        public init(lat: Double, lon: Double, accuracy: Double?, at: Date?) {
            self.lat = lat
            self.lon = lon
            self.accuracy = accuracy
            self.at = at
        }

        var isUsable: Bool { Coordinate(latitude: lat, longitude: lon).isUsablePlace }
    }

    /// The host's word on location: the permission and the fix, passed through.
    public enum Location: Equatable, Sendable {
        case waiting
        case denied
        case fix(Fix)
    }

    public struct Pin: Equatable, Sendable {
        public let lat: Double
        public let lon: Double
    }

    public enum Mode: String, Sendable { case map, list }

    // MARK: Outputs

    /// How the lookup stands, said on the screen (never silence).
    public enum Status: Equatable, Sendable {
        case idle
        /// Location is off or restricted and there is no pin.
        case noLocation
        case loading
        case loaded
        /// The lookup worked and found nothing within the radius.
        case empty(radiusM: Int)
        /// The phone is offline; `since` is when the rows on screen were found (nil: none are).
        case offline(since: Date?)
        case failed(Reason)
    }

    /// What the list is called.
    public enum Title: Equatable, Sendable {
        case nearYou
        case nearPin
        /// "Last found near Charlton · 08:14": where the stations were found, never "near you" (R284).
        case lastFound(String)
    }

    /// How current the departures on the card are.
    public enum Freshness: Equatable, Sendable {
        /// No station selected.
        case none
        /// A station is selected and nothing has come back for it yet.
        case loading
        case live
        /// The last good list, from `fetchedAt`; the newest fetch failed (`offline`: no network, else the broker).
        case old(offline: Bool)
        /// Nothing has ever come back for this station.
        case unavailable(offline: Bool)
    }

    /// The selected station's next departures. `rows` always belong to `stationID`.
    public struct Departures: Sendable {
        public var stationID: String?
        public var rows: [Departure]
        /// When the rows were fetched; countdowns count from here.
        public var fetchedAt: Date?
        public var freshness: Freshness
        /// R208: what the broker could not fetch ("DLR times unavailable"); the list is not complete.
        public var notice: String?
        /// The station's National Rail twin was asked for and did not answer, so the rows lack its trains.
        public var linkedRailMissing: Bool

        public static let none = Departures(stationID: nil, rows: [], fetchedAt: nil, freshness: .none, notice: nil, linkedRailMissing: false)
        static func loading(_ id: String) -> Departures {
            Departures(stationID: id, rows: [], fetchedAt: nil, freshness: .loading, notice: nil, linkedRailMissing: false)
        }
    }

    public private(set) var nearby: [Station] = []
    public private(set) var status: Status = .idle
    public private(set) var selected: Station?
    /// The rider chose the selected place (as opposed to the store's first pick): a first-pick bus stop gives way to a station.
    private var riderPicked = false
    public private(set) var pin: Pin?
    public private(set) var fix: Fix?
    public private(set) var departures: Departures = .none
    public var mode: Mode = .map
    /// KF (JB 21 Oct): the Stations mode filter. Memory only, on purpose: it survives Map/List, tabs, template, theme and
    /// Appearance changes (this store lives as long as the app does) and resets only on a relaunch. Never stored.
    public private(set) var modeFilter: Set<StationModeFilter> = []
    /// The modes the Stations map and nearby list keep: Settings > Transit Modes with Maps > Underground nearby counted as Underground
    /// off (`ModeSelection.nearbyParam`). Separate from `find.modesParam` (Transit Modes only): a search is never cut by a Maps setting
    /// (M0-FIX1 review F1).
    public var modesParam: String? {
        // M0-P1-settings-2: a pill whose mode Settings has switched off is dropped from the selection (it is no longer offered, and
        // a selection of only it would hide every place).
        didSet { if modesParam != oldValue { pruneFilterToSettings() } }
    }
    /// Bumped whenever the map should frame itself again (a new first station, a pin, back to you).
    public private(set) var framingRevision = 0

    /// Search, Saved and Recents.
    public let find: FindBoardStore

    /// A station's board was asked for (the host decides where it opens).
    @ObservationIgnored public var onOpen: ((Station) -> Void)?

    // MARK: Private

    @ObservationIgnored private let provider: any TransitProvider
    @ObservationIgnored private let cache: NearbyCacheStore?
    @ObservationIgnored private var settings: Settings
    @ObservationIgnored private let timing: Timing
    /// Times the retries and the departures poll.
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let boardModes: (Station) -> String?
    /// When and where the rows on screen were found (a lookup or the saved list).
    @ObservationIgnored private var nearbyAt: Date?
    @ObservationIgnored private var listOrigin: (lat: Double, lon: Double)?
    /// Where the last successful lookup was made (the saved list does not count: it is replaced by a fresh one).
    @ObservationIgnored private var lookupOrigin: (lat: Double, lon: Double)?
    @ObservationIgnored private(set) var loadTask: Task<Void, Never>?
    /// Where the load still running was asked from (nil when none is running): fixes close to it ask nothing new.
    @ObservationIgnored private var loadOrigin: (lat: Double, lon: Double)?
    @ObservationIgnored private(set) var pollTask: Task<Void, Never>?
    @ObservationIgnored private var active = false

    public init(provider: any TransitProvider, find: FindBoardStore, cache: NearbyCacheStore? = nil, settings: Settings = Settings(),
                timing: Timing = .live, boardModes: @escaping (Station) -> String? = { _ in nil }, deadlines: any DeadlineScheduler, now: @escaping () -> Date) {
        self.provider = provider
        self.deadlines = deadlines
        self.find = find
        self.cache = cache
        self.settings = settings
        self.timing = timing
        self.boardModes = boardModes
        self.now = now
        restoreCache()
    }

    // MARK: Derived

    /// A National Rail entry on the same spot as a TfL station of the same name is one place (keyed by the TfL id).
    public var linked: [String: Station] {
        linkedComputations += 1
        return NearMeReach.linkedRail(in: nearby)
    }

    /// How many times `linked` has been worked out (O(rail x tfl) each): a test counter so a build cannot quietly redo it per place.
    @ObservationIgnored public private(set) var linkedComputations = 0

    /// Whether the mode filter shows this place: any selected mode among its own modes and its linked National Rail twin's.
    /// Works out the links itself, so callers testing several places pass `linked` (below) instead.
    public func matchesFilter(_ station: Station) -> Bool {
        guard !modeFilter.isEmpty else { return true }
        return matchesFilter(station, linked: linked)
    }

    /// As above with the links already in hand (`linked` is O(rail x tfl): never worked out once per place).
    public func matchesFilter(_ station: Station, linked: [String: Station]) -> Bool {
        guard !modeFilter.isEmpty else { return true }
        // M0-FIX1 (P2-M-3): a pill matches a place by the modes of it that Settings leaves ON: Underground off, a place that is
        // also a bus stop (North Greenwich) is not an Underground place, though its bus is still listed under Bus.
        let modes = StationModeFilter.modes(of: station, extra: linked[station.id]?.modes ?? []).filter { $0.isOn(under: modesParam) }
        return StationModeFilter.matches(modes, selected: modeFilter)
    }

    /// What the map pins (caps, selected, linked rail hidden). The mode filter is applied BEFORE the caps, so far places of a
    /// selected mode are not crowded out by nearer ones of another; the links stay unfiltered so a rail twin stays hidden.
    public var pinned: [Station] {
        let links = linked
        guard !modeFilter.isEmpty else { return NearMeReach.pinned(nearby: nearby, links: links, selected: selected) }
        return NearMeReach.pinned(nearby: nearby.filter { matchesFilter($0, linked: links) }, links: links,
                                  selected: selected.flatMap { matchesFilter($0, linked: links) ? $0 : nil })
    }

    /// Where the last successful lookup was made (the screen offers "Search this area" when the map moves far from it).
    public var lastLookupOrigin: Pin? { lookupOrigin.map { Pin(lat: $0.lat, lon: $0.lon) } }

    /// The last lookup was offline or failed: the host asks again at the next fix, however small the move.
    public var needsRetry: Bool {
        switch status {
        case .offline, .failed: true
        default: false
        }
    }

    public var title: Title {
        if pin != nil { return .nearPin }
        if nearby.isEmpty { return .nearYou }
        if let fix, let origin = listOrigin, Self.metres((fix.lat, fix.lon), origin) <= 500, status != .noLocation { return .nearYou }
        let place = nearby.first.map { StationSearchCleanup.displayName($0.name) }
        return .lastFound(NearbyCache(lat: listOrigin?.lat ?? 0, lon: listOrigin?.lon ?? 0, fetchedAt: nearbyAt ?? .distantPast, stations: nearby)
            .lastFoundTitle(place: place, timeZone: Clock.london))
    }

    /// Walk minutes to `station`: none when the list is only where stations were last found (R284).
    public func walkMinutes(for station: Station) -> Int? {
        let standing: NearMeWalk.Standing
        switch title {
        case .lastFound: standing = .lastFound
        case .nearYou, .nearPin: standing = .nearYou
        }
        return NearMeWalk.minutes(for: station, from: fix.map { ($0.lat, $0.lon) }, standing: standing)
    }

    // MARK: Location and settings

    public func updateLocation(_ location: Location) {
        switch location {
        case .waiting:
            if status == .idle || status == .noLocation { status = .loading }
        case .denied:
            // The last fix must not go on placing the rider (R285): the rows stay, said to be where they were found.
            fix = nil
            find.clearSearchOrigin()
            if pin == nil {
                cancelLoad()
                // The next fix looks again, even at the same spot: the status must not stay "location off".
                lookupOrigin = nil
                status = .noLocation
            }
        case .fix(let f):
            guard f.isUsable else { return }
            fix = f
            find.setSearchOrigin(lat: f.lat, lon: f.lon)
            guard pin == nil else { return }
            // A slow search still running from a place this close is not restarted by every settling GPS fix (RV354 finding 3).
            if loadTask != nil, let origin = loadOrigin, Self.metres((f.lat, f.lon), origin) < 150 { return }
            if let last = lookupOrigin, !nearby.isEmpty, !needsRetry, Self.metres((f.lat, f.lon), last) < 150 { return }
            load(lat: f.lat, lon: f.lon, aroundYou: true)
        }
    }

    /// New Settings (radius, buses, kinds) look again.
    public func update(settings new: Settings) {
        guard new != settings else { return }
        settings = new
        lookupOrigin = nil
        if let pin { load(lat: pin.lat, lon: pin.lon, aroundYou: false) }
        else if let fix { load(lat: fix.lat, lon: fix.lon, aroundYou: true) }
    }

    // MARK: Intents

    public func select(_ station: Station) { riderPicked = true; setSelected(station) }

    /// M0-FIX3 (Change 300): "Nearest: North Greenwich, 36 min" on the empty map panel. Selects the place (its card opens) and has
    /// the map frame the rider and it together, though it is beyond the box the map holds round the rider; the next pick, a pin or
    /// "back to you" lets the map go back to the rider's box.
    public func show(_ station: Station) {
        riderPicked = true
        setSelected(station)
        shownID = station.id
        framingRevision += 1
    }

    /// The place `show` asked the map to frame (nil once anything else is selected).
    public private(set) var shownID: String?

    func pruneFilterToSettings() {
        let kept = modeFilter.filter { $0.isOn(under: find.modesParam) }
        if kept != modeFilter { modeFilter = kept }
    }

    /// A pill tapped: on if off, off if on.
    public func toggleFilter(_ mode: StationModeFilter) {
        if modeFilter.contains(mode) { modeFilter.remove(mode) } else { modeFilter.insert(mode) }
    }

    /// "Clear filters": back to nothing selected.
    public func clearFilter() {
        modeFilter = []
    }

    /// Long press, or "Search this area": stations around that spot instead of around the rider.
    public func dropPin(lat: Double, lon: Double) {
        guard Fix(lat: lat, lon: lon, accuracy: nil, at: nil).isUsable else { return }
        pin = Pin(lat: lat, lon: lon)
        setSelected(nil)
        nearby = []
        listOrigin = nil
        lookupOrigin = nil
        nearbyAt = nil
        framingRevision += 1
        load(lat: lat, lon: lon, aroundYou: false)
    }

    /// The locate button, or the pin's close: the saved list at once, a fresh lookup, the map on the rider.
    public func backToYou() {
        if pin != nil {
            pin = nil
            cancelLoad()
            nearby = []
            setSelected(nil)
            listOrigin = nil
            lookupOrigin = nil
            nearbyAt = nil
            restoreCache()
            if let fix { load(lat: fix.lat, lon: fix.lon, aroundYou: true) } else { status = .noLocation }
        }
        framingRevision += 1
    }

    public func openBoard(_ station: Station) {
        find.noteStations([station])
        find.send(.openBoard(stationID: station.id, name: station.name))
        onOpen?(station)
    }

    /// The tab is on screen and the app is in front. Off: nothing is fetched. On: departures are fetched at once.
    public func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        restartPolling()
    }

    // MARK: Selection

    private func setSelected(_ station: Station?) {
        if station?.id != shownID { shownID = nil }
        // The rider's own pick belongs to the selection it made; clearing it (pin, back to you) frees the next pick.
        if station == nil { riderPicked = false }
        let changed = station?.id != selected?.id
        selected = station
        guard changed || departures.stationID != station?.id else { return }
        departures = station.map { .loading($0.id) } ?? .none
        restartPolling()
    }

    // MARK: Routes seen (N9, K24)

    /// The routes the latest answers gave for each stop, kept while the app runs so a Saved stop (stored before the broker sent
    /// routes) and a stop that left the list (a dropped pin, a move) still read "380 · 486". Never invented: only what TfL listed.
    @ObservationIgnored private var routesSeen: [String: [String]] = [:]
    static let maxRoutesRemembered = 400

    private func noteRoutes(_ stations: [Station]) {
        for s in stations {
            guard let lines = s.lines, !lines.isEmpty else { continue }
            if routesSeen.count >= Self.maxRoutesRemembered, routesSeen[s.id] == nil { routesSeen.removeAll() }
            routesSeen[s.id] = lines
        }
    }

    /// The routes the latest answers listed for a stop; nil when none did (the row keeps its mode word).
    public func routes(for id: String) -> [String]? { routesSeen[id] }

    // MARK: Saved list

    private func restoreCache() {
        guard nearby.isEmpty, pin == nil, let saved = cache?.load(),
              saved.standing(near: fix.map { LocationFix(latitude: $0.lat, longitude: $0.lon) }, now: now()) != nil else { return }
        nearby = saved.stations
        noteRoutes(saved.stations)
        nearbyAt = saved.fetchedAt
        listOrigin = (saved.lat, saved.lon)
        setSelected(NearMeReach.defaultSelection(saved.stations))
        framingRevision += 1
    }

    // MARK: Lookup

    private func load(lat: Double, lon: Double, aroundYou: Bool) {
        loadTask?.cancel()
        loadOrigin = (lat, lon)
        status = .loading
        loadTask = Task { [weak self] in
            await self?.runLoad(lat: lat, lon: lon, aroundYou: aroundYou, retried: false)
            if !Task.isCancelled { self?.loadOrigin = nil }
        }
    }

    private func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
        loadOrigin = nil
    }

    private func runLoad(lat: Double, lon: Double, aroundYou: Bool, retried: Bool) async {
        let provider = provider, timing = timing, deadlines = deadlines, s = settings
        let wideRadius = NearMeReach.wideRadius(setting: s.radiusM, aroundYou: aroundYou)
        let busRadius = NearMeReach.busRadius(setting: s.radiusM)
        async let wide = Self.fetchWide(provider, lat: lat, lon: lon, radius: wideRadius, types: s.stationTypes, retryAfter: timing.wideRetry, deadlines: deadlines)
        async let buses = Self.fetchBuses(provider, lat: lat, lon: lon, radius: busRadius, include: s.includeBus, retryAfter: timing.busRetry, deadlines: deadlines)
        // Bus stops usually come back first: draw them at once rather than wait for the slow station search (Change 97).
        // nil when the bus search failed twice: the bus stops already on the map stay.
        let fetchedBuses = await buses
        if Task.isCancelled { return }
        // Only bus stops that are really within reach of THIS place are reused, with their distance measured from it (RV354 finding 6).
        var reused: Set<String> = []
        let busStops: [Station]
        if let fetchedBuses {
            busStops = fetchedBuses
        } else if aroundYou {
            busStops = nearby.filter(NearMeReach.isBusStop).compactMap { stop -> Station? in
                guard let c = stop.coordinate, c.isUsablePlace else { return nil }
                let m = Self.metres((lat, lon), (c.latitude, c.longitude))
                guard m <= Double(busRadius) else { return nil }
                var moved = stop
                moved.distanceM = Int(m.rounded())
                reused.insert(stop.id)
                return moved
            }
        } else {
            busStops = []
        }
        if nearby.isEmpty {
            nearby = NearMeReach.merge(wide: [], buses: busStops)
            noteRoutes(nearby)
            // Stops found just now are near this place and new: they carry their origin and age like any list.
            if !nearby.isEmpty {
                listOrigin = (lat, lon)
                nearbyAt = now()
                if selected == nil { setSelected(NearMeReach.defaultSelection(nearby)) }
                framingRevision += 1
            }
        }
        let outcome = await wide
        // A newer fix cancelled this load part-way: the newer load fills the map, not this one.
        if Task.isCancelled { return }
        switch outcome {
        case .success(let stations):
            let merged = NearMeReach.merge(wide: stations, buses: busStops)
            // An empty answer right where a list already is is more likely a glitch than the truth: keep the rows, ask once more (RV354 finding 5).
            // Bus stops nearly always answer, so judge the station search on its own: no station back where the list already had one (RV364 finding 1).
            let stationsBack = stations.contains { !NearMeReach.isBusStop($0) }
            let listHadStations = nearby.contains { !NearMeReach.isBusStop($0) }
            let glitch = (merged.isEmpty && !nearby.isEmpty) || (!stationsBack && listHadStations)
            if glitch, !retried, let lo = listOrigin, Self.metres((lat, lon), lo) < 500 {
                status = .loading
                do { try await deadlines.pause(for: timing.emptyRetry) } catch { return }
                if !Task.isCancelled { await runLoad(lat: lat, lon: lon, aroundYou: aroundYou, retried: true) }
                return
            }
            nearby = merged
            noteRoutes(merged)
            nearbyAt = now()
            listOrigin = (lat, lon)
            lookupOrigin = (lat, lon)
            find.noteStations(merged)
            status = merged.isEmpty ? .empty(radiusM: wideRadius) : .loaded
            if aroundYou, !merged.isEmpty {
                // Reused bus stops are not saved: the cache says "found just now, at this place".
                let fresh = merged.filter { !reused.contains($0.id) }
                if !fresh.isEmpty { cache?.save(NearbyCache(lat: lat, lon: lon, fetchedAt: nearbyAt ?? now(), stations: fresh)) }
            }
            reselect(after: merged, aroundYou: aroundYou)
        case .failure(let error):
            // The last rows stay, said to be old; with none, it says so.
            status = error == .offline ? .offline(since: nearbyAt) : .failed(error.reason)
            // A real failure (a slow uncached search timing out twice) with nothing on screen is tried once more.
            // Bus stops alone are not an answer to the station search.
            guard nearby.allSatisfy(NearMeReach.isBusStop), !retried else { return }
            do { try await deadlines.pause(for: timing.emptyRetry) } catch { return }
            if !Task.isCancelled, nearby.allSatisfy(NearMeReach.isBusStop) {
                status = .loading
                await runLoad(lat: lat, lon: lon, aroundYou: aroundYou, retried: true)
            }
        }
    }

    private func reselect(after stations: [Station], aroundYou: Bool) {
        let keep = selected.flatMap { current in stations.first { $0.id == current.id } }
        // The bus stop drawn first stands in until a station is found; the rider's own pick is not replaced while it is still listed.
        let upgrade = !riderPicked && selected.map(NearMeReach.isBusStop) == true
            && NearMeReach.defaultSelection(stations).map { !NearMeReach.isBusStop($0) } == true
        // Round a pin the wide answer replaces the selection too, except a pick the rider made that is still listed (r2 P2).
        if let keep, aroundYou || riderPicked, !upgrade {
            // Same place, new numbers (its distance moved with the rider).
            selected = keep
            return
        }
        // A selection that is no longer listed gives way too, so the card and the polling follow the list (RV354 #4); an empty list clears it.
        if selected == nil || !aroundYou || upgrade || keep == nil {
            // The default that takes over is the store's pick, not the rider's: a later station may still upgrade it (RV365 P3-1).
            riderPicked = false
            // A rail or tube station nearby beats the bus stop outside the door as the thing to show first.
            setSelected(NearMeReach.defaultSelection(stations))
            framingRevision += 1
        }
    }

    private nonisolated static func fetchWide(_ provider: any TransitProvider, lat: Double, lon: Double, radius: Int, types: String,
                                              retryAfter: Duration, deadlines: any DeadlineScheduler) async -> Result<[Station], ProviderError> {
        // A 3 km TfL search is slow uncached; one retry covers a timeout before giving up.
        var failure: ProviderError = .offline
        for attempt in 0..<2 {
            do throws(ProviderError) {
                return .success(try await provider.nearbyStations(lat: lat, lon: lon, radius: radius, types: types))
            } catch {
                failure = error
            }
            if attempt == 0 {
                do { try await deadlines.pause(for: retryAfter) } catch { return .failure(failure) }
            }
        }
        return .failure(failure)
    }

    private nonisolated static func fetchBuses(_ provider: any TransitProvider, lat: Double, lon: Double, radius: Int, include: Bool,
                                               retryAfter: Duration, deadlines: any DeadlineScheduler) async -> [Station]? {
        guard include else { return [] }
        for attempt in 0..<2 {
            do throws(ProviderError) {
                return try await provider.nearbyStations(lat: lat, lon: lon, radius: radius, types: "bus")
            } catch {
                if attempt == 0 {
                    do { try await deadlines.pause(for: retryAfter) } catch { return nil }
                }
            }
        }
        return nil
    }

    // MARK: Departures

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = nil
        guard active, let station = selected else { return }
        let interval = timing.poll, deadlines = deadlines
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.fetchDepartures(for: station)
                do { try await deadlines.pause(for: interval) } catch { return }
            }
        }
    }

    private func fetchDepartures(for station: Station) async {
        let provider = provider
        let rail = linked[station.id]
        let modes = boardModes(station)
        let primary = await provider.stationArrivals(stationID: station.id, modes: modes)
        let twin = rail == nil ? nil : await provider.stationArrivals(stationID: rail?.id ?? "", modes: nil)
        // Only the station still selected may be written; the rider has moved on from any other.
        guard !Task.isCancelled, station.id == selected?.id else { return }
        apply(primary, twin: twin, hasTwin: rail != nil, station: station)
    }

    private func apply(_ primary: FetchResult<[Departure]>, twin: FetchResult<[Departure]>?, hasTwin: Bool, station: Station) {
        let kept = departures.stationID == station.id ? departures : .loading(station.id)
        // Review of #354: only a fresh twin is merged. Its stale or offline rows are older than the primary's, and one
        // fetch time counts the whole card down, so they would show as live and complete; the card says they are missing.
        let freshTwinRows: [Departure]? = if case .fresh(let rows, _)? = twin { rows } else { nil }
        let twinRows = freshTwinRows ?? []
        let missing = hasTwin && freshTwinRows == nil
        let twinNotice = Self.twinNotice(twin)
        func merged(_ rows: [Departure]) -> [Departure] { Self.sorted(rows + twinRows) }
        var next = kept
        next.stationID = station.id
        next.linkedRailMissing = missing
        switch primary {
        case .fresh(let rows, let asOf):
            next.rows = merged(rows)
            next.fetchedAt = older(asOf, twin)
            next.freshness = .live
            next.notice = twinNotice
        case .stale(let rows, let age, let because):
            next.rows = merged(rows)
            next.fetchedAt = now().addingTimeInterval(-Double(age.components.seconds))
            next.freshness = .old(offline: false)
            next.notice = Self.joined(Self.notice(because), twinNotice)
        case .offline(let last, let since):
            if let last {
                next.rows = merged(last)
                next.fetchedAt = since
                next.freshness = .old(offline: true)
            } else if kept.rows.isEmpty && kept.fetchedAt == nil {
                next.freshness = .unavailable(offline: true)
            } else {
                next.freshness = .old(offline: true)
            }
            next.notice = twinNotice
        case .refused(let reason):
            if kept.fetchedAt == nil { next.freshness = .unavailable(offline: false) } else { next.freshness = .old(offline: false) }
            next.notice = Self.joined(Self.notice(reason), twinNotice)
        }
        departures = next
    }

    private static func notice(_ reason: Reason) -> String? { reason.code == "partial" ? reason.detail : nil }

    /// R208 for the linked twin: what its board could not fetch is kept, whether its rows were used or not.
    private static func twinNotice(_ twin: FetchResult<[Departure]>?) -> String? {
        switch twin {
        case .stale(_, _, let because)?: notice(because)
        case .refused(let reason)?: notice(reason)
        default: nil
        }
    }

    private static func joined(_ a: String?, _ b: String?) -> String? {
        switch (a, b) {
        case (let a?, let b?): a == b ? a : "\(a); \(b)"
        default: a ?? b
        }
    }

    private func older(_ date: Date, _ twin: FetchResult<[Departure]>?) -> Date {
        guard let twin else { return date }
        switch twin {
        case .fresh(_, let at): return min(date, at)
        // A twin that is not fresh is not merged (see apply), so it does not move the card's fetch time.
        default: return date
        }
    }

    /// Soonest first, by when each leaves (not by the seconds each list was counted at).
    private static func sorted(_ rows: [Departure]) -> [Departure] {
        rows.enumerated().sorted {
            let a = DepartureFormatting.date(fromISO8601: $0.element.expectedAt)?.timeIntervalSince1970 ?? .infinity
            let b = DepartureFormatting.date(fromISO8601: $1.element.expectedAt)?.timeIntervalSince1970 ?? .infinity
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    private nonisolated static func metres(_ a: (Double, Double), _ b: (lat: Double, lon: Double)) -> Double {
        RoutePath.metres(Coordinate(latitude: a.0, longitude: a.1), Coordinate(latitude: b.lat, longitude: b.lon))
    }
}
