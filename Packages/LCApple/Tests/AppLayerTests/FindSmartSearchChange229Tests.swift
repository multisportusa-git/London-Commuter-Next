@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// Change 229 (R381-R390): Find a board's search, through the store the app runs. JB 17 Oct: "half the time the user
// is doing this with one hand, while moving in a queue". Before: nothing until the broker answered, TfL's search alone
// (no typo tolerance), searched from one letter, and an offline search kept the previous query's rows under the new one.

/// Answers each search with the next scripted outcome and remembers what it was asked.
final class RecordingSearchProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [Result<[Station], ProviderError>]
    private var asked: [String] = []
    init(_ outcomes: [Result<[Station], ProviderError>]) { self.outcomes = outcomes }
    var queries: [String] { lock.withLock { asked } }

    func searchStations(_ query: String) async throws(ProviderError) -> [Station] {
        let next = lock.withLock {
            asked.append(query)
            return outcomes.isEmpty ? Result<[Station], ProviderError>.success([]) : outcomes.removeFirst()
        }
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

@Suite("Change 229: Find a board searches smartly")
@MainActor
struct FindSmartSearchChange229Tests {
    static func rows(_ m: FindBoardModel) -> [StationRowModel] { m.sections.first { $0.section == .results }?.rows ?? [] }

    /// The search has landed (its debounce fires at once here).
    func settle(_ store: FindBoardStore) async { await store.searchTask?.value }

    /// A typo finds the station at once, before the broker answers, and it is first.
    @Test func aTypoFindsTheStationAtOnce() {
        let store = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kngs cross"))
        #expect(Self.rows(store.model).first?.id == "HUBKGX", "got \(Self.rows(store.model).map(\.id))")
    }

    /// The typed query always goes to the broker; TfL's search has no typo tolerance, so when it finds nothing the broker
    /// is asked for the name the query was read as, and the screen says how it was read.
    @Test func theBrokerIsAskedForTheNameWhenTheTypedQueryFindsNothing() async {
        let p = RecordingSearchProvider([])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kngs cross"))
        await settle(store)
        #expect(p.queries == ["kngs cross", "King's Cross St. Pancras"], "\(p.queries)")
        let line = store.model.searchState?.text() ?? ""
        #expect(line.contains("King's Cross & St Pancras International") && line.contains("kngs cross"), "got '\(line)'")
        #expect(Self.rows(store.model).first?.id == "HUBKGX")
    }

    /// A typo that does find something at the broker is not asked a second time; a place the list lacks is not guessed.
    @Test func aTypedQueryThatFindsSomethingIsNotReplacedByAGuess() async {
        let pier = Station(id: "930GWMP", name: "London Eye Waterloo Pier", modes: ["river-bus"])
        let p = RecordingSearchProvider([.success([pier])])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("london eye"))
        await settle(store)
        #expect(p.queries == ["london eye"], "\(p.queries)")
        let ids = Self.rows(store.model).map(\.id)
        #expect(ids.contains("930GWMP") && !ids.contains("HUBLST"), "\(ids)")
    }

    /// An alias asks the broker for the name too.
    @Test func anAliasAsksForItsNameToo() async {
        let p = RecordingSearchProvider([])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kx"))
        await settle(store)
        #expect(p.queries == ["kx", "King's Cross St. Pancras"], "\(p.queries)")
        #expect(Self.rows(store.model).first?.id == "HUBKGX")
    }

    /// Return opens a sure first result; a guess at a typo is shown but left alone.
    @Test func returnOpensASureHitAndLeavesAGuessAlone() {
        let store = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kings cross"))
        #expect(store.model.topHit?.id == "HUBKGX")
        store.send(.setQuery("kx"))
        #expect(store.model.topHit?.id == "HUBKGX")
        store.send(.setQuery("kngs cross"))
        #expect(Self.rows(store.model).first?.id == "HUBKGX", "the guess is first")
        #expect(store.model.topHit == nil, "but Return does not open it")
    }

    /// The Recent section follows what was opened, in the same session.
    @Test func recentFollowsWhatWasOpened() throws {
        let recents = try #require(UserDefaults(suiteName: "change229.recents.\(UUID().uuidString)").map { RecentStations(defaults: $0) })
        let store = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, recents: recents, deadlines: ImmediateDeadlines(), now: { Date() })
        #expect(store.model.sections.isEmpty)
        store.send(.setQuery("bank"))
        store.send(.openBoard(stationID: "HUBBAN", name: "Bank"))
        store.send(.setQuery(""))
        #expect(store.model.sections.map(\.section) == [.recent])
    }

    /// One letter is not searched: the saved stations stay, and the broker is not asked.
    @Test func oneLetterKeepsTheSavedStations() async {
        let saved = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])
        let p = RecordingSearchProvider([.success([saved])])
        let store = FindBoardStore(provider: p, favourites: [saved], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("k"))
        await settle(store)   // none, or one this (wrongly) began
        #expect(store.model.sections.map(\.section) == [.favourites])
        #expect(p.queries.isEmpty, "asked \(p.queries)")
    }

    /// R381: rows from an earlier query are not shown under a new one when the phone goes offline.
    @Test func anEarlierQuerysRowsAreNotShownUnderANewOne() async {
        var stop = Station(id: "490000013B", name: "Bank Station / Princes Street", modes: ["bus"])
        stop.stopLetter = "B"
        let p = RecordingSearchProvider([.success([stop]), .failure(.offline)])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("bank"))
        await settle(store)
        #expect(Self.rows(store.model).contains { $0.id == "490000013B" }, "precondition: the stop is found for 'bank'")
        store.send(.setQuery("victoria"))
        await settle(store)
        let ids = Self.rows(store.model).map(\.id)
        #expect(!ids.contains("490000013B"), "a Bank stop shown under 'victoria': \(ids)")
        #expect(ids.first == "HUBVIC")
    }

    /// Offline, the app's own stations still answer, said to be stations only.
    @Test func offlineTheStationsStillAnswerSaidToBeStationsOnly() async {
        let p = RecordingSearchProvider([.failure(.offline)])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kings cross"))
        await settle(store)
        #expect(Self.rows(store.model).first?.id == "HUBKGX")
        let line = store.model.searchState?.text() ?? ""
        #expect(line.hasPrefix("Offline · stations only"), "got '\(line)'")
    }

    /// R386: the broker's rows go below; nothing above the thumb moves when they land.
    @Test func theBrokersRowsGoBelowAndNothingMoves() async {
        var stop = Station(id: "490000129D", name: "King's Cross Station", modes: ["bus"])
        stop.stopLetter = "D"
        let hub = Station(id: "HUBKGX", name: "King's Cross & St Pancras International", modes: ["tube", "bus"])
        let p = RecordingSearchProvider([.success([stop, hub])])
        let store = FindBoardStore(provider: p, favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("kings cross"))
        let before = Self.rows(store.model).map(\.id)
        #expect(!before.isEmpty)
        await settle(store)
        let after = Self.rows(store.model).map(\.id)
        #expect(Array(after.prefix(before.count)) == before, "before \(before), after \(after)")
        #expect(after.dropFirst(before.count) == ["490000129D"], "the hub is not listed twice: \(after)")
    }

    /// Two places of one name read differently: each row names its lines.
    @Test func eachEdgwareRoadNamesItsLines() {
        let store = FindBoardStore(provider: RecordingSearchProvider([]), favourites: [], search: StationSearch.bundled, deadlines: ImmediateDeadlines(), now: { Date() })
        store.send(.setQuery("edgware road"))
        let lines = Self.rows(store.model).prefix(2).compactMap { $0.lines?.value }
        #expect(Set(lines) == ["Bakerloo", "Circle · District · Hammersmith & City"], "\(lines)")
    }
}

/// The legacy Stations search is routed through the same ranker (JB 17 Oct: "also route the legacy Stations search
/// through the new ranker"). It is in the app target, which `swift test` does not build, so its source is checked.
@Suite("Change 229: the legacy Stations search uses the ranker")
struct LegacySearchRoutedChange229Tests {
    static func source(_ file: String) throws -> String { try SourceTree.read(file) }

    @Test func itAsksTheAppsOwnListFirstAndMergesTheBrokerBelow() throws {
        let s = try Self.source("StationSearchView.swift") + Self.source("StationSearchStore.swift")
        #expect(s.contains("search?.local("), "the local answer, at once")
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("let search = StationSearch.bundled"), "the app's own bundled list")
        #expect(s.contains(".merge(local: shown, broker: stations"), "the broker's rows below it")
        #expect(s.contains("SearchText.isSearchable("), "from two letters")
        #expect(s.contains(".onSubmit(of: .search)"), "Return opens the first result")
        #expect(s.contains("recents.record("), "an opened station is remembered")
    }

    /// Review 1: the typed query always goes to the broker; Return leaves a typo guess alone; a failed broker is said.
    @Test func itKeepsTheTypedQueryLeavesGuessesAloneAndSaysWhenBusStopsAreMissing() throws {
        let s = try Self.source("StationSearchView.swift") + Self.source("StationSearchStore.swift")
        #expect(s.contains("ask.answer?.alsoAsk ?? (stations.isEmpty ? ask.answer?.askIfEmpty : nil)"))
        #expect(s.contains("ReturnKey.target(rows: store.results, topIsSure: store.topIsSure)"))
        #expect(s.contains("listNotice = (offline ? CopyKey.stateOfflineStationsOnly : CopyKey.stateSearchFailed).text()"))
        #expect(s.contains("merge(local: shown, broker: stations"), "the tidy-up applies to the local rows before the merge")
    }

    @Test func itsTidyUpKeepsBothSidesOfARoad() throws {
        let s = try Self.source("StationSearchCleanup.swift")
        #expect(s.contains("tidy(raw)"), "the tidy-up is CommuterCore's, which keeps stop letters")
        #expect(!s.contains("let cleaned = Station(id: s.id, name: displayName(s.name), modes: s.modes)"))
    }

    /// R382: the search gives up after 15 s, not the 60 s default.
    @Test func itsSearchHasATimeout() throws {
        let s = try Self.source("BrokerClient.swift")
        let start = try #require(s.range(of: "func searchStations(query: String)"))
        let body = s[start.upperBound...].prefix(900)
        #expect(body.contains("request.timeoutInterval = 15"))
    }

    @Test func theNewFindRemembersRecentStations() throws {
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(try Self.source("ScreenStores.swift").contains("favourites: favourites, search: search, recents: recents"))
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("recents = RecentStations.session(qaSession: launch.isQASession)"))
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("let launch = DebugLaunch.current"))
    }
}
