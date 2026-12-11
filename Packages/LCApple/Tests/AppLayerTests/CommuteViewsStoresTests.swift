@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// The decisions the Commute screens, the trip preview and the splash took from the clock and the launch arguments, each
// asked of its store (11 Dec 2026; the views' side: CommuteViewsDrawOnlyTests).

// MARK: The stores

private let morning = C237.london("08:00")

@MainActor
@Suite("Choose journey stamps with its own clock (11 Dec 2026)")
struct JourneyChooserStampsTests {
    let trip = Trip(origin: C237.home, destination: C237.work, direction: .toWork, reason: "Morning")

    @Test func aSavedRouteIsStampedNowAndAPinnedOneStartsAtItsDeparture() {
        let store = JourneyChooserStore(broker: ScriptedBroker(), defaults: MemoryKeyValueStore([:]), now: { morning })
        let route = C237.fastest(now: morning)
        let saved = store.saved(route, name: "Mum", trip: trip)
        #expect(saved.name == "Mum" && saved.createdAt == morning)
        #expect(saved.route.key == CommuteRoute(journey: route, trip: trip).key, "the same legs (a leg's id is its own)")
        #expect(store.startAt(route) == DepartureFormatting.date(fromISO8601: route.departureTime, near: morning))
        #expect(store.startAt(route) != nil)
        #expect(!store.opensEditor, "only a DEBUG -qaEditor run opens the editor")
    }

    @Test func aQAEditorRunOpensTheEditor() {
        let made = ScreenStoresFixture(["app", "-qaEditor", "1"]).stores.journeyChooser()
        #if DEBUG
        #expect(made.opensEditor)
        #else
        #expect(!made.opensEditor)
        #endif
        #expect(!ScreenStoresFixture(["app"]).stores.journeyChooser().opensEditor)
    }
}

@MainActor
@Suite("The leg editor's lines live in a store (11 Dec 2026)")
struct LegLinesStoreTests {
    @Test func theLinesRunningAreAskedAtTheStoresTimeAndHeld() async {
        let broker = ScriptedBroker(journeys: { _, _, _, _ in [C237.fastest(now: morning)] })
        let lines = LegLinesStore(resolver: CommuteRouteResolver(broker: broker), now: { morning })
        #expect(lines.running.isEmpty)
        let leg = CommuteLeg(from: C237.home, to: C237.work, mode: "tube", line: "Jubilee")
        await lines.load(leg)
        let expected = await CommuteRouteResolver(broker: broker).linesRunning(on: leg, at: morning)
        #expect(!expected.isEmpty && lines.running == expected)
        #expect(broker.asks.first?.hasSuffix(" 0800 \(Clock.formatter("yyyyMMdd", locale: "en_US_POSIX").string(from: morning))") == true,
                "asked at the store's clock: \(broker.asks)")
        await lines.load(CommuteLeg(from: C237.home, to: nil, mode: "tube", line: ""))
        #expect(lines.running.isEmpty, "an end missing: none")
    }
}

@MainActor
@Suite("Splash hold and trip preview are the stores' (11 Dec 2026)")
struct ScreenStoresViewsBTests {
    @Test func theSplashHoldsOnlyInADebugRunThatAsks() {
        #if DEBUG
        #expect(ScreenStoresFixture(["app", "-qaSplashAt", "1.3"]).stores.splashFrozenAt == 1.3)
        #else
        #expect(ScreenStoresFixture(["app", "-qaSplashAt", "1.3"]).stores.splashFrozenAt == nil)
        #endif
        #expect(ScreenStoresFixture(["app"]).stores.splashFrozenAt == nil)
        #expect(ScreenStoresFixture(["app", "-qaSplashAt", "soon"]).stores.splashFrozenAt == nil)
    }

    @Test func thePreviewIsDrawnAtTheWallClock() {
        let at = morning.addingTimeInterval(60)
        let target = TripPreviewTarget(station: C237.busStop, departure: C237.departure("486", to: "North Greenwich", at: at))
        let fixture = ScreenStoresFixture(["app"], wall: morning)
        #expect(fixture.stores.tripPreview(target) == TripPreview.nowModel(target, now: morning))
    }
}

/// ScreenStores over fakes, the wall clock pinned.
@MainActor
struct ScreenStoresFixture {
    let stores: ScreenStores
    init(_ arguments: [String], wall: Date = morning) {
        let standard = MemoryKeyValueStore([:])
        let provider = StubProvider(boards: [:], caps: BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.board]))
        let clock = Clock(fixed: wall)
        stores = ScreenStores(launch: DebugLaunch(arguments: arguments), standard: standard, broker: ScriptedBroker(), provider: provider,
                              hub: BoardFeedHub(provider: provider, now: { wall }), weather: NoWeather(), deadlines: NeverScheduler(),
                              boardMilestones: NoBoardMilestones(), search: nil, gazetteer: nil, network: nil,
                              recents: RecentStations(defaults: standard), nearbyCache: NearbyCacheStore(defaults: standard),
                              planMemory: nil, recorder: RideRecorder(sink: NoRides(), store: standard, now: { wall }),
                              clock: clock, wallClock: clock)
    }
}

private struct NeverScheduler: DeadlineScheduler {
    func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle { DeadlineHandle(cancel: {}) }
}

private final class NoRides: RideFileSink {
    func open(name: String) -> String? { nil }
    func append(_ line: Data) {}
    func close() {}
    func prune(protecting open: String?) {}
    var build: String { "test" }
}
