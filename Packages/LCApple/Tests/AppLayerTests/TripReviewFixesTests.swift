@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 review (14 Oct): each must-fix and important item, with the test that failed on 738e0a2.

@MainActor
struct BusTrip {
    let rig: Rig
    /// A bus at 08:13 (YX61DPF) then 08:21 (YX62ABC); `left`: from this time YX61DPF's calls are beyond the stop.
    init(walk: Double?, location: FakeLocation, left: Date = T.at(8.5), alreadyOnBoard: Bool = false, alight: Bool = true) {
        rig = Rig(location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let next = T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")
            return .fresh(t < left ? [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"), next] : [next], asOf: t)
        }
        rig.provider.vehicle = { v, _ in
            let t = clock.now
            guard v == "YX61DPF" else { return .fresh(T.busCalls(from: 0, first: T.at(14)), asOf: t) }
            return .fresh(t < left ? T.busCalls(from: 0, first: T.at(6)) : T.busCalls(from: 2, first: T.at(10)), asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: walk, alight: alight)]), alreadyOnBoard: alreadyOnBoard))
    }
}

@Suite("TripSession: review fixes")
@MainActor
struct TripReviewFixesTests {
    // MARK: 1. On board only with evidence

    @Test func withLocationDeniedTheBusLeavingIsAQuestionNotOnBoard() async throws {
        let trip = BusTrip(walk: nil, location: FakeLocation(status: .denied))
        let rig = trip.rig
        await rig.at(T.t0)
        await rig.at(T.at(9))
        #expect(rig.phase != .onBoard && rig.session.pill == nil, "never 'On board' with the rider possibly at home")
        #expect(rig.text == "Did you get on the 08:13?")
        #expect(rig.session.current?.issues.first?.kind == .didYouBoard)
        let p = try #require(rig.session.current?.proposal)
        #expect(p.kind == .didYouBoard && p.message.text() == "Then 486 from Stop 1 · 08:21")
        rig.session.send(.confirmBoarded)
        #expect(rig.phase == .onBoard && rig.session.engine?.memory.boardedAt == T.at(8))
    }

    @Test func takingTheNextDepartureAfterTheQuestion() async {
        let trip = BusTrip(walk: nil, location: FakeLocation(status: .denied))
        let rig = trip.rig
        await rig.at(T.t0)
        await rig.at(T.at(9))
        rig.session.send(.acceptProposal)
        #expect(rig.session.current?.vehicle?.run?.vehicle == "YX62ABC")
        #expect(rig.session.current?.issues.contains { $0.kind == .didYouBoard } == false)
        #expect(rig.phase != .onBoard)
    }

    @Test func aStationaryFixAKilometreAwayIsNotBoarding() async {
        let loc = FakeLocation(status: .authorized)
        loc.put(51.47, 0.03, at: T.t0)   // ~1.4 km from Stop 1, never updated (a still phone)
        let rig = BusTrip(walk: nil, location: loc).rig
        await rig.at(T.t0)
        await rig.at(T.at(9))
        #expect(rig.phase != .onBoard && rig.text == "Did you get on the 08:13?")
    }

    @Test func atTheStopByTimeButAFixFarAwayIsMissed() async {
        let loc = FakeLocation(status: .authorized)
        let rig = BusTrip(walk: 0, location: loc).rig
        await rig.at(T.t0)
        #expect(rig.phase == .atStop)
        loc.put(51.47, 0.03, at: T.at(9))
        await rig.at(T.at(9))
        #expect(rig.phase == .atStop && rig.session.current?.vehicle?.run?.vehicle == "YX62ABC")
        #expect(rig.text == "Now 08:21, was 08:13")
    }

    @Test func aFixAtTheStopIsEvidenceAndBoards() async {
        let loc = FakeLocation(status: .authorized)
        let rig = BusTrip(walk: nil, location: loc).rig
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.at(6))
        await rig.at(T.at(6))
        #expect(rig.phase == .atStop)
        await rig.at(T.at(9))   // the fix is 3 minutes old now (a still phone): it was at the stop
        #expect(rig.phase == .onBoard)
    }

    @Test func legacyImOnThisStillBoardsAtOnce() {
        let rig = BusTrip(walk: nil, location: FakeLocation(status: .denied), alreadyOnBoard: true).rig
        #expect(rig.phase == .onBoard && rig.session.pill != nil)
    }

    @Test func anUnknownWalkIsNotAtTheStop() async {
        let rig = BusTrip(walk: nil, location: FakeLocation(status: .denied)).rig
        await rig.at(T.t0)
        #expect(rig.phase == .planned)
        #expect(rig.text == "486 in 8 min · Stop M")
    }

    @Test func theSystemSourceIsPreciseWhenItDecidesSomething() {
        #expect(LocationPolicy.precise.distanceFilter < 0, "kCLDistanceFilterNone: a still phone at the stop keeps a fresh fix")
    }

    // MARK: Boarding window edges

    @Test func theBoardingWindowIs45sForABusAnd60sForATrain() async {
        let loc = FakeLocation(status: .denied)
        let bus = BusTrip(walk: 0, location: loc).rig
        await bus.at(T.at(8).addingTimeInterval(-46))
        #expect(bus.phase == .atStop)
        await bus.at(T.at(8).addingTimeInterval(-45))
        #expect(bus.phase == .boarding)

        let rail = Rig()
        let clock = rail.clock
        rail.provider.arrivals = { _ in .fresh([Rail.row(Rail.rid, scheduled: T.at(10))], asOf: clock.now) }
        rail.session.start(TripStartRequest(plan: T.plan([Rail.leg(walk: 0)])))
        await rail.at(T.at(10).addingTimeInterval(-61))
        #expect(rail.phase == .atStop)
        await rail.at(T.at(10).addingTimeInterval(-60))
        #expect(rail.phase == .boarding)
    }

    // MARK: 2. Labs newTrip off mid-trip

    @Test func switchingNewTripOffEndsTheTrip() async throws {
        let defaults = try #require(UserDefaults(suiteName: "pra3-\(UUID().uuidString)"))
        let labs = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: []))
        labs.set(.newTrip, on: true)
        let loc = FakeLocation(status: .denied)
        let store = MemoryStore()
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
            TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: loc, store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        }
        let session = try #require(s.trip)
        session.start(TripStartRequest(plan: T.plan([T.busLeg()]), alreadyOnBoard: true))
        #expect(session.current != nil && store.contents != nil && loc.starts == 1)
        labs.set(.newTrip, on: false)
        for _ in 0..<20 where session.current != nil { await Task.yield() }
        #expect(session.current == nil, "the pill and screen go")
        #expect(store.contents == nil && loc.stops == 1 && !session.isPolling)
        #expect(s.trip == nil)
        labs.set(.newTrip, on: true)
        #expect(s.trip !== session, "a fresh session after it comes back on")
    }

    @Test func endingTheSessionClearsEverything() {
        let rig = BusTrip(walk: nil, location: FakeLocation(status: .denied), alreadyOnBoard: true).rig
        rig.session.end()
        #expect(rig.session.current == nil && rig.store.contents == nil && rig.location.stops == 1)
    }

    @Test func closingTheTripClearsTheScreenAndPill() async {
        let rig = BusTrip(walk: nil, location: FakeLocation(status: .denied), alreadyOnBoard: true).rig
        await rig.at(T.t0)
        rig.session.userClosed()
        #expect(rig.session.current == nil && rig.session.pill == nil && !rig.session.isActive)
    }

    // MARK: 3. A held DLR with no alighting stop ends

    func heldRide(sequence: LineSequence?) -> Rig {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in sequence.map { .fresh($0, asOf: clock.now) } ?? .refused(Reason("notFound")) }
        let leg = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "WHM", name: "West Ham"),
                              alight: nil, towards: "Woolwich Arsenal", plannedDeparture: T.t0, run: .held(boardingStopID: "WHM"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        return rig
    }

    @Test func aHeldRideWithNoAlightingStopEndsAtTheLineEnd() async {
        let seq = LineSequence(lineId: "dlr", lineName: "DLR", direction: "", stations: [
            LineStation(id: "WHM", name: "West Ham"), LineStation(id: "STL", name: "Star Lane"), LineStation(id: "CGT", name: "Canning Town"),
            LineStation(id: "WLA", name: "Woolwich Arsenal")], stationIndex: 0)
        let rig = heldRide(sequence: seq)
        await rig.at(T.at(1))
        #expect(rig.phase == .onBoard)
        // R45 (Change 125): no train matched at the stations ahead: never live (it said "Timetable" for every held ride).
        #expect(rig.session.current?.freshness.kind != .live, "estimates, never shown as live")
        #expect(rig.session.current?.progress?.stops.filter { $0.status != .passed }.allSatisfy { $0.time?.basis == .estimated } == true)
        await rig.at(T.at(5))
        #expect(rig.phase == .onBoard)
        await rig.at(T.at(12))
        #expect(rig.phase == .ended && rig.session.pill == nil)
    }

    @Test func aHeldRideWithNoLineEndsWithin45Minutes() async {
        let rig = heldRide(sequence: nil)
        await rig.at(T.at(30))
        #expect(rig.phase == .onBoard)
        await rig.at(T.at(46))
        #expect(rig.phase == .ended)
    }

    // MARK: 4. Tube past its terminus

    @Test func aTrainThatReversesKeepingItsNumberIsNotThisRun() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            if t < T.at(2) { return .fresh([T.call("S4", "Stop 4", T.at(1)), T.call("S5", "Stop 5", T.at(3)), T.call("S6", "Stop 6", T.at(5))], asOf: t) }
            if t < T.at(4) { return .fresh([T.call("S5", "Stop 5", T.at(3)), T.call("S6", "Stop 6", T.at(5))], asOf: t) }
            // Past the end: the same train number heads back down the line.
            return .fresh([T.call("S5", "Stop 5", T.at(8)), T.call("S4", "Stop 4", T.at(10)), T.call("S3", "Stop 3", T.at(12))], asOf: t)
        }
        let leg = TripPlanLeg(id: "t", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"), board: StopRef(id: "S1", name: "Stop 1"),
                              alight: nil, towards: "Stop 6", plannedDeparture: T.t0, run: .tube(line: "jubilee", train: "361"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        var passed: [Int] = []
        for m in [0.0, 3, 6, 6.5] {
            await rig.at(T.at(m))
            if let p = rig.session.current?.progress { passed.append(p.passedCount) }
        }
        #expect(passed == passed.sorted(), "progress never runs backwards: \(passed)")
        #expect(rig.phase == .ended, "the train's next trip is not this run")
    }

    // MARK: 5. Ghost needs two polls

    @Test func onePollWithoutTheBusIsNotAGhost() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        let gone: @Sendable (Date) -> Bool = { $0 >= T.at(5) && $0 < T.at(5.5) }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let next = T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")
            return .fresh(gone(t) ? [next] : [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"), next], asOf: t)
        }
        rig.provider.vehicle = { v, _ in .fresh(v == "YX61DPF" && !gone(clock.now) ? T.busCalls(from: 0, first: T.at(6)) : [], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: 0)])))
        await rig.at(T.t0)
        await rig.at(T.at(5.2))
        #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false, "one empty answer is not a ghost")
        #expect(rig.session.current?.vehicle?.run?.vehicle == "YX61DPF")
        await rig.at(T.at(5.6))
        #expect(rig.session.current?.vehicle?.run?.vehicle == "YX61DPF", "the bus came back: it is still the plan")
        #expect(rig.session.current?.issues.isEmpty == true)
    }

    @Test func twoPollsWithoutTheBusAreAGhost() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let next = T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")
            return .fresh(t >= T.at(5) ? [next] : [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"), next], asOf: t)
        }
        rig.provider.vehicle = { v, _ in .fresh(v == "YX61DPF" && clock.now < T.at(5) ? T.busCalls(from: 0, first: T.at(6)) : [], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: 0)])))
        await rig.at(T.t0)
        await rig.at(T.at(5.2))
        #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false)
        // Change 198 (R205), intended: two empty answers 2.4 min before the bus is due are TfL losing it, not a ghost yet;
        // it is a ghost from a minute before its time.
        await rig.at(T.at(5.6))
        #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false, "2.4 min before its time: lost, not a ghost")
        await rig.at(T.at(7.1))
        #expect(rig.text == "08:13 didn't show · next 08:21")
    }

    // MARK: 6. Refresh never overlaps a poll

    @Test func aRefreshWhileAPollIsInFlightDoesNotStartAnother() async {
        let provider = GatedProvider()
        let clock = TripTestClock(T.t0)
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        let poll = Task { await session.tick() }
        await provider.untilEntered()
        session.send(.refresh)
        for _ in 0..<20 { await Task.yield() }
        #expect(provider.entries == 1, "the refresh waits for the poll in flight")
        provider.answer(.fresh([], asOf: T.t0))
        await poll.value
        for _ in 0..<20 { await Task.yield() }
        provider.answer(.fresh([], asOf: T.t0))
    }

    // MARK: Never earlier than the vehicle's progress allows

    @Test func riderTimesNeverRunAheadOfTheVehicle() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        // TfL lists Stop 3 a minute in the past while still predicting it, and Stop 5 before Stop 4.
        rig.provider.vehicle = { _, _ in .fresh([T.call("S3", "Stop 3", T.at(-1)), T.call("S4", "Stop 4", T.at(4)), T.call("S5", "Stop 5", T.at(3))], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        let stops = rig.session.current?.progress?.stops ?? []
        let s3 = stops.first { $0.id == "S3" }?.time?.expected
        #expect(s3.map { $0 >= T.t0 } == true, "a stop still ahead is never in the past")
        #expect(rig.session.current?.legArrival?.expected.map { $0 >= T.at(4) } == true, "never before the stop before it")
    }
}
