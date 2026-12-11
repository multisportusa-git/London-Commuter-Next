@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// S3.3: platform view, find a board, the theme registry and contract.

@Suite("Platform view and find a board")
struct PlatformAndFindTests {
    @Test func platformViewShowsTheNextTrainsOnOnePlatform() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        let p = try #require(m.platformView("1"))
        #expect(p.title.text() == "Platform 1" && p.rows.count == 2)
        #expect(p.rows.first?.destination.value == "London Cannon Street")
        #expect(p.coaches?.text() == "12 coaches" && p.direction?.text() == "WB" && p.direction?.headingPoint == .w)
        #expect(p.first?.callingPoints.count == 3)
        #expect(m.platformView("9") == nil)
    }

    @Test func findBoardShowsFavouritesAndNearbyThenResults() {
        let fav = [Station(id: "LBG", name: "London Bridge", modes: ["national-rail", "tube"])]
        let near = [Station(id: "CTN", name: "Charlton Rail Station", modes: ["national-rail"], distanceM: 320)]
        let idle = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: fav, nearby: near, favouriteIDs: ["LBG"], now: Date())
        #expect(idle.sections.map(\.section) == [.favourites, .nearby])
        #expect(idle.sections[0].rows[0].lines?.value == "National Rail · Underground" && idle.sections[0].rows[0].isFavourite)
        #expect(idle.sections[1].rows[0].walk?.text() == "4 min walk · 320 m")
        #expect(idle.sections[1].rows[0].name.value == "Charlton")
        #expect(idle.title.text() == "Station Board" && idle.prompt.text() == "Station name or code")

        let searching = FindBoardModel.make(query: "lon", results: .loading, favourites: fav, nearby: near, favouriteIDs: [], now: Date())
        #expect(searching.searchState?.text() == "Loading…" && searching.sections.isEmpty)
        let none = FindBoardModel.make(query: "zz", results: .loaded([]), favourites: fav, nearby: near, favouriteIDs: [], now: Date())
        #expect(none.searchState?.text() == "No stations found")
        let failed = FindBoardModel.make(query: "x", results: .failed(Reason("upstream")), favourites: [], nearby: [], favouriteIDs: [], now: Date())
        #expect(failed.searchState?.text() == "Search isn't available right now")
    }
}

@Suite("Find a board store")
@MainActor
struct FindBoardStoreTests {
    @Test func searchesAfterTypingAndOpensTheChosenStation() async throws {
        let p = StubProvider(boards: [:], caps: .baseline)
        // Change 229: the broker path alone (`search: nil`); FindSmartSearchChange229Tests runs it with the app's own list.
        let store = FindBoardStore(provider: p, favourites: [], search: nil, now: { Date() })
        var opened: Station?
        store.onOpen = { opened = $0 }
        store.loadNearby(lat: 51.48, lon: 0.03)
        for _ in 0..<200 where store.model.sections.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(store.model.sections.map(\.section) == [.nearby])

        store.send(.setQuery("bridge"))
        #expect(store.model.searchState?.text() == "Loading…")
        for _ in 0..<200 where store.model.searchState != nil { try await Task.sleep(for: .milliseconds(5)) }
        let row = try #require(store.model.sections.first?.rows.first)
        #expect(row.name.value == "London Bridge")
        store.send(.openBoard(stationID: row.id, name: row.name.value))
        #expect(opened?.id == "LBG" && opened?.modes == ["national-rail"])

        // The previous results stay while the next search runs, where they still answer it (Change 229, R381: a
        // "bridge" row is not kept under an unrelated query).
        await p.goOffline()
        store.send(.setQuery("london bridg"))
        #expect(store.model.sections.first?.rows.first?.name.value == "London Bridge")
        for _ in 0..<200 where store.model.searchState == nil { try await Task.sleep(for: .milliseconds(5)) }
        // Offline after a result (Change 170): the last results stay, said to be old ("Offline · last updated HH:MM",
        // the time they loaded); "nothing loaded yet" is only for a search that never loaded anything
        // (FindBoardStoreOfflineTests.offlineWithNothingLoadedSaysSo).
        let line = store.model.searchState?.text() ?? ""
        #expect(line.hasPrefix("Offline · last updated "), "got '\(line)'")
        #expect(store.model.sections.first?.rows.first?.name.value == "London Bridge")
    }
}

@Suite("Themes")
@MainActor
struct ThemeContractTests {
    @Test func registryFallsBackAndSafeModeBootsTheDefault() {
        #expect(ThemeRegistry.theme("wireframe").id == ThemeRegistry.defaultTheme.id, "the tests' theme is not the app's")
        #expect(ThemeRegistry.theme("nonsense").id == ThemeRegistry.defaultTheme.id)
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app"])).id == ThemeRegistry.defaultTheme.id)
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-themeSafeMode"])).id == ThemeRegistry.defaultTheme.id)
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", "grid"])).id.rawValue == "grid")
    }

    // Wireframe draws every slot (it is the F4 reference); Wayfinder draws
    // every required slot and the optional ones its deck shows (spec 3: A
    // has boardFilters, callingPoints, boardMessages).
    @Test func everyRequiredSlotIsDrawn() {
        let required = Set(SlotID.allCases.filter { !$0.isOptional && !$0.isTrip })
        for theme in TestThemes.all {
            #expect(required.isSubset(of: theme.drawn), "\(theme.id) misses \(required.subtracting(theme.drawn))")
        }
        let boardSlots = Set(SlotID.allCases.filter { !$0.isTrip })
        #expect(TestThemes.theme("wireframe").drawn.intersection(boardSlots) == boardSlots)
        #expect(TestThemes.theme("wayfinder").drawn.intersection(boardSlots) == boardSlots)
    }

    // Cycle 1 trip contract: the trip screen's slots are required in every theme. Wireframe has its TripSkins (PR-B),
    // Wayfinder its own (P4); a theme still without them (Grid until P6) stays a known issue, and the
    // Chassis layout draws its trip.
    @Test func everyThemeDrawsTheTripSlots() {
        let trip = Set(SlotID.allCases.filter(\.isTrip))
        #expect(trip.count == 7)
        for theme in TestThemes.all {
            if theme.trip != nil {
                #expect(trip.isSubset(of: theme.drawn), "\(theme.id) misses \(trip.subtracting(theme.drawn))")
            } else {
                withKnownIssue("cycle 2: \(theme.id) has no TripSkins yet") {
                    #expect(trip.isSubset(of: theme.drawn), "\(theme.id) misses \(trip.subtracting(theme.drawn))")
                }
            }
        }
        #expect(TestThemes.theme("wireframe").trip != nil && TestThemes.theme("wayfinder").trip != nil)
    }

    @Test func highContrastMakesEveryColourSolid() {
        let solid = SolidContrast(foreground: .black, background: .white)
        for theme in TestThemes.all {
            let c = theme.tokens.resolved(solid).colors
            let all: [Color] = [c.background, c.surface, c.surfaceRaised, c.textPrimary, c.textSecondary, c.textOnAccent,
                                c.accent, c.live, c.warning, c.danger, c.info, c.separator,
                                c.boardBackground, c.boardText, c.boardAlert]
            let solidOnly = all.allSatisfy { colour in colour == Color.black || colour == Color.white }
            #expect(solidOnly)
            #expect(theme.tokens.resolved(solid).material == .solid)
        }
    }

    // Every screen renders (bodies evaluated by ImageRenderer) in every
    // theme and state, normal and High Contrast. The PNG export with
    // completeness.json is Theme Lab, S3.4.
    @Test func screensRenderEveryState() throws {
        let d = data(try goldenBoard("board-rail"))
        let states: [LoadState<BoardData>] = [.loading, .loaded(d), .stale(d, age: .seconds(180)), .offline(lastGood: d, since: fetched),
                                               .offline(lastGood: nil, since: fetched), .failed(Reason("upstream")), .empty(Reason("none"))]
        let find = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")),
                                       favourites: [Station(id: "LBG", name: "London Bridge", modes: ["national-rail"])],
                                       nearby: [Station(id: "CTN", name: "Charlton", modes: ["national-rail"], distanceM: 320)],
                                       favouriteIDs: ["LBG"], now: Date())
        for theme in TestThemes.all {
            for s in states {
                for tab in [BoardTab.departures, .platforms] {
                    let m = model(s, tab: tab)
                    let screen = BoardScreen(model: m, send: { _ in }, refresh: {}).environment(\.theme, theme)
                    #expect(render(screen), "\(theme.id) \(tab) \(s)")
                }
            }
            let board = model(.loaded(d))
            if let p = board.platformView("1") {
                #expect(render(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}).environment(\.theme, theme)))
            }
            #expect(render(FindBoardScreen(model: find, send: { _ in }).environment(\.theme, theme)))
        }
    }

    func render(_ view: some View) -> Bool {
        let r = ImageRenderer(content: view.frame(width: 390, height: 844))
        return r.cgImage != nil
    }
}

@Suite("Board store: platform view and station changes")
@MainActor
struct BoardStoreMoreTests {
    /// Waits up to 10 s for `condition`, and fails loudly if it never holds (ledger R34: a 2 s silent give-up
    /// made these tests fail at random on a busy Mac).
    func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
    }

    @Test func platformOpensAndCloses() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        store.start()
        try await waitFor { store.model.rows.count == 5 }
        store.send(.openPlatform("1"))
        #expect(store.platformModel?.title.text() == "Platform 1")
        store.send(.closePlatform)
        #expect(store.platformModel == nil)
        store.send(.openPlatform("9")) // no train shown there
        #expect(store.platformModel == nil)
        store.stop()
    }

    // Two station changes within 250 ms cost one board; a stopped store
    // (Labs off) does not start polling when the station changes.
    @Test func stationChangesCollapseAndStoppedStoresStayStopped() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        store.start()
        try await waitFor { store.model.rows.count == 5 }
        store.setStation(id: "HUBLST", name: "Liverpool Street", modes: nil)
        store.setStation(id: "LBG", name: "London Bridge", modes: nil)
        try await waitFor { store.request.stationID == "LBG" }
        #expect(store.request.stationID == "LBG")
        // The LBG board must have gone out before the store stops: otherwise it can land after `before` is read
        // below and look like a stopped store fetching (a flake seen 14 Oct 19:0x, Change 124).
        for _ in 0..<2000 {
            if await p.requests.contains(where: { $0.stationID == "LBG" }) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let asked = await p.requests.map(\.stationID)
        #expect(asked.contains("LBG") && !asked.contains("HUBLST"))

        store.stop()
        let before = await p.requests.count
        store.setStation(id: "CTN", name: "Charlton", modes: nil)
        try await waitFor { store.request.stationID == "CTN" }
        // A stopped store stays stopped: give it time to (wrongly) fetch, then check nothing went out.
        try await Task.sleep(for: .milliseconds(450))
        #expect(store.request.stationID == "CTN")
        #expect(await p.requests.count == before)
    }
}
