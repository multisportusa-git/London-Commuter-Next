@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// D8 (J1 K11, 20 Oct): a cold relaunch with no network said "Offline · nothing loaded yet / Can't plan this trip right
// now": the last good Commute answer lived only in memory. JB's robustness rule: keep the last good answer with its age.
// The store now keeps the last good plan and board on disk; a new store (the app launched again) shows them with their
// time, never as live, only for the same trip, and asks again at once.

/// A disk whose writes always fail (full, or locked before the first unlock).
private final class D8RefusingDisk: TripSnapshotStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _saves = 0
    var saves: Int { lock.withLock { _saves } }
    func load() -> Data? { nil }
    func save(_ data: Data) -> Bool { lock.withLock { _saves += 1 }; return false }
    func delete() {}
}

@MainActor
private func d8Store(_ provider: CommuteFakeProvider, _ box: C237Saved, clock: C237Clock, disk: any TripSnapshotStoring,
                     modes: String? = nil) -> CommuteTabStore {
    let inputs = CommuteStoreInputs(saved: { box.saved }, directionFix: { box.fix }, modes: { modes }, isLocked: { box.locked })
    return CommuteTabStore(provider: provider, inputs: inputs, now: { clock.now }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800), qaPlanFailures: 0,
                           planMemory: CommutePlanMemory(store: disk))
}

private func d8Good(now: Date) -> CommuteFakeProvider {
    CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: now)], asOf: now) },
                        arrivals: { id in id == C237.busStop.id ? .fresh(C237.busBoard(now: now), asOf: now) : .refused(Reason("notFound")) })
}

private func d8Offline() -> CommuteFakeProvider {
    CommuteFakeProvider(journey: { _ in .offline(lastGood: nil, since: nil) }, arrivals: { _ in .offline(lastGood: nil, since: nil) })
}

@Suite("Commute keeps the last good answer across a launch (D8)", .timeLimit(.minutes(10)))
@MainActor
struct CommuteColdStartD8Tests {
    let now = C237.london("08:00")

    /// The app plans once with the network, then is killed; the disk is what survives.
    private func planThenKill(_ box: C237Saved, clock: C237Clock) async -> MemoryStore {
        let disk = MemoryStore()
        let first = d8Store(d8Good(now: now), box, clock: clock, disk: disk)
        await first.refresh()
        #expect(first.screen.planFreshness.kind == .live)
        #expect(first.screen.route != nil)
        return disk
    }

    @Test func aColdStartOfflineShowsTheLastGoodPlanWithItsAge() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        // Ten minutes later, underground, the app is launched again.
        clock.advance(10 * 60)
        let cold = d8Store(d8Offline(), box, clock: clock, disk: disk)
        await cold.refresh()
        #expect(cold.screen.route != nil, "the last good route is kept across the launch")
        #expect(cold.screen.planFreshness.kind == .offline)
        #expect(cold.screen.planFreshness.asOf == now, "said with when it was planned")
        #expect(cold.model.planLine(now: clock.now) != nil, "the plan's age is shown")
        if case .cannotPlan = cold.model.hero { Issue.record("the hero says it can't plan over a kept plan: \(cold.model.hero)") }
    }

    @Test func aColdStartOfflineShowsTheLastBoardWithItsTimeNeverNothingLoaded() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(10 * 60)
        let cold = d8Store(d8Offline(), box, clock: clock, disk: disk)
        await cold.refresh()
        #expect(cold.screen.phase == .offline(lastGoodAt: now))
        #expect(cold.model.stateLine(now: clock.now) == Phrase(.stateOffline, text: ["time": BoardFormat.clock(now)]))
        #expect(cold.model.stateLine(now: clock.now) != Phrase(.stateOfflineNoData))
    }

    @Test func aRestoredPlanIsAskedAgainAtOnceAndNeverShownLive() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        // Five minutes later: younger than the 15 min a held plan stays live, but it was planned before the launch.
        clock.advance(5 * 60)
        let provider = d8Good(now: now)
        provider.setJourney { _ in .refused(Reason("upstream", detail: "HTTP 502")) }
        let cold = d8Store(provider, box, clock: clock, disk: disk)
        await cold.refresh()
        #expect(provider.journeys.count == 1, "a cold start asks the planner again")
        #expect(cold.screen.route != nil, "the kept plan stays while the planner fails")
        #expect(cold.screen.planFreshness.kind == .stale)
        #expect(cold.screen.planFreshness.kind != .live)
    }

    @Test func aColdStartWithTheNetworkReplacesTheKeptAnswer() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(5 * 60)
        let fresh = C237Clock(clock.now)
        let provider = d8Good(now: fresh.now)
        let cold = d8Store(provider, box, clock: fresh, disk: disk)
        await cold.refresh()
        #expect(provider.journeys.count == 1)
        #expect(cold.screen.planFreshness.kind == .live)
        #expect(cold.screen.planFreshness.asOf == fresh.now)
        #expect(cold.screen.phase == .live)
    }

    @Test func aPlanForAnotherTripIsNeverRestored() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(10 * 60)
        // The rider flipped to going home: the morning's plan and its stop's board are not this trip's.
        box.saved.manual = CommuteSaved.Manual(direction: .toHome, setAt: clock.now)
        let cold = d8Store(d8Offline(), box, clock: clock, disk: disk)
        await cold.refresh()
        #expect(cold.screen.direction == .toHome)
        #expect(cold.screen.route == nil)
        #expect(cold.model.stateLine(now: clock.now) == Phrase(.stateOfflineNoData))
    }

    @Test func theDiskIsWrittenOnAnAnswerAndTheBoardAtMostEvery30Seconds() async {
        let clock = C237Clock(now)
        let disk = MemoryStore()
        let store = d8Store(d8Good(now: now), C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock, disk: disk)
        await store.refresh()
        #expect(disk.saves == 1, "one write per cycle, plan and board together")
        clock.advance(8)
        await store.refresh()
        #expect(disk.saves == 1, "a poll 8 s later does not write again")
        clock.advance(30)
        await store.refresh()
        #expect(disk.saves == 2)
    }

    @Test func aKeptPlanIsOnScreenBeforeThePlannerAnswers() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(10 * 60)
        // A weak signal: the planner has not answered (nor timed out) yet, so no cycle has finished.
        let cold = d8Store(d8Offline(), box, clock: clock, disk: disk)
        #expect(cold.screen.route != nil, "the kept route is shown from the first frame")
        #expect(cold.screen.planFreshness.kind == .stale)
        #expect(cold.screen.planFreshness.asOf == now)
    }

    @Test func aRestoredPlanThePlannerNowRefusesIsNotShown() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(10 * 60)
        let provider = d8Good(now: now)
        provider.setJourney { _ in .refused(Reason("notFound")) }
        let cold = d8Store(provider, box, clock: clock, disk: disk)
        await cold.refresh()
        #expect(cold.screen.route == nil, "a refusal means the kept answer is no longer true")
        #expect(cold.screen.planFreshness.kind != .live)
        #expect(cold.screen.planFreshness.kind != .stale)
    }

    @Test func aKeptBoardCoversAnUnreachableBoardButNeverARefusal() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = await planThenKill(box, clock: clock)
        clock.advance(10 * 60)
        let provider = d8Good(now: now)
        provider.setJourney { _ in .refused(Reason("upstream", detail: "HTTP 502")) }
        provider.setArrivals { _ in .refused(Reason("timedOut")) }
        let cold = d8Store(provider, box, clock: clock, disk: disk)
        await cold.refresh()
        if case .stale(let rows, _, _) = cold.live.board?.feed { #expect(!rows.isEmpty) } else {
            Issue.record("an unreachable board shows the kept rows with their age: \(String(describing: cold.live.board?.feed))")
        }
        let refused = d8Store(provider, box, clock: clock, disk: disk)
        provider.setArrivals { _ in .refused(Reason("notFound")) }
        await refused.refresh()
        if case .refused = refused.live.board?.feed {} else {
            Issue.record("a real refusal is never covered by a kept board: \(String(describing: refused.live.board?.feed))")
        }
    }

    @Test func aKeptBoardForOtherModesIsNotShown() async {
        let clock = C237Clock(now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let disk = MemoryStore()
        // No plan (the planner is unreachable), so the board is the trip's origin, listed with the rider's mode filter.
        let first = d8Store(CommuteFakeProvider(journey: { _ in .offline(lastGood: nil, since: nil) },
                                                arrivals: { [now] _ in .fresh(C237.busBoard(now: now), asOf: now) }),
                            box, clock: clock, disk: disk, modes: "bus")
        await first.refresh()
        #expect(first.live.board?.feed.value?.isEmpty == false)
        clock.advance(10 * 60)
        let same = d8Store(d8Offline(), box, clock: clock, disk: disk, modes: "bus")
        await same.refresh()
        #expect(same.live.board?.feed.value?.isEmpty == false, "the same filter gets the kept board back")
        let other = d8Store(d8Offline(), box, clock: clock, disk: disk, modes: "bus,tube")
        await other.refresh()
        #expect(other.live.board?.feed.value == nil, "a board listed for other modes is not this one")
    }

    @Test func aDiskThatCannotBeWrittenNeverStopsTheCommute() async {
        let clock = C237Clock(now)
        let disk = D8RefusingDisk()
        let store = d8Store(d8Good(now: now), C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock, disk: disk)
        await store.refresh()
        #expect(disk.saves >= 1)
        #expect(store.screen.planFreshness.kind == .live)
        #expect(store.screen.route != nil)
    }
}

@Suite("Commute plan memory (D8)")
struct CommutePlanMemoryD8Tests {
    let now = C237.london("08:00")

    private func kept(at t: Date, boardAt b: Date? = nil) -> CommutePlanMemory.Kept {
        CommutePlanMemory.Kept(plan: CommutePlanMemory.Kept.Plan(key: "k", answer: CommutePlanAnswer(routes: [C237.fastest(now: t)], followsChosen: false, lineNotes: ["note"]), at: t),
                               board: CommutePlanMemory.Kept.Board(stopID: C237.busStop.id, rows: C237.busBoard(now: b ?? t), at: b ?? t))
    }

    @Test func aKeptAnswerReadsBackAsItWasWritten() throws {
        let disk = MemoryStore()
        let memory = CommutePlanMemory(store: disk)
        memory.save(kept(at: now))
        let back = try #require(memory.load(now: now.addingTimeInterval(60)))
        let plan = try #require(back.plan)
        #expect(plan.key == "k" && plan.at == now)
        #expect(plan.answer.routes.count == 1 && !plan.answer.followsChosen && plan.answer.lineNotes == ["note"])
        let board = try #require(back.board)
        #expect(board.stopID == C237.busStop.id && board.at == now && board.rows.count == C237.busBoard(now: now).count)
    }

    @Test func aPlanOlderThanSixHoursIsNotRestored() {
        let memory = CommutePlanMemory(store: MemoryStore())
        memory.save(kept(at: now))
        #expect(memory.load(now: now.addingTimeInterval(CommutePlanMemory.maxAge + 60))?.plan == nil)
        #expect(memory.load(now: now.addingTimeInterval(CommutePlanMemory.maxAge - 60))?.plan != nil)
    }

    @Test func aBoardOlderThanAnHourIsNotRestored() {
        let memory = CommutePlanMemory(store: MemoryStore())
        memory.save(kept(at: now))
        let later = memory.load(now: now.addingTimeInterval(CommutePlanMemory.boardMaxAge + 60))
        #expect(later?.board == nil)
        #expect(later?.plan != nil)
    }

    @Test func anAnswerFromTheFutureIsNotRestored() {
        let memory = CommutePlanMemory(store: MemoryStore())
        memory.save(kept(at: now))
        // The clock moved back since it was kept: its time can't be told honestly.
        #expect(memory.load(now: now.addingTimeInterval(-(CommutePlanMemory.maxSkew + 60))) == nil)
    }

    @Test func aKeptBoardReadsBackWithItsModes() throws {
        let memory = CommutePlanMemory(store: MemoryStore())
        memory.save(CommutePlanMemory.Kept(board: CommutePlanMemory.Kept.Board(stopID: "s", rows: C237.busBoard(now: now), at: now, modes: "bus")))
        #expect(try #require(memory.load(now: now)?.board).modes == "bus")
    }

    @Test func aQARunKeepsItsOwnFile() throws {
        let real = try #require(CommutePlanMemory.standard(qa: false)?.store as? FileTripSnapshotStore)
        let qa = try #require(CommutePlanMemory.standard(qa: true)?.store as? FileTripSnapshotStore)
        #expect(real.url != qa.url)
    }

    @Test func anUnreadableFileIsNothingKeptNeverACrash() {
        for bytes in [Data(), Data("not json".utf8), Data("{\"v\":99}".utf8), Data("{\"v\":1,\"plan\":{\"key\":3}}".utf8)] {
            #expect(CommutePlanMemory(store: MemoryStore(bytes)).load(now: now) == nil)
        }
    }
}
