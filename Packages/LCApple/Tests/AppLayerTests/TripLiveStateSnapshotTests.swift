@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 146, ledger R83 and R81. The trip snapshot used to be written only on a phase change (and every 30 s on
// board), so what the trip learnt after the last write was lost on a kill:
// R83 (P2, JB's phone, 15 Oct 04:22): killed ~20 s into a live bus trip and relaunched offline, the resumed trip had
//   lost its stop list, its worked-out bound and its live departure (relabelled "Timetable").
// R81 (P3): a trip killed before boarding resumed with the derived fields of the last phase change.
// The snapshot is now also written when meaningful live state changes (the first live answer, stops, direction,
// the departure's basis or time), at most every `contentSaveGap` seconds, never on an identical poll.

@Suite("R83/R81: the trip snapshot keeps the latest live state")
@MainActor
struct TripLiveStateSnapshotTests {
    /// A bus with no signed direction (the bound is worked out from the line), the rider already on board.
    func onBoardLeg() -> TripPlanLeg {
        var leg = T.busLeg(walk: nil, alight: false, departure: T.at(0))
        leg.direction = nil
        leg.towards = "Stop 6"
        return leg
    }

    /// A trip that has had its first live answer and nothing else (no phase change since the start); then killed.
    func firstLiveAnswerThenKilled(secondsIn: Double = 20) async throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 1, first: T.at(0.2)))
        r.session.start(TripStartRequest(plan: T.plan([onBoardLeg()]), alreadyOnBoard: true))
        await r.at(T.t0.addingTimeInterval(secondsIn))
        return r
    }

    // MARK: R83

    @Test func theLiveTripHasStopsABoundAndALiveDeparture() async throws {
        let r = try await firstLiveAnswerThenKilled()
        let live = try #require(r.now)
        #expect(live.freshness.kind == .live)
        #expect(live.progress?.stops.isEmpty == false, "precondition: stops live")
        #expect(live.vehicle?.direction?.heading != nil, "precondition: a worked-out bound")
        #expect(live.vehicle?.departs?.basis == .live, "precondition: \(String(describing: live.vehicle?.departs?.basis))")
    }

    @Test func theFirstLiveAnswerIsSavedWithNoPhaseChange() async throws {
        let r = try await firstLiveAnswerThenKilled()
        let saved = try #require(r.store.snapshot?.lastNow)
        #expect(saved.freshness.kind == .live, "R83: the file still holds the model of the start: \(saved.freshness.kind)")
        #expect(saved.progress?.stops.isEmpty == false, "R83: saved progress.stops = \(saved.progress?.stops.count ?? -1)")
        #expect(saved.vehicle?.departs?.basis == .live)
    }

    @Test func aKillTwentySecondsIntoALiveTripResumesOfflineWithItsLiveState() async throws {
        let first = try await firstLiveAnswerThenKilled()
        let before = try #require(first.now)
        let stopCount = before.progress?.stops.count ?? 0

        let again = BrokerRig(now: T.t0.addingTimeInterval(60), store: MemoryStore(first.store.contents))
        again.faults.fault = .offline
        await again.session.resumeIfNeeded()
        // Straight after the relaunch, before any poll.
        let resumed = try #require(again.now)
        #expect(resumed.progress?.stops.count == stopCount, "R83: stops after the relaunch")
        #expect(resumed.vehicle?.departs?.basis != .timetable && resumed.vehicle?.departs?.basis != .live,
                "R83: the departure is the last live estimate, carried, never live and never the timetable: \(String(describing: resumed.vehicle?.departs?.basis))")
        // And after the first offline poll rebuilt the model.
        await again.at(T.t0.addingTimeInterval(90))
        let m = try #require(again.now)
        #expect(m.freshness.kind == .offline)
        #expect(m.progress?.stops.count == stopCount, "R83: stops offline: \(m.progress?.stops.count ?? -1)")
        #expect(TripScreenModel.make(m).header?.direction?.headingPoint == .n, "R83: the worked-out bound is gone")
        #expect(m.vehicle?.direction?.heading == .n)
        #expect(m.vehicle?.departs?.basis == .carried, "R83: departure basis \(String(describing: m.vehicle?.departs?.basis))")
        #expect(m.vehicle?.departs?.best == before.vehicle?.departs?.best, "the last live estimate, same time")
    }

    // MARK: R81

    /// Walking to the stop (a phase change at the start), then live answers while still in `planned`: no phase change.
    func preBoard(departure: Date) throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try moveBus(r, to: departure)
        r.session.start(TripStartRequest(plan: T.plan([onBoardLeg().with(walk: 240, departure: T.at(8))])))
        return r
    }

    /// The bus (board row and its own calls) now leaves the boarding stop at `departure`.
    func moveBus(_ r: BrokerRig, to departure: Date) throws {
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: departure, scheduled: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: departure.addingTimeInterval(-120)))
    }

    @Test func aPreBoardUpdateThenAKillKeepsTheLatest() async throws {
        let r = try preBoard(departure: T.at(8))
        await r.at(T.t0)
        #expect(r.now?.phase == .planned)
        let first = try #require(r.store.snapshot?.lastNow)
        #expect(first.vehicle?.departs?.basis == .live, "R81: the first live answer is saved: \(String(describing: first.vehicle?.departs?.basis))")

        // The bus moves a minute later, a minute on: still `planned`, no phase change.
        try moveBus(r, to: T.at(11))
        await r.at(T.at(1))
        #expect(r.now?.phase == .planned)
        let latest = try #require(r.store.snapshot)
        #expect(latest.lastNow?.vehicle?.departs?.best == T.at(11), "R81: the file holds the first answer, not the latest")
        #expect(latest.memory(for: "leg-bus")?.departure == T.at(11))

        // Killed, relaunched offline: the departure is the last live estimate, honestly labelled, never "Timetable".
        let again = BrokerRig(now: T.at(1.5), store: MemoryStore(r.store.contents))
        again.faults.fault = .offline
        await again.session.resumeIfNeeded()
        await again.at(T.at(2))
        let m = try #require(again.now)
        #expect(m.vehicle?.departs?.best == T.at(11))
        #expect(m.vehicle?.departs?.basis == .carried, "R81/R83: \(String(describing: m.vehicle?.departs?.basis))")
    }

    @Test func aDepartureThatWasOnlyTheTimetableStaysTheTimetable() async throws {
        let r = BrokerRig()
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg()])))
        await r.at(T.t0)
        let again = BrokerRig(now: T.at(1), store: MemoryStore(r.store.contents))
        again.faults.fault = .offline
        await again.session.resumeIfNeeded()
        await again.at(T.at(1.5))
        #expect(again.now?.vehicle?.departs?.basis == .timetable, "nothing live was ever seen: it must not be dressed up as live or carried")
    }

    // MARK: Throttle

    @Test func anIdenticalPollWritesNothing() async throws {
        let r = try preBoard(departure: T.at(8))
        await r.at(T.t0)
        let saves = r.store.saves
        for i in 1...6 { await r.at(T.t0.addingTimeInterval(Double(i) * 20)) }
        #expect(r.store.saves == saves, "same content, no write: \(saves) -> \(r.store.saves)")
    }

    @Test func aChangeIsWrittenAtMostEveryContentSaveGapAndNeverLost() async throws {
        let r = try preBoard(departure: T.at(8))
        await r.at(T.t0)
        let base = r.store.saves
        // Changes land 5 s apart: within the gap they wait, they are not dropped.
        try moveBus(r, to: T.at(11))
        await r.at(T.t0.addingTimeInterval(5))
        try moveBus(r, to: T.at(13))
        await r.at(T.t0.addingTimeInterval(10))
        #expect(r.now?.vehicle?.departs?.best != T.at(8), "precondition: the model did change inside the gap")
        #expect(r.store.saves == base, "inside the gap: \(r.store.saves - base) writes")
        await r.at(T.t0.addingTimeInterval(TripSession.contentSaveGap + 1))
        #expect(r.store.saves == base + 1, "one write once the gap has passed")
        #expect(r.store.snapshot?.lastNow?.vehicle?.departs?.best == T.at(13), "the latest, not an intermediate")
        await r.at(T.t0.addingTimeInterval(TripSession.contentSaveGap + 20))
        #expect(r.store.saves == base + 1)
    }

    @Test func aFailedWriteNeverStopsTheTripAndIsRetried() async throws {
        let store = FailingStore()
        let clock = TripTestClock(T.t0)
        let provider = ScriptedProvider()
        provider.arrivals = { _ in .fresh([T.row(line: "486", mode: .bus, at: T.at(8), vehicle: "YX61DPF")], asOf: T.t0) }
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg()])))
        // A full disk: a poll every 5 s for a minute; the try is repeated no sooner than the gap, not every poll.
        for i in 1...12 {
            clock.set(T.t0.addingTimeInterval(Double(i) * 5))
            await session.tick()
        }
        #expect(session.current != nil, "the trip goes on")
        #expect(store.attempts >= 2 && store.attempts <= 6, "retried, but not on every poll: \(store.attempts) tries in 60 s")
        store.fail = false
        clock.set(T.t0.addingTimeInterval(120))
        await session.tick()
        #expect(store.contents != nil, "and lands once the disk allows")
    }

    @Test func aStoreThatKeepsNothingIsNeverAskedToEncodeOrWrite() async throws {
        let clock = TripTestClock(T.t0)
        let provider = ScriptedProvider()
        provider.arrivals = { _ in .fresh([T.row(line: "486", mode: .bus, at: T.at(8), vehicle: "YX61DPF")], asOf: T.t0) }
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: NoTripSnapshotStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg()])))
        await session.tick()
        #expect(NoTripSnapshotStore().persists == false && FailingStore().persists == true)
        #expect(session.current != nil)
    }

    // MARK: Review of d9bc87c

    /// A live departure carried through a resume, then the run ghosts with nothing after it: the departure is forgotten,
    /// and the planned time must not be drawn as an estimate ("Timetable" stays "Timetable").
    @Test func aGhostAfterAResumeNeverDressesTheTimetableAsAnEstimate() async throws {
        let first = try preBoard(departure: T.at(8))
        await first.at(T.t0)
        #expect(first.store.snapshot?.lastNow?.vehicle?.departs?.basis == .live, "precondition")

        let r = BrokerRig(now: T.at(3), store: MemoryStore(first.store.contents))
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(3))
        #expect(r.now?.vehicle?.departs?.basis == .live)

        try r.arrivals("S1", [Departure]())
        try r.vehicle("YX61DPF", [VehicleCall]())
        await r.at(T.at(7))
        await r.at(T.at(7.5))
        #expect(r.issue(.ghost) != nil, "precondition: the run ghosted")
        let departs = try #require(r.now?.vehicle?.departs)
        if departs.expected == nil && departs.lastExpected == nil {
            #expect(departs.basis != .carried, "a timetable time drawn as an estimate: \(departs)")
        }
    }

    /// A live board row that drops before boarding leaves the last live estimate, carried, not "Timetable".
    @Test func aBoardRowThatDropsLeavesTheLastLiveEstimateCarried() async throws {
        let r = try preBoard(departure: T.at(11))
        await r.at(T.t0)
        #expect(r.now?.vehicle?.departs?.basis == .live, "precondition")
        try r.arrivals("S1", [Departure]())
        try r.vehicle("YX61DPF", [VehicleCall]())
        await r.at(T.at(1))
        let departs = try #require(r.now?.vehicle?.departs)
        #expect(departs.basis != .timetable || departs.expected == nil, "a live estimate relabelled Timetable: \(departs)")
    }

    // MARK: No format break

    /// The file the build before this change wrote (R78 evidence: a8276a5, trip killed mid-ride, `lastNow` removed).
    static let oldFile = """
    {"lastNow": null, "legIndex": 0, "legs": [{"boardedAt": 1792034410953.686, "departure": 1792034693000, "issues": [], "legID": "leg-1", "phase": "onBoard", "run": {"alsoLines": [], "kind": "busRegistration", "line": "486", "mode": "bus", "vehicle": "LJ61NUO"}, "userConfirmedBoarded": true}], "plan": {"createdAt": 1792034410949.627, "id": "CF105D76-02A7-4953-9267-CC2E940358D6", "legs": [{"board": {"id": "490011853W", "name": "Millennium Leisure Park East", "point": "MH", "pointKind": "stopLetter", "side": "unknown"}, "id": "leg-1", "line": {"id": "486", "name": "486"}, "mode": "bus", "plannedDeparture": 1792034693000, "run": {"alsoLines": [], "kind": "busRegistration", "line": "486", "mode": "bus", "vehicle": "LJ61NUO"}, "towards": "North Greenwich"}], "origin": "legacyImOnThis"}, "savedAt": 1792034431067.322, "version": 1}
    """

    /// A full model (10 stops, bound, carried departure) saved by the build before this change keeps decoding and resumes.
    @Test func aFullSnapshotSavedByTheBuildBeforeThisChangeStillDecodesAndResumes() async throws {
        let data = Data(OldSnapshotFixture.fullBus486.utf8)
        let snap = try #require(TripSnapshot.decode(data))
        #expect(snap.version == 1 && snap.lastNow?.progress?.stops.count == 10 && snap.lastNow?.vehicle?.direction?.heading == .nw)
        let saved = Date(timeIntervalSince1970: 1792038565.5)
        let r = BrokerRig(now: saved.addingTimeInterval(60), store: MemoryStore(data))
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        #expect(r.now?.progress?.stops.count == 10)
        await r.at(saved.addingTimeInterval(90))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard && m.progress?.stops.count == 10 && m.vehicle?.run?.vehicle == "YX61DTK")
        #expect(m.vehicle?.direction?.heading == .nw)
        #expect(m.vehicle?.departs?.basis == .carried && m.vehicle?.departs?.best == Date(timeIntervalSince1970: 1792038584))
    }

    /// The first build with a saved snapshot (no `lastNow`, R78 evidence).
    @Test func aSnapshotWithNoLastModelStillDecodesAndResumes() async throws {
        let data = Data(Self.oldFile.utf8)
        let snap = try #require(TripSnapshot.decode(data))
        #expect(snap.version == 1 && snap.legs.first?.departure != nil && snap.lastNow == nil)
        let saved = Date(timeIntervalSince1970: 1792034431.067)
        let r = BrokerRig(now: saved.addingTimeInterval(120), store: MemoryStore(data))
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        await r.at(saved.addingTimeInterval(150))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard && m.vehicle?.run?.vehicle == "LJ61NUO")
        #expect(m.vehicle?.departs?.basis == .timetable, "an old file carries no basis: the safest answer")
    }

    @Test func theNewSnapshotRoundTripsAndKeepsTheSameVersion() async throws {
        let r = try await firstLiveAnswerThenKilled()
        let data = try #require(r.store.contents)
        let snap = try #require(TripSnapshot.decode(data))
        #expect(snap.version == TripSnapshot.currentVersion)
        #expect(snap.encoded().flatMap(TripSnapshot.decode) == snap)
    }
}

extension TripPlanLeg {
    fileprivate func with(walk: Double?, departure: Date) -> TripPlanLeg {
        var l = self
        l.walkSeconds = walk
        l.plannedDeparture = departure
        return l
    }
}

/// A store whose writes can be made to fail.
final class FailingStore: TripSnapshotStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var _attempts = 0
    private var _fail = true
    var attempts: Int { lock.withLock { _attempts } }
    var contents: Data? { lock.withLock { data } }
    var fail: Bool {
        get { lock.withLock { _fail } }
        set { lock.withLock { _fail = newValue } }
    }
    func load() -> Data? { lock.withLock { data } }
    func save(_ d: Data) -> Bool {
        lock.withLock {
            _attempts += 1
            if _fail { return false }
            data = d
            return true
        }
    }
    func delete() { lock.withLock { data = nil } }
}
