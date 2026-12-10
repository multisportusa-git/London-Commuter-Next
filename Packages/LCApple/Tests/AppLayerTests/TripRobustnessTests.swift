@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 robustness (plan section 8): the rider's GPS in every bad state, clocks that move back, DST and midnight,
// polls in flight when the trip ends, no work without a trip, and Labs `newTrip` off = nothing at all.

@Suite("TripSession: location, clocks, concurrency, Labs")
@MainActor
struct TripRobustnessTests {
    // MARK: LocationSource → RiderFix gate

    @Test func everyBadFixIsJudgedNeverTrusted() {
        let now = T.t0
        func q(_ lat: Double, _ lon: Double, acc: Double = 10, age: TimeInterval = 0, _ status: LocationStatus = .authorized) -> FixQuality {
            RiderFixGate.assess(RiderFixGate.fix(latitude: lat, longitude: lon, accuracy: acc, at: now.addingTimeInterval(-age)), status: status, now: now)
        }
        #expect(q(51.48, 0.03) == .usable)
        #expect(RiderFixGate.assess(nil, status: .authorized, now: now) == .none, "no fix")
        #expect(q(51.48, 0.03, .denied) == .none && q(51.48, 0.03, .restricted) == .none && q(51.48, 0.03, .notDetermined) == .none)
        #expect(q(51.48, 0.03, .reducedAccuracy) == .coarse, "reduced accuracy never places the rider")
        #expect(q(51.48, 0.03, acc: 65) == .coarse)
        #expect(q(51.48, 0.03, acc: -1) == .invalid && q(51.48, 0.03, acc: .nan) == .invalid)
        #expect(q(51.48, 0.03, age: 31) == .stale)
        #expect(q(51.48, 0.03, age: -120) == .stale, "a fix from the future (the clock moved back)")
        #expect(q(0, 0) == .invalid, "(0, 0) is a missing value")
        #expect(q(.nan, 0.03) == .invalid && q(51.48, .infinity) == .invalid && q(91, 0) == .invalid)
        // Distance only from a usable fix to a stop with a real position.
        let fix = RiderFixGate.fix(latitude: 51.48, longitude: 0.03, accuracy: 10, at: now)
        #expect(RiderFixGate.distance(from: fix, quality: .usable, to: StopRef(id: "x", name: "x", latitude: .nan, longitude: 0.03)) == nil)
        #expect(RiderFixGate.distance(from: fix, quality: .coarse, to: StopRef(id: "x", name: "x", latitude: 51.48, longitude: 0.03)) == nil)
        #expect(RiderFixGate.distance(from: fix, quality: .usable, to: StopRef(id: "x", name: "x", latitude: 51.48, longitude: 0.03)) == 0)
    }

    func busRig(_ location: FakeLocation, departure: Date = T.at(8)) -> Rig {
        let rig = Rig(location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.arrivals = { _ in .fresh([T.row(line: "486", mode: .bus, at: departure, platform: "M", vehicle: "YX61DPF"),
                                               T.row(line: "486", mode: .bus, at: departure.addingTimeInterval(480), platform: "M", vehicle: "YX62ABC")], asOf: clock.now) }
        rig.provider.vehicle = { v, _ in .fresh(v == "YX61DPF" ? T.busCalls(from: 0, first: departure.addingTimeInterval(-120)) : [], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(departure: departure)])))
        return rig
    }

    @Test func withLocationDeniedTheTripRunsOnTheClock() async {
        let rig = busRig(FakeLocation(status: .denied))
        await rig.at(T.t0)
        #expect(rig.phase == .planned)
        await rig.at(T.at(3.5))
        #expect(rig.phase == .walking)
        await rig.at(T.at(7.2))
        #expect(rig.phase == .atStop)
        #expect(rig.session.current?.vehicle?.boardingPoint.side == .unknown, "no side of the road without a precise fix")
    }

    @Test func aPreciseFixAtTheStopSaysAtStopACoarseOneDoesNot() async {
        let loc = FakeLocation(status: .authorized)
        let rig = busRig(loc)
        loc.put(T.busStops[1].lat, T.busStops[1].lon, accuracy: 200, at: T.t0)
        await rig.at(T.t0)
        #expect(rig.phase == .planned, "a 200 m fix is not 'at the stop'")
        loc.put(0, 0, at: T.at(0.5))
        await rig.at(T.at(0.5))
        #expect(rig.phase == .planned, "(0, 0) is nowhere")
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.at(1))
        await rig.at(T.at(1))
        #expect(rig.phase == .atStop)
    }

    @Test func theBusLeavingWithTheRiderFarAwayIsMissedAndTheNextOneIsThePlan() async {
        let loc = FakeLocation(status: .authorized)
        let rig = busRig(loc)
        let clock = rig.clock
        await rig.at(T.t0)
        await rig.at(T.at(4))
        #expect(rig.phase == .walking)
        rig.provider.vehicle = { v, _ in .fresh(v == "YX61DPF" ? T.busCalls(from: 2, first: T.at(10)) : T.busCalls(from: 0, first: T.at(14)), asOf: clock.now) }
        rig.provider.arrivals = { _ in .fresh([T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")], asOf: clock.now) }
        loc.put(51.47, 0.03, at: T.at(9))   // ~1.4 km from the stop
        await rig.at(T.at(9))
        #expect(rig.phase == .walking)
        #expect(rig.session.current?.vehicle?.run?.vehicle == "YX62ABC")
        #expect(rig.text == "Now 08:21, was 08:13", "the rider is told the plan moved")
    }

    // MARK: Clocks

    @Test func aClockMovingBackNeverUndoesAPhaseOrMakesANegativeAge() async {
        let rig = busRig(FakeLocation(status: .denied))
        await rig.at(T.at(7.2))
        #expect(rig.phase == .atStop)
        await rig.at(T.at(-10))
        #expect(rig.phase == .atStop, "forward only")
        let f = rig.session.current?.freshness
        #expect((f?.age(now: T.at(-10)) ?? 0) >= 0)
        #expect(rig.session.current?.instruction.isComplete == true)
        #expect(rig.text?.contains("-") == false, "no negative minutes")
    }

    @Test func theRepeatedHourOfTheClockChangeReadsLondonTime() async {
        // 25 Oct 2026: 01:00-01:59 happens twice. 00:40Z is 01:40 BST; the bus at 00:50Z leaves at 01:50 BST.
        let start = DepartureFormatting.date(fromISO8601: "2026-10-25T00:40:00Z") ?? T.t0
        let dep = start.addingTimeInterval(600)
        let rig = busRig(FakeLocation(status: .denied), departure: dep)
        rig.clock.set(start)
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(departure: dep, arrival: dep.addingTimeInterval(1800))])))
        await rig.at(start)
        #expect(rig.text == "Leave by 01:45 · Stop 1")
        // An hour later by the instant, 01:40 again on the wall: the trip goes by instants, not wall time.
        await rig.at(start.addingTimeInterval(9 * 60 + 20))
        #expect(rig.phase == .boarding)
    }

    @Test func aTripOverMidnightKeepsGoing() async {
        let start = DepartureFormatting.date(fromISO8601: "2026-10-14T23:55:00+01:00") ?? T.t0
        let dep = start.addingTimeInterval(180)
        let rig = busRig(FakeLocation(status: .denied), departure: dep)
        rig.clock.set(start)
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, departure: dep, arrival: dep.addingTimeInterval(1200))])))
        await rig.at(start)
        #expect(rig.text == "486 in 3 min · Stop M")
        // The bus's own calls put Stop 5 at 00:06: the live estimate, not the plan's 00:18.
        #expect(rig.session.current?.then?.text() == "Then you're there · 00:06")
    }

    // MARK: Concurrency

    @Test func aPollInFlightWhenTheTripIsReplacedIsDropped() async {
        let provider = GatedProvider()
        let clock = TripTestClock(T.t0)
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)], id: "A")))
        let poll = Task { await session.tick() }
        await provider.untilEntered()
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, departure: T.at(20))], id: "B")))
        // A's answer would say A's bus is here now.
        provider.answer(.fresh([T.row(line: "486", mode: .bus, at: T.at(0.2), vehicle: "YX61DPF")], asOf: T.t0))
        await poll.value
        #expect(session.current?.tripID == "B")
        #expect(session.current?.phase == .planned)
        #expect(session.current?.vehicle?.departs?.expected == nil, "nothing of A's answer reached B")
        #expect(session.current?.freshness.kind == .loading)
    }

    @Test func aPollInFlightWhenTheTripIsClosedIsDropped() async {
        let provider = GatedProvider()
        let clock = TripTestClock(T.t0)
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        let poll = Task { await session.tick() }
        await provider.untilEntered()
        session.userClosed()
        provider.answer(.fresh([T.row(line: "486", mode: .bus, at: T.at(0.2), vehicle: "YX61DPF")], asOf: T.t0))
        await poll.value
        #expect(session.current == nil)
    }

    @Test func pollingStopsWhenTheTripEnds() async throws {
        let provider = ScriptedProvider()
        let clock = TripTestClock(T.t0)
        provider.arrivals = { _ in .fresh([], asOf: clock.now) }
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(),
                                  autoPoll: true, sleep: { _ in try await Task.sleep(for: .milliseconds(5)) }, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        #expect(session.isPolling)
        for _ in 0..<200 where provider.log.count < 4 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(provider.log.count >= 4)
        session.userClosed()
        #expect(!session.isPolling)
        // Change 127 (flaky, log 5 vs 4): a call issued before the close is logged on the provider's own executor and
        // can land after the close returns. Exactly that one is allowed; a further call (the loop or the tick going on
        // after the close) fails.
        let count = provider.log.count
        try await Task.sleep(for: .milliseconds(90))
        #expect(provider.log.count <= count + 1, "no poll after the trip ended")
    }

    @Test func noTripNoWork() async throws {
        let provider = ScriptedProvider()
        let loc = FakeLocation()
        let store = MemoryStore()
        let session = TripSession(provider: provider, now: { T.t0 }, location: loc, store: store, autoPoll: true,
                                  sleep: { _ in try await Task.sleep(for: .milliseconds(5)) }, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        await session.resumeIfNeeded()
        await session.tick()
        try await Task.sleep(for: .milliseconds(30))
        #expect(session.current == nil && !session.isPolling)
        #expect(provider.log.isEmpty && loc.starts == 0 && store.loads == 1)
        session.send(.confirmBoarded)
        #expect(session.current == nil)
        session.start(TripStartRequest(plan: T.plan([])))
        #expect(session.current == nil && loc.starts == 0, "an empty plan is no trip")
    }

    // MARK: Degenerate data

    @Test func unreadableRowsAndPlaceholdersNeverDecideAnything() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            .fresh([Departure(line: "486", mode: "bus", platform: "null", direction: "", destination: "", expectedAt: "garbage", scheduledAt: "",
                              secondsToArrive: 0, operatorName: nil, status: nil, vehicleId: "YX61DPF"),
                    T.row(line: "486", mode: .bus, at: T.at(8), platform: "null", destination: "null", vehicle: "YX61DPF")], asOf: clock.now)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await rig.at(T.t0)
        #expect(rig.text == "486 in 8 min · Stop M", "the plan's stop letter, never \"null\"")
        #expect(rig.session.current?.vehicle?.frontDisplay == "North Greenwich")
    }

    @Test func aWalkingLegAndAStopWithNoPositionAreFine() async {
        let rig = Rig(location: FakeLocation(status: .authorized, latest: RiderFixGate.fix(latitude: .nan, longitude: .nan, accuracy: 5, at: T.t0)))
        let walk = TripPlanLeg(id: "w", mode: .walking, line: nil, board: StopRef(id: "a", name: "Stop A", latitude: .nan, longitude: nil),
                               alight: StopRef(id: "b", name: "Stop B"))
        rig.session.start(TripStartRequest(plan: T.plan([walk])))
        await rig.at(T.t0)
        #expect(rig.session.current != nil && rig.session.current?.vehicle == nil)
        #expect(rig.session.current?.instruction.isComplete == true || rig.session.current?.instruction.kind == .fallback)
    }

    // MARK: Labs newTrip off = today's app

    func services(newTrip: Bool) -> (AppServices, () -> Int) {
        let defaults = UserDefaults(suiteName: "pra3-\(UUID().uuidString)") ?? .standard
        let labs = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: newTrip ? ["-labs", "newTrip"] : []))
        if !newTrip { labs.set(.newTrip, on: false) }  // Change 222: New Trip is on by default; off is an explicit choice
        var built = 0
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
            built += 1
            return TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        }
        return (s, { built })
    }

    @Test func withNewTripOffNothingIsBuilt() {
        let (s, built) = services(newTrip: false)
        #expect(s.trip == nil)
        #expect(built() == 0)
    }

    @Test func withNewTripOffNothingIsReadStartedOrResumed() async {
        let store = MemoryStore(TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0,
                                             legs: [LegMemory(legID: "leg-bus", phase: .onBoard)]).encoded())
        let loc = FakeLocation()
        let defaults = UserDefaults(suiteName: "pra3-\(UUID().uuidString)") ?? .standard
        let labs = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: []))
        labs.set(.newTrip, on: false)  // Change 222: off is an explicit choice now
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
            TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: loc, store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        }
        await s.resumeTripIfNeeded()
        #expect(store.loads == 0, "no snapshot read")
        #expect(loc.starts == 0, "no location started")
        #expect(s.trip == nil, "nothing resumed")
    }

    @Test func withNewTripOnTheSessionIsBuiltOnceOnFirstUse() async {
        let (s, built) = services(newTrip: true)
        #expect(built() == 0, "not at launch")
        let a = s.trip
        let b = s.trip
        #expect(a != nil && a === b && built() == 1)
        await s.resumeTripIfNeeded()
        #expect(a?.current == nil)
    }
}
