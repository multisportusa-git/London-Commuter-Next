@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 298 (M0-FIX1): the four defects M0 run 2 pair 1 found STILL open on the phone. Failure modes, each with a test (each failed first):
//  - P2-T-1  a stop whose mode is switched off in Settings > Transit Modes read "No departures in the next hour" (a wrong answer shown as
//            right): M1 tube off at an Underground stop, M2 a hub whose modes the broker lists, M3 two modes off, M4 bus off at a bus stop,
//            M5 mode on or no setting keeps "No departures", M6 a stop with no mode info is never guessed at, M7 rows are never replaced.
//  - P2-M-3  the Stations list's Underground pill kept a place whose Underground is off (Transit Modes or Maps > Underground nearby)
//            because another mode of it (the bus) was on: S1 pill vs Transit Modes, S2 the other pills and no pill keep it, S3 the map pins,
//            S4 the app hands the Maps toggle over (source).
//  - P3-B-2  an empty or loading board of a bus stop read "Departures | Platforms": B1 loaded empty, B2 loading, B3 a station is unchanged.
//  - P2-S-2  the Stations tab's icon read "remove map pin" to VoiceOver: A1 the tab labels hide their symbol (source).

private func emptyBoard() throws -> BoardWire {
    let json = #"{"board":"departures","generatedAt":"2026-10-22T08:00:02+01:00","messages":[],"rows":[]}"#
    return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
}

private let tubeOff = "overground,dlr,elizabeth-line,tram,bus,rail"

@Suite("M0-FIX1 P2-T-1: a stop whose mode is off says so")
@MainActor
struct M0Fix1ModeHiddenBoardTests {
    private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
    }

    private func loaded(_ id: String, _ name: String, modes: String?, stationModes: [String]? = nil) async throws -> BoardStore {
        let p = StubProvider(boards: [.departures: try emptyBoard()], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: modes, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.stationModes = stationModes
        s.start()
        try await waitFor { s.model.freshness != .none }
        return s
    }

    private func emptyText(_ s: BoardStore) -> String? {
        if case .empty(let p) = s.model.content { return p.text(.full) }
        return nil
    }

    @Test func tubeOffAtAnUndergroundStopSaysSoNeverNoDepartures() async throws {
        let s = try await loaded("940GZZLUNGW", "North Greenwich", modes: tubeOff)
        let text = try #require(emptyText(s))
        #expect(text.contains("Underground") && text.contains("Transit Modes"), "got '\(text)'")
        #expect(!text.lowercased().contains("no departures"), "got '\(text)'")
        s.stop()
    }

    @Test func aHubTheBrokerListsModesForIsReadFromThoseModes() async throws {
        let s = try await loaded("HUBNGW", "North Greenwich", modes: tubeOff, stationModes: ["tube", "bus"])
        let text = try #require(emptyText(s))
        #expect(text.contains("Underground") && text.contains("Transit Modes") && !text.lowercased().contains("no departures"), "got '\(text)'")
        s.stop()
    }

    @Test func twoModesOffAreNamedTogether() async throws {
        let s = try await loaded("HUBXYZ", "Somewhere", modes: "bus", stationModes: ["tube", "dlr", "bus"])
        let text = try #require(emptyText(s))
        #expect(text.contains("Underground") && text.contains("DLR") && text.contains("are switched off"), "got '\(text)'")
        s.stop()
    }

    @Test func busOffAtABusStopSaysBus() async throws {
        let s = try await loaded("490010146N", "Nadine Street", modes: "tube,rail")
        let text = try #require(emptyText(s))
        #expect(text.contains("Bus") && text.contains("switched off") && !text.lowercased().contains("no departures"), "got '\(text)'")
        s.stop()
    }

    @Test func aModeThatIsOnKeepsNoDepartures() async throws {
        for modes in [nil, "tube,bus", tubeOff.replacingOccurrences(of: "bus", with: "tube,bus")] as [String?] {
            let s = try await loaded("940GZZLUNGW", "North Greenwich", modes: modes)
            #expect(emptyText(s) == "No departures in the next hour", "modes \(modes ?? "nil")")
            s.stop()
        }
    }

    @Test func aStopTheAppCannotPlaceIsNeverGuessedAt() async throws {
        let s = try await loaded("CTN", "Charlton", modes: tubeOff)
        #expect(emptyText(s) == "No departures in the next hour", "a bare CRS id says nothing about Overground or Elizabeth line")
        s.stop()
    }

    @Test func departuresAreNeverReplacedByTheNotice() async throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-22T08:00:02+01:00","messages":[],"rows":[{"line":"Jubilee","mode":"tube","platform":"Westbound - Platform 1","destination":"Stratford","expectedAt":"2026-10-22T08:05:00+01:00","scheduledAt":"2026-10-22T08:05:00+01:00","secondsToArrive":300}]}"#
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let p = StubProvider(boards: [.departures: board], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZLUNGW", stationName: "North Greenwich", modes: tubeOff, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.start()
        try await waitFor { s.model.freshness != .none }
        #expect(!s.model.rows.isEmpty, "rows the provider sent are shown whatever the setting")
        s.stop()
    }
}

@Suite("M0-FIX1 P3-B-2: a bus stop's tab is Stops even with no rows")
@MainActor
struct M0Fix1BusStopTabTests {
    private func store(_ id: String, _ name: String, modes: String? = nil) throws -> BoardStore {
        let p = StubProvider(boards: [.departures: try emptyBoard()], caps: .baseline)
        return BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: modes, gazetteer: StationGazetteer.bundled, now: { Date() })
    }

    @Test func anEmptyBusStopBoardReadsStopsNotPlatforms() async throws {
        let s = try store("490010146N", "Church Lane", modes: "bus")
        s.start()
        for _ in 0..<2000 where s.model.freshness == .none { try await Task.sleep(for: .milliseconds(5)) }
        #expect(s.model.rows.isEmpty)
        #expect(s.model.tabPhrase(.platforms).text() == "Stops")
        #expect(s.model.pointColumnPhrase.text() != "Plat", "the column over the stops is not Platform either")
        s.stop()
    }

    @Test func aLoadingBusStopBoardReadsStopsToo() throws {
        let s = try store("490010146N", "Church Lane", modes: "bus")
        #expect(s.model.content == .loading)
        #expect(s.model.tabPhrase(.platforms).text() == "Stops")
    }

    @Test func aStationKeepsPlatforms() throws {
        for (id, name) in [("940GZZLUNGW", "North Greenwich"), ("CTN", "Charlton")] {
            let s = try store(id, name)
            #expect(s.model.tabPhrase(.platforms).text() == "Platforms", "\(name)")
        }
    }
}

@Suite("M0-FIX1 P2-M-3: the Underground pill honours Underground being off", .timeLimit(.minutes(5)))
@MainActor
struct M0Fix1StationsPillTests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    typealias St = NearMeStoreTests

    // North Greenwich: tube and bus (the broker lists an interchange's board modes), as the phone saw it.
    private let ng = St.st("HUBNGW", "North Greenwich", d: 300, kind: "interchange", modes: ["tube", "bus"])
    private let woolwich = St.st("HUBWLA", "Woolwich Arsenal", d: 900, kind: "interchange", modes: ["dlr", "national-rail", "bus"])

    private func loaded(modesParam: String?) async -> NearMeStore {
        let provider = NearMeProvider()
        let stations = [ng, woolwich]
        provider.handler = { call in .success(call.types == "bus" ? [] : stations) }
        let defaults = UserDefaults(suiteName: "m0fix1.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                            settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,interchange"),
                            timing: St.timing, now: { Date(timeIntervalSince1970: 1_791_000_000) })
        s.modesParam = modesParam
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        return s
    }

    private func listIDs(_ s: NearMeStore) -> [String] {
        NearMeModelBuilder.build(s, .init(now: now, modesParam: s.modesParam, gazetteer: StationGazetteer.bundled)).sections.last?.rows.map(\.id) ?? []
    }

    @Test func undergroundOffSoThePillDoesNotKeepAPlaceThroughItsBus() async {
        let s = await loaded(modesParam: tubeOff)
        s.toggleFilter(.tube)
        #expect(!s.matchesFilter(ng), "its Underground is off; the bus being on does not make it an Underground place")
        #expect(listIDs(s).isEmpty, "the list under the Underground pill")
        #expect(s.pinned.isEmpty, "and the map")
    }

    @Test func theSamePlaceStillShowsUnderTheModesThatAreOn() async {
        let s = await loaded(modesParam: tubeOff)
        s.toggleFilter(.bus)
        #expect(s.matchesFilter(ng))
        #expect(listIDs(s) == ["HUBNGW", "HUBWLA"])
    }

    @Test func undergroundOnKeepsThePlaceUnderItsPill() async {
        for param in [nil, "tube,bus"] as [String?] {
            let s = await loaded(modesParam: param)
            s.toggleFilter(.tube)
            #expect(s.matchesFilter(ng), "modes \(param ?? "nil")")
            #expect(listIDs(s) == ["HUBNGW"])
        }
    }

    @Test func noPillShowsEveryPlaceTheListAllows() async {
        let s = await loaded(modesParam: tubeOff)
        #expect(listIDs(s) == ["HUBNGW", "HUBWLA"], "no pill: the filter is not in play (its bus is on)")
    }

    @Test func railIsHeldToTheBrokersNationalRailWord() async {
        let s = await loaded(modesParam: "tube,bus")   // rail off
        s.toggleFilter(.rail)
        #expect(!s.matchesFilter(woolwich), "National Rail is off")
        let on = await loaded(modesParam: "rail")
        on.toggleFilter(.rail)
        #expect(on.matchesFilter(woolwich))
    }

    @Test func theAppHandsTheMapsToggleToTheStationsLists() throws {
        func app(_ file: String) throws -> String {
            return try SourceTree.read(file)
        }
        let settings = try app("AppSettings.swift")
        let content = try app("ContentView.swift")
        #expect(settings.contains("var nearMeModesQueryParam"), "Settings builds the Stations lists' mode param")
        #expect(settings.contains("nearbyIncludeUnderground"))
        #expect(content.contains("modesParam: settings.nearMeModesQueryParam"), "the Near me list builder gets the Maps toggle too")
        // Review F1: the Maps toggle reaches the nearby list and pills only; the search (find) keeps Transit Modes alone.
        #expect(content.contains("nearMeStore?.modesParam = settings.nearMeModesQueryParam"))
        #expect(content.contains("settings: nearMeSettings(), modes: settings.nearMeModesQueryParam"), "set when the store is made")
        #expect(!content.contains("find.modesParam = settings.nearMeModesQueryParam"), "a Maps setting must not cut Stations search results")
        #expect(content.contains("find.modesParam = settings.enabledModesQueryParam"))
        #expect(content.contains("onChange(of: settings.nearbyIncludeUnderground)"), "and follows a change made in Settings")
    }
}

@Suite("M0-FIX1 P2-S-2: the Stations tab reads Stations only")
struct M0Fix1TabLabelTests {
    @Test func everyTabLabelHidesItsSymbolFromVoiceOver() throws {
        let s = try SourceTree.read("ContentView.swift")
        #expect(!s.contains("Label(\"Stations\", systemImage"), "the bare Label gave the tab an inner image reading 'remove map pin'")
        #expect(s.contains("tabLabel(\"Near Me\", \"mappin.and.ellipse\""))
        #expect(s.contains("Image(systemName: symbol).accessibilityHidden(true)"), "the symbol is hidden")
        #expect(s.contains(".accessibilityLabel(title)"), "and the tab says its own word")
        #expect(!s.contains("Label(\"Commute\", systemImage") && !s.contains("Label(\"Board\", systemImage") && !s.contains("Label(\"Settings\", systemImage"),
                "the same defect class on every tab")
    }
}

// Review F2: the nearby rule lives in Core; all off says so.
@Suite("M0-FIX1 F2: the nearby mode param")
struct M0Fix1NearbyParamTests {
    private let all = ModeSelection.allTokens

    @Test func everyModeAndUndergroundNearbyOnIsNoFilter() {
        #expect(ModeSelection.nearbyParam(enabled: all, undergroundNearby: true) == nil)
    }

    @Test func undergroundNearbyOffDropsTube() {
        #expect(ModeSelection.nearbyParam(enabled: all, undergroundNearby: false) == "overground,dlr,elizabeth-line,tram,bus,rail")
    }

    @Test func transitModesStillApply() {
        #expect(ModeSelection.nearbyParam(enabled: ["tube", "bus"], undergroundNearby: true) == "tube,bus")
        #expect(ModeSelection.nearbyParam(enabled: ["tube", "bus"], undergroundNearby: false) == "bus")
    }

    @Test func nothingLeftIsNone() {
        #expect(ModeSelection.nearbyParam(enabled: ["tube"], undergroundNearby: false) == ModeSelection.noneParam)
        #expect(ModeSelection.nearbyParam(enabled: [], undergroundNearby: true) == ModeSelection.noneParam)
    }
}

@Suite("M0-FIX1 F2: an all-off nearby list says modes are off", .timeLimit(.minutes(5)))
@MainActor
struct M0Fix1NearbyAllOffTests {
    typealias St = NearMeStoreTests

    @Test func theEmptyListCarriesTheModesOffWords() async {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? [] : [St.st("HUBBAN", "Bank", d: 300, modes: ["tube"])]) }
        let defaults = UserDefaults(suiteName: "m0fix1b.\(UUID().uuidString)")!
        let s = NearMeStore(provider: provider, find: FindBoardStore(provider: provider, favourites: [], search: nil, now: { Date() }),
                            cache: NearbyCacheStore(defaults: defaults), settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                            timing: St.timing, now: { Date(timeIntervalSince1970: 1_791_000_000) })
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        let now = Date(timeIntervalSince1970: 1_791_000_000)
        let off = NearMeModelBuilder.build(s, .init(now: now, modesParam: ModeSelection.noneParam, gazetteer: StationGazetteer.bundled))
        #expect(off.sections.isEmpty)
        #expect(off.listNote == Phrase(.stateModesOff), "not a bare empty list")
        #expect(NearMeModelBuilder.build(s, .init(now: now, modesParam: nil, gazetteer: StationGazetteer.bundled)).listNote != Phrase(.stateModesOff))
    }
}

// Review F5: a stop the broker says is bus-only reads Stops even when its id says nothing.
@Suite("M0-FIX1 F5: a broker-listed bus stop reads Stops")
@MainActor
struct M0Fix1BrokerBusStopTests {
    @Test func anEmptyBoardOfAStopWhoseModesAreBusReadsStops() async throws {
        let p = StubProvider(boards: [.departures: try emptyBoard()], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "HUBBUS1", stationName: "Church Lane", modes: "bus", gazetteer: StationGazetteer.bundled, now: { Date() })
        s.stationModes = ["bus"]
        s.start()
        for _ in 0..<2000 where s.model.freshness == .none { try await Task.sleep(for: .milliseconds(5)) }
        #expect(s.model.rows.isEmpty)
        #expect(s.model.tabPhrase(.platforms).text() == "Stops")
        s.stop()
    }
}
