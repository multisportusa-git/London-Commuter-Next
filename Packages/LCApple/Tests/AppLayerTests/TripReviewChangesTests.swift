@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 125 independent review (request changes): each must-fix and should-fix, with the test that failed first.

@Suite("Change 125 review: held rides, resumes, offline")
@MainActor
struct TripReviewChangesTests {
    typealias H = TripHeldRideTests

    static func ctx(_ now: Date, sign: String? = nil, towards: String = "Halt 4", leftAt: Date? = T.at(1)) -> RunContext {
        let leg = TripPlanLeg(id: "h", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "H0", name: "Halt 0"),
                              alight: nil, direction: sign.map { DirectionLabel(sign: $0) }, towards: towards,
                              plannedDeparture: T.at(1), run: .held(boardingStopID: "H0"))
        return RunContext(now: now, leg: leg, run: leg.run, sequence: H.line, departure: T.at(1), sign: sign, riding: true, leftAt: leftAt)
    }

    static func rows(_ times: [Date], destination: String = "Halt 4", direction: String = "") -> [Departure] {
        times.map { T.row(line: "DLR", mode: .dlr, at: $0, direction: direction, destination: destination) }
    }

    // MARK: Must-fix 1: a train still listed on a fresh answer has not left

    /// Offline from boarding: H1-H3 pass on time alone. Back online at +12 min, H4 (the end of the ride) lists the train
    /// at +15, far from the estimate (+9). It must not end at +14 on time alone: the row says it is still coming.
    @Test func aStillListedTrainIsNeverPassedOnTimeAlone() {
        var t = HeldRunTracker()
        for m in stride(from: 3.0, through: 11.0, by: 1) { _ = t.read(.arrivals([:]), Self.ctx(T.at(m))) }
        var r = t.read(H.fresh(["H4": Self.rows([T.at(15)])], T.at(12)), Self.ctx(T.at(12)))
        #expect(r.stops.first { $0.status == .next }?.id == "H4")
        r = t.read(H.fresh(["H4": Self.rows([T.at(15)])], T.at(14.5)), Self.ctx(T.at(14.5)))
        #expect(!r.endOfRun, "ended at +14.5 with the train listed at H4 for +15")
        #expect(r.stops.last?.time?.expected == T.at(15) && r.stops.last?.time?.basis == .live)
        r = t.read(H.fresh(["H4": Self.rows([T.at(15)])], T.at(15)), Self.ctx(T.at(15)))
        #expect(!r.endOfRun)
        // Gone twice once due: the end.
        r = t.read(H.fresh(["H4": []], T.at(15.3)), Self.ctx(T.at(15.3)))
        #expect(!r.endOfRun, "one answer")
        r = t.read(H.fresh(["H4": []], T.at(15.6)), Self.ctx(T.at(15.6)))
        #expect(r.endOfRun)
    }

    // MARK: Should-fix 2: a held ride with no route ends on its estimate, not after 3 h

    @Test func aHeldRideWhoseRouteCantBeBuiltEndsWithin45Minutes() async {
        let rig = Rig()
        let clock = rig.clock
        // The line answers, but without the boarding stop (a hub id): no route.
        let seq = LineSequence(lineId: "dlr", lineName: "DLR", direction: "", stations: [
            LineStation(id: "STL", name: "Star Lane"), LineStation(id: "CGT", name: "Canning Town"), LineStation(id: "WLA", name: "Woolwich Arsenal")],
                               stationIndex: 0)
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        let leg = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "HUB", name: "West Ham"),
                              alight: nil, towards: "Woolwich Arsenal", plannedDeparture: T.t0, run: .held(boardingStopID: "HUB"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await rig.at(T.at(1))
        await rig.at(T.at(30))
        #expect(rig.phase == .onBoard)
        await rig.at(T.at(46))
        #expect(rig.phase == .ended, "a held ride with no route stayed on board past its estimate (3 h bound)")
    }

    // MARK: Should-fix 3: on board, another branch's train with the same sign word is not ours

    @Test func onBoardAnotherDestinationWithTheSameSignIsNotTheTrain() {
        var t = HeldRunTracker()
        let h1 = Self.rows([T.at(2.5)], destination: "Beckton", direction: "Eastbound")
            + Self.rows([T.at(3)], destination: "Halt 4", direction: "Eastbound")
        let r = t.read(H.fresh(["H1": h1], T.at(1.5)), Self.ctx(T.at(1.5), sign: "Eastbound"))
        #expect(r.stops.first { $0.status == .next }?.time?.expected == T.at(3), "took the Beckton train at H1")
    }

    // MARK: Should-fix 4: a signal hold (+2 min jump as it is due) is the same train, not "passed"

    @Test func aDelayJustBeforeArrivalIsTheSameTrain() {
        var t = HeldRunTracker()
        _ = t.read(H.fresh(["H1": Self.rows([T.at(3), T.at(8)])], T.at(2)), Self.ctx(T.at(2)))
        // Held at a signal: now +5 (two minutes later), the next train still +10.
        var r = t.read(H.fresh(["H1": Self.rows([T.at(5), T.at(10)])], T.at(2.8)), Self.ctx(T.at(2.8)))
        r = t.read(H.fresh(["H1": Self.rows([T.at(5), T.at(10)])], T.at(3.2)), Self.ctx(T.at(3.2)))
        #expect(r.stops.first { $0.status == .next }?.id == "H1", "passed H1 while the train is still listed there")
        #expect(r.stops[1].time?.expected == T.at(5))
    }

    /// The control: once due, the row gone and the next train (+57 s, P4x London City) listed is NOT re-anchored to.
    /// Change 138 (R63): the next train is one the last answer already listed there (+3.95). With only [+3, +6] before,
    /// [+3.95, +6.95] is our train running late (P13 West Ham 23:33:03 -> 23:34:04; the Mac fixture's P4x London City
    /// 861 -> 921 -> 961 s, the train behind still at 1041), which the old rule passed at the stale time, as live.
    @Test func afterItsTimeTheNextTrainIsNotTaken() {
        var t = HeldRunTracker()
        _ = t.read(H.fresh(["H1": Self.rows([T.at(3), T.at(3.95), T.at(6.95)])], T.at(2)), Self.ctx(T.at(2)))
        _ = t.read(H.fresh(["H1": Self.rows([T.at(3.95), T.at(6.95)])], T.at(3.2)), Self.ctx(T.at(3.2)))
        let r = t.read(H.fresh(["H1": Self.rows([T.at(3.95), T.at(6.95)])], T.at(3.5)), Self.ctx(T.at(3.5)))
        #expect(r.stops.first { $0.status == .next }?.id == "H2")
    }

    // MARK: Should-fix 5: a resumed vehicle leg with an alighting stop can still arrive

    @Test func resumedAfterTheBusArrivedArrives() async throws {
        let first = BrokerRig()
        try first.sequence("486", T.busSequence)
        try first.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await first.at(T.t0)
        await first.at(T.at(0.5))
        // Killed; relaunched at +12 min, after the bus reached S5 (+7): TfL has no calls left for it.
        let r = BrokerRig(now: T.at(12), store: MemoryStore(first.store.contents))
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", [])
        await r.session.resumeIfNeeded()
        await r.at(T.at(12))
        await r.at(T.at(12.5))
        #expect(r.now?.phase == .arrived || r.now?.phase == .ended, "stuck \(String(describing: r.now?.phase)) after a resume")
    }

    // MARK: Should-fix 6: the phone's GPS is not the bus: offline says the data's age

    @Test func offlineWithAFixStillSaysTheDataAge() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        r.faults.fault = .offline
        loc.put(51.487, 0.03, at: T.at(1))
        await r.at(T.at(1))
        let m = try #require(r.now)
        #expect(TripScreenModel.make(m).footerLine(now: T.at(1))?.text() == "Offline · last updated 08:05")
        #expect(m.legArrival?.basis != .fromYourGPS, "the arrival is not from the phone's GPS")
    }

    // MARK: Nits

    /// A resumed snapshot saved while "End this trip?" was asked does not ask again (the engine isn't asking).
    @Test func aResumeDoesNotKeepAskingEndThisTrip() async throws {
        let first = Rig()
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        first.session.send(.requestClose)
        #expect(first.store.snapshot?.lastNow?.isConfirmingClose == true)
        let r = Rig(store: MemoryStore(first.store.contents))
        await r.session.resumeIfNeeded()
        #expect(r.session.current?.isConfirmingClose == false)
        #expect(r.session.current?.pill?.isConfirmingClose != true)
    }

    /// A loop line lists the destination twice: the end is the first one after the boarding stop, the run's way.
    @Test func aLoopLinesTowardsIsTheFirstAfterTheBoardingStop() {
        let names = ["Loop End", "A", "Board", "B", "Loop End", "C"]
        let seq = LineSequence(lineId: "x", lineName: "X", direction: "", stations: names.enumerated().map {
            LineStation(id: "L\($0.offset)", name: $0.element)
        }, stationIndex: 2)
        let leg = TripPlanLeg(id: "l", mode: .tube, line: LineRef(id: "x", name: "X"), board: StopRef(id: "L2", name: "Board"),
                              alight: nil, towards: "Loop End")
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == 4)
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: -1) == 0)
    }
}
