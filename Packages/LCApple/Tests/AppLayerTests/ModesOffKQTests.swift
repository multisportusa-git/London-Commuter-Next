@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// KQ / P1-E-4 (J7, Line x Wayfinder): Settings > Modes let all seven transit modes be switched off; the Board then said
// "No departures in the next hour" (a false answer: the person asked for nothing) and the Stations list ignored the modes.
// Failure modes, each with a test below (each failed first):
//  - M1 the last mode on can be switched off        - M2 zero modes already stored (old prefs): the Board must say modes are off
//  - M3 the Stations list (Find / Near me) lists a stop no enabled mode serves
//  - M4 a station with no `modes` field (older broker) or a National Rail CRS id is filtered by the wrong vocabulary
//  - M5 the app does not hand the choice to the screens (source checks, the repo's #filePath rule)

@Suite("KQ P1-E-4: the last mode stays on")
struct ModeSelectionKQTests {
    private let all: Set<String> = ["tube", "overground", "dlr", "elizabeth-line", "tram", "bus", "rail"]

    @Test func theLastModeOnCannotBeSwitchedOff() {
        #expect(ModeSelection.canTurnOff("tube", enabled: ["tube"]) == false)
        #expect(ModeSelection.canTurnOff("rail", enabled: ["rail"]) == false)
    }

    @Test func anyModeMayGoWhileAnotherStaysOn() {
        #expect(ModeSelection.canTurnOff("tube", enabled: ["tube", "bus"]))
        for m in all { #expect(ModeSelection.canTurnOff(m, enabled: all), "\(m) with every mode on") }
    }

    @Test func aModeThatIsOffMayAlwaysBeSwitchedOn() {
        #expect(ModeSelection.canTurnOff("bus", enabled: ["tube"]))
        #expect(ModeSelection.canTurnOff("bus", enabled: []), "zero stored: turning one on is never refused")
    }

    @Test func noneParamIsRecognised() {
        #expect(ModeSelection.noneParam == "none")
        #expect(ModeSelection.isNone(param: "none"))
        #expect(!ModeSelection.isNone(param: nil))
        #expect(!ModeSelection.isNone(param: "tube,bus"))
    }
}

@Suite("KQ P1-E-4: which stations the modes keep")
struct ModeStationFilterKQTests {
    private let tube = Station(id: "940GZZLUBNK", name: "Bank", modes: ["tube", "dlr"])
    private let dlrOnly = Station(id: "940GZZDLCAN", name: "Canning Town", modes: ["dlr"])
    private let rail = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])
    private let railNoModes = Station(id: "LBG", name: "London Bridge")
    private let unknown = Station(id: "HUBXYZ", name: "Somewhere")
    private let bus = Station(id: "490000001A", name: "Stop A", modes: ["bus"])

    @Test func nilParamKeepsEverything() {
        for s in [tube, dlrOnly, rail, railNoModes, unknown, bus] { #expect(ModeSelection.matches(s, param: nil)) }
    }

    @Test func aStationNeedsOneEnabledMode() {
        #expect(ModeSelection.matches(tube, param: "tube"))
        #expect(ModeSelection.matches(tube, param: "dlr,bus"))
        #expect(!ModeSelection.matches(dlrOnly, param: "tube,bus"))
        #expect(!ModeSelection.matches(bus, param: "tube"))
        #expect(ModeSelection.matches(bus, param: "bus"))
    }

    @Test func railUsesTheBrokersWordForIt() {
        #expect(ModeSelection.matches(rail, param: "rail"), "the app says rail, the broker says national-rail")
        #expect(!ModeSelection.matches(rail, param: "tube"))
        #expect(ModeSelection.matches(railNoModes, param: "rail"), "a CRS id is National Rail whatever its modes field says")
        #expect(!ModeSelection.matches(railNoModes, param: "tube,bus"))
    }

    @Test func aStationWithNoModesFieldIsNotHiddenByGuess() {
        #expect(ModeSelection.matches(unknown, param: "tube"), "an older broker sent no modes: nothing to filter against")
    }

    @Test func noneKeepsNothing() {
        for s in [tube, rail, bus, unknown] { #expect(!ModeSelection.matches(s, param: "none")) }
    }
}

@Suite("KQ P1-E-4: the Board says modes are off")
@MainActor
struct BoardModesOffKQTests {
    private func make(_ state: LoadState<BoardData>, modesOff: Bool) -> BoardModel {
        BoardModel.make(stationName: "Charlton", isNationalRail: true, state: state, capabilities: .baseline, tab: .departures,
                        filter: .all, expandedRowID: nil, modesOff: modesOff)
    }

    @Test func loadingWithModesOffSaysSoNotLoading() {
        #expect(make(.loading, modesOff: true).content == .empty(Phrase(.stateModesOff)))
    }

    @Test func anEmptyAnswerWithModesOffIsNotNoDepartures() {
        let m = make(.empty(Reason("none")), modesOff: true)
        #expect(m.content == .empty(Phrase(.stateModesOff)))
        #expect(m.content != .empty(Phrase(.stateEmptyBoard)))
    }

    @Test func aFailureWithModesOffStillSaysModesAreOff() {
        #expect(make(.failed(Reason("upstream")), modesOff: true).content == .empty(Phrase(.stateModesOff)),
                "the request carried modes=none: any answer, or none, is the person's own choice")
    }

    @Test func modesOnLeavesTheBoardAlone() {
        #expect(make(.loading, modesOff: false).content == .loading)
        #expect(make(.empty(Reason("none")), modesOff: false).content == .empty(Phrase(.stateEmptyBoard)))
    }

    @Test func theWordsNameWhereToTurnOneOn() {
        #expect(Phrase(.stateModesOff).text(.full).contains("Settings › Modes"))
        #expect(!Phrase(.stateModesOff).text(.full).lowercased().contains("no departures"))
    }

    @Test func theStoreAskedForNoModesDrawsItFromTheFirstFrame() {
        let p = NearbyScriptProvider([])
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: ModeSelection.noneParam, gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() })
        #expect(s.model.content == .empty(Phrase(.stateModesOff)))
    }

    @Test func theStoreFollowsTheSettingBothWays() {
        let p = NearbyScriptProvider([])
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() })
        #expect(s.model.content == .loading)
        s.applyStation(id: "CTN", name: "Charlton", modes: ModeSelection.noneParam)
        #expect(s.model.content == .empty(Phrase(.stateModesOff)))
        s.applyStation(id: "CTN", name: "Charlton", modes: "tube")
        #expect(s.model.content != .empty(Phrase(.stateModesOff)))
    }
}

@Suite("KQ P1-E-4: the Stations list honours the modes")
@MainActor
struct FindModesKQTests {
    private let bank = Station(id: "HUBBAN", name: "Bank", modes: ["tube"])
    private let canning = Station(id: "HUBCAN", name: "Canning Town", modes: ["dlr"])
    private let charlton = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])

    private func store(favourites: [Station] = []) -> (FindBoardStore, NearbyScriptProvider) {
        let p = NearbyScriptProvider([.success([bank, canning, charlton])])
        return (FindBoardStore(provider: p, favourites: favourites, search: nil, deadlines: ImmediateDeadlines(), now: { Date() }), p)
    }

    private func settle(_ s: FindBoardStore) async { await s.lookupTask?.value }

    private func nearbyIDs(_ s: FindBoardStore) -> [String] { s.model.sections.first { $0.section == .nearby }?.rows.map(\.id) ?? [] }

    @Test func nearbyKeepsOnlyStationsAnEnabledModeServes() async {
        let (s, _) = store()
        s.modesParam = "tube,rail"
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s)
        #expect(Set(nearbyIDs(s)) == ["HUBBAN", "CTN"], "Canning Town is DLR only")
    }

    @Test func switchingModesAfterTheListLoadedRedrawsIt() async {
        let (s, _) = store()
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s)
        #expect(Set(nearbyIDs(s)) == ["HUBBAN", "HUBCAN", "CTN"])
        s.modesParam = "dlr"
        #expect(nearbyIDs(s) == ["HUBCAN"])
        s.modesParam = nil
        #expect(Set(nearbyIDs(s)) == ["HUBBAN", "HUBCAN", "CTN"], "every mode on again: the whole list")
    }

    @Test func savedStationsStayWhateverTheModes() {
        let (s, _) = store(favourites: [canning])
        s.modesParam = "tube"
        let saved = s.model.sections.first { $0.section == .favourites }?.rows.map(\.id) ?? []
        #expect(saved == ["HUBCAN"], "a saved station is the person's own choice")
    }

    @Test func noModesAtAllLeavesNothingNearbyAndNeverCrashes() async {
        let (s, _) = store()
        s.modesParam = ModeSelection.noneParam
        s.updateLocation(.fix(lat: 51.5, lon: -0.1))
        await settle(s)
        #expect(nearbyIDs(s).isEmpty)
    }
}

@Suite("KQ P1-E-4: the Near me list honours the modes", .endsAHang)
@MainActor
struct NearMeModesKQTests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    private func loaded() async -> NearMeStore {
        let stations = [NearMeStoreTests.st("HUBBAN", "Bank", d: 300, modes: ["tube"]),
                        NearMeStoreTests.st("HUBCAN", "Canning Town", d: 500, modes: ["dlr"]),
                        NearMeStoreTests.st("CTN", "Charlton", d: 900, modes: ["national-rail"])]
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? [] : stations) }
        let defaults = UserDefaults(suiteName: "kq.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let store = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,underground,interchange"),
                                timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(NearMeStoreTests.here))
        await boundedWait { store.status != .loaded }
        return store
    }

    private func ids(_ s: NearMeStore, _ modes: String?) -> [String] {
        NearMeModelBuilder.build(s, .init(now: now, modesParam: modes, gazetteer: StationGazetteer.bundled)).sections.last?.rows.map(\.id) ?? []
    }

    @Test func theListKeepsOnlyStationsAnEnabledModeServes() async {
        let s = await loaded()
        #expect(ids(s, "tube") == ["HUBBAN"])
        #expect(ids(s, "dlr,rail") == ["HUBCAN", "CTN"])
    }

    @Test func everyModeOnIsTheWholeList() async {
        let s = await loaded()
        #expect(ids(s, nil) == ["HUBBAN", "HUBCAN", "CTN"])
    }

    @Test func noModesLeavesAnEmptyListNotACrash() async {
        let s = await loaded()
        #expect(ids(s, ModeSelection.noneParam).isEmpty)
    }
}

@Suite("KQ P1-E-4: the app hands the choice over (source)")
struct ModesWiringKQTests {
    private func app(_ file: String) throws -> String {
        return try SourceTree.read(file)
    }

    @Test func theLastModesSwitchIsDisabledWithAHint() throws {
        let s = try app("SettingsSections.swift")
        #expect(s.contains("ModeSelection.canTurnOff("), "Settings asks Core whether a mode may go")
        #expect(s.contains("At least one mode stays on"), "the VoiceOver hint")
        #expect(s.contains(".disabled("), "the switch is disabled, not silently ignored")
    }

    @Test func theFindStoresGetTheModesParam() throws {
        let s = try app("ContentView.swift")
        let sets = s.components(separatedBy: ".modesParam = ").count - 1
        #expect(sets >= 2, "both Find stores (the Stations tab and the Near me sheet) get the param; found \(sets)")
        #expect(s.contains("onChange(of: settings.enabledModes)"), "and follow a change made in Settings")
        #expect(s.contains("modesParam: settings.nearMeModesQueryParam"), "the Near me list builder gets it too (M0-FIX1: Settings' modes with Maps > Underground nearby)")
    }
}
