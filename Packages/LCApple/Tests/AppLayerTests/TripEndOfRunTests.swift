@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R36 (Change 122, seen on JB's phone 14 Oct 16:51): a trip started on board from the legacy tracker ("I'm on it
// anyway", no alighting stop) ended by itself ~32 s later. With no alighting stop the bus tracker called the run over
// ("end of run") on the FIRST fresh answer whose calls, once cut to the leg, were empty, even while the boarding stop was
// still ahead of the bus. One answer must never end a trip: the run is over only when its last calls ended at the end of
// the line, that time has come, and two fresh answers in a row have nothing left. Otherwise the leg's bound ends it.
// Fixture: stops S0..S6, the rider boards at S1, the line (and the run key's terminus) ends at S6.

@Suite("R36: a trip with no alighting stop ends only at the run's real end")
@MainActor
struct TripEndOfRunTests {
    func onBoardWithNoAlightingStop(_ r: BrokerRig) {
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
    }

    /// The phone case: the bus is still before the rider's stop; one empty answer must not end the trip.
    @Test func oneEmptyAnswerWithTheBoardingStopAheadDoesNotEndIt() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        #expect(r.now?.phase == .onBoard)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(0.5))
        #expect(r.now?.phase == .onBoard, "one empty answer ended the trip")
        #expect(r.session.isActive)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(4.5)))
        await r.at(T.at(1))
        #expect(r.now?.phase == .onBoard && r.session.isActive)
    }

    /// The bus dropped out before it reached the rider's stop: many empty answers, well past the stop's time, are still
    /// not the end of the run while its terminus isn't due (S1 due at +7 min, S6 at +17 min).
    @Test func emptyAnswersPastTheStopsTimeButBeforeTheTerminusDoNotEndIt() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [])
        for m in [0.5, 1, 9, 9.5, 10, 15] { await r.at(T.at(m)) }
        #expect(r.now?.phase == .onBoard && r.session.isActive, "the stop's time passing is not the end of the run")
    }

    /// A run dropped mid-route is not over at once (the last calls ended at S4, not the end of the line); R49 (Change
    /// 125) ends it once that last call is long past (`TripLostRunTests`), no longer only at the 3-hour bound.
    @Test func aRunThatVanishedMidRouteIsNotOverAtOnce() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5), through: 4))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [])
        for m in [0.5, 1, 15] { await r.at(T.at(m)) }
        #expect(r.now?.phase == .onBoard, "the last calls ended at S4, not the end of the line: never the end of the run at once")
    }

    /// The leg's own bound still ends a run whose calls never answered at all.
    @Test func theLegsBoundStillEndsARunWithNoCalls() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        onBoardWithNoAlightingStop(r)
        r.faults.fault = .status502
        for m in [0.0, 0.5, 30] { await r.at(T.at(m)) }
        #expect(r.now?.phase == .onBoard)
        await r.at(T.t0.addingTimeInterval(TripEngine.maxUnknownLeg + 60))
        #expect(r.now?.phase == .ended, "the leg's bound ends it")
    }

    /// The real end: the stop ahead, then passed, then the terminus is the last call and is due. One empty answer is not
    /// the end; the second in a row is.
    @Test func theRunsRealEndStillEndsTheLeg() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(1)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(4)))
        await r.at(T.at(3.5))
        try r.vehicle("YX61DPF", T.busCalls(from: 6, first: T.at(9.5)))
        await r.at(T.at(9))
        #expect(r.now?.phase == .onBoard)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(10))
        #expect(r.now?.phase == .onBoard, "one answer is not the end")
        await r.at(T.at(10.5))
        #expect(r.now?.phase == .ended, "two in a row with the terminus due: the run is over")
    }

    /// Only consecutive fresh empty answers count: calls coming back restart the count, and an offline poll is not an
    /// answer (it neither counts nor resets: an offline gap between two empty answers still ends the run).
    @Test func onlyConsecutiveFreshEmptyAnswersCount() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", T.busCalls(from: 6, first: T.at(9.5)))
        await r.at(T.at(9))
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(10))
        try r.vehicle("YX61DPF", T.busCalls(from: 6, first: T.at(10.8)))
        await r.at(T.at(10.5))
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(11))
        #expect(r.now?.phase == .onBoard, "the count restarted after calls came back")
        r.faults.fault = .offline
        await r.at(T.at(11.5))
        #expect(r.now?.phase == .onBoard, "offline is not an answer")
        r.faults.fault = nil
        await r.at(T.at(12))
        #expect(r.now?.phase == .ended)
    }

    /// An empty answer that isn't the end keeps the last good progress: the rider is never put back at the boarding stop.
    @Test func progressDoesNotGoBackwardsOnOneEmptyAnswer() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 3, first: T.at(1)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        let before = try #require(r.now?.progress?.stops)
        #expect(before.first { $0.id == "S1" }?.status == .passed)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(0.5))
        let after = try #require(r.now?.progress?.stops)
        #expect(after.map(\.status) == before.map(\.status), "progress moved backwards: \(after.map(\.status))")
        #expect(after.first { $0.id == "S1" }?.status == .passed)
        // Kept, not fresh: its times are carried (drawn as not live), never labelled live.
        #expect(before.contains { $0.time?.basis == .live })
        #expect(after.compactMap(\.time).allSatisfy { $0.basis == .carried }, "kept times still say live")
    }
}
