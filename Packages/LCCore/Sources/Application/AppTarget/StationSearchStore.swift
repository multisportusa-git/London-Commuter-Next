import Domain
import Foundation
import Observation

/// Find a Station (the sheet every place is picked with): the app's own list at once, the broker's rows below it, and the
/// stations around the phone for its map.
@Observable
@MainActor
public final class StationSearchStore {
    public private(set) var results: [Station] = []
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    /// One line under the list when the broker could not add its rows (Change 229): the stations shown are all there is.
    public private(set) var listNotice: String?
    /// Whether Return may open the first result (not a guess at a typo).
    public private(set) var topIsSure = false
    public private(set) var nearby: [Station] = []
    @ObservationIgnored private let broker: any BrokerAPI
    @ObservationIgnored private let search: StationSearch?
    /// Change 244 (R277): a QA launch records into the scratch, never the rider's prefs.
    @ObservationIgnored private let recents: RecentStations

    public init(broker: any BrokerAPI, search: StationSearch?, recents: RecentStations) {
        self.broker = broker; self.search = search; self.recents = recents
    }

    /// What the broker is still to be asked for a query.
    public struct Ask: Sendable {
        let query: String
        let answer: LocalStationSearch?
        var local: [Station] { answer?.stations ?? [] }
    }

    /// Change 229 (JB: "route the legacy Stations search through the new ranker"): from two letters the app's own
    /// station list answers at once, typos and short names included, ranked; the broker's answer (bus stops, and
    /// anything the list lacks) follows below it, asked for the name the query was read as. The caller waits for the
    /// typing to stop, then passes what this returns to `finish`; nil: nothing to ask.
    /// `enabledModes`: Settings' modes (`clean`); `favourites` and `here` rank.
    public func begin(_ text: String, favourites: [Station], here: Coordinate?, enabledModes: Set<String>) -> Ask? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard SearchText.isSearchable(trimmed) else {
            results = []
            errorMessage = nil
            isLoading = false
            return nil
        }
        let context = StationSearchContext(favouriteIDs: Set(favourites.map(\.id)), recentIDs: recents.load().map(\.id),
                                           lat: here?.latitude, lon: here?.longitude)
        let ask = Ask(query: trimmed, answer: search?.local(trimmed, context: context))
        results = StationSearchCleanup.clean(ask.local, enabledModes: enabledModes)
        errorMessage = nil
        isLoading = results.isEmpty
        topIsSure = ask.answer?.topIsSure ?? false
        listNotice = nil
        return ask
    }

    public func finish(_ ask: Ask, enabledModes: Set<String>) async {
        // The tidy-up applies to the local rows first, so a hub the settings hide is not also dropped from the broker's.
        let shown = StationSearchCleanup.clean(ask.local, enabledModes: enabledModes)
        do {
            var stations = try await broker.searchStations(query: ask.answer?.brokerQuery ?? ask.query)
            // The query as typed, always; then the name it was read as, for an alias too, or when the typed query finds
            // nothing (TfL's search has no typo tolerance). A failure of the second leaves the first's answer.
            if let name = ask.answer?.alsoAsk ?? (stations.isEmpty ? ask.answer?.askIfEmpty : nil), !Task.isCancelled,
               let more = try? await broker.searchStations(query: name) {
                let have = Set(stations.map(\.id))
                stations += more.filter { !have.contains($0.id) }
            }
            guard !Task.isCancelled else { return }
            // The local rows stay first, as they were; the broker's own copies of them are dropped.
            let merged = search.map { $0.merge(local: shown, broker: stations, query: ask.query).map { $0.station } } ?? stations
            results = StationSearchCleanup.clean(merged, enabledModes: enabledModes)
            listNotice = nil
        } catch {
            guard !Task.isCancelled else { return }
            if shown.isEmpty {
                errorMessage = (error as? BrokerError)?.errorDescription ?? "Unknown error: \(error.localizedDescription)"
            } else {
                // Stations from the app's own list stay, said to be all there is (data honesty: bus stops are missing).
                let offline = (error as? URLError)?.code == .notConnectedToInternet || (error as? URLError)?.code == .networkConnectionLost
                listNotice = (offline ? CopyKey.stateOfflineStationsOnly : CopyKey.stateSearchFailed).text()
            }
        }
        if !Task.isCancelled { isLoading = false }
    }

    /// The stations around the phone, for the map. Supplementary to the search: a failed lookup keeps the pins there are.
    public func loadNearby(_ fix: LocationFix, radius: Int, types: String?) async {
        if let found = try? await broker.fetchNearbyStations(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                             radius: radius, types: types) { nearby = found }
    }

    /// A station was picked: remembered, for the next search.
    public func picked(_ station: Station) { recents.record(station) }
}
