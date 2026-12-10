@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// Change 170 review (#214): the live Find store, not only the Theme Lab catalogue, keeps the last search results when a
// later search finds the phone offline, said to be old (data-honesty rule 4). Before the fix it passed
// `.offline(lastGood: nil, …)`, so the results vanished and the sheet said nothing had loaded.
// Change 229: these run the broker path alone (`search: nil`, also the store's fallback when the app's own station list
// cannot be read, R384); FindSmartSearchChange229Tests covers the same states with that list.

/// Search answers one at a time: each call takes the next scripted outcome.
final class SequencedSearchProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [Result<[Station], ProviderError>]
    init(_ outcomes: [Result<[Station], ProviderError>]) { self.outcomes = outcomes }

    func searchStations(_ query: String) async throws(ProviderError) -> [Station] {
        let next = lock.withLock { outcomes.isEmpty ? Result<[Station], ProviderError>.failure(.offline) : outcomes.removeFirst() }
        return try next.get()
    }
    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { .refused(Reason("unscripted")) }
    func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("unscripted")) }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("unscripted")) }
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("unscripted")) }
}

@Suite("Find keeps its last results offline (Change 170 review)")
@MainActor
struct FindBoardStoreOfflineTests {
    /// Waits for the debounced search to land (it sleeps 300 ms before asking).
    func settle(_ store: FindBoardStore, until done: (FindBoardModel) -> Bool) async {
        for _ in 0..<100 where !done(store.model) { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func offlineAfterAResultKeepsTheResultsSaidToBeOld() async {
        let woolwich = Station(id: "910GWOLWXR", name: "Woolwich")
        let store = FindBoardStore(provider: SequencedSearchProvider([.success([woolwich]), .failure(.offline)]), favourites: [], search: nil, now: { Date() })
        store.send(.setQuery("Wool"))
        await settle(store) { $0.sections.contains { $0.section == .results } }
        #expect(store.model.sections.contains { $0.section == .results }, "the first search shows its result")

        store.send(.setQuery("Woolw"))
        await settle(store) { $0.searchState != nil && $0.searchState != Phrase(.stateLoading) }
        let results = store.model.sections.first { $0.section == .results }?.rows ?? []
        #expect(results.count == 1, "offline: the last results stay on screen, not dropped")
        let line = store.model.searchState?.text() ?? ""
        #expect(line.hasPrefix("Offline"), "offline: they are said to be old, got '\(line)'")
    }

    @Test func offlineWithNothingLoadedSaysSo() async {
        let store = FindBoardStore(provider: SequencedSearchProvider([.failure(.offline)]), favourites: [], search: nil, now: { Date() })
        store.send(.setQuery("Wool"))
        await settle(store) { $0.searchState != nil && $0.searchState != Phrase(.stateLoading) }
        #expect(!store.model.sections.contains { $0.section == .results })
        #expect(store.model.searchState == Phrase(.stateOfflineNoData))
    }
}
