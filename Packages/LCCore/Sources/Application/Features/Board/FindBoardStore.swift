import Domain
import Foundation
import Observation

/// Find a board (S3.3): favourites, recent and nearby with no query; search results as the person types. The only
/// place its intents act.
///
/// Change 229 (JB: "half the time the user is doing this with one hand, while moving in a queue"): from two letters,
/// the app's own station list answers at once, typos and short names included ("kngs cross", "kings x"), ranked by
/// how well it matches, then saved, recent and close by; the broker's answer (bus stops, and anything the list lacks)
/// follows below it, debounced, asked for the name the query was read as. Nothing above the thumb moves when it lands.
@MainActor
@Observable
public final class FindBoardStore {
    public private(set) var model: FindBoardModel

    /// A station was chosen.
    @ObservationIgnored public var onOpen: ((Station) -> Void)?
    @ObservationIgnored public var onDismiss: (() -> Void)?

    @ObservationIgnored private let provider: any TransitProvider
    @ObservationIgnored private var favourites: [Station]
    /// nil when the app's own list could not be read (R384): the broker alone, as before Change 229.
    @ObservationIgnored private let search: StationSearch?
    /// Where opened stations are remembered (the app passes `.standard`); nil remembers nothing.
    @ObservationIgnored private let recentsStore: RecentStations?
    @ObservationIgnored private var recent: [Station]
    @ObservationIgnored private var query = ""
    @ObservationIgnored private var local: LocalStationSearch?
    @ObservationIgnored private var results: LoadState<[Station]> = .empty(Reason("noQuery"))
    @ObservationIgnored private var nearby: [Station] = []
    /// When `nearby` last loaded; rows older than a failed lookup are shown as cached from then.
    @ObservationIgnored private var nearbyAt: Date?
    @ObservationIgnored private var nearStatus: NearStatus = .idle
    @ObservationIgnored private(set) var lookupTask: Task<Void, Never>?
    @ObservationIgnored private var here: (lat: Double, lon: Double)?
    @ObservationIgnored private var found: [String: Station] = [:]
    /// When the results last loaded: an offline search keeps them, said to be that old (data-honesty rule 4).
    @ObservationIgnored private var resultsAt: Date?
    /// Times the typing debounce.
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    @ObservationIgnored private(set) var searchTask: Task<Void, Never>?
    /// Where "now" comes from (Device's clock, wired by the caller): when the lists were found.
    @ObservationIgnored private let now: () -> Date

    /// The Settings > Modes choice as the broker's `modes` param (nil = every mode): search results and nearby stations
    /// served by no mode in it are not listed (P1-E-4). Saved and recent stations are the person's own and stay.
    public var modesParam: String? {
        didSet { if modesParam != oldValue { rebuild() } }
    }

    public init(provider: any TransitProvider, favourites: [Station], search: StationSearch?,
                recents: RecentStations? = nil, deadlines: any DeadlineScheduler, now: @escaping () -> Date) {
        self.provider = provider
        self.deadlines = deadlines
        self.now = now
        self.favourites = favourites
        self.search = search
        self.recentsStore = recents
        self.recent = recents?.load() ?? []
        self.model = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: favourites, nearby: [],
                                         favouriteIDs: Set(favourites.map(\.id)), now: now())
        for s in favourites + recent { found[s.id] = s }
        rebuild()
    }

    /// The Stations tab is shown again (Change 239): the current saved stations and recents, and no old query.
    public func refresh(favourites: [Station]) {
        searchTask?.cancel()
        self.favourites = favourites
        for s in favourites { found[s.id] = s }
        recent = recentsStore?.load() ?? recent
        query = ""
        local = nil
        results = .empty(Reason("noQuery"))
        rebuild()
    }

    /// What the host knows of where the person is (Change 239): the phone's permission and fix, passed through.
    public enum NearMeLocation: Equatable, Sendable {
        /// Allowed, but no fix yet.
        case waiting
        /// Location is off or restricted for the app.
        case denied
        case fix(lat: Double, lon: Double)
    }

    /// How the Near me lookup stands: said above the no-query list (never silence), and never shown with a search.
    private enum NearStatus: Equatable {
        case idle, noLocation, loading, loaded, offline, failed
    }

    /// The host's word on location. A fix asks the broker for what is near (best effort: a failure keeps the last rows,
    /// marked old, and says so; it does not block search); a denial drops the rows at once (R285: the last fix must not
    /// go on placing the rider); the place also ranks close stations up in search.
    public func updateLocation(_ location: NearMeLocation) {
        switch location {
        case .waiting:
            if nearStatus == .idle || nearStatus == .noLocation { nearStatus = .loading }
            rebuild()
        case .denied:
            lookupTask?.cancel()
            here = nil
            nearby = []
            nearbyAt = nil
            nearStatus = .noLocation
            rebuild()
        case .fix(let lat, let lon):
            lookUp(lat: lat, lon: lon, announce: true)
        }
    }

    /// Where the person is, for ranking search only (Change 252a): the Near me screen does its own nearby lookup, so
    /// this asks the broker nothing and leaves the rows as they are.
    public func setSearchOrigin(lat: Double, lon: Double) { here = (lat, lon) }
    public func clearSearchOrigin() { here = nil }

    /// Stations the host has shown the person, so opening one from there keeps its place and name in recents.
    public func noteStations(_ stations: [Station]) { for s in stations { found[s.id] = s } }

    /// The last Near me lookup was offline or failed: the host asks again at the next fix, however small the move.
    public var nearMeNeedsRetry: Bool { nearStatus == .offline || nearStatus == .failed }

    /// Nearby stations around the person, and the two nearest bus stops.
    /// The Board's find sheet uses this one: silent, as before (a failure leaves the section out).
    public func loadNearby(lat: Double, lon: Double) {
        lookUp(lat: lat, lon: lon, announce: false)
    }

    private func lookUp(lat: Double, lon: Double, announce: Bool) {
        here = (lat, lon)
        if announce, nearbyAt == nil { nearStatus = .loading }
        rebuild()
        lookupTask?.cancel()
        lookupTask = Task { [weak self, provider] in
            let outcome: Result<[Station], ProviderError>
            do throws(ProviderError) {
                outcome = .success(try await provider.nearbyStations(lat: lat, lon: lon))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let n):
                let stops = n.filter { $0.stationKind == .busStop }
                self.nearby = Array(n.filter { $0.stationKind != .busStop }.prefix(5)) + Array(stops.prefix(2))
                for s in self.nearby { self.found[s.id] = s }
                self.nearbyAt = self.now()
                if announce { self.nearStatus = .loaded }
            case .failure(let error):
                guard announce else { self.nearby = []; break }
                // The last good rows stay, said to be old (data-honesty rule 4); with none, it says so.
                self.nearStatus = error == .offline ? .offline : .failed
            }
            // Where the person is ranks the next search; the rows already on screen stay where they are (R386).
            self.rebuild()
        }
    }

    public func send(_ intent: Intent) {
        switch intent {
        case .setQuery(let q):
            query = q
            startSearch()
        case .openBoard(let id, let name):
            let station = found[id] ?? Station(id: id, name: name)
            if let recentsStore {
                recentsStore.record(station)
                recent = recentsStore.load()
            }
            onOpen?(station)
        case .dismiss:
            onDismiss?()
        default:
            break
        }
        rebuild()
    }

    private var context: StationSearchContext {
        StationSearchContext(favouriteIDs: Set(favourites.map(\.id)), recentIDs: recent.map(\.id), lat: here?.lat, lon: here?.lon)
    }

    private func startSearch() {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard SearchText.isSearchable(q) else {
            local = nil
            results = .empty(Reason("noQuery"))
            return
        }
        local = search?.local(q, context: context)
        for s in local?.stations ?? [] { found[s.id] = s }
        // The broker's earlier rows stay while it answers this query only where they still answer it (R381: "bank"'s
        // rows are not shown under "victoria").
        let kept = (results.value ?? []).filter { StationSearch.stillMatches($0, query: q) }
        results = kept.isEmpty ? .loading : results.map { $0.filter { StationSearch.stillMatches($0, query: q) } }
        let ask = local?.brokerQuery ?? q
        let also = local?.alsoAsk, ifEmpty = local?.askIfEmpty
        searchTask = Task { [weak self, provider, deadlines] in
            do {
                try await deadlines.pause(for: .milliseconds(300)) // debounce typing
            } catch {
                return
            }
            // The query as typed, always; then the name it was read as, for an alias too, or when the typed query finds
            // nothing (TfL's search has no typo tolerance). A failure of the second leaves the first's answer.
            var fetched: Result<[Station], ProviderError>
            do throws(ProviderError) {
                fetched = .success(try await provider.searchStations(ask))
            } catch {
                fetched = .failure(error)
            }
            if case .success(let typed) = fetched, let name = also ?? (typed.isEmpty ? ifEmpty : nil), !Task.isCancelled {
                do throws(ProviderError) {
                    let more = try await provider.searchStations(name)
                    let have = Set(typed.map(\.id))
                    fetched = .success(typed + more.filter { !have.contains($0.id) })
                } catch {
                    // The second asking failed: the first's answer stands.
                }
            }
            guard let self, !Task.isCancelled, self.query.trimmingCharacters(in: .whitespaces) == q else { return }
            let outcome: LoadState<[Station]>
            switch fetched {
            case .success(let r):
                outcome = .loaded(r)
                self.resultsAt = self.now()
                for s in r { self.found[s.id] = s }
            case .failure(let error) where error == .offline:
                // Offline: the last results that still answer this query stay, with when they loaded; with none,
                // the app's own stations, or it says nothing was loaded.
                let last = (self.results.value ?? []).filter { StationSearch.stillMatches($0, query: q) }
                outcome = .offline(lastGood: last.isEmpty ? nil : last, since: last.isEmpty ? self.now() : (self.resultsAt ?? self.now()))
            case .failure(let error):
                outcome = .failed(error.reason)
            }
            self.results = outcome
            self.rebuild()
        }
    }

    private func rebuild() {
        // Stations no enabled mode serves are not listed (P1-E-4); saved and recent ones are the person's own and stay.
        func kept(_ stations: [Station]) -> [Station] { stations.filter { ModeSelection.matches($0, param: modesParam) } }
        let localRows = kept(local?.stations ?? [])
        // The broker's rows the local answer does not already have, stations before bus stops (R386).
        let broker = results.map { r in
            kept(search.map { s in s.merge(local: localRows, broker: kept(r), query: query).filter { !$0.isLocal }.map { $0.station } } ?? r)
        }
        let nearby = kept(self.nearby)
        let favouriteIDs = Set(favourites.map(\.id))
        model = FindBoardModel.make(query: query, results: broker, favourites: favourites, nearby: nearby,
                                    favouriteIDs: favouriteIDs, now: now(), local: localRows,
                                    recent: Array(recent.filter { !favouriteIDs.contains($0.id) }.prefix(3)),
                                    searching: SearchText.isSearchable(query), correctedName: local?.correctedName,
                                    topHitSure: local?.topIsSure ?? true, nearbyNote: nearNote,
                                    nearbyCachedSince: nearStatus == .offline || nearStatus == .failed ? nearbyAt : nil)
    }

    private var nearNote: Phrase? {
        switch nearStatus {
        case .idle: nil
        case .noLocation: Phrase(.findNearbyNoLocation)
        case .loading: Phrase(.stateLoading)
        case .loaded: nearby.contains { ModeSelection.matches($0, param: modesParam) } ? nil : Phrase(.findNearbyNone)
        case .offline: nearbyAt.map { Phrase(.findNearbyOffline, text: ["time": BoardFormat.clock($0)]) } ?? Phrase(.findNearbyOfflineNone)
        case .failed: Phrase(.findNearbyFailed)
        }
    }
}
