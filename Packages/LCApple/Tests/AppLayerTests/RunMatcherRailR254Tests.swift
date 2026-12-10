@testable import Domain
import CoreLocation
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 204 (R254, P1; audit M1-3). R193 was still live in the NEW trip engine (Labs newTrip): `RunMatcher.find`, with
// no run yet (a later leg, or any leg with no RID from a board row), took the first row whose destination CONTAINED the
// planner's "towards" text. TfL called the 09:20 loop service via Woolwich "towards Cannon Street", and on 16 Oct that put
// JB on a westbound Cannon Street train for Charlton → Woolwich Dockyard (the right train: the 09:20 Slade Green loop via
// Woolwich Dockyard, platform 2, labelled Dartford on Charlton's board). The rule now (from #259's author, C): a National
// Rail row is the leg's train only if (1) its calls are known and include the leg's alighting stop (any time), else (2) it
// leaves within ±2 min of the leg's planned departure AND its terminus is placed and does not head away; else refused.
// Never by a destination name.

private enum Loop {
    static let charlton = StopRef(id: "910GCHARLTN", name: "Charlton", pointKind: .platform, latitude: 51.4866, longitude: 0.0314)
    static let dockyard = StopRef(id: "910GWLWCHDY", name: "Woolwich Dockyard", pointKind: .platform, latitude: 51.4911, longitude: 0.0546)
    static let termini: [String: Coordinate] = [
        TripPlan.placeKey("London Cannon Street"): .init(latitude: 51.5113, longitude: -0.0904),
        TripPlan.placeKey("Slade Green"): .init(latitude: 51.4677, longitude: 0.1906),
        TripPlan.placeKey("Dartford"): .init(latitude: 51.4467, longitude: 0.2188),
    ]

    /// TfL's plan: Southeastern "towards London Cannon Street", Charlton → Woolwich Dockyard at 09:20 (T+20).
    static func leg(departs: Double = 20) -> TripPlanLeg {
        TripPlanLeg(id: "leg-2", mode: .nationalRail, line: LineRef(id: "southeastern", name: "Southeastern"), board: charlton,
                    alight: dockyard, towards: "London Cannon Street", plannedDeparture: T.at(departs),
                    plannedArrival: T.at(departs + 3))
    }

    static func row(_ destination: String, at minutes: Double, platform: String, rid: String?) -> Departure {
        T.row(line: "Southeastern", mode: .nationalRail, at: T.at(minutes), platform: platform, destination: destination, service: rid)
    }

    /// Darwin's calls (from the boarding station on).
    static func calls(_ names: [String]) -> [RailCall] {
        names.map { RailCall(name: $0) }
    }

    static let loopCalls = calls(["Charlton", "Woolwich Dockyard", "Woolwich Arsenal", "Plumstead", "Abbey Wood", "Slade Green"])
    static let westCalls = calls(["Charlton", "Westcombe Park", "Maze Hill", "Greenwich", "London Bridge", "London Cannon Street"])

    static func evidence(_ byRID: [String: [RailCall]], termini: [String: Coordinate] = [:], leg: TripPlanLeg = leg())
        -> RunMatcher.RailEvidence {
        RunMatcher.RailEvidence(callsByRID: byRID.compactMapValues { RunMatcher.identityCalls($0, leg: leg) }, termini: termini,
                                servingByRID: byRID.compactMapValues { RunMatcher.servingCalls($0, leg: leg) })
    }
}

/// A provider whose rail calls never answer until the test lets them, as a stuck Darwin lookup might: the poll must return
/// without them. The detached candidate asks are never cancelled, so they stay stuck; a call awaited by a cancelled task (a
/// test past its time limit, e.g. a regression that follows a train by name and awaits its calls) answers, so the test
/// fails instead of hanging the whole run (KA, 20 Oct: the red run hung runner r3 here).
private final class SlowRailProvider: TransitProvider, @unchecked Sendable {
    let arrivals: @Sendable () -> FetchResult<[Departure]>
    let answer: FetchResult<[RailCall]>
    private let lock = NSLock()
    private var _asked = 0
    private var parked: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var cancelled: Set<UUID> = []
    private var released = false
    var asked: Int { lock.withLock { _asked } }
    var waiting: Int { lock.withLock { parked.count } }
    init(answer: FetchResult<[RailCall]>, arrivals: @escaping @Sendable () -> FetchResult<[Departure]>) {
        self.answer = answer
        self.arrivals = arrivals
    }
    /// Lets every parked call answer (late), and any later one at once.
    func release() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            released = true
            defer { parked = [:] }
            return Array(parked.values)
        }
        for c in all { c.resume() }
    }
    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { arrivals() }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> {
        lock.withLock { _asked += 1 }
        let token = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let now = lock.withLock { () -> Bool in
                    if released || cancelled.contains(token) { return true }
                    parked[token] = c
                    return false
                }
                if now { c.resume() }
            }
        } onCancel: {
            let c = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                cancelled.insert(token)
                return parked.removeValue(forKey: token)
            }
            c?.resume()
        }
        return answer
    }
}

@Suite("RunMatcher: a National Rail row is the leg's train by where it calls or its time, never by a name (R254, Change 204)")
@MainActor
struct RunMatcherRailR254Tests {
    // MARK: (a) The field case

    @Test func theFieldCaseTakesThe0920LoopViaWoolwichDockyardNeverThe0902() {
        let west = Loop.row("London Cannon Street", at: 2, platform: "1", rid: "WEST")   // 09:02, London-bound
        let loop = Loop.row("Dartford", at: 20, platform: "2", rid: "LOOP")              // 09:20, via Woolwich Dockyard
        let ev = Loop.evidence(["WEST": Loop.westCalls, "LOOP": Loop.loopCalls])
        let found = RunMatcher.find([west, loop], leg: Loop.leg(), run: nil, near: nil, notBefore: T.t0, rail: ev)
        #expect(found?.serviceId == "LOOP" && found?.platform == "2",
                "took \(String(describing: found?.serviceId)) to \(String(describing: found?.destination))")
    }

    @Test func theLoopTrainLabelledCannonStreetIsMatchedByWhereItCalls() {
        // D, 09:12: the loop train itself shown as "London Cannon Street" (09:21) beside a westbound one (09:19:30).
        let west = Loop.row("London Cannon Street", at: 19.5, platform: "1", rid: "WEST")
        let loop = Loop.row("London Cannon Street", at: 21, platform: "1", rid: "LOOP")
        let ev = Loop.evidence(["WEST": Loop.westCalls, "LOOP": Loop.loopCalls])
        #expect(RunMatcher.find([west, loop], leg: Loop.leg(), run: nil, near: nil, notBefore: T.t0, rail: ev)?.serviceId == "LOOP")
    }

    @Test func callsUnknownTheTrainAtThePlannedTimeWhoseEndDoesNotHeadAwayIsTaken() {
        let west = Loop.row("London Cannon Street", at: 2, platform: "1", rid: "WEST")
        let loop = Loop.row("Slade Green", at: 20.5, platform: "2", rid: "LOOP")
        let ev = Loop.evidence([:], termini: Loop.termini)
        #expect(RunMatcher.find([west, loop], leg: Loop.leg(), run: nil, near: nil, notBefore: T.t0, rail: ev)?.serviceId == "LOOP")
    }

    @Test func theNewEngineFindsTheLoopTrainThroughItsOwnDarwinCalls() async {
        // End to end through TripSession: the board lists the 09:02 Cannon Street first; the engine asks Darwin where the
        // listed trains call and takes the one that calls at Woolwich Dockyard.
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            .fresh([Loop.row("London Cannon Street", at: 2, platform: "1", rid: "WEST"),
                    Loop.row("Dartford", at: 20, platform: "2", rid: "LOOP")], asOf: clock.now)
        }
        rig.provider.rail = { rid in
            switch rid {
            case "LOOP": .fresh(Loop.loopCalls, asOf: clock.now)
            case "WEST": .fresh(Loop.westCalls, asOf: clock.now)
            default: .refused(Reason("notFound"))
            }
        }
        rig.session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        let run = rig.session.current?.vehicle?.run
        #expect(run?.vehicle == "LOOP", "the trip followed \(String(describing: run?.vehicle))")
        #expect(rig.session.current?.vehicle?.run?.vehicle != "WEST")
    }

    @Test func theNewEngineWithNoCallsAndNoTerminiFollowsNoTrainRatherThanTheWrongOne() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            .fresh([Loop.row("London Cannon Street", at: 2, platform: "1", rid: "WEST"),
                    Loop.row("London Cannon Street", at: 20, platform: "1", rid: "WEST2")], asOf: clock.now)
        }
        rig.provider.rail = { _ in .refused(Reason("notFound")) }
        rig.session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        #expect(rig.session.current?.vehicle?.run?.vehicle == nil,
                "a train was taken by its name: \(String(describing: rig.session.current?.vehicle?.run?.vehicle))")
    }

    @Test func theListedTrainsCallsAreAskedAtMostThreeAPollAndARefusedOneNotAgainForAMinute() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            .fresh((1...6).map { Loop.row("London Cannon Street", at: Double(10 + $0 * 3), platform: "1", rid: "R\($0)") }, asOf: clock.now)
        }
        rig.provider.rail = { _ in .refused(Reason("notFound")) }
        rig.session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        func asked() -> [String] { rig.provider.log.filter { $0.hasPrefix("rail:") } }
        await rig.at(T.t0)
        #expect(asked().count == 3, "\(asked())")
        await rig.at(T.at(0.25))
        #expect(asked().count == 6 && Set(asked()).count == 6, "the other three, once each: \(asked())")
        await rig.at(T.at(0.5))
        #expect(asked().count == 6, "a refused train asked again within a minute: \(asked())")
        await rig.at(T.at(1.25))
        #expect(asked().count == 9, "asked again after a minute, three at a time: \(asked())")
        #expect(rig.session.current?.vehicle?.run?.vehicle == nil)
    }

    @Test(.timeLimit(.minutes(1))) func aSlowCallsAnswerNeverHoldsThePollPastTheCapAndIsDropped() async {
        // Each listed train's calls may take the app's 15 s timeout; asked one after another that was a ~45 s poll.
        //
        // Fix for FLK-flaky-timing (jobs 2-20261027-132232, 2-20261027-132234, 134-141 s): the GCD deadline calls
        // c.resume() which enqueues on the main-actor queue; under 4-lane load the queue was 130+ s deep. The
        // immediate scheduler fires the deadline inside withCheckedContinuation — the continuation is enqueued
        // before any other main-actor work, so the poll completes without wall-clock dependency. Red scenario:
        // replacing `{ item, _ in item.perform() }` with the GCD scheduler and railCallsWait: .seconds(1)
        // causes the poll to take 134-141 s under load, exceeding the 1-minute test limit.
        let clock = TripTestClock(T.t0)
        let provider = SlowRailProvider(answer: .fresh(Loop.loopCalls, asOf: T.t0)) {
            .fresh([Loop.row("Dartford", at: 20, platform: "2", rid: "LOOP"),
                    Loop.row("London Cannon Street", at: 21, platform: "1", rid: "WEST"),
                    Loop.row("Dartford", at: 26, platform: "2", rid: "LOOP2")], asOf: T.t0)
        }
        // Immediate scheduler: fires the deadline synchronously inside withCheckedContinuation, no wall-clock wait.
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(),
                                  autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: ImmediateDeadlines())
        session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        await session.tick()
        // The deadline fires before the detached tasks start: all three rids are recorded as refused("timeout").
        // Deterministic regardless of scheduler load — no wall-clock bound.
        #expect(provider.asked <= 3, "cap exceeded: more than 3 trains asked")
        #expect(session.current != nil, "the poll published")
        #expect(session.current?.vehicle?.run?.vehicle == nil, "a late answer was used as a run")
        // The timed-out trains are tracked as asked: the next poll does not wait for them again.
        var next = TripObservation(now: T.at(0.25))
        next.boardArrivals = provider.arrivals()
        #expect(session.engine?.railCandidateAsks(next).isEmpty == true, "a timed-out train is re-asked within a minute")
        clock.set(T.at(0.25))
        await session.tick()
        #expect(session.current != nil)
        provider.release()
    }

    @Test(.timeLimit(.minutes(1))) func callsThatNeverAnswerAreTimedOutNotAwaited() async {
        let provider = SlowRailProvider(answer: .fresh(Loop.loopCalls, asOf: T.t0)) { .fresh([], asOf: T.t0) }
        let asks = ["A", "B"].map { RailCandidateAsk(rid: $0, upcoming: ["Charlton"]) }
        let got = await TripSession.railCalls(asks, provider: provider, wait: .milliseconds(200), scheduler: GCDDeadlineScheduler(qos: .userInitiated))
        #expect(got["A"]?.value == nil && got["B"]?.value == nil, "late answers used")
        #expect(Set(got.keys) == ["A", "B"], "every ask is answered, the stuck ones as refused")
        provider.release()
    }

    @Test func callsAskedTogetherAllLand() async {
        let provider = ScriptedProvider()
        provider.rail = { rid in rid == "LOOP" ? .fresh(Loop.loopCalls, asOf: T.t0) : .refused(Reason("notFound")) }
        let asks = ["LOOP", "WEST", "X"].map { RailCandidateAsk(rid: $0, upcoming: ["Charlton", "Woolwich Dockyard"]) }
        let got = await TripSession.railCalls(asks, provider: provider, wait: .seconds(5), scheduler: GCDDeadlineScheduler(qos: .userInitiated))
        #expect(Set(got.keys) == ["LOOP", "WEST", "X"])
        #expect(got["LOOP"]?.value?.count == Loop.loopCalls.count)
        #expect(await TripSession.railCalls([], provider: provider, wait: .seconds(5), scheduler: GCDDeadlineScheduler(qos: .userInitiated)).isEmpty)
    }

    // MARK: Review 1 B1: the missed-connection offer for a National Rail next leg

    /// The bus reaches Stop 5 at 08:22; the train from Charlton was planned at 08:24 with a 5 min walk (ready 08:27). The
    /// board lists the 08:28 London-bound Cannon Street (not calling at Woolwich Dockyard) and the 08:31 loop (Dartford).
    private func connectionRig(rail: @escaping @Sendable (String) -> FetchResult<[RailCall]>) -> Rig {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(T.busCalls(from: 2, first: T.at(11)), asOf: clock.now) }
        rig.provider.arrivals = { id in
            id == Loop.charlton.id
                ? .fresh([Loop.row("London Cannon Street", at: 23, platform: "1", rid: "WEST"),
                          Loop.row("Dartford", at: 26, platform: "2", rid: "LOOP")], asOf: clock.now)
                : .refused(Reason("unscripted"))
        }
        rig.provider.rail = rail
        var train = Loop.leg(departs: 19)
        train.walkSeconds = 300
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil), train]), alreadyOnBoard: true))
        return rig
    }

    @Test func aMissedConnectionNeverOffersANationalRailTrainByItsName() async {
        let rig = connectionRig { _ in .refused(Reason("notFound")) }
        for m in [0.0, 0.5, 1, 1.5] { await rig.at(T.at(m)) }
        #expect(rig.session.current?.proposal == nil, "offered \(String(describing: rig.text))")
        #expect(!(rig.text ?? "").contains("08:28"), "the London-bound train offered as the connection: \(String(describing: rig.text))")
    }

    @Test func aMissedConnectionOffersTheTrainThatCallsAtTheStop() async {
        let rig = connectionRig { rid in
            switch rid {
            case "LOOP": .fresh(Loop.loopCalls, asOf: T.t0)
            case "WEST": .fresh(Loop.westCalls, asOf: T.t0)
            default: .refused(Reason("notFound"))
            }
        }
        for m in [0.0, 0.5, 1, 1.5] { await rig.at(T.at(m)) }
        #expect(rig.session.current?.proposal?.kind == .missedConnection, "\(String(describing: rig.text))")
        #expect((rig.text ?? "").contains("next 08:31"), "\(String(describing: rig.text))")
    }

    // MARK: Review 1 B2: a ghost or a missed train never switches to a train by its name

    /// `live.alternatives` is what a ghost and a missed train switch to with no tap (`ghost()`, `missed()`) and what the
    /// cancelled and "Did you get on?" proposals offer; a cancelled loop train shows it.
    @Test func aCancelledLoopTrainNeverOffersACannonStreetTrainThatDoesNotCallThere() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            let loop = T.row(line: "Southeastern", mode: .nationalRail, at: T.at(20), platform: "2", destination: "Dartford",
                             service: "LOOP", status: "Cancelled")
            return .fresh([loop, Loop.row("London Cannon Street", at: 32, platform: "1", rid: "C32"),
                           Loop.row("Dartford", at: 50, platform: "2", rid: "L50")], asOf: clock.now)
        }
        rig.provider.rail = { rid in
            switch rid {
            case "LOOP", "L50": .fresh(Loop.loopCalls, asOf: clock.now)
            default: .refused(Reason("notFound"))
            }
        }
        rig.session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        await rig.at(T.t0)
        await rig.at(T.at(0.5))
        #expect(rig.session.current?.vehicle?.run?.vehicle == "LOOP")
        let text = rig.text ?? ""
        #expect(!text.contains("08:37"), "the London-bound 08:37 offered after the cancelled loop: \(text)")
        #expect(text.contains("next 08:55"), "the next train that calls at Woolwich Dockyard: \(text)")
        rig.session.send(.acceptProposal)
        #expect(rig.session.current?.vehicle?.run?.vehicle == "L50")
    }

    @Test func alternativesNeedPositiveEvidence() {
        let c32 = Loop.row("London Cannon Street", at: 32, platform: "1", rid: "C32")
        let l50 = Loop.row("Dartford", at: 50, platform: "2", rid: "L50")
        #expect(RunMatcher.alternatives([c32, l50], leg: Loop.leg(), run: .rail(rid: "LOOP"), after: T.at(20), rail: Loop.evidence([:])).isEmpty,
                "no evidence: no alternative (the run is forgotten and found again by its calls)")
        let ev = Loop.evidence(["L50": Loop.loopCalls])
        #expect(RunMatcher.alternatives([c32, l50], leg: Loop.leg(), run: .rail(rid: "LOOP"), after: T.at(20), rail: ev).map(\.serviceId) == ["L50"])
        // S1: a next train whose call at the rider's stop is cancelled is no alternative.
        var cancelled = Loop.loopCalls
        cancelled[1].cancelled = true
        let evc = Loop.evidence(["L50": cancelled])
        #expect(RunMatcher.alternatives([l50], leg: Loop.leg(), run: .rail(rid: "LOOP"), after: T.at(20), rail: evc).isEmpty)
    }

    // MARK: (b) A later leg with no RID and unknown calls

    @Test func aLaterLegWithNoRIDAndUnknownCallsRefusesRatherThanMatchByName() {
        // Rows with no RID: no calls can ever be known. The name "London Cannon Street" says nothing about the way it runs.
        let atPlanned = Loop.row("London Cannon Street", at: 20, platform: "1", rid: nil)
        #expect(RunMatcher.find([atPlanned], leg: Loop.leg(), run: nil, near: nil, notBefore: T.t0, rail: Loop.evidence([:])) == nil,
                "end not placed: refused, never taken by its name")
        let ev = Loop.evidence([:], termini: Loop.termini)
        #expect(RunMatcher.find([Loop.row("London Cannon Street", at: 21, platform: "1", rid: nil)], leg: Loop.leg(), run: nil,
                                near: nil, notBefore: T.t0, rail: ev) == nil, "inside the window but heading away")
        #expect(RunMatcher.find([Loop.row("Slade Green", at: 24, platform: "2", rid: nil)], leg: Loop.leg(), run: nil,
                                near: nil, notBefore: T.t0, rail: ev) == nil, "the right way but 4 min off the plan")
        #expect(RunMatcher.find([Loop.row("Slade Green", at: 21.5, platform: "2", rid: nil)], leg: Loop.leg(), run: nil,
                                near: nil, notBefore: T.t0, rail: ev) != nil, "the right way, inside ±2 min")
    }

    @Test func aStalePlanStillMatchesATrainWhoseKnownCallsIncludeTheStopButNeverByName() {
        // The plan's 08:00 has long gone (a saved route, not re-planned); it is 09:00.
        let leg = Loop.leg(departs: -60)
        let west = Loop.row("London Cannon Street", at: 2, platform: "1", rid: "WEST")
        let loop = Loop.row("Dartford", at: 20, platform: "2", rid: "LOOP")
        let known = Loop.evidence(["WEST": Loop.westCalls, "LOOP": Loop.loopCalls], termini: Loop.termini, leg: leg)
        #expect(RunMatcher.find([west, loop], leg: leg, run: nil, near: nil, notBefore: T.t0, rail: known)?.serviceId == "LOOP")
        let unknown = Loop.evidence([:], termini: Loop.termini, leg: leg)
        #expect(RunMatcher.find([west, loop], leg: leg, run: nil, near: nil, notBefore: T.t0, rail: unknown) == nil,
                "calls unknown and nowhere near the plan's time: refused")
    }

    @Test func afterALateFirstLegALaterTrainIsTakenOnlyByItsKnownCalls() {
        // The handover's `reachable`: the rider can be on the platform at 09:30, ten minutes after the planned 09:20.
        let ready = T.at(30)
        let loop = Loop.row("London Cannon Street", at: 35, platform: "1", rid: "LOOP")
        let unknown = Loop.evidence([:], termini: Loop.termini)
        #expect(RunMatcher.find([loop], leg: Loop.leg(), run: nil, near: nil, notBefore: ready, rail: unknown) == nil,
                "calls unknown, 15 min off the plan: refused (honest), never taken by its name")
        let known = Loop.evidence(["LOOP": Loop.loopCalls])
        #expect(RunMatcher.find([loop], leg: Loop.leg(), run: nil, near: nil, notBefore: ready, rail: known)?.serviceId == "LOOP")
    }

    @Test func aLegWithoutCoordinatesNeverReadsAPlacedEndAsTheRightWay() {
        var leg = Loop.leg()
        leg.board.latitude = nil
        leg.board.longitude = nil
        let slade = Loop.row("Slade Green", at: 20, platform: "2", rid: nil)
        let ev = Loop.evidence([:], termini: Loop.termini, leg: leg)
        #expect(RunMatcher.headsTheLegsWay(slade, leg: leg, rail: ev) == nil)
        #expect(RunMatcher.find([slade], leg: leg, run: nil, near: nil, notBefore: T.t0, rail: ev) == nil)
    }

    @Test func aKeyedRunIsStillFoundByItsRIDWhateverItsCalls() {
        // The keyed path stays RID-only: evidence never empties it.
        let loop = Loop.row("Dartford", at: 21, platform: "2", rid: "LOOP")
        let ev = Loop.evidence(["LOOP": Loop.westCalls])
        #expect(RunMatcher.find([loop], leg: Loop.leg(), run: .rail(rid: "LOOP"), near: T.at(20), notBefore: T.t0, rail: ev)?.serviceId == "LOOP")
    }

    /// Review of #403, finding 1: a ghost, a missed train and a gone departure switch to `live.alternatives.first` with no
    /// tap, and the switched-to run is then keyed by its RID (its calls never checked again). Lewisham → Eltham: BEXLEY
    /// (via Eltham) is the run and ghosts; the Sidcup-line Dartford (via New Eltham, never calls at Eltham) is next, its
    /// calls never asked, and Dartford is placed east of Lewisham, the leg's way. Direction alone is no evidence: no
    /// alternative, so the run is forgotten and the next train is found again by its calls.
    @Test func aGhostedRunNeverSwitchesToATrainWhoseCallsAreUnknownOnDirectionAlone() {
        let leg = TripPlanLeg(id: "leg-3", mode: .nationalRail, line: LineRef(id: "southeastern", name: "Southeastern"),
                              board: StopRef(id: "910GLEWISHM", name: "Lewisham", latitude: 51.4657, longitude: -0.0142),
                              alight: StopRef(id: "910GELTHAM", name: "Eltham", latitude: 51.4556, longitude: 0.0525),
                              towards: "Dartford", plannedDeparture: T.at(20), plannedArrival: T.at(32))
        let sidcup = Loop.row("Dartford", at: 26, platform: "4", rid: "SIDCUP")
        let ev = Loop.evidence([:], termini: Loop.termini, leg: leg)
        #expect(RunMatcher.headsTheLegsWay(sidcup, leg: leg, rail: ev) == true, "the fixture: Dartford is placed the leg's way")
        #expect(!RunMatcher.isRailAlternative(sidcup, leg: leg, rail: ev), "a train with unknown calls taken on its direction alone")
        #expect(RunMatcher.alternatives([sidcup], leg: leg, run: .rail(rid: "BEXLEY"), after: T.at(21), rail: ev).isEmpty,
                "the ghosted run would switch, with no tap, to a train never known to call at Eltham")
        // The loop leg too: Slade Green placed the leg's way, calls unknown.
        let l50 = Loop.row("Slade Green", at: 50, platform: "2", rid: "L50")
        #expect(RunMatcher.alternatives([l50], leg: Loop.leg(), run: .rail(rid: "LOOP"), after: T.at(20),
                                        rail: Loop.evidence([:], termini: Loop.termini)).isEmpty)
        // Known calls that include the stop still make it an alternative, termini or not.
        let evKnown = Loop.evidence(["L50": Loop.loopCalls], termini: Loop.termini)
        #expect(RunMatcher.alternatives([l50], leg: Loop.leg(), run: .rail(rid: "LOOP"), after: T.at(20), rail: evKnown)
            .map(\.serviceId) == ["L50"])
    }

    /// Review of #403, finding 1 (c): once the run is keyed by its RID, before boarding, the engine asks where the trains
    /// listed after it call, so a ghost, a missed or a gone train has a next one known to call at the stop.
    @Test func withAKeyedRunTheTrainsAfterItAreAskedWhereTheyCall() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in
            .fresh([Loop.row("London Cannon Street", at: 2, platform: "1", rid: "W02"),
                    Loop.row("Dartford", at: 20, platform: "2", rid: "LOOP"),
                    Loop.row("London Cannon Street", at: 21, platform: "1", rid: "W21"),
                    Loop.row("London Cannon Street", at: 22, platform: "1", rid: "W22"),
                    Loop.row("Dartford", at: 40, platform: "2", rid: "L40"),
                    Loop.row("Dartford", at: 50, platform: "2", rid: "L50")], asOf: clock.now)
        }
        rig.provider.rail = { rid in
            switch rid {
            case "LOOP", "L40", "L50": .fresh(Loop.loopCalls, asOf: clock.now)
            default: .fresh(Loop.westCalls, asOf: clock.now)
            }
        }
        rig.session.start(TripStartRequest(plan: T.plan([Loop.leg()])))
        await rig.at(T.t0)
        await rig.at(T.at(0.25))
        await rig.at(T.at(0.5))
        #expect(rig.session.current?.vehicle?.run?.vehicle == "LOOP")
        let asked = Set(rig.provider.log.filter { $0.hasPrefix("rail:") })
        #expect(asked.isSuperset(of: ["rail:L40", "rail:L50"]), "the trains after the keyed run were never asked: \(asked)")
        #expect(!asked.contains("rail:W02"), "a train before the run asked once it was keyed: \(asked)")
        let ev = rig.session.engine?.railEvidence ?? RunMatcher.RailEvidence()
        #expect(RunMatcher.isRailAlternative(Loop.row("Dartford", at: 40, platform: "2", rid: "L40"), leg: Loop.leg(), rail: ev))
    }

    @Test func alternativesNeverOfferATrainKnownNotToCallAtTheStop() {
        let west = Loop.row("London Cannon Street", at: 25, platform: "1", rid: "WEST")
        let ev = Loop.evidence(["WEST": Loop.westCalls])
        #expect(RunMatcher.alternatives([west], leg: Loop.leg(), run: nil, after: T.at(20), rail: ev).isEmpty,
                "a London-bound train offered as the next one to Woolwich Dockyard")
    }

    // MARK: (c) Near-namesakes and a missing boarding station

    @Test func newElthamIsNotElthamAndADartfordNameDecidesNothing() {
        // Lewisham → Eltham "towards Dartford": the Sidcup-line Dartford (via New Eltham) leaves first; the Bexleyheath-line
        // Dartford (via Eltham) is the rider's.
        let leg = TripPlanLeg(id: "leg-3", mode: .nationalRail, line: LineRef(id: "southeastern", name: "Southeastern"),
                              board: StopRef(id: "910GLEWISHM", name: "Lewisham", latitude: 51.4657, longitude: -0.0142),
                              alight: StopRef(id: "910GELTHAM", name: "Eltham", latitude: 51.4556, longitude: 0.0525),
                              towards: "Dartford", plannedDeparture: T.at(20), plannedArrival: T.at(32))
        let sidcup = Loop.row("Dartford", at: 18, platform: "4", rid: "SIDCUP")
        let bexley = Loop.row("Dartford", at: 21, platform: "3", rid: "BEXLEY")
        let ev = Loop.evidence(["SIDCUP": Loop.calls(["Lewisham", "Hither Green", "Lee", "Mottingham", "New Eltham", "Sidcup", "Dartford"]),
                                "BEXLEY": Loop.calls(["Lewisham", "Blackheath", "Kidbrooke", "Eltham", "Falconwood", "Dartford"])],
                               leg: leg)
        #expect(RunMatcher.find([sidcup, bexley], leg: leg, run: nil, near: nil, notBefore: T.t0, rail: ev)?.serviceId == "BEXLEY")
        let onlySidcup = Loop.evidence(["SIDCUP": Loop.calls(["Lewisham", "New Eltham", "Dartford"])], leg: leg)
        #expect(RunMatcher.find([sidcup], leg: leg, run: nil, near: nil, notBefore: T.t0, rail: onlySidcup) == nil,
                "New Eltham taken for Eltham")
    }

    @Test func callsWithoutTheBoardingStationAreUnknownNotAMatch() {
        // An answer that starts past Charlton (the stops it has already called at are not "after" the rider's station).
        #expect(RunMatcher.identityCalls(Loop.calls(["Woolwich Dockyard", "Woolwich Arsenal"]), leg: Loop.leg()) == nil)
        let loop = Loop.row("London Cannon Street", at: 30, platform: "1", rid: "LOOP")
        let ev = Loop.evidence(["LOOP": Loop.calls(["Woolwich Dockyard", "Woolwich Arsenal"])])
        #expect(RunMatcher.find([loop], leg: Loop.leg(), run: nil, near: nil, notBefore: T.t0, rail: ev) == nil)
    }

    @Test func aCallCancelledAtTheStopStillNamesThePlannedTrain() {
        // Identity keeps a cancelled call (the rider is warned the train no longer calls there, never handed another).
        var calls = Loop.loopCalls
        calls[1].cancelled = true
        #expect(RunMatcher.identityCalls(calls, leg: Loop.leg()).map { TripPlan.calls($0, at: "Woolwich Dockyard") } == true)
    }

    // MARK: (d) Bus legs are untouched

    @Test func aBusLegStillMatchesByItsDestination() {
        var bus = T.busLeg()
        bus.towards = "North Greenwich"
        let rows = [T.row(line: "486", mode: .bus, at: T.at(4), platform: "M", destination: "Bexleyheath", vehicle: "YX1"),
                    T.row(line: "486", mode: .bus, at: T.at(6), platform: "M", destination: "North Greenwich", vehicle: "YX2")]
        let ev = Loop.evidence(["YX1": Loop.loopCalls], termini: Loop.termini)
        let found = RunMatcher.find(rows, leg: bus, run: nil, near: nil, notBefore: T.t0, rail: ev)
        #expect(found?.vehicleId == "YX2")
        #expect(found?.vehicleId == RunMatcher.find(rows, leg: bus, run: nil, near: nil, notBefore: T.t0)?.vehicleId, "evidence changed a bus match")
    }
}

/// Fires the deadline at once, inside `schedule` (FLK-flaky-timing: no wall-clock wait; was `{ item, _ in item.perform() }`).
struct ImmediateDeadlines: DeadlineScheduler {
    func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle {
        fire()
        return DeadlineHandle {}
    }
}
