@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// Change 239 (E3): the Stations tab opens the new Find / Near me (Labs `newNearMe`) on Change 229's smart search.
// With no search typed the screen is Near me: favourites, recent and what is close. Its failure modes:
// location off, nothing near, offline, a failed lookup, and permission taken away. None may crash, freeze, or show a
// stale answer as if it were fresh (CLAUDE.md, robustness at every level).

/// `nearbyStations` answers one scripted outcome per call; everything else is unused.
final class NearbyScriptProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [Result<[Station], ProviderError>]
    private(set) var calls = 0
    init(_ outcomes: [Result<[Station], ProviderError>]) { self.outcomes = outcomes }

    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
        let next = lock.withLock { () -> Result<[Station], ProviderError> in
            calls += 1
            return outcomes.isEmpty ? .failure(.offline) : outcomes.removeFirst()
        }
        return try next.get()
    }
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { .refused(Reason("unscripted")) }
    func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("unscripted")) }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("unscripted")) }
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("unscripted")) }
}

@Suite("Change 239: Stations tab on the new Find / Near me")
@MainActor
struct NearMeChange239Tests {
    static let bank = Station(id: "HUBBAN", name: "Bank")
    static let charlton = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])

    func store(_ outcomes: [Result<[Station], ProviderError>], favourites: [Station] = []) -> (FindBoardStore, NearbyScriptProvider) {
        let p = NearbyScriptProvider(outcomes)
        return (FindBoardStore(provider: p, favourites: favourites, search: nil, now: { Date() }), p)
    }

    /// Waits for the lookup to land (it runs on a task).
    func settle(_ s: FindBoardStore, calls: Int = 1, _ p: NearbyScriptProvider) async {
        for _ in 0..<100 where p.calls < calls { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(60))
    }

    func nearbyRows(_ s: FindBoardStore) -> [StationRowModel] { s.model.sections.first { $0.section == .nearby }?.rows ?? [] }

    // location off or restricted.
    @Test func locationOffSaysSoAndKeepsFavourites() {
        let (s, _) = store([], favourites: [Self.charlton])
        s.updateLocation(.denied)
        #expect(s.model.searchState == Phrase(.findNearbyNoLocation))
        #expect(s.model.sections.map(\.section) == [.favourites], "favourites still answer; no nearby section")
    }

    // nothing near.
    @Test func nothingNearSaysSoNotBlank() async {
        let (s, p) = store([.success([])])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        #expect(s.model.searchState == Phrase(.findNearbyNone))
        #expect(nearbyRows(s).isEmpty)
    }

    // offline and never loaded: says nothing was loaded, not "nothing near".
    @Test func offlineWithNothingLoadedSaysOffline() async {
        let (s, p) = store([.failure(.offline)])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        #expect(s.model.searchState == Phrase(.findNearbyOfflineNone))
        #expect(nearbyRows(s).isEmpty)
    }

    // stale data: offline after rows loaded keeps them, said to be old (data-honesty rule 4).
    @Test func offlineAfterRowsKeepsThemMarkedCached() async {
        let (s, p) = store([.success([Self.bank]), .failure(.offline)])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        #expect(nearbyRows(s).map(\.id) == ["HUBBAN"])
        #expect(nearbyRows(s).first?.name.source.isLive == true, "fresh while fresh")
        s.updateLocation(.fix(lat: 51.5001, lon: -0.1))
        await settle(s, calls: 2, p)
        let rows = nearbyRows(s)
        #expect(rows.map(\.id) == ["HUBBAN"], "the last answer stays")
        if case .cached = rows.first?.name.source {} else { Issue.record("kept rows must be marked cached, not live") }
        #expect(s.model.searchState?.key == CopyKey.findNearbyOffline, "and said to be old")
    }

    // A failed (not offline) lookup keeps the rows too and says so.
    @Test func failedLookupKeepsRowsAndSaysSo() async {
        let (s, p) = store([.success([Self.bank]), .failure(.upstream(status: 503))])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        s.updateLocation(.fix(lat: 51.5001, lon: -0.1))
        await settle(s, calls: 2, p)
        #expect(nearbyRows(s).map(\.id) == ["HUBBAN"])
        #expect(s.model.searchState == Phrase(.findNearbyFailed))
    }

    // permission taken away: the last fix's rows go too (as R285: they went on placing the rider).
    @Test func permissionRevokedDropsNearbyRows() async {
        let (s, p) = store([.success([Self.bank])])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        #expect(nearbyRows(s).count == 1)
        s.updateLocation(.denied)
        #expect(nearbyRows(s).isEmpty)
        #expect(s.model.searchState == Phrase(.findNearbyNoLocation))
    }

    // Recovery clears the note.
    @Test func recoveryClearsTheNote() async {
        let (s, p) = store([.failure(.offline), .success([Self.bank])])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        s.updateLocation(.fix(lat: 51.5001, lon: -0.1))
        await settle(s, calls: 2, p)
        #expect(s.model.searchState == nil)
        #expect(nearbyRows(s).first?.name.source.isLive == true)
    }

    // Waiting for a first fix: loading, never a frozen blank.
    @Test func waitingForAFixSaysLoading() {
        let (s, _) = store([])
        s.updateLocation(.waiting)
        #expect(s.model.searchState == Phrase(.stateLoading))
    }

    // Review 1: waiting for a fix after a failed lookup keeps the old rows marked cached, not live or "loading".
    @Test func waitingAfterAFailureKeepsCachedRows() async {
        let (s, p) = store([.success([Self.bank]), .failure(.offline)])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        s.updateLocation(.fix(lat: 51.5001, lon: -0.1))
        await settle(s, calls: 2, p)
        s.updateLocation(.waiting)
        if case .cached = nearbyRows(s).first?.name.source {} else { Issue.record("rows must stay cached") }
        #expect(s.model.searchState?.key == CopyKey.findNearbyOffline)
    }

    // Review 1: the host retries a failed lookup at the next fix, and not after one that worked.
    @Test func retryIsOfferedOnlyAfterAFailure() async {
        let (s, p) = store([.failure(.offline), .success([Self.bank])])
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, p)
        #expect(s.nearMeNeedsRetry)
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s, calls: 2, p)
        #expect(!s.nearMeNeedsRetry)
    }

    // Review 1: the Board's find sheet uses loadNearby: silent as before, a failure leaves the section out, no note.
    @Test func loadNearbyStaysSilent() async {
        let (s, p) = store([.success([Self.bank]), .failure(.offline)])
        s.loadNearby(lat: 51.5, lon: -0.1)
        await settle(s, p)
        #expect(nearbyRows(s).count == 1 && s.model.searchState == nil)
        s.loadNearby(lat: 51.5, lon: -0.1)
        await settle(s, calls: 2, p)
        #expect(nearbyRows(s).isEmpty && s.model.searchState == nil)
    }

    // Review 2: coming back to the tab shows today's saved stations and no old query.
    @Test func refreshTakesCurrentFavouritesAndClearsTheQuery() {
        let (s, _) = store([], favourites: [])
        s.send(.setQuery("ba"))
        #expect(s.model.query.value == "ba")
        s.refresh(favourites: [Self.charlton])
        #expect(s.model.query.value == "")
        #expect(s.model.sections.first?.section == .favourites)
        #expect(s.model.sections.first?.rows.map(\.id) == ["CTN"])
    }

    // Near-me status never leaks into a search: typing shows the search's own state.
    @Test func typingHidesTheNearMeNote() {
        let (s, _) = store([])
        s.updateLocation(.denied)
        s.send(.setQuery("ba"))
        #expect(s.model.searchState != Phrase(.findNearbyNoLocation))
    }

    // Built and (N9, K13) on by default; an explicit off, Classic and safe mode keep the legacy Stations screen.
    @Test func flagIsBuiltAndOnByDefault() {
        #expect(LabsFlag.built.contains(.newNearMe))
        #expect(LabsFlag.defaultOn.contains(.newNearMe), "N9: parity a-d verified on the phone (K13), so Near me is the default Stations tab")
    }

    /// The app target is not built by `swift test`: the routing is checked from source (as Change 229's legacy search).
    static func source(_ file: String) throws -> String { try SourceTree.read(file) }

    @Test func stationsTabRoutesByTheFlag() throws {
        let s = try Self.source("ContentView.swift")
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(s.contains("AppAmbient.labs.isOn(.newNearMe)"))
        #expect(try Self.source("LondonCommuterScene.swift").contains("AppAmbient.labs = LabsFlags.shared"))
        #expect(s.contains("newNearMeTab"), "flag on: the Find / Near me host")
        #expect(s.contains("NearbyView()"), "flag off: the legacy screen, unchanged")
        #expect(s.contains("store.updateLocation(.denied)"), "a denied permission reaches the store")
        #expect(s.contains("store.updateLocation(.fix("), "and a fix")
        #expect(s.contains("store.updateLocation(.waiting)"), "and waiting for one")
        #expect(s.contains("commute.selectedTab = .board"), "opening a station shows its board")
    }
}
