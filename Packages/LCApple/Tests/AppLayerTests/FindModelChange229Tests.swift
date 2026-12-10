@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// Change 229: the find model's new parts (recent stations, line names, Return's top hit, the offline and failed states
// with the app's own stations) and the recent-stations store.

@Suite("Change 229: find model")
struct FindModelChange229Tests {
    static let now = Date(timeIntervalSince1970: 1_792_000_000)
    static func station(_ id: String, _ name: String, lines: [String]? = nil, modes: [String] = ["tube"]) -> Station {
        var s = Station(id: id, name: name, modes: modes)
        s.lines = lines
        return s
    }

    @Test func noQueryShowsFavouritesThenRecentThenNearby() {
        let fav = Self.station("CTN", "Charlton", modes: ["national-rail"])
        let recent = [Self.station("CTN", "Charlton", modes: ["national-rail"]), Self.station("HUBBAN", "Bank")]
        let near = [Self.station("HUBNGW", "North Greenwich")]
        let m = FindBoardModel.make(query: "k", results: .empty(Reason("noQuery")), favourites: [fav], nearby: near,
                                    favouriteIDs: ["CTN"], now: Self.now, recent: recent, searching: false)
        #expect(m.sections.map(\.section) == [.favourites, .recent, .nearby])
        #expect(m.sections[1].rows.map(\.id) == ["HUBBAN"], "a saved station is not listed again as recent")
        #expect(m.sections[1].section.title?.text() == "Recent")
        #expect(m.topHit == nil, "Return opens nothing without a search")
    }

    @Test func rowsNameTheirLinesThenNationalRail() {
        let s = Self.station("HUBSRA", "Stratford", lines: ["Central", "Jubilee", "DLR"], modes: ["tube", "dlr", "national-rail"])
        let m = FindBoardModel.make(query: "stratford", results: .loaded([]), favourites: [], nearby: [], favouriteIDs: [],
                                    now: Self.now, local: [s], searching: true)
        #expect(m.topHit?.id == "HUBSRA")
        #expect(m.topHit?.lines?.value == "Central · Jubilee · DLR · National Rail")
        #expect(m.searchState == nil)
    }

    @Test func withoutLineNamesTheModesAreShownAsBefore() {
        let s = Self.station("940GZZLUOXC", "Oxford Circus", modes: ["tube"])
        let m = FindBoardModel.make(query: "ox", results: .loaded([s]), favourites: [], nearby: [], favouriteIDs: [], now: Self.now)
        #expect(m.topHit?.lines?.value == "Underground")
    }

    @Test func theLocalAnswerComesFirstAndTheReadingIsSaid() {
        let local = [Self.station("HUBKGX", "King's Cross & St Pancras International")]
        let broker = [Self.station("490000129D", "King's Cross Station", modes: ["bus"])]
        let m = FindBoardModel.make(query: "kngs cross", results: .loaded(broker), favourites: [], nearby: [], favouriteIDs: [],
                                    now: Self.now, local: local, searching: true, correctedName: "King's Cross & St Pancras International")
        #expect(m.topHit?.id == "HUBKGX")
        #expect(m.sections.first?.rows.map(\.id) == ["HUBKGX", "490000129D"])
        #expect(m.searchState == Phrase(.findBestMatch, text: ["name": "King's Cross & St Pancras International", "query": "kngs cross"]))
        #expect(m.searchState?.text() == "Showing King's Cross & St Pancras International for \u{201C}kngs cross\u{201D}")
    }

    @Test func whileLoadingTheLocalRowsShowWithoutASpinnerLine() {
        let m = FindBoardModel.make(query: "bank", results: .loading, favourites: [], nearby: [], favouriteIDs: [], now: Self.now,
                                    local: [Self.station("HUBBAN", "Bank")], searching: true)
        #expect(m.topHit?.id == "HUBBAN")
        #expect(m.searchState == nil)
        let none = FindBoardModel.make(query: "bank", results: .loading, favourites: [], nearby: [], favouriteIDs: [], now: Self.now,
                                       searching: true)
        #expect(none.searchState == Phrase(.stateLoading))
    }

    @Test func offlineWithOnlyTheLocalRowsSaysStationsOnly() {
        let m = FindBoardModel.make(query: "bank", results: .offline(lastGood: nil, since: Self.now), favourites: [], nearby: [],
                                    favouriteIDs: [], now: Self.now, local: [Self.station("HUBBAN", "Bank")], searching: true)
        #expect(m.topHit?.id == "HUBBAN")
        #expect(m.searchState == Phrase(.stateOfflineStationsOnly))
    }

    @Test func offlineWithOldBrokerRowsSaysWhenTheyLoaded() {
        let old = [Self.station("490000013B", "Bank Station / Princes Street", modes: ["bus"])]
        let m = FindBoardModel.make(query: "bank", results: .offline(lastGood: old, since: Self.now.addingTimeInterval(-120)),
                                    favourites: [], nearby: [], favouriteIDs: [], now: Self.now,
                                    local: [Self.station("HUBBAN", "Bank")], searching: true)
        #expect(m.sections.first?.rows.map(\.id) == ["HUBBAN", "490000013B"])
        #expect(m.searchState?.text().hasPrefix("Offline · last updated") == true)
    }

    @Test func aFailedBrokerStillShowsTheLocalRowsAndSaysSo() {
        let m = FindBoardModel.make(query: "bank", results: .failed(Reason("upstream")), favourites: [], nearby: [],
                                    favouriteIDs: [], now: Self.now, local: [Self.station("HUBBAN", "Bank")], searching: true)
        #expect(m.topHit?.id == "HUBBAN")
        #expect(m.searchState == Phrase(.stateSearchFailed))
    }

    @Test func returnLeavesAGuessAlone() {
        let local = [Self.station("HUBKGX", "King's Cross")]
        let sure = FindBoardModel.make(query: "kx", results: .loaded([]), favourites: [], nearby: [], favouriteIDs: [], now: Self.now,
                                       local: local, searching: true)
        let guess = FindBoardModel.make(query: "kngs", results: .loaded([]), favourites: [], nearby: [], favouriteIDs: [], now: Self.now,
                                        local: local, searching: true, topHitSure: false)
        #expect(sure.topHit?.id == "HUBKGX" && guess.topHit == nil)
        #expect(guess.sections.first?.rows.first?.id == "HUBKGX", "still shown")
    }

    @Test func nothingAnywhereIsNoStationsFound() {
        let m = FindBoardModel.make(query: "xyzzy", results: .loaded([]), favourites: [], nearby: [], favouriteIDs: [],
                                    now: Self.now, searching: true)
        #expect(m.sections.isEmpty && m.searchState == Phrase(.stateEmptySearch))
    }
}

@Suite("Change 229: recent stations")
@MainActor
struct RecentStationsChange229Tests {
    @Test func mostRecentFirstOnceAtMostTenWithoutWalkingDistance() throws {
        let store = try #require(UserDefaults(suiteName: "change229.recents.\(UUID().uuidString)").map { RecentStations(defaults: $0) })
        for i in 0..<12 { store.record(Station(id: "S\(i)", name: "Station \(i)")) }
        var near = Station(id: "S3", name: "Station 3")
        near.distanceM = 250
        store.record(near)
        let list = store.load()
        #expect(list.count == 10)
        #expect(list.first?.id == "S3" && list.first?.distanceM == nil)
        #expect(list.filter { $0.id == "S3" }.count == 1)
        #expect(list.dropFirst().first?.id == "S11")
        store.record(Station(id: "", name: "nothing"))
        #expect(store.load().count == 10, "a station with no id is not remembered")
    }

    @Test func openingABoardRemembersItAndTheNextFindShowsIt() throws {
        let recents = try #require(UserDefaults(suiteName: "change229.recents.\(UUID().uuidString)").map { RecentStations(defaults: $0) })
        let store = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, recents: recents, now: { Date() })
        store.send(.setQuery("bank"))
        let bank = try #require(store.model.topHit)
        store.send(.openBoard(stationID: bank.id, name: bank.name.value))
        #expect(recents.load().first?.id == "HUBBAN")
        #expect(recents.load().first?.lines?.isEmpty == false, "the station is remembered whole, lines and all")
        let next = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, recents: recents, now: { Date() })
        #expect(next.model.sections.map(\.section) == [.recent])
    }

    @Test func aBrokenListIsNoList() throws {
        let name = "change229.recents.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.set(Data("garbage".utf8), forKey: "find.recentStations")
        #expect(RecentStations(defaults: defaults).load().isEmpty)
        defaults.removePersistentDomain(forName: name)
    }

    /// Without the app's own list (R384) the store is the broker alone, as before.
    @Test func withoutTheListTheBrokerAloneAnswers() async {
        let p = RecordingSearchProvider([.success([Station(id: "LBG", name: "London Bridge", modes: ["national-rail"])])])
        let store = FindBoardStore(provider: p, favourites: [], search: nil, now: { Date() })
        store.send(.setQuery("kngs cross"))
        #expect(store.model.searchState == Phrase(.stateLoading))
        for _ in 0..<150 where p.queries.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(p.queries == ["kngs cross"])
        #expect(store.model.topHit?.id == "LBG")
    }

    /// The two nearest bus stops join the nearby stations.
    @Test func nearbyKeepsTheTwoNearestBusStops() async {
        final class Near: TransitProvider, @unchecked Sendable {
            func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
            func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
            func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
            func invalidate(_ request: BoardRequest) async {}
            func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
                (0..<4).map { Station(id: "490\($0)", name: "Stop \($0)", modes: ["bus"], kind: "bus-stop") }
                    + [Station(id: "CTN", name: "Charlton", modes: ["national-rail"], kind: "station")]
            }
            func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { .refused(Reason("x")) }
            func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("x")) }
            func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("x")) }
            func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("x")) }
        }
        let store = FindBoardStore(provider: Near(), favourites: [], search: StationSearch.bundled, now: { Date() })
        store.loadNearby(lat: 51.4866, lon: 0.0318)
        for _ in 0..<150 where store.model.sections.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(store.model.sections.first?.rows.map(\.id) == ["CTN", "4900", "4901"])
    }
}
