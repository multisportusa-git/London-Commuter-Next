@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import CommuterThemes
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// Change 237: the Commute tab on the new layers. The store feeds CommuterCore's CommuteModel from the new data layer
// (the planner and the board), reads Home/Work read-only, picks the direction like the legacy tab, keeps the last good
// plan with its age, starts the trip with every leg through TripBridge, and acts on nothing while locked.

@MainActor
final class C237Saved {
    var saved: CommuteSaved
    var fix: CommuteFix?
    var locked = false
    var reads = 0
    init(_ saved: CommuteSaved) { self.saved = saved }
}

@MainActor
private func makeStore(_ provider: CommuteFakeProvider, _ box: C237Saved, clock: C237Clock,
                       bridge: TripBridge? = nil, planDeadline: Duration? = nil, qaPlanFailures: Int = 0,
                       autoStart: @escaping @MainActor () -> Bool = { false }) -> CommuteTabStore {
    let inputs = CommuteStoreInputs(saved: { box.reads += 1; return box.saved }, directionFix: { box.fix },
                                    isLocked: { box.locked }, tripAutoStart: autoStart)
    // The product's 25 s plan deadline is wall-clock, and the unit run is often starved for minutes by CPU-bound replay suites on a
    // loaded runner: a fake planner that is merely not scheduled yet would then be recorded as `timedOut`. Tests that are not
    // about the deadline get one no run reaches; the deadline tests pass their own and prove it on an event, not on elapsed time.
    return CommuteTabStore(provider: provider, inputs: inputs, bridge: { bridge }, now: { clock.now }, deadlines: GCDDeadlineScheduler(),
                           planDeadline: planDeadline ?? .seconds(1800), qaPlanFailures: qaPlanFailures)
}

/// Resumes one waiter once, from whichever of the event, a cancellation and the upper bound comes first.
private final class C237Wait: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var fired = false
    func install(_ c: CheckedContinuation<Void, Never>) {
        let now = lock.withLock { () -> Bool in
            if fired { return true }
            continuation = c
            return false
        }
        if now { c.resume() }
    }
    func fire() {
        let c = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            if fired { return nil }
            fired = true
            defer { continuation = nil }
            return continuation
        }
        c?.resume()
    }
}

/// An event a test or a fake waits on. Replaces polling with `Task.sleep` (which starves on a saturated cooperative pool) and
/// fixed wall-clock stuck timers (which fire while a starved run is still waiting). The upper bound is a GCD timer, far beyond
/// any run, so a regression ends instead of hanging; `endsOnCancel` also ends the wait when the waiting task is cancelled.
final class C237Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waits: [C237Wait] = []
    var opened: Bool { lock.withLock { isOpen } }
    func open() {
        let pending = lock.withLock { () -> [C237Wait] in
            isOpen = true
            defer { waits = [] }
            return waits
        }
        for w in pending { w.fire() }
    }
    func wait(upTo seconds: Double = 900, endsOnCancel: Bool = true) async {
        let w = C237Wait()
        let alreadyOpen = lock.withLock { () -> Bool in
            if isOpen { return true }
            waits.append(w)
            return false
        }
        if alreadyOpen { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { w.fire() }
        if endsOnCancel {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in w.install(c) }
            } onCancel: { w.fire() }
        } else {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in w.install(c) }
        }
    }
}

/// A planner that does not answer until the test opens `release` (and does not look at cancellation: a stuck socket). `done`
/// is set only when it does answer, so `!done.isSet` means "the caller moved on without it", on any machine load.
private func stuck(_ release: C237Gate, done: C237Flag) async -> FetchResult<[JourneyRoute]> {
    await release.wait(endsOnCancel: false)
    done.set()
    return .refused(Reason("late"))
}

private func goodProvider(now: Date) -> CommuteFakeProvider {
    CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: now)], asOf: now) },
                        arrivals: { id in id == C237.busStop.id ? .fresh(C237.busBoard(now: now), asOf: now) : .refused(Reason("notFound")) })
}

@Suite("Commute store (Change 237)", .timeLimit(.minutes(10)))
@MainActor
struct CommuteStoreChange237Tests {
    let now = C237.london("08:00")

    @Test func noHomeOrWorkIsSetupAndAsksForNothing() async {
        let provider = goodProvider(now: now)
        let box = C237Saved(CommuteSaved(home: C237.home))
        let store = makeStore(provider, box, clock: C237Clock(now))
        var edits = 0
        store.onEditPlaces = { edits += 1 }
        await store.refresh()
        #expect(store.model.phase == .setup(missingHome: false, missingWork: true))
        #expect(provider.journeys.isEmpty && provider.boards.isEmpty)
        #expect(store.model.actions == [.editPlaces])
        store.send(.commute(.editPlaces))
        store.send(.commute(.flip)) // not offered: nothing
        #expect(edits == 1)
    }

    @Test func morningByTheClockPlansTfLsFastestAndBoardsAtThePlannersStop() async throws {
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        await store.refresh()
        let request = try #require(provider.journeys.first)
        #expect(provider.journeys.count == 1)
        #expect(request.from == "CTN" && request.to == "940GZZLUCYF" && request.modes == nil)
        // The planner's boarding stop (the right side of the road), not the trip's origin; its whole board.
        #expect(provider.boards.map(\.id) == [C237.busStop.id])
        #expect(provider.boards.first?.modes == nil)
        #expect(store.screen.direction == .toWork && store.screen.basis == .clock)
        #expect(store.model.header?.chip == CopyKey.journeyChipToWork.text())
        #expect(store.screen.phase == .live)
        // Only the plan's line is listed, in time order.
        #expect(store.model.departures.map(\.line) == ["486", "486"])
        #expect(store.model.departures.first?.time == now.addingTimeInterval(7 * 60))
        guard case .leave(let hero) = store.model.hero else { Issue.record("no hero: \(store.model.hero)"); return }
        #expect(hero.line == "486")
        #expect(store.model.card?.fare == "£2.80" && store.model.card?.legs.count == 2)
    }

    @Test func nearWorkInTheMorningGoesHome() async throws {
        let provider = goodProvider(now: now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        box.fix = CommuteFix(latitude: 51.5036, longitude: -0.0188, at: now.addingTimeInterval(-30))
        let store = makeStore(provider, box, clock: C237Clock(now))
        await store.refresh()
        #expect(store.screen.direction == .toHome && store.screen.basis == .location)
        let request = try #require(provider.journeys.first)
        #expect(request.from == "940GZZLUCYF" && request.to == "CTN")
    }

    @Test func homeAndWorkAreOnlyRead() async {
        let provider = goodProvider(now: now)
        let saved = CommuteSaved(home: C237.home, work: C237.work)
        let box = C237Saved(saved)
        let store = makeStore(provider, box, clock: C237Clock(now))
        var flips = 0
        store.onFlip = { flips += 1 }
        await store.refresh()
        store.send(.commute(.flip))
        #expect(flips == 1, "the flip is the app's to save, not the store's")
        #expect(box.saved.home == saved.home && box.saved.work == saved.work && box.reads > 0)
    }

    @Test func aFailedPlanKeepsTheLastGoodOneWithItsAge() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()
        #expect(store.screen.planFreshness.kind == .live)
        provider.setJourney { _ in .refused(Reason("upstream", detail: "HTTP 502")) }
        clock.advance(16 * 60)
        await store.refresh()
        #expect(provider.journeys.count == 2, "the plan is asked again once it has aged")
        #expect(store.screen.planFreshness.kind == .stale)
        #expect(store.screen.route != nil, "the last good route stays, said to be old")
        #expect(store.model.planLine(now: clock.now) != nil)
        // Not every poll: a failed plan waits its turn.
        await store.refresh()
        #expect(provider.journeys.count == 2)
    }

    // Change 237 follow-up 1: a refresh after the trip changed cancels the plan in flight (no stale plan overwriting a
    // newer one, no leak). The old plan would have said "no journey" under the old key, recorded after the newer one.
    @Test func refreshCancelsThePlanInFlightWhenTheTripChanged() async {
        let provider = goodProvider(now: now)
        let sawCancel = C237Flag()
        let first = C237Flag()
        let entered = C237Gate(), hold = C237Gate()
        provider.setJourneyAsync { [now] _ in
            if !first.isSet {
                first.set()
                entered.open()
                await hold.wait() // until the store cancels this plan
                if Task.isCancelled { sawCancel.set() }
                return .refused(Reason("no_journey")) // what a stale plan would record under the old trip's key
            }
            return .fresh([C237.fastest(now: now)], asOf: now)
        }
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let store = makeStore(provider, box, clock: C237Clock(now))
        let a = Task { await store.refresh() }
        await entered.wait(endsOnCancel: false)
        box.saved.manual = .init(direction: .toHome, setAt: now) // the rider flips
        await store.refresh()
        await a.value
        #expect(sawCancel.isSet, "the plan in flight was cancelled, not waited for")
        #expect(store.screen.direction == .toHome && store.screen.planFreshness.kind == .live)
        // Flip back: the cancelled plan wrote nothing under the morning's key, so it is planned afresh (not a recorded failure).
        box.saved.manual = .init(direction: .toWork, setAt: now)
        await store.refresh()
        #expect(provider.journeys.count == 3 && store.screen.planFreshness.kind == .live)
    }

    // Change 245: a cycle cancelled while its board call is in flight must not keep the cancelled call's failure as the board.
    @Test func aCancelledCycleNeverKeepsItsCancelledBoardAsAFailure() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let store = makeStore(provider, box, clock: clock)
        await store.refresh() // a plan is held and the board is live
        clock.advance(16 * 60) // the plan has aged: it is asked again while the board is polled
        let release = C237Gate(), boardEntered = C237Gate(), thirdPlan = C237Gate()
        let boardHold = C237Gate(), replanHold = C237Gate()
        let boardHung = C237Flag(), planCalls = C237Flag()
        provider.setJourneyAsync { [now] _ in
            if !planCalls.isSet { // the replan of the trip about to be left: it cancels like the board does
                planCalls.set()
                await replanHold.wait() // until cancelled
                return .refused(Reason("late"))
            }
            thirdPlan.open()
            await release.wait(endsOnCancel: false) // the new trip's plan waits
            return .fresh([C237.fastest(now: now)], asOf: now)
        }
        provider.setArrivalsAsync { id in
            if !boardHung.isSet { // the board call in flight when the trip changes: answers a failure once cancelled
                boardHung.set()
                boardEntered.open()
                await boardHold.wait() // until cancelled
                return .refused(Reason("late"))
            }
            return .refused(Reason("late")) // never reached by the assertion below
        }
        let a = Task { await store.refresh() }
        await boardEntered.wait(endsOnCancel: false)
        box.saved.manual = .init(direction: .toHome, setAt: now)
        let b = Task { await store.refresh() }
        // The cancelled cycle ends, the next one is waiting on the new trip's plan: the board it holds is the last good one.
        await thirdPlan.wait(endsOnCancel: false)
        if case .refused? = store.live.board?.feed { Issue.record("the cancelled board call's failure was kept") }
        release.open()
        await a.value
        await b.value
    }

    @Test func aPlannerThatIgnoresCancellationDoesNotHoldARefreshAfterAFlip() async {
        let provider = goodProvider(now: now)
        let late = C237Flag()
        let first = C237Flag()
        let entered = C237Gate(), stall = C237Gate()
        provider.setJourneyAsync { [now] _ in
            if !first.isSet { first.set(); entered.open(); return await stuck(stall, done: late) }
            return .fresh([C237.fastest(now: now)], asOf: now)
        }
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let store = makeStore(provider, box, clock: C237Clock(now))
        let a = Task { await store.refresh() }
        await entered.wait(endsOnCancel: false)
        box.saved.manual = .init(direction: .toHome, setAt: now)
        await store.refresh()
        await a.value
        #expect(!late.isSet, "refresh did not wait for the stuck planner")
        #expect(store.screen.direction == .toHome && store.screen.planFreshness.kind == .live)
        stall.open() // let the stuck fake finish
    }

    @Test func refreshesForTheSameTripWaitForThePlanNeverCancelIt() async {
        let provider = goodProvider(now: now)
        let sawCancel = C237Flag()
        let entered = C237Gate()
        provider.setJourneyAsync { [now] _ in
            entered.open()
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { sawCancel.set() }
            return .fresh([C237.fastest(now: now)], asOf: now)
        }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        let a = Task { await store.refresh() }
        await entered.wait(endsOnCancel: false)
        await store.refresh() // a pull while the same trip's plan is being asked for
        await a.value
        #expect(!sawCancel.isSet && provider.journeys.count == 1 && store.screen.planFreshness.kind == .live)
    }

    // Change 237 follow-up 2: a planner that never answers ends in the can't-plan state, never a forever spinner.
    @Test func aPlannerThatNeverAnswersKeepsTheLastGoodPlanWithItsAge() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        // The first plan is asked under a deadline no loaded run reaches; only then is the deadline shortened for the stuck one.
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()
        #expect(store.screen.planFreshness.kind == .live)
        let late = C237Flag()
        let stall = C237Gate()
        provider.setJourneyAsync { _ in await stuck(stall, done: late) }
        store.planDeadline = .seconds(2)
        clock.advance(16 * 60)
        await store.refresh()
        #expect(!late.isSet, "the deadline ended the wait; the planner had not answered")
        #expect(store.screen.planFreshness.kind == .stale)
        #expect(store.screen.route != nil, "the last good route stays, said to be old")
        stall.open()
    }

    @Test func aPlannerThatNeverAnswersWithNothingHeldCannotPlan() async {
        let provider = goodProvider(now: now)
        let late = C237Flag()
        let stall = C237Gate()
        provider.setJourneyAsync { _ in await stuck(stall, done: late) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              planDeadline: .seconds(3))
        await store.refresh()
        #expect(!late.isSet)
        stall.open()
        guard case .cannotPlan = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
    }

    // Change 242: `-qaPlanFail N` fails the first N plan requests on the new Commute, then it recovers.
    @Test func qaPlanFailFailsTheFirstPlansThenRecovers() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock, qaPlanFailures: 2)
        await store.refresh()
        guard case .cannotPlan = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
        #expect(provider.journeys.isEmpty, "the failure is injected, the planner is not asked")
        clock.advance(31) // a failed plan waits its turn
        await store.refresh()
        guard case .cannotPlan = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
        clock.advance(31)
        await store.refresh()
        #expect(provider.journeys.count == 1)
        #expect(store.screen.planFreshness.kind == .live, "recovered after the N failures")
    }

    @Test func noJourneyIsSaidAsSuchNeverAsNothingToCatch() async {
        let provider = goodProvider(now: now)
        provider.setJourney { _ in .refused(Reason("no_journey", detail: "TfL found no journey")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        await store.refresh()
        guard case .cannotPlan(let title, _, _) = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
        #expect(title == CopyKey.commuteNoJourney.text())
    }

    @Test func offlineWithNothingHeldSaysSo() async {
        let provider = CommuteFakeProvider(journey: { _ in .offline(lastGood: nil, since: nil) },
                                           arrivals: { _ in .offline(lastGood: nil, since: nil) })
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        await store.refresh()
        guard case .cannotPlan = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
        #expect(store.screen.phase == .offline(lastGoodAt: nil))
        #expect(store.model.stateLine(now: now) == Phrase(.stateOfflineNoData))
        #expect(store.model.departures.isEmpty)
    }

    @Test func aClockMovedBackAsksForThePlanAgain() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()
        await store.refresh()
        #expect(provider.journeys.count == 1, "a fresh plan is not asked again")
        clock.advance(-10 * 60)
        await store.refresh()
        #expect(provider.journeys.count == 2, "a clock that moved back doesn't wait for ever")
    }

    @Test func aPlanFromTheFutureIsAgedAsZeroNeverNegative() {
        let record = CommuteTabStore.PlanRecord(answer: CommutePlanAnswer(routes: [C237.fastest(now: now)]), at: now.addingTimeInterval(600),
                                                failure: (Reason("upstream", detail: "HTTP 502"), false), triedAt: now)
        guard case .stale(_, let age, _)? = CommuteTabStore.feed(record, now: now) else { Issue.record("not stale"); return }
        #expect(age == .seconds(0))
    }

    @Test func aRowsDirectionIsTheSignAloneElseTheWorkedOutHeading() {
        func label(_ word: String) -> TripDirectionModel? {
            var d = C237.departure("Jubilee", to: "Stratford", at: now.addingTimeInterval(300), mode: "tube")
            d = Departure(line: d.line, mode: d.mode, platform: "", direction: word, destination: d.destination,
                          expectedAt: d.expectedAt, scheduledAt: d.scheduledAt, secondsToArrive: 0, operatorName: nil, status: nil)
            let row = LeaveBy.Row(departure: d, route: nil, expected: nil, reach: .unknown, isCancelled: false)
            return CommuteScreenModel.direction(row)
        }
        #expect(label("Eastbound")?.sign != nil && label("Eastbound")?.heading == nil, "signage alone, no worked-out heading")
        #expect(label("inbound")?.sign == nil, "TfL's inbound is not signage")
        #expect(label("outbound")?.sign == nil)
    }

    @Test func aStaleBoardIsNeverLive() async {
        let provider = goodProvider(now: now)
        provider.setArrivals { _ in .stale(C237.busBoard(now: C237.london("08:00")), age: .seconds(150), because: Reason("upstream")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        await store.refresh()
        #expect(store.screen.phase == .stale(asOf: now.addingTimeInterval(-150)))
        guard case .leave(let hero) = store.model.hero else { Issue.record("no hero"); return }
        #expect(!hero.isLive)
        #expect(store.model.stateLine(now: now) != nil)
    }

    @Test func lockedActsOnNothing() async {
        let provider = goodProvider(now: now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        box.locked = true
        let store = makeStore(provider, box, clock: C237Clock(now))
        var calls = 0
        store.onFlip = { calls += 1 }
        store.onGoElsewhere = { calls += 1 }
        store.onTrackUnavailable = { _, _ in calls += 1 }
        await store.refresh()
        #expect(store.model.actions.isEmpty && store.model.isLocked)
        store.send(.commute(.flip))
        store.send(.commute(.goElsewhere))
        store.send(.commute(.track(rowID: store.model.departures.first?.id ?? "")))
        #expect(calls == 0)
    }

    @Test func trackWithBridgeAvailableOpensTheRowPreview() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge)
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        #expect(row.canTrack)
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.isEmpty, "the store opens the preview; the preview calls I'm on this to start the session")
        #expect(opened?.station.id == C237.busStop.id && opened?.departure.line == "486")
        // FLOW-3: the preview target carries the whole route and the journey context, so the trip "I'm on this" starts
        // is the same multi-leg, commute-labelled trip the direct start built before #536.
        #expect(opened?.route != nil, "the matched row's planner route")
        #expect(opened?.context != nil, "labelled as the commute (Change 166)")
    }

    @Test func trackWithoutTheNewTripOpensTheAppsTracker() async throws {
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        var opened: (Station, Departure)?
        store.onTrackUnavailable = { opened = ($0, $1) }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        #expect(opened?.0.id == C237.busStop.id && opened?.1.line == "486")
        // A row that has gone starts nothing.
        opened = nil
        store.send(.commute(.track(rowID: "no-such-row")))
        #expect(opened == nil)
    }

    @Test func theFollowedRoutesLineCautionsAreShownOrSaidUnchecked() async {
        let provider = goodProvider(now: now)
        provider.setLineStatus(.statuses([LineStatusWire(lineId: "jubilee", lineName: "Jubilee", severity: 6,
                                                         severityDescription: "Severe Delays", reason: "Signal failure",
                                                         isGoodService: false)]))
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now))
        await store.refresh()
        #expect(provider.lineAsks.last?.contains("jubilee") == true)
        #expect(store.model.notices.contains { $0.status.contains("Severe Delays") })
        provider.setLineStatus(.couldNotCheck)
        await store.refresh()
        #expect(store.model.notes.contains(LegCaution.couldNotCheck.text()), "never read as no problems")
    }

    @Test func aRowTiedToNoRouteOpensThePreviewNotTheSession() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        // Only the 472 runs: nothing on the board is the plan's, so the whole board is listed as information.
        provider.setArrivals { _ in .fresh([C237.departure("472", to: "Thamesmead", at: C237.london("08:09"), vehicle: "LJ15CCC")],
                                          asOf: C237.london("08:00")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge)
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        #expect(store.model.unmatchedBoard && row.line == "472")
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.isEmpty, "a board pick opens the preview; the preview starts the trip, not the store")
        #expect(opened?.departure.line == "472")
        // R99/R103: a row tied to no planned route is a one-off pick, never labelled as the commute.
        #expect(opened?.route == nil && opened?.context == nil, "a board pick is never the commute")
    }

    @Test func theEveningPlanIsNeverShownUnderTheMorningHeader() async {
        let provider = goodProvider(now: now)
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let store = makeStore(provider, box, clock: C237Clock(now))
        await store.refresh()
        #expect(store.screen.route != nil)
        // The rider flips (the app saves it): the morning's plan must not appear under the new header.
        box.saved.manual = CommuteSaved.Manual(direction: .toHome, setAt: now)
        provider.setJourney { _ in .offline(lastGood: nil, since: nil) }
        await store.refresh()
        #expect(store.screen.direction == .toHome)
        #expect(store.screen.route == nil)
    }
}

// MARK: The plan, leg by leg

@Suite("Commute planner (Change 237)")
struct CommutePlannerChange237Tests {
    let now = C237.london("08:00")

    @Test func aChosenRouteIsPlannedLegByLegOnItsModeAndLine() async throws {
        let route = CommuteSavedRoute(legs: [
            .init(from: C237.home, to: C237.northGreenwich, mode: "bus", line: "486"),
            .init(from: C237.northGreenwich, to: C237.work, mode: "tube", line: "Jubilee"),
        ])
        let now = now
        let provider = CommuteFakeProvider(journey: { r in
            if r.from == "CTN" {
                return .fresh([JourneyRoute(durationMinutes: 12, departureTime: C237.stamp(now), arrivalTime: C237.stamp(now.addingTimeInterval(720)),
                                            legs: [C237.ride("472", "bus", C237.home, C237.northGreenwich, at: now, minutes: 12)], transferNote: ""),
                               JourneyRoute(durationMinutes: 14, departureTime: C237.stamp(now), arrivalTime: C237.stamp(now.addingTimeInterval(840)),
                                            legs: [C237.ride("486", "bus", C237.home, C237.northGreenwich, at: now, minutes: 14)], transferNote: "")],
                              asOf: now)
            }
            let at = now.addingTimeInterval(900)
            return .fresh([JourneyRoute(durationMinutes: 4, departureTime: C237.stamp(at), arrivalTime: C237.stamp(at.addingTimeInterval(240)),
                                        legs: [C237.ride("Jubilee", "tube", C237.northGreenwich, C237.work, at: at, minutes: 4)], transferNote: "")],
                          asOf: now)
        }, arrivals: { _ in .refused(Reason("notFound")) })
        let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(route), key: "k")
        guard case .answer(let answer) = await CommutePlanner(provider: provider).plan(request, departing: now) else {
            Issue.record("no answer"); return
        }
        #expect(answer.followsChosen && answer.lineNotes.isEmpty)
        let rides = try #require(answer.routes.first).legs.filter { !$0.isWalking }.map(\.label)
        #expect(rides == ["486", "Jubilee"], "the typed line first, not the planner's first option")
        #expect(provider.journeys.map(\.modes) == ["bus", "tube"])
        // The second leg is planned from when the first gets in (London wall clock).
        #expect(provider.journeys.last?.time == "0814")
    }

    @Test func aLegWithNoOptionFallsBackToTfLsFastestSaidSo() async {
        let route = CommuteSavedRoute(legs: [.init(from: C237.home, to: C237.work, mode: "dlr", line: "")])
        let now = now
        let provider = CommuteFakeProvider(journey: { r in
            r.modes == nil && r.time == nil ? .fresh([C237.fastest(now: now)], asOf: now) : .refused(Reason("no_journey"))
        }, arrivals: { _ in .refused(Reason("notFound")) })
        let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(route), key: "k")
        guard case .answer(let answer) = await CommutePlanner(provider: provider).plan(request, departing: now) else {
            Issue.record("no answer"); return
        }
        #expect(!answer.followsChosen && answer.routes.count == 1)
    }

    @Test func noOptionThenAnUnreachableFastestIsAFailureNotNoJourney() async {
        let route = CommuteSavedRoute(legs: [.init(from: C237.home, to: C237.work, mode: "dlr", line: "")])
        let provider = CommuteFakeProvider(journey: { r in
            r.time == nil ? .refused(Reason("upstream", detail: "HTTP 502")) : .refused(Reason("no_journey"))
        }, arrivals: { _ in .refused(Reason("notFound")) })
        let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(route), key: "k")
        guard case .failed(let why, _) = await CommutePlanner(provider: provider).plan(request, departing: now) else {
            Issue.record("expected a failure"); return
        }
        #expect(why.code == "upstream")
    }

    @Test func anUnreachablePlannerIsAFailureNotYourPickCantBePlanned() async {
        let route = CommuteSavedRoute(legs: [.init(from: C237.home, to: C237.work, mode: "dlr", line: "")])
        let provider = CommuteFakeProvider(journey: { _ in .refused(Reason("upstream")) }, arrivals: { _ in .refused(Reason("notFound")) })
        let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(route), key: "k")
        guard case .failed(let why, let offline) = await CommutePlanner(provider: provider).plan(request, departing: now) else {
            Issue.record("expected a failure"); return
        }
        #expect(why.code == "upstream" && !offline)
        #expect(provider.journeys.count == 1, "no second ask when the first could not be reached")
    }
}

// MARK: Flags

@Suite("New Commute flag (Change 237)")
@MainActor
struct NewCommuteFlagChange237Tests {
    @Test func onByDefaultOffInClassic() throws {
        let d = try #require(UserDefaults(suiteName: "c237-\(UUID())"))
        #expect(LabsFlag.built.contains(.newCommute) && LabsFlag.defaultOn.contains(.newCommute))
        #expect(LabsFlags(defaults: d, launch: DebugLaunch(arguments: ["app"])).isOn(.newCommute))
        #expect(!LabsFlags(defaults: d, launch: DebugLaunch(arguments: ["app", "-themeSafeMode", "1"])).isOn(.newCommute))
        d.set(["classic": true], forKey: LabsLook.key)
        #expect(!LabsFlags(defaults: d, launch: DebugLaunch(arguments: ["app"])).isOn(.newCommute), "Classic keeps the original tab")
        #expect(!LabsFlag.built.contains(.newPlanner), "Choose journey stays the original screen")
    }

    @Test func everyRegisteredTemplateDrawsTheCommuteInTheChassisArrangement() {
        for template in TemplateRegistry.all {
            #expect(template.commute.isDefault, "\(template.id): a template renderer would need its own tests")
        }
    }
}

// Change 250 (K5): a failed plan is asked again at the next poll, then backs off while it keeps failing.
@Suite("Commute plan retry (Change 250)")
@MainActor
struct CommutePlanRetryChange250Tests {
    let now = C237.london("08:00")

    @Test func qaPlanFail2RecoversAtThe16SecondMark() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock, qaPlanFailures: 2)
        await store.refresh()
        clock.advance(8) // the next poll
        await store.refresh()
        guard case .cannotPlan = store.model.hero else { Issue.record("hero: \(store.model.hero)"); return }
        clock.advance(8)
        await store.refresh()
        #expect(provider.journeys.count == 1)
        #expect(store.screen.planFreshness.kind == .live, "recovered 16 s after the first failure")
    }

    @Test func aPlannerThatKeepsFailingIsNotHammered() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        provider.setJourney { _ in .refused(Reason("upstream")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()                       // failure 1
        clock.advance(8); await store.refresh()     // failure 2
        clock.advance(8); await store.refresh()     // failure 3
        #expect(provider.journeys.count == 3)
        clock.advance(8); await store.refresh()
        #expect(provider.journeys.count == 3, "after three failures it waits longer than a poll")
        clock.advance(8); await store.refresh()     // 16 s since failure 3
        #expect(provider.journeys.count == 4)
        clock.advance(8); await store.refresh()
        clock.advance(8); await store.refresh()
        #expect(provider.journeys.count == 4, "and longer again")
        clock.advance(14); await store.refresh()    // 30 s
        #expect(provider.journeys.count == 5)
    }

    @Test func aRecoveredPlannerFailsAgainFromTheShortDelay() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        provider.setJourney { _ in .refused(Reason("upstream")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        for _ in 0..<3 { await store.refresh(); clock.advance(30) }
        provider.setJourney { _ in .fresh([C237.fastest(now: self.now)], asOf: self.now) }
        await store.refresh()
        #expect(store.screen.planFreshness.kind == .live)
        // Failing again after the recovery starts the back-off over: the first retry is the short one, not the 30 s of the old streak.
        provider.setJourney { _ in .refused(Reason("upstream")) }
        clock.advance(16 * 60)
        await store.refresh()                       // the aged plan's refresh fails: failure 1
        let before = provider.journeys.count
        clock.advance(8); await store.refresh()
        #expect(provider.journeys.count == before + 1, "the counter was reset by the recovery")
    }

    @Test func aHeldPlanIsNeverShownLiveWhileTheRetryFails() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()
        provider.setJourney { _ in .refused(Reason("upstream")) }
        clock.advance(16 * 60)
        await store.refresh()
        clock.advance(8); await store.refresh()
        #expect(store.screen.planFreshness.kind == .stale, "the held plan is shown with its age, never as live")
        #expect(store.screen.planFreshness.asOf == now, "and it is still the plan from 08:00")
    }

    // A deterministic refusal ("no journey") is not retried at the fast rate: asking again in 8 s gets the same answer.
    @Test func aRefusalIsRetriedAtTheSlowRateNotTheFastOne() async {
        let clock = C237Clock(now)
        let provider = goodProvider(now: now)
        provider.setJourney { _ in .refused(Reason("no_journey", detail: "TfL found no journey")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: clock)
        await store.refresh()
        clock.advance(8); await store.refresh()
        #expect(provider.journeys.count == 1, "no fast retry of a refusal")
        clock.advance(23); await store.refresh()
        #expect(provider.journeys.count == 2, "asked again after 30 s")
    }
}

// T1 (P1): tapping a departure row on the new Commute tab started the trip session immediately (no explicit start step).
// Fix: track() opens the preview screen (onOpenRow); the preview calls I'm on this, which starts the session.
@Suite("Trip autostart fix (T1)", .timeLimit(.minutes(2)))
@MainActor
struct TripAutostartFixT1Tests {
    let now = C237.london("08:00")

    @Test func trackingARowDoesNotStartTheTripSession() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge)
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.isEmpty, "tapping a row must never start the trip; the preview screen starts it")
        #expect(opened?.station.id == C237.busStop.id)
    }

    @Test func trackingAnUnmatchedRowDoesNotStartTheTripSession() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        provider.setArrivals { _ in .fresh([C237.departure("472", to: "Thamesmead", at: C237.london("08:09"), vehicle: "LJ15CCC")],
                                           asOf: C237.london("08:00")) }
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge)
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.isEmpty, "an unmatched board row must not start the trip directly")
        #expect(opened?.departure.line == "472")
    }
}

// FLOW-3 (flow audit, 27 Oct 2026): "Track" now opens the themed pre-board preview (`TripPreviewScreen`) built from
// `TripPreview`, not the legacy un-themed `LineTimelineView`. The preview is a pure, session-less render of the plan.
@Suite("Themed pre-board preview (FLOW-3)", .timeLimit(.minutes(2)))
@MainActor
struct TripPreviewFlow3Tests {
    let now = C237.london("08:00")

    @Test func theMatchedRowBuildsAPreBoardTripWithEveryLegNotYetBoarded() async throws {
        let root = TripRoot(session: { ScriptedTripSession() }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge)
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        let target = try #require(opened)
        let plan = TripPreview.plan(target, now: now, id: "t")
        #expect(plan.legs.count == 2, "the 486 and then the Jubilee (Change 168)")
        #expect(plan.legs.first?.board.id == C237.busStop.id)
        // A pure pre-board render: phase .planned (no rider dot), the first leg's boarding stop; no session is touched.
        let model = TripPreview.nowModel(target, now: now)
        #expect(model.phase == .planned)
        #expect(model.leg.board.id == C237.busStop.id)
        #expect(model.legCount == 2)
    }

    @Test func aPreviewScreenModelOffersNoLiveSessionControls() {
        // showsActions false (a preview): the screen offers no End/Undo/I'm-on controls and no "End this trip?" question.
        let leg = TripPlanLeg(id: "leg-1", mode: .bus, line: LineRef(id: "486", name: "486"),
                              board: StopRef(id: "s", name: "Nadine Street"), alight: nil)
        let now = NowModel(tripID: "t", generatedAt: Date(), legIndex: 0, legCount: 1, leg: leg, phase: .planned,
                           instruction: TripLine(.fallback), freshness: TripFreshness(kind: .loading))
        let preview = TripScreenModel.make(now, showsActions: false)
        #expect(preview.now.actions.isEmpty)
        #expect(preview.now.question == nil)
        let live = TripScreenModel.make(now)
        #expect(live.now.actions.contains(.end), "a running trip still offers End")
    }
}

// A134/A135: "Start trips automatically" Settings toggle — default OFF.
// (a) OFF (default, missing key): Track opens a preview; the session is never started directly.
// (b) ON: Track starts the session at once (no preview step).
// (c) Setting persists: absent key = OFF; written key round-trips correctly.
@Suite("Trip auto-start toggle (A134)", .timeLimit(.minutes(2)))
@MainActor
struct TripAutoStartToggleA134Tests {
    let now = C237.london("08:00")

    @Test func defaultOffDoesNotStartTripSession() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge, autoStart: { false })
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.isEmpty, "auto-start off: track must open preview, not start the session")
        #expect(opened?.station.id == C237.busStop.id, "preview opened for the right stop")
    }

    @Test func onStartsTripSessionDirectly() async throws {
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let provider = goodProvider(now: now)
        let store = makeStore(provider, C237Saved(CommuteSaved(home: C237.home, work: C237.work)), clock: C237Clock(now),
                              bridge: root.bridge, autoStart: { true })
        var opened: TripPreviewTarget?
        store.onOpenRow = { opened = $0 }
        await store.refresh()
        let row = try #require(store.model.departures.first)
        store.send(.commute(.track(rowID: row.id)))
        #expect(session.started.count == 1, "auto-start on: track must start the session directly")
        #expect(opened == nil, "no preview when auto-start is on")
    }

    @Test func missingKeyReadsFalse() {
        let d = UserDefaults(suiteName: "test.TripAutostart.\(UUID().uuidString)")!
        d.removeObject(forKey: TripAutostart.key)
        #expect(TripAutostart.read(d) == false, "missing key = OFF")
    }

    @Test func writtenValueRoundTrips() {
        let d = UserDefaults(suiteName: "test.TripAutostart.\(UUID().uuidString)")!
        TripAutostart.write(true, to: d)
        #expect(TripAutostart.read(d) == true)
        TripAutostart.write(false, to: d)
        #expect(TripAutostart.read(d) == false)
    }
}
