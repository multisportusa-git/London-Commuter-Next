@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L0 trip-engine honesty (lane E, batch 1): R171, R196, R229, R228, R185, and the run's last good calls on a refusal
// mid-ride (review of Change 251: the broker now answers a rail-calls 404 as a refusal).

@MainActor
@Suite("Trip: L0 honesty (R171 R196 R229 R228 R185)")
struct TripHonestyL0Tests {
    // MARK: Fixtures

    /// Woolwich Arsenal's platforms (the rail leg's boarding stop, given a position so a fix can be measured to it).
    static let wwa = (lat: 51.4899, lon: 0.0693)

    static func railLeg() -> TripPlanLeg {
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.board.latitude = wwa.lat
        leg.board.longitude = wwa.lon
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = T.at(4)
        return leg
    }

    /// The train left Woolwich Arsenal at T-1; `dockyard`: it has called at Woolwich Dockyard (T+1) too.
    static func railCalls(dockyard: Bool) -> [RailCall] {
        [RailCall(name: "Woolwich Arsenal", crs: "WWA", platform: "1", scheduledDeparture: T.iso(T.at(-1)),
                  expectedDeparture: T.iso(T.at(-1)), actualDeparture: T.iso(T.at(-1))),
         RailCall(name: "Woolwich Dockyard", crs: "WWD", scheduledArrival: T.iso(T.at(1)), expectedArrival: T.iso(T.at(1)),
                  actualArrival: dockyard ? T.iso(T.at(1)) : nil, scheduledDeparture: T.iso(T.at(1)), expectedDeparture: T.iso(T.at(1))),
         RailCall(name: "Charlton", crs: "CTN", scheduledArrival: T.iso(T.at(4)), expectedArrival: T.iso(T.at(4))),
         RailCall(name: "Westcombe Park", crs: "WCB", scheduledArrival: T.iso(T.at(6)), expectedArrival: T.iso(T.at(6)))]
    }

    func railOnBoard() async throws -> BrokerRig {
        let r = BrokerRig(location: FakeLocation(status: .authorized))
        try r.rail(Rail.rid, Self.railCalls(dockyard: false))
        r.session.start(TripStartRequest(plan: T.plan([Self.railLeg()]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    func busOnBoard() async throws -> BrokerRig {
        let r = BrokerRig(location: FakeLocation(status: .authorized))
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    /// One poll at `t` with a precise fix taken then.
    func poll(_ r: BrokerRig, at t: Date, fix: (lat: Double, lon: Double)?) async {
        if let fix { r.location.put(fix.lat, fix.lon, accuracy: 10, at: t) }
        await r.at(t)
    }

    // MARK: R196 / R171: the rider's position contradicts the run

    /// R196 (D, 16 Oct 09:0x): the train left and called at the next station while the GPS stayed at the boarding
    /// station; the trip said "on board" for 8 min. Two fixes a minute apart at the station raise the doubt.
    @Test func aRiderStillAtTheBoardingStationAfterTheTrainMovedOnIsDoubted() async throws {
        let r = try await railOnBoard()
        try r.rail(Rail.rid, Self.railCalls(dockyard: true))
        await poll(r, at: T.at(2), fix: Self.wwa)
        #expect(r.issue(.wrongVehicle) == nil, "one fix never decides")
        await poll(r, at: T.at(3.5), fix: Self.wwa)
        let issue = try #require(r.issue(.wrongVehicle), "parked at Woolwich Arsenal while the train is past Woolwich Dockyard")
        #expect(issue.message.kind.rawValue == "notOnRun")
        #expect(r.now?.instruction.kind.rawValue == "notOnRun", "the doubt speaks instead of \"ride to Charlton\"")
        #expect(r.text == "You don't seem to be on the Southeastern train")
        #expect(r.now?.phase.isRiding == true, "a doubt, not a decision: nothing is switched or ended for the rider")
        // A fix away from the station (the rider is on the train after all): the doubt goes.
        await poll(r, at: T.at(4), fix: (51.4880, 0.0500))
        #expect(r.issue(.wrongVehicle) == nil)
    }

    /// No false alarm: at the station before the train has called anywhere else, or with no usable fix, nothing is raised.
    @Test func noDoubtBeforeTheTrainMovesOnOrWithoutAUsableFix() async throws {
        let r = try await railOnBoard()
        await poll(r, at: T.at(0.5), fix: Self.wwa)
        await poll(r, at: T.at(1.7), fix: Self.wwa)
        #expect(r.issue(.wrongVehicle) == nil, "the train has not called at Woolwich Dockyard yet")
        try r.rail(Rail.rid, Self.railCalls(dockyard: true))
        r.location.put(Self.wwa.lat, Self.wwa.lon, accuracy: 500, at: T.at(2))
        await r.at(T.at(2))
        r.location.put(Self.wwa.lat, Self.wwa.lon, accuracy: 500, at: T.at(3.5))
        await r.at(T.at(3.5))
        #expect(r.issue(.wrongVehicle) == nil, "a coarse fix is no evidence")
    }

    /// R171: the rider's fixes leave the planned route (beyond where routes split, plan A4: 2 fixes, >150 m off it).
    @Test func aRiderOffThePlannedRouteIsToldTheyDontSeemToBeOnIt() async throws {
        let r = try await busOnBoard()
        let off = (lat: T.busStops[3].lat, lon: 0.04)   // ~690 m east of the 486's road
        await poll(r, at: T.at(2), fix: off)
        #expect(r.issue(.wrongVehicle) == nil, "one fix never decides")
        await poll(r, at: T.at(2.75), fix: off)
        let issue = try #require(r.issue(.wrongVehicle))
        #expect(issue.message.kind.rawValue == "notOnRun" && issue.message.args.line == "486")
        #expect(r.text == "You don't seem to be on the 486 bus")
    }

    /// No false alarm: fixes on the road between stops (a bend's worth off the straight line) never raise it.
    @Test func aRiderOnTheRouteIsNeverDoubted() async throws {
        let r = try await busOnBoard()
        for (i, m) in [2.0, 2.75, 3.5, 4.25].enumerated() {
            let lat = T.busStops[2].lat + Double(i) * 0.0008
            await poll(r, at: T.at(m), fix: (lat, 0.0315))   // ~100 m east of the stops' line
        }
        #expect(r.issue(.wrongVehicle) == nil)
    }

    // MARK: Review of #343: a reading that cannot be judged decides nothing

    /// Review 1: a refused poll (its reading carried) between two fixes at the station neither clears the doubt nor
    /// restarts its two-fix count; once raised, a refused poll does not take it back either.
    @Test func aRefusedPollBetweenFixesNeitherClearsNorBreaksTheDoubt() async throws {
        let r = try await railOnBoard()
        let path = "v1/rail/services/\(Rail.rid)/calls"
        try r.rail(Rail.rid, Self.railCalls(dockyard: true))
        await poll(r, at: T.at(2), fix: Self.wwa)
        r.replay.record(ReplayTransport.Recording(path: path, status: 404, json: "{}"))
        await poll(r, at: T.at(2.75), fix: Self.wwa)
        #expect(r.issue(.wrongVehicle) == nil, "one usable fix so far: nothing raised")
        try r.rail(Rail.rid, Self.railCalls(dockyard: true))
        await poll(r, at: T.at(3.5), fix: Self.wwa)
        #expect(r.issue(.wrongVehicle) != nil, "two fixes at Woolwich Arsenal 90 s apart: the refused poll between them did not clear the count")
        r.replay.record(ReplayTransport.Recording(path: path, status: 404, json: "{}"))
        await poll(r, at: T.at(4.25), fix: Self.wwa)
        #expect(r.issue(.wrongVehicle) != nil, "a refused poll never clears the doubt as if the rider were on board")
    }

    /// Review 3: a held DLR train (no vehicle id) still at the boarding station with the arrivals offline: the next
    /// station is passed on the estimate alone, which is no evidence the train left. The rider is never told "You don't
    /// seem to be on the DLR train".
    @Test func aHeldDLRTrainStillAtTheBoardingStationIsNotDoubtedOnTheEstimate() async throws {
        let f = try #require(P4xFixture.shared, "dlr-p4x-2026-10-14.json missing")
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(now: f.at(40), location: loc)
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.arrivals = { id in
            clock.now > f.at(60) ? .offline(lastGood: nil, since: nil) : .fresh(f.arrivals(id, at: clock.now), asOf: clock.now)
        }
        let station = Station(id: P4xFixture.westHam, name: "West Ham")
        let row = T.row(line: "DLR", mode: .dlr, at: f.at(109), platform: "3", destination: f.destination)
        var plan = TripBridge.plan(station: station, departure: row, lineID: "dlr", origin: .legacyImOnThis, now: f.at(40), id: "p4")
        let westHam = try #require(f.stations.first { $0.id == P4xFixture.westHam })
        // The boarding station placed (a planner leg carries it), so a fix can be measured to it.
        plan.legs[0].board.latitude = westHam.lat
        plan.legs[0].board.longitude = westHam.lon
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        var t = f.at(40)
        var sawEstimatedPass = false
        while t <= f.at(900) {
            loc.put(westHam.lat, westHam.lon, accuracy: 10, at: t)
            await rig.at(t)
            let stops = rig.session.current?.progress?.stops ?? []
            if stops.contains(where: { !$0.isBoarding && $0.status == .passed && $0.time?.basis == .estimated }) { sawEstimatedPass = true }
            #expect(rig.session.current?.issues.contains { $0.kind == .wrongVehicle } != true,
                    "doubted at +\(Int(t.timeIntervalSince(f.start))) s on a stop passed by the estimate alone")
            t = t.addingTimeInterval(15)
        }
        #expect(sawEstimatedPass, "precondition: the held tracker passed a stop on time alone")
    }

    /// Review 2 (R229 at the stop): with the board refused, a departure long gone is never shown again ("Board now" for
    /// good): each alternative is used once, only while it is not itself gone, and the trip ends when they run out.
    @Test func atTheStopWithTheBoardRefusedAGoneAlternativeIsNeverShownAgain() async throws {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        let rows = [Self.ours(at: T.at(8)),
                    T.row(line: "486", mode: .bus, at: T.at(12), platform: "M", vehicle: "LX11AAA"),
                    T.row(line: "486", mode: .bus, at: T.at(20), platform: "M", vehicle: "LX11BBB")]
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.arrivals = { _ in clock.now < T.at(1) ? .fresh(rows, asOf: clock.now) : .refused(Reason("rate limited")) }
        rig.provider.vehicle = { id, _ in
            clock.now < T.at(1) && id == "YX61DPF" ? .fresh(T.busCalls(from: 0, first: T.at(6)), asOf: clock.now) : .refused(Reason("rate limited"))
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        let stop = T.busStops[1]
        var shown: Set<Date> = []
        for m in stride(from: 0.0, through: 30.0, by: 1.0) {
            loc.put(stop.lat, stop.lon, accuracy: 10, at: T.at(m))
            await rig.at(T.at(m))
            if rig.phase == .ended { break }
            if let d = rig.session.current?.vehicle?.departs?.best {
                shown.insert(d)
                #expect(d >= T.at(m - 5), "at +\(Int(m)) min the trip shows a departure \(Int(T.at(m).timeIntervalSince(d) / 60)) min gone")
            }
        }
        #expect(rig.phase == .ended, "the alternatives ran out: the trip ends, never \"Board now\" for good")
        #expect(shown.contains(T.at(20)), "the later alternative was used while it was still to come")
    }

    // MARK: R229: no time bound before boarding

    static func ours(at t: Date) -> Departure { T.row(line: "486", mode: .bus, at: t, platform: "M", vehicle: "YX61DPF") }

    func busBefore() throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [Self.ours(at: T.at(8))])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        return r
    }

    /// Offline past the departure: the 08:13 is never "in 0 min" or "Board now" for good. Nothing says the rider got on or
    /// not, so they are asked, and the trip ends if the question goes unanswered (as for a run seen leaving).
    @Test func offlinePastTheDepartureTheRiderIsAskedNotToldToBoard() async throws {
        let r = try busBefore()
        await r.at(T.t0)
        #expect(r.text == "486 in 8 min · Stop M", "precondition")
        r.faults.fault = .offline
        for m in [6.0, 9.0, 12.0] { await r.at(T.at(m)) }
        await r.at(T.at(14))
        #expect(r.issue(.didYouBoard) != nil, "6 min past the 08:13 with no data: asked, never \"486 in 0 min\"")
        #expect(r.text == "Did you get on the 08:13?")
        await r.at(T.at(30))
        #expect(r.now?.phase == .ended, "unanswered for 15 min: the trip ends, nothing claimed")
    }

    /// A bus that vanished with no next one listed: "didn't show" while that is shown, then the trip ends; never "486 in
    /// 0 min" for a departure long gone.
    @Test func aVanishedBusWithNoNextEndsTheTripAfterTheGhost() async throws {
        let r = try busBefore()
        await r.at(T.t0)
        try r.arrivals("S1", [])
        try r.vehicle("YX61DPF", [VehicleCall]())
        await r.at(T.at(7))
        await r.at(T.at(7.5))
        #expect(r.issue(.ghost) != nil, "precondition: the ghost")
        await r.at(T.at(12))
        #expect(r.issue(.ghost) != nil, "still shown")
        await r.at(T.at(18))
        #expect(r.now?.phase == .ended, "nothing left to board: the trip ends")
        #expect(r.text != "486 in 0 min · Stop M")
    }

    /// A late bus still listed live is never cut off by the bound.
    @Test func aLateBusStillListedIsNeverCutOff() async throws {
        let r = try busBefore()
        await r.at(T.t0)
        for m in [6.0, 9.0, 12.0, 15.0] {
            let t = T.at(m)
            try r.arrivals("S1", [Self.ours(at: T.at(m + 2))])
            try r.vehicle("YX61DPF", T.busCalls(from: 0, first: t))
            await r.at(t)
        }
        #expect(r.issue(.didYouBoard) == nil && r.now?.phase != .ended)
        #expect(r.now?.vehicle?.departs?.best == T.at(17), "still the rider's bus, at its live time")
        #expect(r.now?.vehicle?.departs?.basis == .live)
    }

    // MARK: R228: the arrival estimate once the rider's stop drops out of fresh calls

    @Test func anArrivalNoLongerInFreshCallsIsCarriedNotLive() async throws {
        let r = try await busOnBoard()
        let first = try #require(r.now?.legArrival)
        #expect(first.basis == .live, "precondition: Stop 5 in the calls")
        // The next answer stops at Stop 4 (TfL's horizon): Stop 5's time is the last one seen.
        try r.vehicle("YX61DPF", Array(T.busCalls(from: 2, first: T.at(1)).prefix(3)))
        await r.at(T.at(0.5))
        let m = try #require(r.now)
        #expect(m.freshness.kind == .live, "precondition: the answer itself is fresh")
        #expect(m.legArrival?.best == first.best, "the last estimate is kept")
        #expect(m.legArrival?.basis != .live, "an old prediction is never drawn live")
        let row = try #require(m.progress?.stops.first(where: \.isAlighting)?.time)
        #expect(row.basis == m.legArrival?.basis, "the stop's own row and the arrival say the same")
    }

    // MARK: R185: freshness from TfL's own time, not the fetch

    /// The broker's calls carry TfL's prediction timestamp (contract 2): a feed stuck 4 min ago reads stale on the trip.
    @Test func vehicleCallsOlderThanTheFetchAreNotLive() async throws {
        let r = BrokerRig(location: FakeLocation(status: .authorized))
        try r.sequence("486", T.busSequence)
        func json(_ asOf: Date) -> String {
            let calls = T.busCalls(from: 2, first: T.at(1)).map {
                "{\"stopId\":\"\($0.stopId)\",\"stopName\":\"\($0.stopName)\",\"expectedAt\":\"\($0.expectedAt)\",\"timestamp\":\"\(T.iso(asOf))\"}"
            }
            return "[" + calls.joined(separator: ",") + "]"
        }
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", json: json(T.at(-4))))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        let f = try #require(r.now?.freshness)
        #expect(f.kind == .stale, "TfL's data was 4 min old when it arrived: never \"Live\"")
        #expect(f.asOf == T.at(-4), "its age counts from TfL's time")
        // A healthy answer (TfL 30 s behind the fetch) is live, as of TfL's time.
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", json: json(T.at(0.5))))
        await r.at(T.at(1))
        #expect(r.now?.freshness.kind == .live)
        #expect(r.now?.freshness.asOf == T.at(0.5))
    }

    // MARK: Review of Change 251: a rail-calls 404 mid-ride

    @Test func aRefusalMidRideKeepsTheLastGoodCallsCarried() async throws {
        let r = try await railOnBoard()
        let before = try #require(r.now)
        let ids = try #require(before.progress?.stops.map(\.id))
        #expect(ids == ["WWA", "WWD", "CTN"], "precondition")
        r.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Rail.rid)/calls", status: 404, json: "{}"))
        await r.at(T.at(0.5))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard, "a refusal never ends the ride")
        #expect(m.progress?.stops.map(\.id) == ids, "the last good calls are kept")
        #expect(m.legArrival?.best == before.legArrival?.best, "and the arrival")
        #expect(m.legArrival?.basis != .live)
        let ahead = (m.progress?.stops ?? []).filter { $0.status != .passed }
        #expect(!ahead.isEmpty && ahead.allSatisfy { $0.time?.basis != .live }, "kept stops are drawn as not live")
        #expect(m.freshness.kind != .live)
        // The calls answer again: live again.
        try r.rail(Rail.rid, Self.railCalls(dockyard: false))
        await r.at(T.at(1))
        #expect(r.now?.legArrival?.basis == .live)
        #expect(r.now?.progress?.stops.map(\.id) == ids)
    }
}
