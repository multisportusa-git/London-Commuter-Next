@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L0 phase 3, lane P, PR 3: the Commute tab on the new layers. Each test failed on the code before its fix.
//
// R234. A stale board's age was turned into `asOf = now - age` at EVERY evaluation, so the age never grew: a board held
//       for ten minutes still said "2 minutes ago" and a departed train stayed catchable. The time is anchored when the
//       answer arrived.
// R199. The new layer had no source of National Rail calls: every rail row was refused in the hero. The store now asks
//       the provider for the calls of the board's rail trains on the plan's line, as the legacy Leave-by did.

@MainActor
private func makeStore(_ provider: CommuteFakeProvider, saved: CommuteSaved, clock: C237Clock) -> CommuteTabStore {
    let inputs = CommuteStoreInputs(saved: { saved }, directionFix: { nil }, isLocked: { false })
    return CommuteTabStore(provider: provider, inputs: inputs, bridge: { nil }, now: { clock.now }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
}

@Suite("R234: a held stale board keeps getting older", .timeLimit(.minutes(10)))
@MainActor
struct StaleBoardAgesR234Tests {
    let now = C237.london("08:00")

    @Test func theBoardsTimeDoesNotMoveWithTheClock() async {
        let provider = CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: C237.london("08:00"))], asOf: C237.london("08:00")) },
                                           arrivals: { _ in .stale(C237.busBoard(now: C237.london("08:00")), age: .seconds(150), because: Reason("upstream")) })
        let clock = C237Clock(now)
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: C237.work), clock: clock)
        await store.refresh()
        #expect(store.screen.phase == .stale(asOf: now.addingTimeInterval(-150)))
        clock.advance(600)
        store.inputsChanged()
        #expect(store.screen.phase == .stale(asOf: now.addingTimeInterval(-150)), "ten minutes later it is still the 07:57:30 board")
        #expect(store.screen.freshness.asOf == now.addingTimeInterval(-150))
    }

    @Test func aFreshBoardIsUnaffected() async {
        let provider = CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: C237.london("08:00"))], asOf: C237.london("08:00")) },
                                           arrivals: { _ in .fresh(C237.busBoard(now: C237.london("08:00")), asOf: C237.london("08:00")) })
        let clock = C237Clock(now)
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: C237.work), clock: clock)
        await store.refresh()
        #expect(store.screen.phase == .live)
        clock.advance(10)
        store.inputsChanged()
        #expect(store.screen.phase == .live)
    }

    @Test func feedAgesByTheTimeItHasBeenHeld() {
        let feed: CommuteFeed<[Departure]> = .stale([], age: .seconds(150), because: Reason("upstream"))
        guard case .stale(_, let age, _) = feed.aged(since: now, now: now.addingTimeInterval(600)) else { Issue.record("not stale"); return }
        #expect(age == .seconds(750))
        // A clock that moved back never makes it younger; fresh feeds are untouched.
        guard case .stale(_, let same, _) = feed.aged(since: now, now: now.addingTimeInterval(-60)) else { Issue.record("not stale"); return }
        #expect(same == .seconds(150))
        guard case .fresh = CommuteFeed<[Departure]>.fresh([], asOf: now).aged(since: now, now: now.addingTimeInterval(600)) else {
            Issue.record("fresh changed"); return
        }
    }
}

private let r199CannonStreet = Station(id: "CST", name: "London Cannon Street", lat: 51.5113, lon: -0.0904)

private func r199Journey(board: Date) -> JourneyRoute {
    let leg = C237.ride("Southeastern", "national-rail", C237.home, r199CannonStreet, at: board, minutes: 22)
    return JourneyRoute(durationMinutes: 22, departureTime: C237.stamp(board), arrivalTime: C237.stamp(board.addingTimeInterval(22 * 60)),
                        legs: [leg], transferNote: "", fare: nil)
}

private func r199Row(_ rid: String, at: Date, mode: String = "national-rail") -> Departure {
    Departure(line: "Southeastern", mode: mode, platform: "2", direction: "", destination: "London Cannon Street",
              expectedAt: C237.stamp(at), scheduledAt: C237.stamp(at), secondsToArrive: 0, operatorName: "Southeastern",
              status: nil, serviceId: rid)
}

private func r199Calls(_ dep: Date) -> [RailCall] {
    [RailCall(name: "Charlton", crs: "CTN", scheduledDeparture: C237.stamp(dep), expectedDeparture: C237.stamp(dep)),
     RailCall(name: "London Cannon Street", crs: "CST", scheduledArrival: C237.stamp(dep.addingTimeInterval(1320)),
              expectedArrival: C237.stamp(dep.addingTimeInterval(1320)))]
}

@Suite("R199: the Commute store fetches the calls of the board's National Rail trains", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct RailCallsStoreR199Tests {
    let now = C237.london("08:00")
    @Test func aRailTrainThatCallsWhereTheLegGoesIsTheHero() async {
        let t0 = now
        let board = now.addingTimeInterval(12 * 60)
        let rid = "R199-STORE-A"
        defer { TripPlan.railCallsByRID[rid] = nil }
        let provider = CommuteFakeProvider(journey: { _ in .fresh([r199Journey(board: board)], asOf: t0) },
                                           arrivals: { _ in .fresh([r199Row(rid, at: board)], asOf: t0) })
        provider.setRailCalls { _ in .fresh(r199Calls(board), asOf: t0) }
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: r199CannonStreet), clock: C237Clock(now))
        await store.refresh()
        await store.railCallsPending?.value
        #expect(provider.railAsks == [rid])
        #expect(TripPlan.railCallsByRID[rid] != nil, "the calls after Charlton are held")
        guard case .leave(let hero) = store.screen.hero else { Issue.record("rail train not offered: \(store.screen.hero)"); return }
        #expect(hero.row.departure.serviceId == rid)
    }

    @Test func aTrainThatDoesNotCallWhereTheLegGoesIsNotOffered() async {
        let t0 = now
        let board = now.addingTimeInterval(12 * 60)
        let rid = "R199-STORE-B"
        defer { TripPlan.railCallsByRID[rid] = nil }
        let provider = CommuteFakeProvider(journey: { _ in .fresh([r199Journey(board: board)], asOf: t0) },
                                           arrivals: { _ in .fresh([r199Row(rid, at: board)], asOf: t0) })
        provider.setRailCalls { _ in
            .fresh([RailCall(name: "Charlton", crs: "CTN", scheduledDeparture: C237.stamp(board)),
                    RailCall(name: "Dartford", crs: "DFD", scheduledArrival: C237.stamp(board.addingTimeInterval(1320)))], asOf: t0)
        }
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: r199CannonStreet), clock: C237Clock(now))
        await store.refresh()
        await store.railCallsPending?.value
        if case .leave = store.screen.hero { Issue.record("a Dartford train was offered for Cannon Street") }
    }

    @Test func failedCallsLeaveTheTrainUnknownAndAreNotHammered() async {
        let t0 = now
        let board = now.addingTimeInterval(12 * 60)
        let rid = "R199-STORE-C"
        defer { TripPlan.railCallsByRID[rid] = nil }
        let provider = CommuteFakeProvider(journey: { _ in .fresh([r199Journey(board: board)], asOf: t0) },
                                           arrivals: { _ in .fresh([r199Row(rid, at: board)], asOf: t0) })
        provider.setRailCalls { _ in .refused(Reason("upstream")) }
        let clock = C237Clock(now)
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: r199CannonStreet), clock: clock)
        await store.refresh()
        await store.railCallsPending?.value
        clock.advance(8)
        await store.refresh()
        await store.railCallsPending?.value
        #expect(provider.railAsks.count == 1, "a failure is not asked again for a minute")
        #expect(TripPlan.railCallsByRID[rid] == nil)
    }

    @Test func busAndTubeRowsAskForNoCalls() async {
        let provider = CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: C237.london("08:00"))], asOf: C237.london("08:00")) },
                                           arrivals: { _ in .fresh(C237.busBoard(now: C237.london("08:00")), asOf: C237.london("08:00")) })
        provider.setRailCalls { _ in .fresh([], asOf: C237.london("08:00")) }
        let store = makeStore(provider, saved: CommuteSaved(home: C237.home, work: C237.work), clock: C237Clock(now))
        await store.refresh()
        await store.railCallsPending?.value
        #expect(provider.railAsks.isEmpty)
    }
}

// P3-2 (review of PR 3): `TripPlan.railCallsByRID` is keyed by train id only and holds the calls AFTER the station the board
// was showing. After the board moved to another station the same train id kept the old station's calls, so a London-bound
// train seen at Charlton looked on-plan from Greenwich.

private final class SwitchBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _origin: Station
    init(_ s: Station) { _origin = s }
    var origin: Station { get { lock.withLock { _origin } } set { lock.withLock { _origin = newValue } } }
}

@MainActor
private final class SavedBox {
    var saved: CommuteSaved
    init(_ s: CommuteSaved) { saved = s }
}

private let p32Greenwich = Station(id: "GNW", name: "Greenwich", lat: 51.4781, lon: -0.0149)

@Suite("P3-2: rail calls held for one station are not used for another", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct RailCallsStationSwitchTests {
    let now = C237.london("08:00")
    @Test func callsAreAskedAgainWhenTheBoardMovesToAnotherStation() async {
        let t0 = now
        let board = now.addingTimeInterval(12 * 60)
        let rid = "P32-SWITCH-A"
        defer { TripPlan.railCallsByRID[rid] = nil }
        let box = SwitchBox(C237.home)
        let provider = CommuteFakeProvider(journey: { _ in
            let leg = C237.ride("Southeastern", "national-rail", box.origin, r199CannonStreet, at: board, minutes: 22)
            return .fresh([JourneyRoute(durationMinutes: 22, departureTime: C237.stamp(board), arrivalTime: C237.stamp(board.addingTimeInterval(1320)),
                                        legs: [leg], transferNote: "", fare: nil)], asOf: t0)
        }, arrivals: { _ in .fresh([r199Row(rid, at: board)], asOf: t0) })
        provider.setRailCalls { _ in
            .fresh([RailCall(name: "Charlton", crs: "CTN", scheduledDeparture: C237.stamp(board)),
                    RailCall(name: "Greenwich", crs: "GNW", scheduledDeparture: C237.stamp(board.addingTimeInterval(300))),
                    RailCall(name: "London Cannon Street", crs: "CST", scheduledArrival: C237.stamp(board.addingTimeInterval(1320)))], asOf: t0)
        }
        let saved = SavedBox(CommuteSaved(home: C237.home, work: r199CannonStreet))
        let inputs = CommuteStoreInputs(saved: { saved.saved }, directionFix: { nil }, isLocked: { false })
        let clock = C237Clock(now)
        let store = CommuteTabStore(provider: provider, inputs: inputs, bridge: { nil }, now: { clock.now }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
        await store.refresh()
        await store.railCallsPending?.value
        let afterCharlton = TripPlan.railCallsByRID[rid]
        #expect(provider.railAsks == [rid])
        #expect(afterCharlton != nil, "the calls after Charlton are held")
        // The rider's trip now starts at Greenwich (within the 3 minutes in which a held answer is normally kept).
        box.origin = p32Greenwich
        saved.saved = CommuteSaved(home: p32Greenwich, work: r199CannonStreet)
        clock.advance(20)
        await store.refresh()
        await store.railCallsPending?.value
        #expect(provider.railAsks == [rid, rid], "the train's calls are asked again for Greenwich, not reused from Charlton")
        #expect(TripPlan.railCallsByRID[rid] != afterCharlton, "the held calls are the ones after Greenwich")
    }
}
