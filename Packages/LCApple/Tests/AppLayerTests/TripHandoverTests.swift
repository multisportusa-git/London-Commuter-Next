@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 168 (B→C lane 3; Phase B item 2, last clause): the trip engine hands over from leg n to leg n+1. Leg n ends on
// arrival at its alighting stop, the On board pill hands over, the next leg's departure is picked from live data at the
// change station counting the walk from when the rider got off, and the snapshot survives a kill mid-handover.
// One test per failure mode (the brief's list); each was red before the fix (see the PR).

/// A bus to Stop 5 (reached 08:22), then the Jubilee from North Greenwich with a 5-minute walk.
enum Handover {
    static let ngw = StopRef(id: "940GZZLUNGW", name: "North Greenwich", point: "3", pointKind: .platform,
                             latitude: 51.5005, longitude: 0.0039)
    /// When the bus reaches Stop 5 (the bus leg's alighting stop) and the rider is ready at North Greenwich.
    static let alight = T.at(17)
    static let ready = T.at(22)

    static func jubilee(planned: Date = T.at(23), walk: Double? = 300, run: RunKey? = nil, board: StopRef = ngw) -> TripPlanLeg {
        TripPlanLeg(id: "leg-jub", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"), board: board,
                    alight: StopRef(id: "940GZZLUWHM", name: "West Ham"), direction: DirectionLabel(sign: "Northbound"),
                    towards: "Stratford", plannedDeparture: planned, plannedArrival: planned.addingTimeInterval(6 * 60),
                    walkSeconds: walk, run: run)
    }

    static func train(_ t: Date, _ number: String) -> Departure {
        T.row(line: "Jubilee", mode: .tube, at: t, direction: "Northbound", destination: "Stratford", vehicle: number)
    }

    static func plan(_ jub: TripPlanLeg = jubilee(), bus: TripPlanLeg = T.busLeg(walk: nil)) -> PlannedTrip {
        T.plan([bus, jub])
    }

    /// A rig on board the bus at 08:05, polled once with the bus's calls (Stop 5 at 08:22).
    @MainActor static func onBus(_ plan: PlannedTrip = plan(), location: FakeLocation = FakeLocation(status: .denied),
                      store: MemoryStore = MemoryStore(), sequence: LineSequence = T.busSequence) async -> Rig {
        let r = Rig(location: location, store: store)
        // Only the bus is answered: the Jubilee's own line and trains are refused (the handover never needs them).
        r.provider.sequence = { line, _ in line == "486" ? .fresh(sequence, asOf: T.t0) : .refused(Reason("notFound")) }
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh(T.busCalls(from: 2, first: T.at(11)), asOf: T.t0) : .refused(Reason("notFound")) }
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    /// The same rig once the bus has passed Stop 5 (calls only beyond it): the bus leg arrives, the Jubilee leg is in hand.
    @MainActor static func handedOver(_ plan: PlannedTrip = plan(), location: FakeLocation = FakeLocation(status: .denied),
                           store: MemoryStore = MemoryStore(), sequence: LineSequence = T.busSequence) async -> Rig {
        let r = await onBus(plan, location: location, store: store, sequence: sequence)
        r.provider.vehicle = { id, _ in
            id == "YX61DPF" ? .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) : .refused(Reason("notFound"))
        }
        await r.at(T.at(17.5))
        return r
    }
}

@MainActor
@Suite struct TripHandoverTests {
    // MARK: The handover itself

    @Test func legOneEndsOnArrivalAndThePillHandsOver() async throws {
        let r = await Handover.onBus()
        // Approaching Stop 5: the pill says what it becomes.
        r.provider.vehicle = { _, _ in .fresh([T.call("S5", "Stop 5", T.at(17)), T.call("S6", "Stop 6", T.at(19))], asOf: T.at(16)) }
        await r.at(T.at(16))
        #expect(r.phase == .approaching)
        #expect(r.session.current?.pill?.handsOverTo?.kind == .pillNextLeg)
        r.provider.vehicle = { _, _ in .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) }
        await r.at(T.at(17.5))
        let now = try #require(r.session.current)
        #expect(now.legIndex == 1 && now.leg.id == "leg-jub" && now.phase == .interchange)
        #expect(now.pill?.title.kind == .pillNextLeg && now.pill?.legIndex == 1, "the pill is the next leg's now")
        let snap = try #require(r.store.snapshot)
        #expect(snap.legIndex == 1, "written at the handover (a phase change)")
        #expect(snap.memory(for: "leg-bus")?.phase == .arrived && snap.memory(for: "leg-bus")?.alightedAt == Handover.alight)
        #expect(snap.memory(for: "leg-bus")?.ended == .arrived)
        #expect(snap.memory(for: "leg-jub")?.phase == .interchange)
    }

    // MARK: Failure mode 1: the walk counts from getting off, not from each poll

    @Test func theNextTrainIsTheFirstTheRiderCanReachCountingTheWalkFromGettingOff() async throws {
        let r = await Handover.handedOver()
        // A poll with no network while walking, then the board at 08:25:30: ready at 08:27 (08:22 + 5 min).
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.at(T.at(19))
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(21), "360"), Handover.train(T.at(23), "361"),
                                             Handover.train(T.at(28), "362")], asOf: T.at(20.5)) }
        await r.at(T.at(20.5))
        let now = try #require(r.session.current)
        #expect(now.vehicle?.run?.vehicle == "361", "08:28 is reachable; 08:26 is not, and 08:33 is one too late")
        #expect(now.vehicle?.departs?.best == T.at(23))
    }

    // MARK: Failure mode 2: missed connection (the planned train goes before the rider can reach it)

    @Test func aMissedConnectionTakesTheNextReachableTrainNotTheGoneOne() async throws {
        // The plan names train 360 at 08:24 (planner or an accepted proposal); the bus is late, ready at 08:27.
        let jub = Handover.jubilee(planned: T.at(19), run: .tube(line: "jubilee", train: "360"))
        let r = await Handover.handedOver(Handover.plan(jub))
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(19.5), "360"), Handover.train(T.at(24), "361")], asOf: T.at(18)) }
        await r.at(T.at(18))
        let now = try #require(r.session.current)
        #expect(now.vehicle?.run?.vehicle == "361")
        #expect(now.vehicle?.departs?.best == T.at(24))
        #expect(now.phase == .interchange, "still walking: never 'Board now' for a train out of reach")
        #expect(now.issues.contains { $0.kind == .later }, "says so: now 08:29, was the planned 08:24")
        // It stays on 361 (the gone 360 is never taken back) as the walk goes on.
        await r.at(T.at(20))
        #expect(r.session.current?.vehicle?.run?.vehicle == "361")
    }

    @Test func aRiderAlreadyAtTheChangeStopKeepsTheTightConnection() async throws {
        let loc = FakeLocation(status: .authorized)
        let jub = Handover.jubilee(planned: T.at(19), run: .tube(line: "jubilee", train: "360"))
        let r = await Handover.handedOver(Handover.plan(jub), location: loc)
        // Ran for it: at the platform at 08:23 with the 08:24:30 still there.
        loc.put(Handover.ngw.latitude ?? 0, Handover.ngw.longitude ?? 0, at: T.at(18))
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(19.5), "360"), Handover.train(T.at(24), "361")], asOf: T.at(18)) }
        await r.at(T.at(18))
        #expect(r.session.current?.vehicle?.run?.vehicle == "360")
    }

    // MARK: Failure mode 3: leg n never confirms arrival (no signal underground, the run lost)

    @Test func noArrivalDataButTheRiderAtTheNextStopHandsOver() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = await Handover.onBus(location: loc)
        // From 08:06 the phone has no network: the bus's calls never say it reached Stop 5.
        r.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.at(T.at(5))
        #expect(r.session.current?.legIndex == 0)
        // 08:25: the rider's fix is at North Greenwich, the next leg's boarding stop.
        loc.put(Handover.ngw.latitude ?? 0, Handover.ngw.longitude ?? 0, at: T.at(20))
        await r.at(T.at(20))
        let now = try #require(r.session.current)
        #expect(now.legIndex == 1 && now.leg.id == "leg-jub")
        #expect(now.phase == .atStop || now.phase == .interchange)
        let snap = try #require(r.store.snapshot)
        #expect(snap.memory(for: "leg-bus")?.ended == .atNextStop, "the bus leg ended without a confirmed arrival")
    }

    @Test func noArrivalDataAndNoFixHandsOverAfterTheExpectedArrivalPlusGrace() async throws {
        let r = await Handover.onBus()
        r.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.at(T.at(5))
        // The last estimate for Stop 5 was 08:22: still riding until well past it.
        await r.at(T.at(30))
        #expect(r.session.current?.legIndex == 0, "a late bus is not handed over early")
        await r.at(T.at(17 + LegHandover.unconfirmedArrivalGrace / 60 + 1))
        let now = try #require(r.session.current)
        #expect(now.legIndex == 1 && now.phase == .interchange)
        #expect(r.store.snapshot?.memory(for: "leg-bus")?.ended == .unconfirmed)
        #expect(r.store.snapshot?.memory(for: "leg-bus")?.alightedAt == nil, "no arrival time is claimed")
    }

    /// Review fix (Change 168): a leg ended by a time bound (here the unknown alighting stop's cap) claims no arrival time,
    /// as `LegMemory` says: `alightedAt` stays nil for `.unconfirmed` (and `.atNextStop`).
    @Test func aLegEndedByTheUnknownStopCapClaimsNoArrivalTime() async throws {
        let r = await Handover.onBus(Handover.plan(bus: T.busLeg(walk: nil, alight: false)))
        r.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.at(T.at(5))
        await r.at(T.at(TripEngine.maxUnknownLeg / 60 + 5))
        #expect(r.session.current?.legIndex == 1, "handed over at the cap")
        let bus = r.store.snapshot?.memory(for: "leg-bus")
        #expect(bus?.ended == .unconfirmed)
        #expect(bus?.alightedAt == nil, "no arrival time is claimed")
        #expect(bus?.endedAt != nil)
    }

    @Test func liveDataSayingTheStopIsStillAheadIsNeverOverruled() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = await Handover.onBus(location: loc)
        // Very late, live: Stop 5 still ahead at 08:50 when the fix happens to pass near North Greenwich.
        r.provider.vehicle = { _, _ in .fresh(T.busCalls(from: 3, first: T.at(40)), asOf: T.at(41)) }
        loc.put(Handover.ngw.latitude ?? 0, Handover.ngw.longitude ?? 0, at: T.at(41))
        await r.at(T.at(41))
        #expect(r.session.current?.legIndex == 0 && r.session.current?.phase.isRiding == true)
    }

    // MARK: Failure mode 4: the next leg's stop has no live data

    @Test func noLiveDataAtTheChangeStopNeverClaimsBoardNowBeforeTheRiderCanBeThere() async throws {
        let jub = Handover.jubilee(planned: T.at(19))
        let r = await Handover.handedOver(Handover.plan(jub))
        r.provider.arrivals = { _ in .refused(Reason("notFound")) }
        // 08:24, the planned train's time: the rider set off at 08:22 with a 5-minute walk.
        await r.at(T.at(19))
        var now = try #require(r.session.current)
        #expect(now.phase == .interchange, "not at the stop until 08:27")
        #expect(now.vehicle?.departs?.basis == .timetable, "no live data: never drawn as live")
        #expect(now.freshness.kind != .live)
        // Once there, it says it plainly (timetable), still not live.
        await r.at(T.at(22.5))
        now = try #require(r.session.current)
        #expect(now.phase == .atStop || now.phase == .boarding)
        #expect(now.vehicle?.departs?.basis == .timetable)
    }

    // MARK: Failure mode 5: a change station with two stop codes

    @Test func aChangeStationWithTwoStopCodesAsksTheOtherCodeAndUsesItsPosition() async throws {
        let loc = FakeLocation(status: .authorized)
        // The bus leg alights at Stop 5, "North Greenwich Station"; the plan gives the Jubilee leg the hub id, no position.
        var bus = T.busLeg(walk: nil)
        bus.alight?.name = "North Greenwich Station"
        let hub = StopRef(id: "HUBNGW", name: "North Greenwich", point: "3", pointKind: .platform)
        // The bus line names its stop the same way (Change 163 renames the alighting stop to the line's own name).
        let named = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                 stations: T.busStops.map { LineStation(id: $0.id, name: $0.id == "S5" ? "North Greenwich Station" : $0.name,
                                                                        lat: $0.lat, lon: $0.lon) },
                                 stationIndex: 1)
        let r = await Handover.handedOver(Handover.plan(Handover.jubilee(board: hub), bus: bus), location: loc, sequence: named)
        r.provider.arrivals = { id in
            id == "HUBNGW" ? .refused(Reason("notFound"))
                : id == "S5" ? .fresh([Handover.train(T.at(23), "361")], asOf: T.at(18)) : .refused(Reason("unscripted"))
        }
        await r.at(T.at(18))
        await r.at(T.at(18.5))
        #expect(r.provider.log.contains("arrivals:S5"), "the station's other code is asked when the plan's gives nothing")
        #expect(r.session.current?.vehicle?.run?.vehicle == "361")
        // At the station (the alighting stop's position stands in for the hub's): at the stop.
        loc.put(T.busStops[5].lat, T.busStops[5].lon, at: T.at(21))
        await r.at(T.at(21))
        #expect(r.phase == .atStop || r.phase == .boarding)
    }

    /// Review fix (Change 168): a handed-over leg whose plan gave no board code at all never asked for anything; the
    /// change station's other code is asked at once.
    @Test func aHandedOverLegWithNoBoardCodeAsksTheOtherCodeAtOnce() async throws {
        let bus = T.busLeg(walk: nil)
        let named = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                 stations: T.busStops.map { LineStation(id: $0.id, name: $0.id == "S5" ? "North Greenwich" : $0.name,
                                                                        lat: $0.lat, lon: $0.lon) },
                                 stationIndex: 1)
        var bus5 = bus
        bus5.alight?.name = "North Greenwich"
        let nocode = StopRef(id: "", name: "North Greenwich", point: "3", pointKind: .platform)
        let r = await Handover.handedOver(Handover.plan(Handover.jubilee(board: nocode), bus: bus5), sequence: named)
        r.provider.arrivals = { id in
            id == "S5" ? .fresh([Handover.train(T.at(23), "361")], asOf: T.at(18)) : .refused(Reason("unscripted"))
        }
        await r.at(T.at(18))
        #expect(r.provider.log.contains("arrivals:S5"), "asked at once: the empty code names no stop")
        #expect(!r.provider.log.contains("arrivals:"), "nothing is ever asked for the empty code")
        #expect(r.session.current?.vehicle?.run?.vehicle == "361")
    }

    // MARK: Failure mode 6: the app killed during the walk

    @Test func killedDuringTheWalkResumesOnTheNextLegCountingTheWalkFromGettingOff() async throws {
        let store = MemoryStore()
        let first = await Handover.handedOver(store: store)
        #expect(first.session.current?.legIndex == 1)
        // Killed. Relaunched at 08:25:30, mid-walk.
        let r = Rig(now: T.at(20.5), store: store)
        r.provider.sequence = { _, _ in .refused(Reason("none")) }
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(21), "360"), Handover.train(T.at(23), "361"),
                                             Handover.train(T.at(28), "362")], asOf: T.at(20.5)) }
        await r.session.resumeIfNeeded()
        let resumed = try #require(r.session.current)
        #expect(resumed.legIndex == 1 && resumed.phase == .interchange && resumed.pill != nil, "drawn as last seen")
        await r.at(T.at(20.5))
        #expect(r.session.current?.vehicle?.run?.vehicle == "361")
    }

    // MARK: Failure mode 7: the clock changes

    @Test func aClockMovedBackOrForwardNeverUndoesTheHandoverOrPicksAnUnreachableTrain() async throws {
        let r = await Handover.handedOver()
        // Moved back an hour (a wrong manual clock put right, or back again): still the Jubilee leg, walk not lengthened.
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(-40), "350"), Handover.train(T.at(-36), "351")], asOf: T.at(-42.5)) }
        await r.at(T.at(-42.5))
        var now = try #require(r.session.current)
        #expect(now.legIndex == 1 && now.phase == .interchange)
        #expect(now.vehicle?.run?.vehicle == "351", "the walk is at most its own length from now")
        // Then forward two hours (the phone slept through it): the 08:22 handover stands; the next train is live.
        let later = T.at(77.5)
        r.provider.arrivals = { _ in .fresh([Handover.train(T.at(80), "460")], asOf: later) }
        await r.at(later)
        now = try #require(r.session.current)
        #expect(now.legIndex == 1 && !now.phase.isFinished)
        #expect(now.vehicle?.departs?.best == T.at(80))
    }
}
