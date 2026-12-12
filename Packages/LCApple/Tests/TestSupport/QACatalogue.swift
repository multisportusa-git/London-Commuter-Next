@testable import Presentation
@testable import Application
@testable import Domain
import CommuterThemes
import Foundation
import SwiftUI

#if DEBUG

// Change 170 (gate B->C item 5): the one catalogue of screen x state. Every screen (board, platform, find, trip) in
// every state (loading, empty, stale, offline, refused, locked) is a fixture here, built from the Theme Lab fixtures
// that already exist where there is one (F05-F08, the trip's freshness fixtures) and from the smallest honest model
// where there was not. Theme Lab picks from it (`ThemeLabView`), the export draws all 24 pairs per theme and
// template (`ThemeLabExport`), and `-qaScreen <screen> -qaState <state>` opens the Lab on one (`QACatalogue.start`),
// so Phase C can drive any of them. Locked is the pair's live fixture drawn with the app lock on.

/// What a pair draws: the screen's model(s), exactly what the screen host takes.
public enum QAContent {
    case board(BoardModel)
    /// The platform view and the board it came from (the board's state line says loading, empty, stale ...).
    case platform(PlatformViewModel, BoardModel)
    case find(FindBoardModel)
    case trip(TripScreenModel)
}

/// One pair, built.
public struct QAFixture {
    public let pair: QAPair
    public let content: QAContent

    /// The lock is on for the `locked` state (only scrolling and hold-to-unlock respond: CLAUDE.md "Lock").
    public var isLocked: Bool { pair.state == .locked }

    /// The state line the pair must show, in words: the board's and platform's state line, find's search state; nil
    /// when live (locked) and for the trip, whose state is its freshness (`tripModel`).
    public func stateWords(now: Date) -> String? {
        switch content {
        case .board(let m): m.stateLine(now: now)?.text()
        case .platform(_, let board): board.stateLine(now: now)?.text()
        case .find(let m): m.searchState?.text()
        case .trip: nil
        }
    }

    public var tripModel: TripScreenModel? {
        if case .trip(let m) = content { return m }
        return nil
    }
}

/// Where `-qaScreen` / `-qaState` asks Theme Lab to start.
public struct QAStart: Equatable, Sendable {
    public let screen: QAScreen
    /// nil: the screen's live fixture (`-qaScreen` alone).
    public let state: QAState?
}

public enum QACatalogue {
    /// All 24 pairs, screen by screen.
    public static var allPairs: [QAPair] {
        QAScreen.allCases.flatMap { screen in QAState.allCases.map { QAPair(screen, $0) } }
    }

    /// Where the launch options ask the Lab to start; nil when `-qaScreen` is absent or invalid (a state without a
    /// valid screen is ignored: there is nothing to put it on).
    public static func start(_ launch: DebugLaunch) -> QAStart? {
        launch.qaScreen.map { QAStart(screen: $0, state: launch.qaState) }
    }

    /// The pair's fixture at `now`. Total: every pair has one (a test enumerates them).
    public static func fixture(_ pair: QAPair, now: Date) -> QAFixture {
        QAFixture(pair: pair, content: content(pair, now: now))
    }

    static func content(_ pair: QAPair, now: Date) -> QAContent {
        switch pair.screen {
        case .board:
            return .board(board(pair.state, now: now, tab: .departures))
        case .platform:
            let b = board(pair.state, now: now, tab: .platforms)
            // The first platform on the board; with no train shown (loading, empty, refused) the one the rider opened.
            let platform = b.platformGroups.first?.platform.value ?? "5"
            return .platform(b.platformScreenModel(platform), b)
        case .find:
            return .find(find(pair.state, now: now))
        case .trip:
            return .trip(trip(pair.state, now: now))
        }
    }

    // MARK: Board and platform

    static func board(_ state: QAState, now: Date, tab: BoardTab) -> BoardModel {
        switch state {
        case .loading:
            return BoardModel.make(stationName: "London Bridge", isNationalRail: true, state: .loading, capabilities: LabData.withArrivals,
                                   tab: tab, filter: .all, expandedRowID: nil)
        case .empty: return LabData.model(.f08, now: now, tab: tab)
        case .stale:
            let old = now.addingTimeInterval(-staleAge)
            let data = BoardData(board: LabData.londonBridge(now: now), source: .liveNationalRail, fetchedAt: old, platformChanges: [:])
            return BoardModel.make(stationName: "London Bridge", isNationalRail: true, state: .stale(data, age: .seconds(staleAge)),
                                   capabilities: LabData.withArrivals, tab: tab, filter: .all, expandedRowID: nil)
        case .offline: return LabData.model(.f06, now: now, tab: tab)
        case .refused: return LabData.model(.f07, now: now, tab: tab)
        case .locked: return LabData.model(.f05, now: now, tab: tab)
        }
    }

    /// How old a stale answer is drawn: five minutes.
    static let staleAge: TimeInterval = 300

    // MARK: Find

    static func find(_ state: QAState, now: Date) -> FindBoardModel {
        let found = [Station(id: "LBG", name: "London Bridge Rail Station", modes: ["national-rail", "tube"]),
                     Station(id: "HUBLBG", name: "London Bridge", modes: ["tube", "bus"])]
        func make(_ query: String, _ results: LoadState<[Station]>) -> FindBoardModel {
            FindBoardModel.make(query: query, results: results, favourites: [], nearby: [], favouriteIDs: [], now: now)
        }
        switch state {
        case .loading: return make("London", .loading)
        case .empty: return LabData.find(now: now, .noMatch)
        case .stale: return make("London Br", .stale(found, age: .seconds(staleAge)))
        case .offline: return make("London Br", .offline(lastGood: found, since: now.addingTimeInterval(-180)))
        case .refused: return LabData.find(now: now, .failed)
        case .locked: return LabData.find(now: now, .results)
        }
    }

    // MARK: Trip

    static func trip(_ state: QAState, now: Date) -> TripScreenModel {
        switch state {
        case .loading: TripScreenModel.make(TripFixtures.make(.loading, now: now))
        case .empty: TripScreenModel.make(nil)
        case .stale: TripScreenModel.make(TripFixtures.make(.stale, now: now))
        case .offline: TripScreenModel.make(TripFixtures.make(.offline, now: now))
        case .refused: TripScreenModel.make(TripFixtures.make(.refused, now: now))
        case .locked: TripScreenModel.make(TripFixtures.make(.onBoard, now: now))
        }
    }
}

/// The pair's screen as the app's host draws it (the look comes from the environment: Theme Lab and the export set it).
public struct QAContentView: View {
    let content: QAContent

    public init(content: QAContent) { self.content = content }

    public var body: some View {
        switch content {
        case .board(let m): BoardScreen(model: m, send: { _ in }, refresh: {})
        case .platform(let p, let board): PlatformScreen(model: p, board: board, send: { _ in }, refresh: {})
        case .find(let m): FindBoardScreen(model: m, send: { _ in })
        case .trip(let m): TripScreen(model: m, send: { _ in })
        }
    }
}

/// The pair as Theme Lab and the export draw it: the screen, with the app lock on for `locked` and the root's own
/// locked cover over it (`LockCoverView`: the tint and the ring badge "Locked · Hold to unlock", the same view the app
/// shows). A Lab render shows what the locked screen looks like; it is NOT proof of the lock rule (only scrolling and
/// press-and-hold respond): that is tested on the root (LockReviewTests) and verified on the phone.
public struct QAPairView: View {
    let fixture: QAFixture
    private let lock: AppLock

    @MainActor public init(fixture: QAFixture) {
        self.fixture = fixture
        self.lock = AppLock(locked: fixture.isLocked)
    }

    public var body: some View {
        QAContentView(content: fixture.content)
            .appLock(AppLockState(isLocked: fixture.isLocked))
            .overlay {
                if fixture.isLocked { LockCoverView(lock: lock) }
            }
    }
}

#endif
