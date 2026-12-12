@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L0 trip engine (lane E, batch 2): R35, R64, R115 (R133 stays open: West Silvertown never lists the train).

@MainActor
@Suite("Trip: L0 engine batch 2 (R35 R64 R115)")
struct TripEngineL0Batch2Tests {
    // MARK: R35: a wrong-way pass never gives the boarding time while the way is unknown

    /// A Jubilee-like line over the test stops (S0 ... S6); tube stations share one id both ways.
    static let tubeSequence = LineSequence(lineId: "jubilee", lineName: "Jubilee", direction: "",
                                           stations: T.busStops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                                           stationIndex: 3)

    /// Boarding at Stop 3 with nothing that says the way: no alighting stop, no sign word, no towards.
    static func wayUnknownTubeLeg() -> TripPlanLeg {
        TripPlanLeg(id: "leg-tube", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                    board: StopRef(id: "S3", name: "Stop 3", point: "1", pointKind: .platform),
                    alight: nil, towards: nil, plannedDeparture: T.at(8), run: .tube(line: "jubilee", train: "336"))
    }

    static func boardRow() -> Departure {
        T.row(line: "Jubilee", mode: .tube, at: T.at(8), platform: "1", destination: "Somewhere Else", vehicle: "336")
    }

    /// Train 336 passing Stop 3 the other way first (to reverse further on): it lists Stop 3 at T+2.
    static func wrongWayCalls() -> [VehicleCall] {
        [T.call("S5", "Stop 5", T.at(0)), T.call("S4", "Stop 4", T.at(1)), T.call("S3", "Stop 3", T.at(2)),
         T.call("S2", "Stop 2", T.at(3))]
    }

    /// R35 (PR-A3 final review, 14 Oct): with the board row missing for a poll, the wrong-way pass's T+2 at the boarding
    /// stop became the departure ("in 2 min") although the rider's train comes at T+8.
    @Test func aWrongWayPassNeverGivesTheBoardingTimeWhileTheWayIsUnknown() async throws {
        let r = BrokerRig()
        try r.sequence("jubilee", Self.tubeSequence)
        try r.arrivals("S3", [Self.boardRow()])
        try r.vehicle("336", Self.wrongWayCalls())
        r.session.start(TripStartRequest(plan: T.plan([Self.wayUnknownTubeLeg()])))
        await r.at(T.t0)
        #expect(r.now?.vehicle?.departs?.expected == T.at(8), "the board row gives the departure")
        try r.arrivals("S3", [])
        await r.at(T.at(0.5))
        #expect(r.now?.vehicle?.departs?.expected == T.at(8),
                "the train passing the other way (Stop 3 at T+2) is not the rider's departure while the way is unknown")
        await r.at(T.at(1))
        #expect(r.now?.vehicle?.departs?.expected == T.at(8))
    }

    /// No false fix: once the way is known (a towards on the line), the run's own calls through the boarding stop still
    /// give the departure when the board row is missing.
    @Test func withTheWayKnownTheRunsCallsStillGiveTheDeparture() async throws {
        let r = BrokerRig()
        try r.sequence("jubilee", Self.tubeSequence)
        try r.arrivals("S3", [Self.boardRow()])
        var leg = Self.wayUnknownTubeLeg()
        leg.towards = "Stop 6"
        try r.vehicle("336", [T.call("S1", "Stop 1", T.at(5)), T.call("S2", "Stop 2", T.at(6.5)),
                              T.call("S3", "Stop 3", T.at(8)), T.call("S4", "Stop 4", T.at(10))])
        r.session.start(TripStartRequest(plan: T.plan([leg])))
        await r.at(T.t0)
        try r.arrivals("S3", [])
        try r.vehicle("336", [T.call("S2", "Stop 2", T.at(7.5)), T.call("S3", "Stop 3", T.at(9)),
                              T.call("S4", "Stop 4", T.at(11))])
        await r.at(T.at(0.5))
        // A one-minute later slip is held twice, a poll each: by the tracker's rider times (Stop 3 still T+8 at T+0.5),
        // then by the engine's steady departure (pending at T+1); shown from the third answer on.
        await r.at(T.at(1))
        await r.at(T.at(1.5))
        #expect(r.now?.vehicle?.departs?.expected == T.at(9), "the run's own call at Stop 3 is its departure")
    }

    // MARK: R115: a last leg whose alighting stop TfL never lists still ends

    /// A tram, Stop 1 to Stop 4, followed by its fleet number; planned arrival T+8.
    static func tramLeg() -> TripPlanLeg {
        TripPlanLeg(id: "leg-tram", mode: .tram, line: LineRef(id: "tram", name: "Tram"),
                    board: StopRef(id: "S1", name: "Stop 1"), alight: StopRef(id: "S4", name: "Stop 4"), towards: "Stop 6",
                    plannedDeparture: T.at(1), plannedArrival: T.at(8), run: .tram(fleet: "2554", terminus: nil))
    }

    static let tramSequence = LineSequence(lineId: "tram", lineName: "Tram", direction: "",
                                           stations: T.busStops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                                           stationIndex: 1)

    /// The tram's calls with Stop 4 left out (both TfL caches omitted it all ride), from `from` on.
    static func callsWithoutStop4(from: Int, shift: Double = 0) -> [VehicleCall] {
        [(2, 2.0), (3, 4.0), (5, 10.0), (6, 12.0)].filter { $0.0 >= from }.map { i, m in
            T.call("S\(i)", "Stop \(i)", T.at(m + shift))
        }
    }

    func tramOnBoard() async throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("tram", Self.tramSequence)
        try r.vehicle("2554", Self.callsWithoutStop4(from: 2))
        r.session.start(TripStartRequest(plan: T.plan([Self.tramLeg()]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    /// R115 (Change 151 re-review probe): the trip stayed On board at +3000 s (real arrival +1033 s). Once the tram's calls
    /// are all beyond Stop 4 and its planned time is 2 min gone, the trip ends ("Trip ended"), no arrival claimed.
    @Test func aNeverListedAlightingStopEndsTheLastLegOnceTheTramIsBeyondIt() async throws {
        let r = try await tramOnBoard()
        #expect(r.now?.phase == .onBoard)
        try r.vehicle("2554", Self.callsWithoutStop4(from: 3))
        await r.at(T.at(3))
        #expect(r.now?.phase == .onBoard)
        try r.vehicle("2554", Self.callsWithoutStop4(from: 5))
        var endedAt: Date?
        var t = T.at(8.5)
        while t <= T.at(30), endedAt == nil {
            if t >= T.at(11) { try r.vehicle("2554", Self.callsWithoutStop4(from: 6)) }
            await r.at(t)
            if r.now?.phase.isFinished == true { endedAt = t; break }
            #expect(r.now?.phase.isRiding == true, "at \(t): \(String(describing: r.now?.phase))")
            t = t.addingTimeInterval(30)
        }
        let ended = try #require(endedAt, "still on board 22 min after the planned arrival (R115)")
        // Review of #350 (B2): counted from the tram's time at the stop after the rider's (Stop 5, T+10), never from the
        // planned arrival alone: before that the tram may still be short of Stop 4.
        #expect(ended >= T.at(12), "ended \(ended) before the tram's time at Stop 5 plus the grace")
        #expect(ended <= T.at(12.5), "ended \(ended), long after the tram's time at Stop 5 plus the grace")
        #expect(r.now?.phase == .ended)
        #expect(r.text == "Trip ended", "no arrival is claimed at a stop TfL never listed: \(String(describing: r.text))")
        if let m = r.session.engine?.memory {
            #expect(m.alightedAt == nil, "no arrival is claimed at a stop TfL never listed")
            #expect(m.ended == .unconfirmed)
        }
    }

    /// No false end: a late tram still listing a stop before Stop 4 stays on board past the planned time.
    @Test func aLateTramStillBeforeTheStopIsNeverEndedOnTime() async throws {
        let r = try await tramOnBoard()
        try r.vehicle("2554", Self.callsWithoutStop4(from: 3, shift: 8))   // Stop 3 at T+12, Stop 5 at T+18
        for m in stride(from: 9.0, through: 11.5, by: 0.5) {
            await r.at(T.at(m))
            #expect(r.now?.phase.isRiding == true, "at +\(m): \(String(describing: r.now?.phase))")
        }
        // One answer beyond it never ends the leg (two in a row, R36 family).
        try r.vehicle("2554", Self.callsWithoutStop4(from: 5, shift: 8))
        await r.at(T.at(12.5))
        #expect(r.now?.phase.isRiding == true)
    }

    /// Review of #350 (B2): a tram 4+ min late, between Stop 3 and Stop 4 (really at Stop 4 about T+12), already lists only
    /// Stop 5 (T+14) and Stop 6. "All calls beyond" is true between the previous stop and ours, so the end counts from the
    /// tram's time at Stop 5, never from the planned arrival (T+8): before that the rider may still be a stop short.
    @Test func aLateTramBetweenThePreviousStopAndOursIsNeverEndedEarly() async throws {
        let r = try await tramOnBoard()
        try r.vehicle("2554", Self.callsWithoutStop4(from: 3, shift: 6))   // Stop 3 at T+10
        for m in stride(from: 8.5, through: 10.0, by: 0.5) {
            await r.at(T.at(m))
            #expect(r.now?.phase.isRiding == true, "at +\(m): \(String(describing: r.now?.phase))")
        }
        try r.vehicle("2554", Self.callsWithoutStop4(from: 5, shift: 4))   // Stop 5 at T+14, Stop 6 at T+16
        var endedAt: Date?
        var t = T.at(10.5)
        while t <= T.at(20), endedAt == nil {
            await r.at(t)
            if r.now?.phase.isFinished == true { endedAt = t; break }
            #expect(r.now?.phase.isRiding == true, "at \(t): \(String(describing: r.now?.phase))")
            t = t.addingTimeInterval(30)
        }
        let ended = try #require(endedAt, "a tram beyond a never-listed stop never ended (R115)")
        #expect(ended >= T.at(16), "ended \(ended): the tram may not have reached Stop 4 yet (Stop 5 at T+14, plus the grace)")
        #expect(ended <= T.at(16.5), "ended \(ended), long after Stop 5's time plus the grace")
        #expect(r.text == "Trip ended")
    }

    /// Review of #350 (P1, R222 scope): a late last-leg bus diverted past a stop TfL never lists (the 380 round Woolwich
    /// Dockyard) still says it skips the rider's stop; R115's end is for trams, never "Trip ended" while still on the bus.
    @Test func aLateDivertedLastLegBusStillSaysItSkipsTheStop() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [Departure]())
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1), through: 3))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, arrival: T.at(2))]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(r.now?.phase == .onBoard, "precondition")
        try r.vehicle("YX61DPF", [T.call("S6", "Stop 6", T.at(4.5))])   // past Stop 5 without it; planned there at T+2
        await r.at(T.at(3))
        try r.vehicle("YX61DPF", [T.call("S6", "Stop 6", T.at(4.8))])
        for m in [3.5, 4.0, 4.5] {
            await r.at(T.at(m))
            #expect(r.now?.phase.isRiding == true, "at +\(m): \(String(describing: r.now?.phase)), \(String(describing: r.text))")
            #expect(r.issue(.skipsYourStop) != nil, "at +\(m): the skip alert is gone")
            #expect(r.text != "Trip ended", "at +\(m): the rider is still on the bus")
        }
    }

    /// Review of #350 (P2, R156's raw check): TfL's raw answer still lists Stop 4, after an order break that ends the cut
    /// calls at Stop 6. The tram is not beyond a never-listed stop: R115 never ends the leg on it.
    @Test func aTramAnswerStillListingTheStopAfterAnOrderBreakNeverEndsTheLeg() async throws {
        let r = try await tramOnBoard()
        try r.vehicle("2554", Self.callsWithoutStop4(from: 5, shift: -1) + [T.call("S4", "Stop 4", T.at(8.5))])
        var t = T.at(8.5)
        while t <= T.at(13) {
            await r.at(t)
            #expect(r.text != "Trip ended", "at \(t): ended by R115 while TfL still lists Stop 4")
            t = t.addingTimeInterval(30)
        }
    }

    /// Review of #350 (P2): killed and relaunched before the tram passed Stop 4 (drawn as a stop to come, never listed),
    /// R115 still ends the leg: the resumed snapshot never counts as TfL having listed the stop.
    @Test func aResumedTramStillEndsBeyondANeverListedStop() async throws {
        let first = try await tramOnBoard()
        try first.vehicle("2554", Self.callsWithoutStop4(from: 3))
        await first.at(T.at(3))
        let r = BrokerRig(now: T.at(8.5), store: MemoryStore(first.store.contents))
        try r.sequence("tram", Self.tramSequence)
        try r.vehicle("2554", Self.callsWithoutStop4(from: 5))           // Stop 5 at T+10, Stop 6 at T+12
        await r.session.resumeIfNeeded()
        var endedAt: Date?
        var t = T.at(8.5)
        while t <= T.at(20), endedAt == nil {
            await r.at(t)
            if r.now?.phase.isFinished == true { endedAt = t; break }
            t = t.addingTimeInterval(30)
        }
        let ended = try #require(endedAt, "after a relaunch the tram stayed on board 10 min past Stop 5 (R115 lost)")
        #expect(ended >= T.at(12) && ended <= T.at(12.5), "ended \(ended)")
        #expect(r.text == "Trip ended")
    }

    // MARK: R64: two trains a minute apart at a junction: the held ride keeps its own

    /// R64 (Change 138 replay, P13 DLR): at Canning Town the answers alternate between two TfL caches about 30 s apart
    /// (ours 427 / 458 s; the train behind 486 / 518 s). Against 458 the rows 427 and 486 are 31 s and 28 s away: the
    /// nearest was the train behind, and the ride followed it (Canning Town passed 23:38:07, the arrival minutes late).
    /// The recorder's train reached Woolwich Arsenal at 864 s, about 410 s after Canning Town: ours was the 427 / 458 one.
    @Test func aHeldRideAtAJunctionKeepsItsOwnTrainNotTheOneBehind() async throws {
        let f = try #require(P13Fixture.shared, "dlr-p13-2026-10-14.json missing")
        let h = TripDLRHeldRideTests()
        let rig = h.rig(f)
        rig.session.start(TripStartRequest(plan: h.legacyPlan(f), alreadyOnBoard: true))
        let canningTown = "940GZZDLCGT"
        var shown: [Date] = []
        var passedAt: Date?
        var t = f.at(48)
        while t <= f.at(700), passedAt == nil {
            await rig.at(t)
            let stops = try #require(rig.session.current).progress?.stops ?? []
            if let c = stops.first(where: { $0.id == canningTown }), let e = c.time?.expected {
                if c.status == .passed { passedAt = e } else if c.status == .next { shown.append(e) }
            }
            t = t.addingTimeInterval(20)
        }
        #expect(shown.allSatisfy { $0 < f.at(480) }, "Canning Town showed the train behind: \(shown.filter { $0 >= f.at(480) })")
        let passed = try #require(passedAt, "Canning Town never passed by 700 s")
        #expect(passed < f.at(480), "Canning Town passed at \(passed), the train behind's time (ours 427-458 s)")
    }

    // MARK: Review of #350 (B1): a held queue slips together: the claim rule never takes our own row away

    typealias H = TripHeldRideTests
    static func s(_ x: Double) -> Date { T.t0.addingTimeInterval(x) }

    /// Two TfL caches 31 s apart (ours 180 / 211 s, the train behind 239 / 271 s), then the whole queue held 60 s (ours
    /// 240 / 271, behind 299 / 331): our new rows land on the train behind's old times. They are still ours (the train
    /// behind is listed a headway after them): Halt 1 is never shown at the train behind, never passed while ours is
    /// listed ahead, and once ours has gone it passes at our time, inferred (never live at a time no answer saw).
    @Test func aHeldQueueThatSlipsTogetherKeepsItsOwnTrain() throws {
        var t = HeldRunTracker()
        let polls: [(now: Double, rows: [Double])] = [
            (100, [180, 239]), (130, [211, 271]),
            (150, [240, 299]), (170, [271, 331]), (190, [240, 299]), (205, [271, 331]), (220, [240, 299]), (235, [271, 331]),
        ]
        for p in polls {
            let now = Self.s(p.now)
            let r = t.read(H.fresh(["H1": H.rows(p.rows.map(Self.s))], now), H.ctx(now, leftAt: T.at(1)))
            let h1 = r.stops[1]
            #expect(h1.status != .passed, "at \(p.now) s Halt 1 passed (\(String(describing: h1.time?.expected))) while ours is listed ahead")
            #expect(h1.time?.expected != Self.s(p.rows[1]), "at \(p.now) s Halt 1 shows the train behind (\(p.rows[1]) s)")
            #expect((h1.time?.expected ?? .distantFuture) < Self.s(299), "at \(p.now) s Halt 1 shows \(String(describing: h1.time?.expected))")
        }
        // Ours has gone: only the train behind is listed (299 / 331 by cache).
        var passed: TripProgressStop?
        for (now, row) in [(250.0, 299.0), (265, 331), (280, 299), (295, 331)] where passed == nil {
            let r = t.read(H.fresh(["H1": H.rows([Self.s(row)])], Self.s(now)), H.ctx(Self.s(now), leftAt: T.at(1)))
            if r.stops[1].status == .passed { passed = r.stops[1] }
        }
        let h1 = try #require(passed, "Halt 1 never passed once only the train behind was listed")
        #expect((h1.time?.expected ?? .distantFuture) < Self.s(290), "Halt 1 passed at \(String(describing: h1.time?.expected)), the train behind's time")
        #expect(h1.time?.basis != .live, "passed only because the rows were the train behind's: an inference, never live")
    }

    /// Review of #350 (a): R63's +61 s slip with a train 72 s behind that slips with it, before ours is due and after.
    /// Every time it is ours (the train behind is listed a headway after it): never the train behind, never passed while
    /// ours is listed ahead of now.
    @Test func theR63SlipStillHoldsWithATrainCloseBehind() {
        var t = HeldRunTracker()
        let polls: [(now: Double, rows: [Double])] = [
            (100, [180, 252]), (120, [180, 252]),
            (140, [241, 313]), (160, [241, 313]),       // held: +61 s, the train behind too; ours not yet due
            (245, [302, 374]), (265, [302, 374]),       // due, and still held: +61 s again (R63: still at the platform)
            (285, [302, 374]),
        ]
        var r = RunReading()
        for p in polls {
            let now = Self.s(p.now)
            r = t.read(H.fresh(["H1": H.rows(p.rows.map(Self.s))], now), H.ctx(now, leftAt: T.at(1)))
            #expect(r.stops[1].status != .passed, "at \(p.now) s Halt 1 passed at \(String(describing: r.stops[1].time?.expected)), ours listed at \(p.rows[0]) s")
            #expect(r.stops[1].time?.expected != Self.s(p.rows[1]), "at \(p.now) s Halt 1 shows the train behind")
        }
        #expect(r.stops[1].time?.expected == Self.s(302), "Halt 1 shows \(String(describing: r.stops[1].time?.expected)), ours is at 302 s")
        #expect(r.stops[1].time?.basis == .live)
    }
}
