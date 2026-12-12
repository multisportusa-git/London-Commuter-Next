@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 125 re-review of b5a5397 (A-D), each with the test that failed first.

@Suite("Change 125 re-review: boarding adoption, held bound, two empty answers, loop direction")
@MainActor
struct TripReReviewTests {
    typealias H = TripHeldRideTests

    /// A: "I'm on this train" pressed after the train had already left (a stale board): the next train, 4.5 min later at
    /// the boarding stop, is never taken as the rider's departure.
    @Test func theNextTrainAtTheBoardingStopIsNeverAdopted() {
        var t = HeldRunTracker()
        let ctx = TripReviewChangesTests.ctx(T.at(3), leftAt: nil)
        let r = t.read(H.fresh(["H0": TripReviewChangesTests.rows([T.at(5.5)])], T.at(3)), ctx)
        #expect(r.boardingTime == nil, "the next train's time became the departure: \(String(describing: r.boardingTime))")
        #expect(r.stops.first?.time?.basis != .live)
        #expect(r.stops.first?.time?.expected != T.at(5.5), "the boarding stop shows the next train's time")
    }

    /// B: a held leg with an alighting stop whose prediction there is re-made "in a minute" on every poll (stuck): the
    /// leg still ends, and never claims a live arrival.
    @Test func aStuckPredictionAtTheAlightingStopStillEndsTheLeg() async {
        let rig = Rig()
        let clock = rig.clock
        let line = H.line
        rig.provider.sequence = { _, _ in .fresh(line, asOf: clock.now) }
        rig.provider.arrivals = { _ in
            let soon = clock.now.addingTimeInterval(60)
            return .fresh([T.row(line: "DLR", mode: .dlr, at: soon, destination: "Halt 4")], asOf: clock.now)
        }
        let leg = TripPlanLeg(id: "h", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "H0", name: "Halt 0"),
                              alight: StopRef(id: "H4", name: "Halt 4"), towards: "Halt 4", plannedDeparture: T.at(1),
                              run: .held(boardingStopID: "H0"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        var t = T.at(1)
        var finishedAt: Date?
        while t <= T.at(120), finishedAt == nil {
            await rig.at(t)
            if let p = rig.phase, p.isFinished { finishedAt = t }
            t = t.addingTimeInterval(15)
        }
        #expect(finishedAt != nil, "a stuck prediction kept the leg on board for 2 h")
        if rig.phase == .arrived {
            #expect(rig.session.current?.legArrival?.basis != .live, "an arrival nobody saw is drawn as live")
        }
    }

    /// C: after a relaunch with the alighting stop next, one fresh empty answer (a TfL blip) is not "arrived"; two are.
    @Test func oneEmptyAnswerAfterAResumeIsNotArrival() async throws {
        let first = BrokerRig()
        try first.sequence("486", T.busSequence)
        try first.vehicle("YX61DPF", T.busCalls(from: 5, first: T.at(1)))
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await first.at(T.t0)
        await first.at(T.at(0.5))
        let r = BrokerRig(now: T.at(0.8), store: MemoryStore(first.store.contents))
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", [])
        await r.session.resumeIfNeeded()
        await r.at(T.at(0.8))
        #expect(r.now?.phase.isRiding == true, "one empty answer arrived the rider")
        await r.at(T.at(1.3))
        #expect(r.now?.phase == .arrived)
    }

    /// D: on a loop line the run's direction comes from the destination nearest the boarding stop the way it lies, not
    /// the first time the name appears in the list.
    @Test func aLoopLinesDirectionWalksFromTheBoardingStop() {
        let names = ["Loop End", "A", "Board", "Loop End", "C"]
        let seq = LineSequence(lineId: "x", lineName: "X", direction: "", stations: names.enumerated().map {
            LineStation(id: "L\($0.offset)", name: $0.element)
        }, stationIndex: 2)
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() { order[s.id] = i }
        let leg = TripPlanLeg(id: "l", mode: .tube, line: LineRef(id: "x", name: "X"), board: StopRef(id: "L2", name: "Board"),
                              alight: nil, towards: "Loop End")
        #expect(VehicleRunTracker.legDirection(leg, sequence: seq, order: order) == 1)
    }
}
