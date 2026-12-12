@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// KS2 (KF P2-1, REVIEW-434): the Rail pill must find a DLR / Overground / Underground hub whose National Rail twin stands on the same
// spot in SEARCH, as it does in the Near me list (NearMeStore.matchesFilter passes the twin's modes). Obvious intent: search matches
// the list. The twin is found among every station the search model is given (results, the app's own list, nearby, saved, recent), by
// the same rule the list uses (NearMeReach.linkedRail: same name key, within 400 m).

@Suite("KS2: search rows carry the linked National Rail twin's modes", .endsAHang)
@MainActor
struct SearchRailTwinKS2Tests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    typealias St = NearMeStoreTests

    private let dlr = St.st("940GZZDLWWA", "Woolwich Arsenal", d: 120, lat: 51.4888, lon: 0.0692, modes: ["dlr"])
    private let rail = St.st("WWA", "Woolwich Arsenal", d: 100, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])

    private func make(results: [Station] = [], local: [Station] = [], nearby: [Station] = [], favourites: [Station] = [],
                      recent: [Station] = [], query: String = "woolwich") -> FindBoardModel {
        FindBoardModel.make(query: query, results: .loaded(results), favourites: favourites, nearby: nearby,
                            favouriteIDs: Set(favourites.map(\.id)), now: now, local: local, recent: recent, searching: !query.isEmpty)
    }

    private func rows(_ m: FindBoardModel) -> [StationRowModel] { m.sections.flatMap(\.rows) }
    private func row(_ id: String, in m: FindBoardModel) -> StationRowModel? { rows(m).first { $0.id == id } }

    @Test func aDLRHubWithANationalRailTwinInTheResultsShowsUnderRailAndStillUnderDLR() {
        let m = make(results: [dlr, rail])
        let hub = row(dlr.id, in: m)
        #expect(hub?.filterModes == [.dlr, .rail])
        #expect(StationModeFilter.visible(rows(m), selected: [.rail]).map(\.id).contains(dlr.id))
        #expect(StationModeFilter.visible(rows(m), selected: [.dlr]).map(\.id).contains(dlr.id))
    }

    @Test func theTwinCanComeFromTheAppsOwnListOrNearbyOrSavedOrRecentNotOnlyTheBrokersResults() {
        #expect(row(dlr.id, in: make(results: [dlr], local: [rail]))?.filterModes == [.dlr, .rail])
        #expect(row(dlr.id, in: make(local: [dlr], nearby: [rail]))?.filterModes == [.dlr, .rail])
        #expect(row(dlr.id, in: make(results: [dlr], recent: [rail]))?.filterModes == [.dlr, .rail])
        // The same in the favourites / recent / near sections shown with no query.
        let empty = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [dlr], nearby: [rail], favouriteIDs: [dlr.id],
                                        now: now, searching: false)
        #expect(row(dlr.id, in: empty)?.filterModes == [.dlr, .rail])
    }

    @Test func aSameNamedRailStationFarAwayIsNotATwin() {
        let far = St.st("WWA", "Woolwich Arsenal", d: 100, lat: 51.55, lon: 0.0690, modes: ["national-rail"])   // ~7 km
        let m = make(results: [dlr, far])
        #expect(row(dlr.id, in: m)?.filterModes == [.dlr])
        #expect(!StationModeFilter.visible(rows(m), selected: [.rail]).map(\.id).contains(dlr.id))
    }

    @Test func aDifferentlyNamedRailStationOnTheSameSpotIsNotATwin() {
        let other = St.st("XYZ", "Plumstead", d: 100, lat: 51.4890, lon: 0.0692, modes: ["national-rail"])
        #expect(row(dlr.id, in: make(results: [dlr, other]))?.filterModes == [.dlr])
    }

    @Test func noTwinNoCoordinatesAndAnEmptyAnswerChangeNothingAndNeverCrash() {
        #expect(row(dlr.id, in: make(results: [dlr]))?.filterModes == [.dlr])
        let blind = Station(id: "WWA", name: "Woolwich Arsenal", modes: ["national-rail"], lat: nil, lon: nil, distanceM: nil, kind: "station")
        #expect(row(dlr.id, in: make(results: [dlr, blind]))?.filterModes == [.dlr])
        #expect(rows(make(results: [])).isEmpty)
        #expect(rows(make(query: "")).isEmpty)
    }

    @Test func theRailStationItselfKeepsItsOwnModesOnly() {
        let m = make(results: [dlr, rail])
        #expect(row(rail.id, in: m)?.filterModes == [.rail])
    }

    @Test func searchAndTheNearListAgreeOnWhichPlacesTheRailPillKeeps() async {
        // The list's rule, applied to the same two stations.
        let provider = NearMeProvider()
        provider.handler = { _ in .success([self.dlr, self.rail]) }
        let defaults = UserDefaults(suiteName: "ks2.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let store = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"), timing: St.timing, deadlines: NearMeStoreTests.deadlines(), now: { self.now })
        store.updateLocation(.fix(St.here))
        await waitForLookup(store)
        store.toggleFilter(.rail)
        let listKeeps = [dlr, rail].filter { store.matchesFilter($0) }.map(\.id)
        let m = make(results: [dlr, rail])
        let searchKeeps = StationModeFilter.visible(rows(m), selected: [.rail]).map(\.id)
        #expect(Set(searchKeeps) == Set(listKeeps))
        #expect(searchKeeps.contains(dlr.id))
    }
}
