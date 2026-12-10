@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 199 (decided by coordinator J under JB's B→C authorisation), from L's trip audit (.qa/coordinator/audit-2026-10-16/
// L-1-trip.md) and O's lifecycle audit:
// - R222 (L1-1, P1): a bus "arrived" at a stop TfL never listed (the 380 diverted around Woolwich Dockyard until 30 Oct) on
//   ONE answer beyond it.
// - R223 (L1-2, P1): "This bus now ends at X" from two unrelated short answers, and on board it never cleared.
// - R275 (O, P1): a pre-board trip from a new-Board row, relaunched, no longer ended when the rider left it.
// - L's S1 on Change 198: a glitch as the trip's FIRST answer (no next stop known yet) still blinded the tracker.
// The bus route: S0..S6 northwards, board S1, alight S5 (T.busLeg).

@MainActor
@Suite struct TripChange199Tests {
    /// On board the 486 YX61DPF from Stop 1 to Stop 5, with the bus's calls switched per poll.
    func onBoard() throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [Departure]())
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1), through: 3))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        return r
    }

    func calls(_ r: BrokerRig, _ stops: [(Int, Double)]) throws {
        try r.vehicle("YX61DPF", stops.map { T.call(T.busStops[$0.0].id, T.busStops[$0.0].name, T.at($0.1)) })
    }

    // MARK: R222

    /// The 380 on diversion: TfL never lists the rider's stop, and the bus goes on beyond it. One answer is never an arrival
    /// at a stop the bus was never predicted at; two say it skips the stop.
    @Test func aBusStopNoAnswerEverListedIsNeverArrivedAt() async throws {
        let r = try onBoard()
        await r.at(T.t0)
        #expect(r.now?.phase == .onBoard, "precondition")
        try calls(r, [(6, 4.5)])                                   // past Stop 5 without it, next stop due soon
        await r.at(T.at(3))
        #expect(r.session.engine?.arrivedAt == nil, "one answer beyond a stop TfL never listed is no arrival")
        #expect(r.session.engine?.live.reading?.alightReached != true)
        try calls(r, [(6, 4.8)])
        await r.at(T.at(3.5))
        #expect(r.session.engine?.arrivedAt == nil, "never arrived at a stop the bus never served")
        #expect(r.issue(.skipsYourStop) != nil, "two answers beyond it: it skips the rider's stop")
    }

    /// Guard: a stop TfL did list still passes on one answer beyond it, as today (buses).
    @Test func aListedBusStopStillPassesOnOneAnswerBeyondIt() async throws {
        let r = try onBoard()
        await r.at(T.t0)
        try calls(r, [(4, 2), (5, 4)])
        await r.at(T.at(1.5))
        try calls(r, [(6, 4.5)])
        await r.at(T.at(4.2))
        #expect(r.session.engine?.live.reading?.alightReached == true, "a listed stop the bus went past: arrived")
    }

    /// Review 1 (L) S1: a bus stop TfL listed far ahead and then dropped (a diversion announced mid-ride) is not passed on
    /// one answer: only when its last time was near. Two answers beyond it, not near: the bus skips it.
    @Test func aBusStopListedFarAheadThenDroppedIsNotArrivedAt() async throws {
        let r = try onBoard()
        await r.at(T.t0)
        try calls(r, [(2, 1), (3, 3), (4, 5), (5, 10)])           // Stop 5 listed, 10 min away
        await r.at(T.at(0.5))
        try calls(r, [(6, 2.5)])                                   // dropped: the bus is diverted on to Stop 6
        await r.at(T.at(1))
        #expect(r.session.engine?.live.reading?.alightReached != true, "a stop 9 min away passed on one answer")
        try calls(r, [(6, 2.4)])
        await r.at(T.at(1.5))
        #expect(r.session.engine?.arrivedAt == nil)
        #expect(r.issue(.skipsYourStop) != nil, "two answers beyond a stop not near: it skips the stop")
    }

    // MARK: R223

    /// Two short answers ending at different stops (TfL's horizon moving on) are not a short-working.
    @Test func twoShortAnswersEndingAtDifferentStopsAreNotACurtailment() async throws {
        let r = try onBoard()
        await r.at(T.t0)                                           // ends at Stop 3
        try calls(r, [(2, 1), (3, 3), (4, 5)])
        await r.at(T.at(0.5))                                      // ends at Stop 4
        #expect(r.issue(.curtailed) == nil, "short answers that don't agree on the end")
    }

    /// A real-looking short-working (two answers end at Stop 3), then TfL lists the rider's stop again: on board the alert
    /// goes (it used to stay for the rest of the ride).
    @Test func onBoardACurtailmentClearsWhenTheRidersStopIsListedAgain() async throws {
        let r = try onBoard()
        await r.at(T.t0)
        try calls(r, [(2, 1), (3, 3)])
        await r.at(T.at(0.3))
        await r.at(T.at(0.6))
        #expect(r.issue(.curtailed) != nil, "precondition: two answers ending at Stop 3")
        try calls(r, [(2, 1.2), (3, 3.2), (4, 5.2), (5, 7.2)])
        await r.at(T.at(0.9))
        #expect(r.issue(.curtailed) == nil, "the rider's stop is listed again: no short-working")
        #expect(r.now?.progress?.stops.first { $0.id == "S4" }?.status != .skipped)
    }

    /// The same, when TfL lists stops beyond the short end but not yet the rider's stop (beyond its horizon).
    @Test func onBoardACurtailmentClearsWhenTheBusIsListedBeyondItsShortEnd() async throws {
        let r = try onBoard()
        await r.at(T.t0)
        try calls(r, [(2, 1), (3, 3)])
        await r.at(T.at(0.3))
        await r.at(T.at(0.6))
        #expect(r.issue(.curtailed) != nil, "precondition")
        try calls(r, [(2, 1.2), (3, 3.2), (4, 5.2)])
        await r.at(T.at(0.9))
        #expect(r.issue(.curtailed) == nil, "listed beyond Stop 3: it doesn't end there")
    }

    // MARK: R275

    /// A pre-board trip started from a new-Board row, then the app relaunched: leaving it still ends it (no session, no
    /// snapshot), as before the relaunch.
    @Test func aRelaunchedPreBoardNewBoardTripStillEndsWhenTheRiderLeaves() async throws {
        let first = Rig()
        first.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: T.t0) }
        let plan = PlannedTrip(id: "board-1", legs: [T.busLeg(walk: nil)], origin: .newBoard, createdAt: T.t0)
        first.session.start(TripStartRequest(plan: plan))
        await first.at(T.t0)
        let saved = try #require(first.store.contents, "precondition: the trip was saved")

        let store = MemoryStore(saved)
        let relaunched = Rig(now: T.at(1), store: store)
        let root = TripRoot(session: { relaunched.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        await root.resumeOnce()
        #expect(relaunched.session.current != nil, "precondition: resumed")
        // Review 1 (L) B1: with NO leaving yet, the resumed trip is never unseen: its screen is open again.
        #expect(root.isTripOpen, "a resumed board-started trip ran unseen (no screen, no pill) with polling and location")
        root.riderLeftTrip()
        #expect(relaunched.session.current == nil, "a relaunched board-started trip lingered after the rider left it")
        #expect(store.contents == nil)
    }

    /// Guard: a relaunched trip from any other origin (the planner) carries on when the rider leaves its screen.
    @Test func aRelaunchedPlannerTripCarriesOnWhenTheRiderLeaves() async throws {
        let first = Rig()
        first.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: T.t0) }
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await first.at(T.t0)
        let store = MemoryStore(try #require(first.store.contents))
        let relaunched = Rig(now: T.at(1), store: store)
        let root = TripRoot(session: { relaunched.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        await root.resumeOnce()
        root.riderLeftTrip()
        #expect(relaunched.session.current != nil)
    }

    // MARK: L's S1 on Change 198

    /// The trip's FIRST vehicle answer is the glitch (no next stop known yet): before boarding the boarding stop stands in
    /// for it, so the glitch is no data and the next real answer is read.
    @Test func aGlitchAsTheFirstAnswerBeforeBoardingNeverBlindsTheTracker() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", [T.call("S6", "Stop 6", T.at(16))])
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await r.at(T.t0)
        #expect(r.issue(.didYouBoard) == nil)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        await r.at(T.at(0.5))
        let reading = try #require(r.session.engine?.live.reading)
        #expect(reading.boardingTime != nil, "the first-answer glitch moved the next stop on: the real answer was cut")
    }
}
