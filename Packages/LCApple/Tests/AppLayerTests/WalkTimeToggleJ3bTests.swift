@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// Walk-time toggle (readiness pilot, SR-82): "Include walking time to the stop" OFF shows every coming train from where
// the rider is (no Leave by, no Too tight) by reusing the planner's early window and `walk == nil` in the rows. A rider
// already at the stop keeps their walk, so BOARD NOW still works. ON is today's behaviour.

private func isUnknown(_ r: LeaveBy.Row.Reach) -> Bool { if case .unknown = r { true } else { false } }
private func isTooTight(_ r: LeaveBy.Row.Reach) -> Bool { if case .tooTight = r { true } else { false } }
private func isBoardNow(_ r: LeaveBy.Row.Reach) -> Bool { if case .boardNow = r { true } else { false } }

private func rows(_ departures: [Departure], walk: WalkEstimate?, now: Date) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: departures, plan: .empty, hasDestination: false, walk: walk, earliest: nil, showAll: true, now: now).rows
}

@Suite struct WalkTimeToggleJ3bTests {
    // 09:48 London time on the C237 fixture day (08:48Z).
    static let now = C237.london("09:48")
    static let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .fastest, key: "j3b-walk-toggle")
    static let fifteenMinuteWalk = WalkEstimate(seconds: 15 * 60, metres: 1200, routed: true, atStop: false)

    private func provider() -> CommuteFakeProvider {
        CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: Self.now)], asOf: Self.now) },
                            arrivals: { _ in .refused(Reason("notFound")) })
    }

    // A1: OFF asks TfL from 2 minutes before now even though the rider is a 15-minute walk from the stop.
    @Test func walkOffAwayFromTheStopRequestsTheEarlierWindow() async throws {
        let provider = provider()
        _ = await CommutePlanner(provider: provider).plan(Self.request, departing: Self.now, walk: Self.fifteenMinuteWalk, includeWalk: false)
        let req = try #require(provider.journeys.first)
        #expect(req.time == "0946")
    }

    // A2: ON, same walk: no early window (today's behaviour).
    @Test func walkOnAwayFromTheStopSendsNoEarlyWindow() async throws {
        let provider = provider()
        _ = await CommutePlanner(provider: provider).plan(Self.request, departing: Self.now, walk: Self.fifteenMinuteWalk, includeWalk: true)
        let req = try #require(provider.journeys.first)
        #expect(req.time != "0946")
        #expect(req.time == nil)
    }

    // A3: no walk (OFF): a train 5 minutes out is offered with no leave-by.
    @Test func noWalkOffersEveryTrainWithUnknownReach() {
        let board = [C237.departure("486", to: "North Greenwich", at: Self.now.addingTimeInterval(5 * 60))]
        let out = rows(board, walk: nil, now: Self.now)
        #expect(out.count == 1)
        #expect(out.allSatisfy { isUnknown($0.reach) })
    }

    // A4: regression guard: the same train with a 15-minute walk is too tight.
    @Test func fifteenMinuteWalkMakesTheSameTrainTooTight() {
        let board = [C237.departure("486", to: "North Greenwich", at: Self.now.addingTimeInterval(5 * 60))]
        let out = rows(board, walk: Self.fifteenMinuteWalk, now: Self.now)
        #expect(out.count == 1)
        #expect(out.allSatisfy { isTooTight($0.reach) })
    }

    // A5: OFF at the stop keeps the atStop walk, so a train due within 2 minutes is BOARD NOW.
    @Test func atTheStopTheWalkIsKeptAndTheDueTrainIsBoardNow() {
        let board = [C237.departure("486", to: "North Greenwich", at: Self.now.addingTimeInterval(60))]
        let atStop = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        let out = rows(board, walk: atStop, now: Self.now)
        #expect(out.count == 1)
        #expect(out.allSatisfy { isBoardNow($0.reach) })
    }

    // A6: the setting reads true when nothing is saved (or the value is not a Bool), and keeps what was written.
    @Test func settingDefaultsToOnAndKeepsWhatWasWritten() throws {
        let suite = "WalkTimeToggleJ3bTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(WalkTimeSetting.read(defaults) == true)
        defaults.set(Date(), forKey: WalkTimeSetting.key)
        #expect(WalkTimeSetting.read(defaults) == true)
        WalkTimeSetting.write(false, to: defaults)
        #expect(WalkTimeSetting.read(defaults) == false)
        WalkTimeSetting.write(true, to: defaults)
        #expect(WalkTimeSetting.read(defaults) == true)
    }

    // A8: a launch argument `-includeWalkTime NO` is a String in the argument domain; it must parse, not fall to the default.
    @Test func launchArgumentStringsParse() throws {
        let suite = "WalkTimeToggleJ3bTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("NO", forKey: WalkTimeSetting.key)
        #expect(WalkTimeSetting.read(defaults) == false)
        defaults.set("YES", forKey: WalkTimeSetting.key)
        #expect(WalkTimeSetting.read(defaults) == true)
        defaults.set(Date(), forKey: WalkTimeSetting.key)
        #expect(WalkTimeSetting.read(defaults) == true)
    }

    // A9: same for the Commute page's other toggle (the reader try 1 copied); default false. Red on 05ac3c7f for "YES".
    @Test func tripAutostartLaunchArgumentStringsParse() throws {
        let suite = "WalkTimeToggleJ3bTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(TripAutostart.read(defaults) == false)
        defaults.set("YES", forKey: TripAutostart.key)
        #expect(TripAutostart.read(defaults) == true)
        defaults.set("NO", forKey: TripAutostart.key)
        #expect(TripAutostart.read(defaults) == false)
        defaults.set(Date(), forKey: TripAutostart.key)
        #expect(TripAutostart.read(defaults) == false)
        TripAutostart.write(true, to: defaults)
        #expect(TripAutostart.read(defaults) == true)
    }
}

// A7: store level. The rider is a 15-minute walk from the planner's boarding stop (the Charlton Church Lane bus stop).
// OFF: the walk never reaches the model, so the 486 is offered with no leave-by and the hero is "Departs".
// ON: the same fix gives a walk, so the 7- and 15-minute 486s are judged against it.
@Suite("Walk-time toggle at the store (SR-82)", .timeLimit(.minutes(10)))
@MainActor
struct WalkTimeToggleStoreJ3bTests {
    let now = C237.london("08:00")

    /// ~923 m straight north of the bus stop: 923 * 1.3 / 80 * 60 = 900 s = 15 min.
    private let fifteenMinutesAway = LocationFix(coordinate: Coordinate(latitude: 51.4868 + 0.0083, longitude: 0.0320),
                                                altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 10,
                                                timestamp: C237.london("08:00"))

    private func store(includeWalk: Bool, fix: LocationFix?) -> CommuteTabStore {
        let now = now
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: now)], asOf: now) },
            arrivals: { id in id == C237.busStop.id ? .fresh(C237.busBoard(now: now), asOf: now) : .refused(Reason("notFound")) })
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let clock = C237Clock(now)
        let inputs = CommuteStoreInputs(saved: { box.saved }, directionFix: { box.fix }, walkFix: { fix },
                                        isLocked: { box.locked }, includeWalk: { includeWalk })
        return CommuteTabStore(provider: provider, inputs: inputs, bridge: { nil }, now: { clock.now }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
    }

    @Test func walkOffGivesNoLeaveByAndAWalkUnknownHero() async {
        let store = store(includeWalk: false, fix: fifteenMinutesAway)
        await store.refresh()
        #expect(!store.screen.departures.isEmpty)
        #expect(store.screen.departures.allSatisfy { isUnknown($0.reach) })
        guard case .leave(let hero) = store.screen.hero else { Issue.record("no hero: \(store.screen.hero)"); return }
        #expect(hero.when == .walkUnknown)
    }

    @Test func walkOnJudgesTheSameBoardAgainstTheWalk() async {
        let store = store(includeWalk: true, fix: fifteenMinutesAway)
        await store.refresh()
        #expect(!store.screen.departures.isEmpty)
        #expect(!store.screen.departures.contains { isUnknown($0.reach) })
    }
}
