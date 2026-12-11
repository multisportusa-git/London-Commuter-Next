@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import TemplateLine
import Testing
import ThemeWayfinder
import ThemeWireframe

// Change 170 (gate B->C item 5): every screen x state is renderable in Theme Lab and reachable by
// `-qaScreen <board|platform|find|trip> -qaState <loading|empty|stale|offline|refused|locked>`, so Phase C can drive
// it. 4 screens x 6 states = 24 pairs. What each pair must say is fixed HERE, not read from the code under test.

@Suite("QA screen x state (Change 170)")
@MainActor
struct QAStatesTests {
    static let now = GoldenRender.now
    /// Drawing the 24 pairs as PNGs (2-3 themes x 24) takes minutes: run on demand and once before gate B->C with
    /// LC_RENDER_STATES=1, not in every `swift test` or lc_check (coordinator E, 15 Oct). The parse/model checks always run.
    nonisolated static let renders = ProcessInfo.processInfo.environment["LC_RENDER_STATES"] == "1"

    /// What the state line of a board, platform or find pair must read (nil: no state line, the live fixture).
    static func expectedWords(_ screen: QAScreen, _ state: QAState) -> (String) -> Bool {
        switch (screen, state) {
        case (_, .locked): return { _ in false }
        case (.trip, _): return { _ in false }
        case (_, .loading): return { $0 == Phrase(.stateLoading).text() }
        case (.find, .empty): return { $0 == Phrase(.stateEmptySearch).text() }
        case (_, .empty): return { $0 == Phrase(.stateEmptyBoard).text() }
        case (_, .stale): return { $0.hasPrefix("Updated ") && $0.hasSuffix("\u{00A0}ago") }
        case (_, .offline): return { $0.hasPrefix("Offline") }
        case (.find, .refused): return { $0 == Phrase(.stateSearchFailed).text() }
        case (_, .refused): return { $0.hasPrefix("Couldn't reach") }
        }
    }

    @Test func theCatalogueIsTheTwentyFourPairs() {
        #expect(QAScreen.allCases.map(\.rawValue) == ["board", "platform", "find", "trip"])
        #expect(QAState.allCases.map(\.rawValue) == ["loading", "empty", "stale", "offline", "refused", "locked"])
        #expect(QACatalogue.allPairs.count == 24 && Set(QACatalogue.allPairs).count == 24)
        #expect(DebugLaunch.Name.qaScreen.rawValue == "qaScreen" && DebugLaunch.Name.qaState.rawValue == "qaState")
    }

    /// (a) the launch option parses to the pair; (b) the catalogue builds its model, which says its state. Always runs.
    @Test func everyPairParsesAndBuilds() throws {
        try Self.checkPairs(render: false)
    }

    /// (c) the rendered pair is distinguishable: it says its state (the states slot), the lock badge shows, and no two
    /// states of a screen draw alike. LC_RENDER_STATES=1 only.
    @Test(.enabled(if: QAStatesTests.renders, "LC_RENDER_STATES=1 renders the 24 pairs"))
    func everyPairDrawsDistinguishably() throws {
        try Self.checkPairs(render: true)
    }

    static func checkPairs(render: Bool) throws {
        for (themeName, theme) in render ? [("wireframe", ThemeWireframe.theme), ("wayfinder", ThemeWayfinder.theme)] : [("model", ThemeWireframe.theme)] {
            for screen in QAScreen.allCases {
                var pngs: [Data] = []
                for state in QAState.allCases {
                    let pair = QAPair(screen, state)
                    let tag = "\(themeName) \(screen.rawValue)/\(state.rawValue)"
                    let parsed = DebugLaunch(arguments: ["app", "-qaScreen", screen.rawValue, "-qaState", state.rawValue]).qaPair
                    #expect(parsed == pair, "\(tag): parse")

                    let fx = QACatalogue.fixture(pair, now: Self.now)
                    #expect(fx.pair == pair && fx.isLocked == (state == .locked), "\(tag): model")
                    let words = fx.stateWords(now: Self.now)
                    if screen == .trip {
                        #expect(words == nil)
                        switch state {
                        case .loading: #expect(fx.tripModel?.freshness.kind == .loading, "\(tag)")
                        case .empty: #expect(fx.tripModel?.isActive == false && fx.tripModel?.now.emptyState != nil, "\(tag)")
                        case .stale: #expect(fx.tripModel?.freshness.kind == .stale, "\(tag)")
                        case .offline: #expect(fx.tripModel?.freshness.kind == .offline, "\(tag)")
                        case .refused: #expect(fx.tripModel?.freshness.kind == .refused, "\(tag)")
                        case .locked: #expect(fx.tripModel?.isActive == true && fx.tripModel?.freshness.kind == .live, "\(tag)")
                        }
                    } else if state == .locked {
                        #expect(words == nil, "\(tag): the locked pair is the live fixture")
                    } else {
                        let w = try #require(words, "\(tag): no state line")
                        #expect(Self.expectedWords(screen, state)(w), "\(tag): reads '\(w)'")
                    }

                    guard render else { continue }
                    let d = LineProbe.draw(QAPairView(fixture: fx), theme: theme, template: .skinsOnly)
                    #expect(!LineProbe.isBlank(d.png), "\(tag): blank")
                    if screen == .board || screen == .platform {
                        #expect(d.slots.contains(.states) == (state != .locked), "\(tag): states slot \(d.slots)")
                    }
                    if state == .locked {
                        // The lock badge: the same content drawn without the lock is a different picture.
                        let bare = LineProbe.draw(QAContentView(content: fx.content), theme: theme, template: .skinsOnly)
                        #expect(bare.png != d.png, "\(tag): no lock badge")
                    }
                    pngs.append(try #require(d.png))
                }
                if render { #expect(Set(pngs).count == QAState.allCases.count, "\(themeName) \(screen.rawValue): two states draw alike") }
            }
        }
    }

    /// (d) the export draws all 24 pairs for every theme of a template. LC_RENDER_STATES=1 only.
    @Test(.enabled(if: QAStatesTests.renders, "LC_RENDER_STATES=1 renders the 24 pairs"))
    func theExportCoversAllTwentyFourPairs() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QAStates-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = try ThemeLabExport.run(into: folder, templates: [.skinsOnly], now: Self.now, includeStates: true)
        // Every registered theme (Convoy joined with #219), not a fixed list.
        #expect(Set(report.stateResults.keys) == Set(ThemeRegistry.all.map(\.id.rawValue)))
        for (theme, rows) in report.stateResults {
            #expect(rows.count == 24, "\(theme)")
            for pair in QACatalogue.allPairs {
                let key = "\(pair.screen.rawValue)-\(pair.state.rawValue)"
                #expect(rows[key] == "drawn", "\(theme) \(key): \(rows[key] ?? "no entry")")
                let png = folder.appendingPathComponent("\(theme)/state-\(key)/screen.png")
                #expect(FileManager.default.fileExists(atPath: png.path), "\(theme) \(key): no PNG")
            }
        }
        let expected = ThemeRegistry.all.count * 24
        #expect(report.stateRequired == expected && report.stateDrawn == expected && report.stateComplete && report.statePercent == 100)
        // The board and trip totals keep their meaning.
        #expect(report.complete && report.tripComplete)
    }

    /// Line draws the same 24 pairs (its own renderers; the states slot is still reported on the board and platform).
    /// LC_RENDER_STATES=1 only.
    @Test(.enabled(if: QAStatesTests.renders, "LC_RENDER_STATES=1 renders the 24 pairs"))
    func lineDrawsAllTwentyFourPairsToo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QAStatesLine-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        var required = 0, drawn = 0
        var presence: [String: [String: [String: [String]]]] = [:]
        let results = try ThemeLabExport.runStates(into: folder, themes: ThemeRegistry.all, template: TemplateLine.template, now: Self.now,
                                                   required: &required, drawn: &drawn, presence: &presence)
        #expect(required == ThemeRegistry.all.count * 24 && drawn == required, "Line \(drawn)/\(required): \(results)")
    }

    // MARK: Robustness: garbage launch values never crash and never open a state

    @Test func garbageLaunchValuesParseToNilSafely() {
        let cases: [[String]] = [
            ["app", "-qaScreen", "bogus", "-qaState", "loading"],
            ["app", "-qaScreen", "board", "-qaState", "bogus"],
            ["app", "-qaScreen"], ["app", "-qaState"], ["app", "-qaScreen", "-qaState", "loading"],
            ["app", "-qaScreen", "", "-qaState", ""], ["app", "-qaScreen", "board board", "-qaState", "loading"],
            ["app", "-qaScreen", "1", "-qaState", "-120"], ["app", "-qaScreen", String(repeating: "x", count: 10_000)],
            ["app", "-qaScreen", "\u{0}", "-qaState", "\u{1F680}"], [], ["-qaScreen", "board"], ["-qaState", "stale"],
        ]
        for args in cases { #expect(DebugLaunch(arguments: args).qaPair == nil, "\(args.map { String($0.prefix(20)) })") }
        // A valid screen alone is still read (Theme Lab opens on it, in the live state); a bad state is ignored.
        #expect(DebugLaunch(arguments: ["app", "-qaScreen", "find"]).qaScreen == .find)
        #expect(DebugLaunch(arguments: ["app", "-qaScreen", "find", "-qaState", "bogus"]).qaState == nil)
        #expect(DebugLaunch(arguments: ["app", "-qaScreen", "BOARD", "-qaState", "Stale"]).qaPair == QAPair(.board, .stale))
        #expect(QACatalogue.start(DebugLaunch(arguments: ["app", "-qaScreen", "nope"])) == nil)
        #expect(QACatalogue.start(DebugLaunch(arguments: ["app", "-qaScreen", "trip"]))?.screen == .trip)
    }

    // MARK: Robustness: a pair no model can represent today still draws its state

    @Test func platformStatesWithNoTrainStillNameTheirState() throws {
        for state in [QAState.loading, .empty, .refused] {
            let fx = QACatalogue.fixture(QAPair(.platform, state), now: Self.now)
            guard case .platform(let p, let board) = fx.content else { Issue.record("not a platform"); continue }
            #expect(p.rows.isEmpty && !p.title.text().isEmpty, "\(state): a platform title with no rows, not nil")
            #expect(board.stateLine(now: Self.now) != nil)
        }
    }

    @Test func findKeepsTheLastResultsWithTheirAgeWhenStaleOrOffline() throws {
        for state in [QAState.stale, .offline] {
            let fx = QACatalogue.fixture(QAPair(.find, state), now: Self.now)
            guard case .find(let m) = fx.content else { Issue.record("not find"); continue }
            #expect(m.sections.first?.section == .results && !(m.sections.first?.rows.isEmpty ?? true), "\(state): results kept")
            #expect(m.searchState != nil, "\(state): and said to be old")
        }
        // Nothing ever loaded while offline: no results, and it says nothing was loaded.
        let none = FindBoardModel.make(query: "Lon", results: .offline(lastGood: nil, since: Self.now), favourites: [], nearby: [],
                                       favouriteIDs: [], now: Self.now)
        #expect(none.sections.isEmpty && none.searchState == Phrase(.stateOfflineNoData))
    }
}
