@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// R86 (Change 148, seen on JB's phone 04:49-05:03 on 15 Oct): N1 SN66WPE to Thamesmead, a live bus (TfL predicted it at
// every stop from Deptford to Bostall Gardens). TfL's calls arrive in time-to-station order, and two neighbouring stops a few
// seconds apart come the wrong way round against the line's order (Plumstead Corner before Purrett Road in every recorded
// poll). The run's calls were cut at the first such pair, so every stop after it lost its time (confirmed on the phone at
// 05:03: times stopped at Plumstead Corner). Buses only keep such a neighbour; a tube/DLR/Elizabeth line station shares its id
// both ways, so a train turning back is never merged.
//
// The 04:49-04:52 "05:02 Timetable" label with every stop "to come": the same mechanism, before the boarding stop. The phone's
// leg had no alighting stop and "towards Thamesmead" matches no stop name, so no leg direction, the plain cut ran, and it ended
// at the first out-of-order pair; at 04:50 the bus was 22 calls before the boarding stop, and in the recorder's polls the first
// pair is within 5-23 calls of the front almost every time. No boarding or later time, yet fresh and live; then `departs()`
// fell back to the timetable label for the live 05:02:09 the trip started with. Mechanism reproduced; the exact pair the phone
// saw at 04:50 was not recorded (the recorder began at 04:57), so the swaps in the fixtures here are chosen, not recorded.
// Also: the trip's start departure (from a live row) is never labelled the timetable, only carried.
//
// R92: a time not in the current answer's calls (kept from an earlier poll) is carried, not live.

@Suite("R86: a live run whose calls come out of order is still live")
@MainActor
struct TripLiveRunBasisTests {
    static let iso = ISO8601DateFormatter()
    static func date(_ s: String) -> Date { iso.date(from: s)! }

    /// The boarding stop's live prediction, equal to the plan's departure (the plan was made from this prediction).
    static let boardAt = date("2026-10-15T04:02:09Z")
    static let start = date("2026-10-15T03:49:30Z")

    /// A global index in the recorded line (29 = Deptford Park School); the array here starts at 29.
    static func at(_ global: Int) -> Date {
        let k = global - 29 - N1Run.boardIndex
        return boardAt.addingTimeInterval(Double(k) * (k < 0 ? 35 : 60))
    }
    static func globalIndex(_ id: String) -> Int { 29 + N1Run.stops.firstIndex { $0.id == id }! }

    /// TfL's answer: the stops from Abinger Grove to `through`, a time for each, the two stops TfL has no row for left out.
    /// `swapped`: pairs of global indices TfL lists the wrong way round.
    static func calls(from: Int = 31, through: Int, swapped: [(Int, Int)] = []) -> [VehicleCall] {
        var order = (from...through).filter { g in
            let id = N1Run.stops[g - 29].id
            return id != "490000889Z" && id != "490008802E"   // Yateley Street, Kingsman Street: no prediction rows
        }
        for (a, b) in swapped {
            if let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) { order.swapAt(i, j) }
        }
        return order.map { g in T.call(N1Run.stops[g - 29].id, N1Run.stops[g - 29].name, at(g)) }
    }

    static func leg(alight: Bool) -> TripPlanLeg {
        TripPlanLeg(id: "leg-1", mode: .bus, line: LineRef(id: "n1", name: "N1"),
                    board: StopRef(id: N1Run.boardID, name: "Greenwich Trust School", point: "S", pointKind: .stopLetter),
                    alight: alight ? StopRef(id: N1Run.alightID, name: "Titmuss Avenue") : nil,
                    direction: nil, towards: "Thamesmead", plannedDeparture: boardAt, plannedArrival: nil, walkSeconds: nil,
                    run: .bus(line: "n1", registration: "SN66WPE", direction: nil, terminus: nil))
    }

    /// Starts the trip on board (as "I'm on this bus" from the tracker does) and polls three times, 20 s apart.
    func ride(alight: Bool, calls: [VehicleCall]) async -> (Rig, NowModel) {
        let rig = Rig(now: Self.start)
        let clock = rig.clock
        let seq = N1Run.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls, asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: PlannedTrip(id: "r86", legs: [Self.leg(alight: alight)], origin: .legacyImOnThis, createdAt: Self.start),
                                           alreadyOnBoard: true))
        for s in [0.0, 20, 40] { await rig.at(Self.start.addingTimeInterval(s)) }
        return (rig, rig.session.current!)
    }

    func check(_ n: NowModel, lastPredicted: Int) {
        #expect(n.phase == .onBoard)
        #expect(n.freshness.kind == .live)
        // The boarding departure is the live prediction: labelled live, never "Timetable".
        let dep = n.vehicle?.departs
        #expect(dep?.basis == .live, "departs: \(String(describing: dep))")
        #expect(dep?.expected == Self.boardAt)
        let stops = n.progress?.stops ?? []
        #expect(stops.first?.isBoarding == true)
        #expect(stops.first?.time?.basis == .live)
        #expect(stops.first?.time?.expected == Self.boardAt)
        // Every stop TfL predicts shows its time; the two it has no row for, and everything beyond its horizon, show none.
        for (k, s) in stops.enumerated() {
            let g = N1Run.boardIndex + 29 + k
            let predicted = g <= lastPredicted && s.id != "490000889Z" && s.id != "490008802E"
            if predicted {
                #expect(s.time?.expected == Self.at(g), "\(s.name) should show \(Self.at(g))")
                #expect(s.time?.basis == .live, "\(s.name)")
            } else {
                #expect(s.time == nil, "\(s.name) is beyond TfL's calls and must show no time: \(String(describing: s.time))")
            }
        }
        #expect(!n.issues.contains { $0.kind == .curtailed })
    }

    // The phone's trip shape (no alighting stop known, started from the bus tracker; TfL's calls end at Bostall Gardens) with a pair
    // of neighbours BEFORE the boarding stop listed the wrong way round (the pair (36, 37) is chosen, not recorded). The real
    // Plumstead Corner / Purrett Road pair after the boarding stop is in the fixture too.
    @Test func aPairOutOfOrderBeforeTheBoardingStopDoesNotHideTheTimes() async {
        let bostall = Self.globalIndex("490004162E")
        let calls = Self.calls(through: bostall, swapped: [(36, 37), (Self.globalIndex("490011276E2"), Self.globalIndex("490011075E1"))])
        let (_, n) = await ride(alight: false, calls: calls)
        check(n, lastPredicted: bostall)
    }

    // A pair displaced by more than a few places (36 listed after 40, as the recorder saw (82, 78)) before the boarding stop: the
    // boarding time is still present and the departure is never the timetable.
    @Test func aWiderDisplacementBeforeTheBoardingStopStillShowsTheBoardingTime() async {
        let bostall = Self.globalIndex("490004162E")
        let calls = Self.calls(through: bostall, swapped: [(36, 40)])
        let (_, n) = await ride(alight: false, calls: calls)
        #expect(n.vehicle?.departs?.basis != .timetable, "departs: \(String(describing: n.vehicle?.departs))")
        #expect(n.vehicle?.departs?.basis == .live)
        #expect(n.progress?.stops.first?.time?.expected == Self.boardAt)
        check(n, lastPredicted: bostall)
    }

    // The trip started on board from a live row (the bus tracker): while TfL's calls give no boarding time, its departure is
    // carried (estimated), never the timetable.
    @Test func aDepartureFromALiveStartIsNeverTheTimetable() async {
        // TfL's calls reach only the stop before the boarding stop: no boarding time yet.
        let calls = Self.calls(through: N1Run.boardIndex + 29 - 1)
        let (_, n) = await ride(alight: false, calls: calls)
        #expect(n.vehicle?.departs?.expected == Self.boardAt)
        #expect(n.vehicle?.departs?.basis == .carried, "departs: \(String(describing: n.vehicle?.departs))")
    }

    // National Rail board rows carry the real timetable time as the planned departure (never a live one), so an "I'm on this"
    // start there with no rail boarding time yet shows the timetable, not a "carried" live estimate.
    @Test func aNationalRailStartKeepsTheTimetableLabel() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .refused(Reason("none")) }
        rig.provider.rail = { _ in .fresh([], asOf: clock.now) }
        let leg = TripPlanLeg(id: "nr", mode: .nationalRail, line: LineRef(id: "southeastern", name: "Southeastern"),
                              board: StopRef(id: "CTN", name: "Charlton", point: "1", pointKind: .platform),
                              alight: nil, direction: nil, towards: "London Cannon Street", plannedDeparture: T.at(8), plannedArrival: nil,
                              walkSeconds: nil, run: .rail(rid: "RID1"))
        rig.session.start(TripStartRequest(plan: PlannedTrip(id: "nr", legs: [leg], origin: .legacyImOnThis, createdAt: T.t0), alreadyOnBoard: true))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        let departs = rig.session.current?.vehicle?.departs
        #expect(departs?.expected == T.at(8))
        #expect(departs?.basis == .timetable, "departs: \(String(describing: departs))")
    }

    // The same with the rider's alighting stop beyond TfL's horizon: the run is live, not curtailed, and its times show.
    @Test func callsThatEndBeforeTheAlightingStopStayLiveWithTheirTimes() async {
        let bostall = Self.globalIndex("490004162E")
        let calls = Self.calls(through: bostall, swapped: [(36, 37), (Self.globalIndex("490011276E2"), Self.globalIndex("490011075E1"))])
        let (rig, _) = await ride(alight: true, calls: calls)
        for s in [60.0, 80, 100] { await rig.at(Self.start.addingTimeInterval(s)) }
        let n = rig.session.current!
        check(n, lastPredicted: bostall)
        #expect(n.progress?.stops.last?.isAlighting == true)
        #expect(n.progress?.stops.last?.time == nil, "no time is invented for the alighting stop beyond the horizon")
    }

    // Regression: calls in order that do reach the alighting stop behave as before.
    @Test func callsThatReachTheAlightingStopStillShowEveryTime() async {
        let last = Self.globalIndex(N1Run.alightID)
        let calls = Self.calls(through: last)
        let (_, n) = await ride(alight: true, calls: calls)
        check(n, lastPredicted: last)
        #expect(n.progress?.stops.last?.time?.expected == Self.at(last))
    }

    // MARK: The cut itself

    @Test func aNeighbourOutOfOrderIsKeptAtItsPlaceInTheLine() {
        let seq = T.busSequence
        func ids(_ c: [VehicleCall]) -> [String] { VehicleRunTracker.cut(c, sequence: seq, terminus: nil, tolerateOrder: true).map(\.stopId) }
        // S3 listed before S2: both belong to the run, in the line's order, each keeping its own time.
        let c = [T.call("S1", "Stop 1", T.at(1)), T.call("S3", "Stop 3", T.at(3)), T.call("S2", "Stop 2", T.at(4)), T.call("S4", "Stop 4", T.at(5))]
        let cut = VehicleRunTracker.cut(c, sequence: seq, terminus: nil, tolerateOrder: true)
        #expect(cut.map(\.stopId) == ["S1", "S2", "S3", "S4"])
        #expect(cut.first { $0.stopId == "S2" }?.expectedAt == T.iso(T.at(4)))
        // The first two calls the wrong way round.
        #expect(ids([T.call("S2", "Stop 2", T.at(1)), T.call("S1", "Stop 1", T.at(2)), T.call("S3", "Stop 3", T.at(3))]) == ["S1", "S2", "S3"])
        // Known direction, a neighbour behind the first call, the run carrying on beyond it.
        let known = VehicleRunTracker.cut([T.call("S3", "Stop 3", T.at(1)), T.call("S2", "Stop 2", T.at(2)), T.call("S4", "Stop 4", T.at(3))],
                                          sequence: seq, terminus: nil, direction: 1, tolerateOrder: true)
        #expect(known.map(\.stopId) == ["S2", "S3", "S4"])
    }

    @Test func theNextTripGoingBackIsStillNeverThisRun() {
        let seq = T.busSequence
        // Calls that keep going back after the last stop are the vehicle's next trip, never this one.
        let back = [T.call("S4", "Stop 4", T.at(1)), T.call("S5", "Stop 5", T.at(3)), T.call("S6", "Stop 6", T.at(5)),
                    T.call("S3", "Stop 3", T.at(11)), T.call("S2", "Stop 2", T.at(13))]
        #expect(VehicleRunTracker.cut(back, sequence: seq, terminus: nil, tolerateOrder: true).map(\.stopId) == ["S4", "S5", "S6"])
        // A list that starts going the other way from the run's own direction is all the next trip.
        let reversed = [T.call("S5", "Stop 5", T.at(1)), T.call("S4", "Stop 4", T.at(2)), T.call("S3", "Stop 3", T.at(3)), T.call("S2", "Stop 2", T.at(4))]
        #expect(VehicleRunTracker.cut(reversed, sequence: seq, terminus: nil, direction: 1, tolerateOrder: true).isEmpty)
        // Far in time (a vehicle that has turned round, not a neighbour a few seconds off) is not noise, even with a later call beyond.
        let far = [T.call("S5", "Stop 5", T.at(1)), T.call("S1", "Stop 1", T.at(10)), T.call("S6", "Stop 6", T.at(12))]
        #expect(!VehicleRunTracker.cut(far, sequence: seq, terminus: nil, tolerateOrder: true).map(\.stopId).contains("S6"))
    }

    // MARK: Review fixes (Change 148)

    // A tube, DLR or Elizabeth line station has one id both ways: a train one stop before it that turns back is the earlier pass
    // the other way, never a neighbour out of order. Only buses (direction-specific stop ids) tolerate it.
    @Test func aTrainTurningBackAtAStationIsNeverMergedIntoTheRun() async {
        let seq = T.busSequence
        let probe = [T.call("S1", "Stop 1", T.at(1)), T.call("S0", "Stop 0", T.at(2)), T.call("S2", "Stop 2", T.at(8)), T.call("S3", "Stop 3", T.at(10))]
        #expect(VehicleRunTracker.cut(probe, sequence: seq, terminus: nil).map(\.stopId) == ["S1", "S0"])
        let order = Dictionary(uniqueKeysWithValues: seq.stations.enumerated().map { ($1.id, $0) })
        #expect(VehicleRunTracker.segments(probe, order: order).map { $0.calls.map(\.stopId) } == [["S1", "S0"], ["S2", "S3"]])
        // End to end on a tube leg S1 to S3: the pass the other way (S1 at +1 min, S0 at +2) is not this run. Merged, the boarding
        // row would show +1 min; read right, the boarding stop has no time of its own yet and the rider's stops show the
        // second pass (S2 at +8, S3 at +10).
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(probe, asOf: clock.now) }
        let leg = TripPlanLeg(id: "tube", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "S1", name: "Stop 1", point: "1", pointKind: .platform),
                              alight: StopRef(id: "S3", name: "Stop 3"), towards: "Stop 6", plannedDeparture: T.at(8), run: .tube(line: "jubilee", train: "403"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        let stops = rig.session.current?.progress?.stops ?? []
        let byID = Dictionary(uniqueKeysWithValues: stops.map { ($0.id, $0) })
        #expect(byID["S1"]?.time == nil, "the earlier pass the other way is not the rider's boarding time: \(String(describing: byID["S1"]?.time))")
        #expect(byID["S2"]?.time?.expected == T.at(8))
        #expect(byID["S3"]?.time?.expected == T.at(10))
    }

    // A neighbour put back in line order is the run's first call: never behind where the run was.
    @Test func aNeighbourPutBackAtTheFrontIsNeverBehindWhereTheRunWas() {
        let calls = [T.call("S4", "Stop 4", T.at(1)), T.call("S3", "Stop 3", T.at(2)), T.call("S5", "Stop 5", T.at(3))]
        let behind = VehicleRunTracker.cut(calls, sequence: T.busSequence, terminus: nil, direction: 1, tolerateOrder: true, notBehind: 4)
        #expect(behind.map(\.stopId) == ["S4", "S5"])
        let fine = VehicleRunTracker.cut(calls, sequence: T.busSequence, terminus: nil, direction: 1, tolerateOrder: true, notBehind: 3)
        #expect(fine.map(\.stopId) == ["S3", "S4", "S5"])
    }

    // MARK: R132 (Change 167): TfL's alternating cache lists the boarding stop again, one stop behind where the run was

    // The first call is one stop behind `notBehind` (the boarding stop listed again after the run left it) and the calls after it
    // carry on in the run's direction: the calls ahead are the run's, only the stale first call is left out.
    @Test func aCallOneStopBehindTheFrontIsSkippedWhenTheRunCarriesOnAhead() {
        let seq = T.busSequence
        let calls = [T.call("S1", "Stop 1", T.at(1)), T.call("S2", "Stop 2", T.at(2)), T.call("S3", "Stop 3", T.at(4)), T.call("S4", "Stop 4", T.at(6))]
        let bus = VehicleRunTracker.cut(calls, sequence: seq, terminus: nil, direction: 1, tolerateOrder: true, notBehind: 2)
        #expect(bus.map(\.stopId) == ["S2", "S3", "S4"], "\(bus.map(\.stopId))")
        // A tube, DLR or Elizabeth line station does not tolerate order, and the same stale first call is skipped.
        let tube = VehicleRunTracker.cut(calls, sequence: seq, terminus: nil, direction: 1, tolerateOrder: false, notBehind: 2)
        #expect(tube.map(\.stopId) == ["S2", "S3", "S4"], "\(tube.map(\.stopId))")
        // Going the other way (a run that goes south, direction -1): the call one stop behind is the one with the higher index.
        let south = [T.call("S4", "Stop 4", T.at(1)), T.call("S3", "Stop 3", T.at(2)), T.call("S2", "Stop 2", T.at(4))]
        #expect(VehicleRunTracker.cut(south, sequence: seq, terminus: nil, direction: -1, notBehind: 3).map(\.stopId) == ["S3", "S2"])
        // Nothing behind: unchanged.
        #expect(VehicleRunTracker.cut(Array(calls.dropFirst()), sequence: seq, terminus: nil, direction: 1, notBehind: 2).map(\.stopId) == ["S2", "S3", "S4"])
    }

    // Control: a list that genuinely goes back (the next trip turning round, a reversal) is still all of it left out.
    @Test func aListThatGenuinelyGoesBackIsStillNeverThisRun() {
        let seq = T.busSequence
        // Behind and carrying on behind.
        let back = [T.call("S1", "Stop 1", T.at(1)), T.call("S0", "Stop 0", T.at(2))]
        #expect(VehicleRunTracker.cut(back, sequence: seq, terminus: nil, direction: 1, notBehind: 2).isEmpty)
        #expect(VehicleRunTracker.cut(back, sequence: seq, terminus: nil, direction: 1, tolerateOrder: true, notBehind: 2).isEmpty)
        // Behind, further behind, then a call ahead: the list went back first, so it is the other trip.
        let backThenAhead = [T.call("S1", "Stop 1", T.at(1)), T.call("S0", "Stop 0", T.at(2)), T.call("S4", "Stop 4", T.at(9))]
        #expect(VehicleRunTracker.cut(backThenAhead, sequence: seq, terminus: nil, direction: 1, notBehind: 2).isEmpty)
        // A lone call behind and nothing after it says nothing about this run.
        #expect(VehicleRunTracker.cut([T.call("S1", "Stop 1", T.at(1))], sequence: seq, terminus: nil, direction: 1, notBehind: 2).isEmpty)
    }

    // End to end: the run left the boarding stop (seen in the pre-board poll, so nothing on board has set an alighting time yet);
    // the next poll, on board, lists the boarding stop again first and then the calls ahead. The arrival is the live time at the
    // alighting stop, never the timetable, and the footer is not "lost track".
    @Test func theFirstPollOnBoardThatListsTheBoardingStopAgainStaysLive() async throws {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let next = T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")
            return .fresh(t < T.at(8.5) ? [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"), next] : [next], asOf: t)
        }
        rig.provider.vehicle = { v, _ in
            let t = clock.now
            guard v == "YX61DPF" else { return .fresh(T.busCalls(from: 0, first: T.at(14)), asOf: t) }
            if t < T.at(8.5) { return .fresh(T.busCalls(from: 0, first: T.at(6)), asOf: t) }
            if t < T.at(9.5) { return .fresh(T.busCalls(from: 2, first: T.at(10)), asOf: t) }
            // The other cache: the boarding stop first again, then the same calls ahead.
            return .fresh(T.busCalls(from: 1, first: T.at(10)), asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: false))
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.at(6))
        await rig.at(T.at(6))
        await rig.at(T.at(9))
        #expect(rig.phase == .onBoard)
        await rig.at(T.at(9.5))
        let n = try #require(rig.session.current)
        #expect(n.phase == .onBoard)
        let arrival = try #require(n.legArrival)
        #expect(arrival.expected != nil, "no arrival time: \(arrival)")
        #expect(arrival.basis == .live, "arrival: \(arrival)")
        #expect(n.freshness.reasonCode != TripFreshness.lostTrackReason, "freshness: \(n.freshness)")
        #expect(n.freshness.kind == .live, "freshness: \(n.freshness)")
    }

    // R92: a time kept from an earlier poll for a stop the current calls no longer list is carried, never drawn as live.
    @Test func aTimeNotInTheCurrentCallsIsCarriedNotLive() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            // First the bus's calls through the end of the line; then TfL lists only the next few.
            return .fresh(T.busCalls(from: 1, first: T.at(1), through: t < T.at(0.4) ? 6 : 4), asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        await rig.at(T.at(0.75))
        let stops = rig.session.current?.progress?.stops ?? []
        let byName = Dictionary(uniqueKeysWithValues: stops.map { ($0.name, $0) })
        #expect(byName["Stop 2"]?.time?.basis == .live)
        #expect(byName["Stop 4"]?.time?.basis == .live)
        for n in ["Stop 5", "Stop 6"] {
            #expect(byName[n]?.time != nil, "\(n) keeps the last time it was given")
            #expect(byName[n]?.time?.basis == .carried, "\(n) is not in TfL's current calls: \(String(describing: byName[n]?.time))")
        }
    }

    // R92 (review): a passed stop keeps its time live only if it was in the previous fresh answer's calls (or was already shown
    // passed with a live time); a stop that dropped out of TfL's list before the vehicle's progress passed it is only carried.
    @Test func aPassedStopStaysLiveOnlyIfItWasInThePreviousAnswer() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            if t < T.at(0.4) { return .fresh(T.busCalls(from: 1, first: T.at(1), through: 6), asOf: t) }
            if t < T.at(0.7) { return .fresh(T.busCalls(from: 1, first: T.at(1), through: 2), asOf: t) }
            return .fresh(T.busCalls(from: 5, first: T.at(1), through: 6), asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        await rig.at(T.at(0.8))
        let byName = Dictionary(uniqueKeysWithValues: (rig.session.current?.progress?.stops ?? []).map { ($0.name, $0) })
        #expect(byName["Stop 2"]?.status == .passed)
        #expect(byName["Stop 2"]?.time?.basis == .live, "in the previous answer: when the vehicle was there")
        #expect(byName["Stop 3"]?.status == .passed)
        #expect(byName["Stop 3"]?.time?.basis == .carried, "not in the previous answer: carried, not live")
        // A poll later the stop that was passed live is still live.
        await rig.at(T.at(0.9))
        let again = Dictionary(uniqueKeysWithValues: (rig.session.current?.progress?.stops ?? []).map { ($0.name, $0) })
        #expect(again["Stop 2"]?.time?.basis == .live)
        #expect(again["Stop 3"]?.time?.basis == .carried)
    }
}
