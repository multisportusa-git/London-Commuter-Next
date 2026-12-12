@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// KF (JB 21 Oct 12:29): the mode filter pills on the Stations page: which modes a place serves, which places a selection shows,
// and how the store and the model builder carry the selection into the map, the card, the list and the rider's halo.

@Suite("KF: Stations mode filter", .endsAHang)
@MainActor
struct StationsModeFilterKFTests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    typealias St = NearMeStoreTests

    private func store(saved: NearbyCache? = nil, _ stations: [Station] = [], buses: [Station] = []) async -> (NearMeStore, NearMeProvider) {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? buses : stations) }
        let defaults = UserDefaults(suiteName: "kf.\(UUID().uuidString)")!
        let cache = NearbyCacheStore(defaults: defaults)
        if let saved { cache.save(saved) }
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: cache, settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                            timing: St.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        return (s, provider)
    }

    private func loaded(_ stations: [Station], buses: [Station] = []) async -> NearMeStore {
        let (s, _) = await store(stations, buses: buses)
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        return s
    }

    private func build(_ s: NearMeStore, saved: [Station] = []) -> NearMeModel {
        NearMeModelBuilder.build(s, .init(saved: saved, now: now, gazetteer: StationGazetteer.bundled))
    }

    private func tube(_ id: String, d: Int) -> Station { St.st("940GZZLU\(id)", "Tube \(id)", d: d, modes: ["tube"]) }
    private func rail(_ crs: String, d: Int) -> Station { St.st(crs, "Rail \(crs)", d: d, lat: 51.4905, modes: ["national-rail"]) }
    private func ids(_ m: NearMeModel) -> [String] { m.markers.map(\.id) }
    private func rowIDs(_ m: NearMeModel) -> [String] { m.sections.flatMap { $0.rows.map(\.id) } }

    // MARK: modes(of:)

    @Test func modesAreWhatTheBrokerSaysIncludingALinkedTwinsAndNamedByKindAndPrefixOtherwise() {
        #expect(StationModeFilter.modes(of: tube("OXC", d: 10)) == [.tube])
        let hub = St.st("940GZZDLWWA", "Woolwich Arsenal", d: 10, modes: ["dlr"])
        #expect(StationModeFilter.modes(of: hub) == [.dlr])
        #expect(StationModeFilter.modes(of: hub, extra: ["national-rail"]) == [.dlr, .rail])
        #expect(StationModeFilter.modes(of: St.st("X", "Pier", d: 10, kind: "pier")) == [.ferry])
        #expect(StationModeFilter.modes(of: St.st("940GZZCRWWB", "Tram", d: 10, kind: "station")) == [.tram])
        #expect(StationModeFilter.modes(of: St.st("QQQQ", "Mystery", d: 10, kind: "station")).isEmpty)
        let all = St.st("A", "All", d: 10, modes: ["bus", "tube", "elizabeth-line", "overground", "dlr", "rail", "tram", "river-bus", "cable-car"])
        #expect(StationModeFilter.modes(of: all) == Set(StationModeFilter.allCases))
    }

    @Test func noFilterShowsEverythingAndASelectionShowsAPlaceWhenAnySelectedModeMatches() {
        #expect(StationModeFilter.matches([], selected: []))
        #expect(StationModeFilter.matches([.bus], selected: []))
        #expect(StationModeFilter.matches([.tube, .dlr], selected: [.dlr]))
        #expect(StationModeFilter.matches([.tube], selected: [.bus, .tube]))
        #expect(!StationModeFilter.matches([.tube], selected: [.bus]))
        #expect(!StationModeFilter.matches([], selected: [.bus]))   // unknown mode: shown only with no filter
    }

    @Test func namesAreInPillOrderForTheEmptyState() {
        #expect(StationModeFilter.names([.tube, .bus]) == "Bus or Underground")
        #expect(StationModeFilter.names([.ferry, .bus, .rail]) == "Bus, Rail or Ferry")
        #expect(StationModeFilter.names([]) == "")
        #expect(StationModeFilter.allCases.first == .bus)
    }

    // MARK: pill order and scroll cue (JB KF1, 21 Oct ~18:2x)

    @Test func thePillsAreInJBsOrderAndEveryServiceKeepsItsOwnPill() {
        #expect(StationModeFilter.allCases == [.bus, .rail, .elizabethLine, .tube, .dlr, .overground, .tram, .ferry, .cableCar])
        #expect(Set(StationModeFilter.allCases.map(\.rawValue)).count == 9)
        #expect(StationModeFilter.names([.tube, .bus, .elizabethLine]) == "Bus, Elizabeth line or Underground")
    }

    @Test func theScrollCueShowsOnlyWhileMoreRowIsHiddenToTheRight() {
        // content 900 wide in a 390 viewport: 510 is the end of the row.
        let table: [(CGFloat, Bool)] = [(0, true), (300, true), (510, false), (600, false), (-40, true), (509.5, false)]
        for (offset, shows) in table {
            #expect(FilterRowScrollCue.showsTrailing(contentWidth: 900, viewportWidth: 390, offset: offset) == shows, "offset \(offset)")
        }
        #expect(!FilterRowScrollCue.showsTrailing(contentWidth: 390, viewportWidth: 390, offset: 0))
        #expect(!FilterRowScrollCue.showsTrailing(contentWidth: 300, viewportWidth: 390, offset: 0))
    }

    @Test func theScrollCueIsHiddenFromVoiceOverAndNeverTakesATap() throws {
        let text = try SourceTree.read("NearMeFilterViews.swift")
        let after = try #require(text.range(of: "struct NearMeFilterScrollCue")).upperBound
        let cue = String(text[after...])
        #expect(cue.contains(".accessibilityHidden(true)"))
        #expect(cue.contains(".allowsHitTesting(false)"))
        #expect(cue.contains("chevron.forward"))
    }

    // MARK: Settings > Modes (KQ P1-E-4) and the pills together

    @Test func theNearbyListMustPassBothSettingsModesAndThePills() async {
        let s = await loaded([St.st("HUBBAN", "Bank", d: 300, modes: ["tube"]), St.st("HUBCAN", "Canning Town", d: 500, modes: ["dlr"]),
                              St.st("CTN", "Charlton", d: 900, modes: ["national-rail"])])
        func list(_ modes: String?) -> [String] { rowIDs(NearMeModelBuilder.build(s, .init(saved: [], now: now, modesParam: modes, gazetteer: StationGazetteer.bundled))) }
        #expect(list("tube,dlr") == ["HUBBAN", "HUBCAN"])                 // pills off: Settings alone decides
        s.toggleFilter(.dlr)
        #expect(list("tube,dlr") == ["HUBCAN"])                           // both agree on DLR
        #expect(list("tube").isEmpty)                                     // Settings has DLR off: the pill cannot bring it back
        s.toggleFilter(.dlr); s.toggleFilter(.rail)
        #expect(list("tube,dlr").isEmpty)                                 // the pill says Rail, Settings has Rail off
        #expect(list(nil) == ["CTN"])                                     // every mode on: the pill alone decides
    }

    // MARK: store

    @Test func theStoreTogglesSelectsSeveralAndClearsAndStartsEmpty() async {
        let s = await loaded([tube("A", d: 100)])
        #expect(s.modeFilter.isEmpty)
        s.toggleFilter(.bus); s.toggleFilter(.tube)
        #expect(s.modeFilter == [.bus, .tube])
        s.toggleFilter(.bus)
        #expect(s.modeFilter == [.tube])
        s.clearFilter()
        #expect(s.modeFilter.isEmpty)
        let fresh = await loaded([tube("A", d: 100)])
        #expect(fresh.modeFilter.isEmpty)   // not persisted: a relaunch is a new store
    }

    @Test func theSelectionSurvivesAModeSwitchADroppedPinAndANewLookup() async {
        let s = await loaded([tube("A", d: 100), rail("ABC", d: 200)])
        s.toggleFilter(.rail)
        s.mode = .list; s.mode = .map
        s.dropPin(lat: 51.49, lon: 0.04)
        await waitForLookup(s)
        s.updateLocation(.fix(St.near))
        await waitForLookup(s)
        #expect(s.modeFilter == [.rail])
    }

    @Test func theFilterIsNeverWrittenToDiskOrSceneStorage() throws {
        for file in ["CommuterFeatures/Board/NearMeStore.swift", "CommuterFeatures/Board/NearMeSheet.swift", "CommuterChassis/NearMe/NearMeScreen.swift"] {
            let text = try SourceTree.read((file as NSString).lastPathComponent)  // v4 path under the kit's Sources
            #expect(!text.contains("AppStorage") && !text.contains("SceneStorage"), "\(file)")
        }
    }

    // MARK: builder: map

    @Test func busOnlyShowsOnlyBusStopsAndAUnionShowsBoth() async {
        let s = await loaded([tube("A", d: 100), rail("ABC", d: 200)], buses: [St.bus("490A", d: 50)])
        #expect(Set(ids(build(s))) == ["490A", "940GZZLUA", "ABC"])
        s.toggleFilter(.bus)
        #expect(ids(build(s)) == ["490A"])
        s.toggleFilter(.tube)
        #expect(Set(ids(build(s))) == ["490A", "940GZZLUA"])
    }

    @Test func aHubWithALinkedRailTwinShowsUnderRailAndStaysOnePlace() async {
        let hub = St.st("940GZZDLWWA", "Woolwich Arsenal", d: 100, modes: ["dlr"])
        let twin = St.st("WWA", "Woolwich Arsenal", d: 110, modes: ["national-rail"])
        let s = await loaded([hub, twin, tube("A", d: 300)])
        s.toggleFilter(.rail)
        #expect(ids(build(s)) == ["940GZZDLWWA"])   // the twin stays hidden
        s.toggleFilter(.rail); s.toggleFilter(.tube)
        #expect(ids(build(s)) == ["940GZZLUA"])
    }

    @Test func theFilterIsAppliedBeforeTheCapsSoFarMatchesAreNotCrowdedOut() async {
        var stations = (0..<41).map { tube(String(format: "%02d", $0), d: 100 + $0) }
        stations.append(rail("AAA", d: 1400)); stations.append(rail("BBB", d: 1450))
        let s = await loaded(stations)
        s.toggleFilter(.rail)
        #expect(Set(ids(build(s))) == ["AAA", "BBB"])
    }

    @Test func aSelectedCardThatTheFilterHidesIsNotShownAndComesBackWhenCleared() async {
        let s = await loaded([tube("A", d: 100), rail("ABC", d: 200)])
        s.select(tube("A", d: 100))
        #expect(build(s).card?.stationID == "940GZZLUA")
        s.toggleFilter(.rail)
        let m = build(s)
        #expect(m.card == nil)
        #expect(m.emptyCard != nil)
        #expect(!ids(m).contains("940GZZLUA"))
        s.clearFilter()
        #expect(build(s).card?.stationID == "940GZZLUA")
    }

    @Test func everythingFilteredOutLeavesNothingToDrawAndCountsWhatIsHidden() async {
        let s = await loaded([tube("A", d: 100), rail("ABC", d: 200)])
        s.toggleFilter(.cableCar)
        let m = build(s)
        #expect(m.markers.isEmpty && rowIDs(m).isEmpty)
        #expect(m.filteredOutMarkers == 2 && m.filteredOutRows == 2)
        #expect(m.modeFilter == [.cableCar])
        let none = build(await loaded([tube("A", d: 100), rail("ABC", d: 200)]))
        #expect(none.filteredOutMarkers == 0 && none.filteredOutRows == 0 && none.modeFilter.isEmpty)
    }

    @Test func theRidersHaloIsNeverOnAHiddenStation() async {
        let here = St.st("940GZZLUHERE", "Here", d: 5, modes: ["tube"])
        let s = await loaded([here, rail("ABC", d: 200)])
        #expect(build(s).rider?.atStationID == "940GZZLUHERE")
        s.toggleFilter(.rail)
        #expect(build(s).rider?.atStationID == nil)
    }

    @Test func theFilterKeepsFilteringAnOfflineLastFoundList() async {
        let (s, p) = await store([tube("A", d: 100), rail("ABC", d: 200)])
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        p.handler = { _ in .failure(.offline) }
        s.updateLocation(.fix(St.far))
        await boundedWait(while: {
            if case .offline = s.status { return false }
            return true
        })
        s.toggleFilter(.rail)
        #expect(s.nearby.count == 2)
        #expect(ids(build(s)) == ["ABC"])
    }

    // MARK: builder: list

    @Test func theListFiltersNearAndSavedRowsByTheSameRule() async {
        let s = await loaded([tube("A", d: 100), rail("ABC", d: 200)], buses: [St.bus("490A", d: 50)])
        let saved = [tube("S", d: 900), St.bus("490S", d: 900)]
        #expect(Set(rowIDs(build(s, saved: saved))) == ["490A", "940GZZLUA", "ABC", "940GZZLUS", "490S"])
        s.toggleFilter(.tube)
        let m = build(s, saved: saved)
        #expect(Set(rowIDs(m)) == ["940GZZLUA", "940GZZLUS"])
        #expect(m.filteredOutRows == 3)
    }

    // MARK: cost (review P1-1)

    @Test func withNoFilterTheMatchCostsNoLinkedRailWorkAndABuildWorksOutLinksOnlyAFewTimesNotPerPlace() async {
        let s = await loaded((0..<30).map { tube("N\($0)", d: 100 + $0) } + [rail("ABC", d: 200)])
        let places = s.nearby
        #expect(places.count >= 31)
        var before = s.linkedComputations
        for p in places { #expect(s.matchesFilter(p)) }
        #expect(s.linkedComputations == before, "no filter must not compute linked rail per place")
        before = s.linkedComputations
        _ = build(s, saved: [tube("S", d: 900)])
        #expect(s.linkedComputations - before <= 3, "a build with no filter computed linked rail \(s.linkedComputations - before) times")
        s.toggleFilter(.tube)
        before = s.linkedComputations
        _ = build(s, saved: [tube("S", d: 900)])
        #expect(s.linkedComputations - before <= 3, "a build with a filter computed linked rail \(s.linkedComputations - before) times")
        before = s.linkedComputations
        _ = s.pinned
        #expect(s.linkedComputations - before == 1, "pinned with a filter computes linked rail once")
    }

    // MARK: search

    @Test func searchResultsAreFilteredByTheSelectionAndTheTypedQueryStillApplies() {
        func row(_ id: String, _ modes: Set<StationModeFilter>) -> StationRowModel {
            StationRowModel(id: id, name: Sourced(id, source: .liveTfL, asOf: now), lines: nil, walk: nil, isFavourite: false,
                            glyph: .neutral, stop: nil, direction: nil, filterModes: modes)
        }
        let rows = [row("a", [.bus]), row("b", [.tube, .dlr]), row("c", [])]
        #expect(StationModeFilter.visible(rows, selected: []).map(\.id) == ["a", "b", "c"])
        #expect(StationModeFilter.visible(rows, selected: [.dlr]).map(\.id) == ["b"])
        #expect(StationModeFilter.visible(rows, selected: [.bus, .tube]).map(\.id) == ["a", "b"])
        #expect(StationModeFilter.visible(rows, selected: [.cableCar]).isEmpty)
    }
}
