@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3: plan section 5, one test per Murphy row in cycle 1, driven through the real BrokerProvider over
// `ReplayTransport` with the same `QAFault` edits `-qaFault <name>` applies on the phone.

/// A trip running on the real provider over recorded broker answers, with a fault that can be switched on mid-test.
@MainActor
struct BrokerRig {
    let clock: TripTestClock
    let replay = ReplayTransport([])
    let faults = FaultSwitch()
    let location: FakeLocation
    let store: MemoryStore
    let session: TripSession

    /// `store`: a snapshot left by an earlier run of the app (a kill and relaunch).
    init(now: Date = T.t0, location: FakeLocation = FakeLocation(status: .denied), store: MemoryStore = MemoryStore()) {
        self.store = store
        let clock = TripTestClock(now)
        self.clock = clock
        self.location = location
        faults.base = replay
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let provider = BrokerProvider(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "test"),
                                      transport: faults, now: { clock.now })
        session = TripSession(provider: provider, now: { clock.now }, location: location, store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
    }

    func record<V: Encodable>(_ path: String, _ value: V) throws {
        replay.record(ReplayTransport.Recording(path: path, body: try JSONEncoder().encode(value)))
    }
    func arrivals(_ station: String, _ rows: [Departure]) throws { try record("v1/stations/\(station)/arrivals", rows) }
    func vehicle(_ id: String, _ calls: [VehicleCall]) throws { try record("v1/vehicles/\(id)/calls", calls) }
    func rail(_ rid: String, _ calls: [RailCall]) throws { try record("v1/rail/services/\(rid)/calls", calls) }
    func sequence(_ line: String, _ seq: LineSequence) throws { try record("v1/lines/\(line)/sequence", seq) }

    func at(_ d: Date) async { clock.set(d); await session.tick() }
    var now: NowModel? { session.current }
    var text: String? { session.current?.instruction.text() }
    func issue(_ k: TripIssueKind) -> TripIssue? { session.current?.issues.first { $0.kind == k } }
}

/// Applies a `QAFault` (or none) to every answer, switchable between polls.
final class FaultSwitch: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _fault: QAFault?
    var base: (any HTTPTransport)? {
        get { lock.withLock { _base } }
        set { lock.withLock { _base = newValue } }
    }
    private var _base: (any HTTPTransport)?
    var fault: QAFault? {
        get { lock.withLock { _fault } }
        set { lock.withLock { _fault = newValue } }
    }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let base else { throw URLError(.badServerResponse) }
        guard let fault else { return try await base.data(for: request) }
        return try await QAFaultTransport(base: base, fault: fault).data(for: request)
    }
}

enum Rail {
    static let rid = "202610146736991"
    static let rid2 = "202610146736992"
    static func leg(walk: Double? = nil) -> TripPlanLeg {
        TripPlanLeg(id: "leg-rail", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
                    board: StopRef(id: "WWA", name: "Woolwich Arsenal", point: "1", pointKind: .platform),
                    alight: StopRef(id: "CTN", name: "Charlton", pointKind: .platform),
                    direction: DirectionLabel(sign: "Westbound", heading: .w, basis: .signWord), towards: "London Cannon Street",
                    plannedDeparture: T.at(10), plannedArrival: T.at(15), walkSeconds: walk)
    }
    static func row(_ rid: String, scheduled: Date, expected: Date? = nil, platform: String = "1", status: String? = nil) -> Departure {
        T.row(line: "Southeastern", mode: .nationalRail, at: expected ?? scheduled, scheduled: scheduled, platform: platform,
              destination: "London Cannon Street", service: rid, status: status)
    }
    static func calls(dep: Date, late: TimeInterval = 0, departed: Bool = false, cancelled: Set<String> = []) -> [RailCall] {
        let stops: [(String, String, TimeInterval)] = [("WWA", "Woolwich Arsenal", 0), ("WWD", "Woolwich Dockyard", 120), ("CTN", "Charlton", 300), ("WCB", "Westcombe Park", 420)]
        return stops.enumerated().map { i, s in
            let sched = dep.addingTimeInterval(s.2)
            let exp = sched.addingTimeInterval(late)
            return RailCall(name: s.1, crs: s.0, platform: i == 0 ? "1" : nil, cancelled: cancelled.contains(s.0) ? true : nil,
                            scheduledArrival: i == 0 ? nil : T.iso(sched), expectedArrival: i == 0 ? nil : T.iso(exp),
                            scheduledDeparture: T.iso(sched), expectedDeparture: T.iso(exp),
                            actualDeparture: departed && i == 0 ? T.iso(exp) : nil)
        }
    }
}

@Suite("TripSession: Murphy's law (plan section 5)")
@MainActor
struct TripMurphyTests {
    // MARK: Delayed · last expected

    @Test func aDroppedEstimateKeepsTheLastOneNeverTheTimetable() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), expected: T.at(12))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10), late: 120))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        #expect(r.now?.phase == .planned, "an unknown walk is not 'at the stop'")
        #expect(r.text == "Southeastern in 12 min · Platform 1")
        #expect(r.now?.vehicle?.run?.vehicle == Rail.rid, "the RID from the board row is the run (R15)")

        r.faults.fault = .dropEtd
        await r.at(T.at(1))
        #expect(r.text == "Delayed · last expected 08:17")
        #expect(r.issue(.delayed)?.severity == .warning)
        #expect(r.now?.vehicle?.departs?.isDelayedNoEstimate == true)
        #expect(r.now?.vehicle?.departs?.lastExpected == T.at(12))
        #expect(!(r.text ?? "").contains("08:15"), "never back to the timetable")
        #expect(r.now?.phase != .boarding, "a late train with no estimate is not 'board now'")
    }

    @Test func aTrainDelayedFromTheStartSaysSoWithNoTime() async throws {
        let r = BrokerRig()
        r.faults.fault = .dropEtd
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), expected: T.at(12))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        #expect(r.text == "Delayed · no estimate yet")
    }

    // MARK: Earlier → Hurry; later

    func busRig(walk: Double? = 240) throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"),
                              T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: walk)])))
        return r
    }

    @Test func theBusComingEarlierSaysHurry() async throws {
        let r = try busRig()
        await r.at(T.t0)
        #expect(r.now?.phase == .planned && r.text == "Leave by 08:08 · Stop 1")
        await r.at(T.at(3.5))
        #expect(r.now?.phase == .walking && r.text == "You'll make the 08:13 · Stop M")
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(6), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(4)))
        await r.at(T.at(4))
        #expect(r.text == "Now 08:11, was 08:13 · Hurry")
        #expect(r.issue(.earlier)?.severity == .warning)
    }

    @Test func aLaterBusSaysNowAndWas() async throws {
        let r = try busRig(walk: nil)
        await r.at(T.t0)
        r.faults.fault = .plus6
        await r.at(T.at(1))
        #expect(r.text == "Now 08:19, was 08:13")
        #expect(r.issue(.later)?.severity == .info)
    }

    // MARK: Ghost

    @Test func aPredictionThatVanishesIsAGhostAndTheNextOneIsShown() async throws {
        let r = try busRig(walk: nil)
        await r.at(T.t0)
        #expect(r.now?.phase == .planned && r.text == "486 in 8 min · Stop M")
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")])
        try r.vehicle("YX61DPF", [VehicleCall]())
        try r.vehicle("YX62ABC", T.busCalls(from: 0, first: T.at(14)))
        await r.at(T.at(7))
        #expect(r.issue(.ghost) == nil, "one empty answer is not a ghost")
        await r.at(T.at(7.5))
        #expect(r.text == "08:13 didn't show · next 08:21")
        #expect(r.issue(.ghost)?.severity == .warning)
        #expect(r.now?.vehicle?.run?.vehicle == "YX62ABC", "the next bus is now the plan")
        #expect(r.now?.phase == .planned)
    }

    @Test func aGhostWithNothingAfterItSaysSoPlainly() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await r.at(T.t0)
        try r.arrivals("S1", [Departure]())
        try r.vehicle("YX61DPF", [VehicleCall]())
        await r.at(T.at(7))
        await r.at(T.at(7.5))
        #expect(r.text == "08:13 didn't show")
        #expect(r.now?.instruction.isComplete == true)
    }

    @Test func aBusThatLeavesWithTheRiderAtTheStopIsBoardedNotAGhost() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"),
                              T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.t0)
        await r.at(T.t0)
        #expect(r.now?.phase == .atStop, "a precise fix at the stop")
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")])
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(10)))
        await r.at(T.at(9))
        #expect(r.now?.phase == .onBoard)
        #expect(r.issue(.ghost) == nil)
        #expect(r.now?.pill?.title.text().hasPrefix("On board · 486 to Stop 5") == true, "R265: the pill now ends with the leg's direction")
    }

    // MARK: Short-working / curtailment against the alighting stop

    @Test func aShortWorkingBeforeYourStopIsAnAlertWithTheNextBus() async throws {
        let r = try busRig(walk: nil)
        await r.at(T.t0)
        r.faults.fault = .shortTurn
        await r.at(T.at(0.5))
        #expect(r.issue(.curtailed) == nil, "one answer is not enough")
        await r.at(T.at(1))
        #expect(r.text == "This bus now ends at Stop 3 · next 486 in 15 min")
        #expect(r.issue(.curtailed)?.severity == .alert)
    }

    @Test func onBoardTheShortWorkingNamesTheNewEnd() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(r.now?.phase == .onBoard && r.text == "Ride to Stop 5 · 4 stops")
        r.faults.fault = .shortTurn
        await r.at(T.at(0.5))
        await r.at(T.at(1))
        #expect(r.text == "This bus now ends at Stop 4")
        #expect(r.now?.progress?.stops.contains { $0.status == .skipped } == true)
    }

    @Test func withNoAlightingStopAShortWorkingIsNeverClaimed() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        await r.at(T.t0)
        r.faults.fault = .shortTurn
        for m in [0.5, 1, 1.5] { await r.at(T.at(m)) }
        #expect(r.issue(.curtailed) == nil && r.issue(.skipsYourStop) == nil)
        #expect(r.now?.phase == .onBoard, "never approaching without an alighting stop")
        #expect(r.text == "On the 486 towards North Greenwich")
        #expect(r.now?.legArrival == nil)
    }

    @Test func aCurtailedTrainEndsBeforeYourStop() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        r.faults.fault = .curtailment
        await r.at(T.t0)
        await r.at(T.at(0.5))
        #expect(r.text == "This train now ends at Woolwich Dockyard")
        #expect(r.issue(.curtailed)?.severity == .alert)
    }

    @Test func aTrainThatNoLongerCallsAtYourStopIsALoudAlert() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10), cancelled: ["CTN"]))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        #expect(r.text == "This train no longer calls at Charlton")
        #expect(r.issue(.skipsYourStop)?.severity == .alert)
    }

    // MARK: Cancelled

    @Test func aCancelledTrainOffersTheNextOnTheSameRoute() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10)), Rail.row(Rail.rid2, scheduled: T.at(25))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        try r.rail(Rail.rid2, Rail.calls(dep: T.at(25)))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        r.faults.fault = .cancel
        await r.at(T.t0)
        #expect(r.text == "The 08:15 is cancelled · next 08:30")
        #expect(r.issue(.cancelled)?.severity == .alert)
        let p = try #require(r.now?.proposal)
        #expect(p.kind == .cancelled && p.message.text() == "Then Southeastern from Woolwich Arsenal · 08:30")
        r.session.send(.acceptProposal)
        #expect(r.now?.vehicle?.run?.vehicle == Rail.rid2)
        #expect(r.issue(.cancelled) == nil && r.now?.proposal == nil)
        await r.at(T.at(1))
        #expect(r.text == "Southeastern in 24 min · Platform 1")
    }

    @Test func aCancelledLastTrainSaysSoWithoutANext() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), status: "Cancelled")])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        #expect(r.text == "The 08:15 is cancelled")
        #expect(r.now?.proposal == nil)
    }

    // MARK: Platform change

    @Test func aPlatformChangeShowsNowAndWas() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        #expect(r.issue(.platformChange) == nil)
        r.faults.fault = .platformChange
        await r.at(T.at(1))
        #expect(r.text == "Now platform 2 (was 1)")
        #expect(r.issue(.platformChange)?.severity == .alert)
        #expect(r.now?.vehicle?.boardingPoint.point == "2" && r.now?.vehicle?.wasPoint == "1")
    }

    @Test func aPlatformHiddenForOnePollIsNotAChange() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "1")])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)).map { var c = $0; c.platform = nil; return c })
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "Platform Unknown")])
        await r.at(T.at(1))
        #expect(r.issue(.platformChange) == nil)
        #expect(r.now?.vehicle?.boardingPoint.point == "1", "the last named platform is kept (R27)")
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "1")])
        await r.at(T.at(2))
        #expect(r.issue(.platformChange) == nil)
    }

    // MARK: No GPS underground

    @Test func underGroundTheTrainIsFollowedWithoutGPS() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        let leg = TripPlanLeg(id: "jub", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "S1", name: "Stop 1"), alight: StopRef(id: "S5", name: "Stop 5"),
                              towards: "Stratford", plannedDeparture: T.t0, run: .tube(line: "jubilee", train: "361"))
        try r.sequence("jubilee", T.busSequence)
        try r.vehicle("361", T.busCalls(from: 2, first: T.at(2)))
        loc.put(51.483, 0.03, at: T.t0)
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(r.issue(.noGPSUnderground) == nil)
        await r.at(T.at(1.5))
        #expect(r.text == "Underground · following the train")
        #expect(r.issue(.noGPSUnderground)?.severity == .info)
        #expect(r.now?.freshness.kind == .live, "the train's data still comes underground")
        loc.put(51.489, 0.03, at: T.at(2))
        await r.at(T.at(2))
        #expect(r.issue(.noGPSUnderground) == nil, "GPS rejoins at the surface")
    }

    @Test func withLocationOffUndergroundIsNotClaimed() async throws {
        let r = BrokerRig(location: FakeLocation(status: .denied))
        try r.sequence("486", T.busSequence)
        try r.vehicle("361", T.busCalls(from: 2, first: T.at(2)))
        let leg = TripPlanLeg(id: "jub", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"), board: StopRef(id: "S1", name: "Stop 1"),
                              alight: StopRef(id: "S5", name: "Stop 5"), plannedDeparture: T.t0, run: .tube(line: "jubilee", train: "361"))
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(3))
        #expect(r.issue(.noGPSUnderground) == nil)
    }

    // MARK: Stale, offline, 502

    @Test func aBroker502KeepsTheLastAnswerWithItsAge() async throws {
        let r = try busRig(walk: nil)
        await r.at(T.t0)
        r.faults.fault = .status502
        await r.at(T.at(1))
        let f = try #require(r.now?.freshness)
        #expect(f.kind == .stale && f.reasonCode == "upstream")
        #expect(f.age(now: T.at(1)) == 60)
        #expect(r.text == "486 in 7 min · Stop M", "the last good answer is kept")
    }

    @Test func offlineSaysSinceWhen() async throws {
        let r = try busRig(walk: nil)
        await r.at(T.t0)
        r.faults.fault = .offline
        await r.at(T.at(2))
        let f = try #require(r.now?.freshness)
        #expect(f.kind == .offline && f.asOf == T.t0)
    }

    /// Review (Change 125): the phone's fix is not the vehicle's position; offline on board says the data's age.
    @Test func offlineOnBoardWithAFixSaysTheDataAge() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        r.faults.fault = .offline
        loc.put(51.487, 0.03, at: T.at(1))
        await r.at(T.at(1))
        #expect(r.now?.freshness.kind == .offline && r.now?.freshness.asOf == T.t0)
        #expect(r.now?.legArrival?.basis == .carried)
    }

    @Test func a502BeforeAnyAnswerIsRefusedNeverEmpty() async throws {
        let r = try busRig(walk: nil)
        r.faults.fault = .status502
        await r.at(T.t0)
        #expect(r.now?.freshness.kind == .refused)
        #expect(r.now?.phase == .planned)
    }

    // MARK: Missed connection (proposal only)

    @Test func aMissedConnectionIsOfferedNeverSwitched() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        // The bus reaches Stop 5 at 08:22; the Jubilee was planned at 08:24 with a 5 min walk.
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(11)))
        let jub = TripPlanLeg(id: "leg-jub", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "NGW", name: "North Greenwich", point: "3", pointKind: .platform),
                              alight: StopRef(id: "WHM", name: "West Ham"), towards: "Stratford",
                              plannedDeparture: T.at(19), plannedArrival: T.at(25), walkSeconds: 300)
        try r.arrivals("NGW", [T.row(line: "Jubilee", mode: .tube, at: T.at(19), destination: "Stratford", vehicle: "361"),
                               T.row(line: "Jubilee", mode: .tube, at: T.at(24), destination: "Stratford", vehicle: "362")])
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil), jub]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        #expect(r.text == "You'll miss the 08:24 · next 08:29 · West Ham 08:35")
        let p = try #require(r.now?.proposal)
        #expect(p.kind == .missedConnection && p.arriveAt == T.at(30))
        #expect(r.session.engine?.plan.legs[1].plannedDeparture == T.at(19), "a proposal, not a switch")

        r.session.send(.madeIt)
        #expect(r.now?.proposal == nil && r.now?.canUndo == true)
        r.session.send(.undo)
        #expect(r.now?.proposal?.kind == .missedConnection, "one-tap undo brings it back")
        r.session.send(.acceptProposal)
        #expect(r.session.engine?.plan.legs[1].plannedDeparture == T.at(24))
        #expect(r.now?.then?.text() == "Then Jubilee from North Greenwich · 08:29")
    }
}
