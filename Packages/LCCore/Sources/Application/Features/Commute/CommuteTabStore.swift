import Domain
import Foundation
import Observation

// Change 237: the Commute tab on the new layers (Labs `newCommute`). The application's rules are CommuterCore's
// `CommuteModel` (Change 169: which way and why, which route, the Leave-by rows and hero, how fresh); this store only
// feeds it. Each cycle it reads what the app has saved (read only: Home, Work and the routes are never written here),
// the direction fix and the clock, evaluates the model, fetches what `needs` asks for (the plan once per trip and route,
// the board every poll) from the new data layer, and builds the screen model the Chassis draws in every template and
// theme. A row's Track starts the trip through `TripBridge` with every leg of its route. It is the only place a Commute
// intent acts, and it acts on none while the app is locked.

/// What the app supplies, all read only. Closures so the store reads the current value each cycle.
@MainActor
public struct CommuteStoreInputs {
    /// Home, Work, the saved routes, the flip, the detour and the pin, as saved (the legacy `CommuteStore.commuteSaved`).
    public var saved: @MainActor () -> CommuteSaved
    /// The fix that may decide the direction (permission, precise, recent; the legacy `directionFix`), else nil.
    public var directionFix: @MainActor () -> CommuteFix?
    /// The fix the walk may use (the legacy `trustedFix`), else nil.
    public var walkFix: @MainActor () -> LocationFix?
    /// The Transit-mode toggles' filter for a board at the trip's own origin (nil: every mode).
    public var modes: @MainActor () -> String?
    /// The app lock: while locked only scrolling and the lock respond.
    public var isLocked: @MainActor () -> Bool
    /// The rider's fares setting (Change 228).
    public var showFares: @MainActor () -> Bool
    /// The TfL line id of a departure's line (official colours, the trip's line), when the app knows it.
    public var lineID: @MainActor (Departure) -> String?
    /// K82A: the rider is on the vehicle (the On board pill's condition): the screen then makes no catch verdicts.
    public var isRiding: @MainActor () -> Bool
    /// A134: when true, Track on the Commute tab starts the trip session directly (no preview step). Default false.
    public var tripAutoStart: @MainActor () -> Bool
    /// Walk-time toggle: when false, the walk to the stop is not counted (every coming train is offered, no Leave by),
    /// except when the rider is already at the stop. Default true.
    public var includeWalk: @MainActor () -> Bool

    public init(saved: @escaping @MainActor () -> CommuteSaved, directionFix: @escaping @MainActor () -> CommuteFix? = { nil },
                walkFix: @escaping @MainActor () -> LocationFix? = { nil }, modes: @escaping @MainActor () -> String? = { nil },
                isLocked: @escaping @MainActor () -> Bool = { false }, showFares: @escaping @MainActor () -> Bool = { true },
                lineID: @escaping @MainActor (Departure) -> String? = { _ in nil },
                isRiding: @escaping @MainActor () -> Bool = { false },
                tripAutoStart: @escaping @MainActor () -> Bool = { false },
                includeWalk: @escaping @MainActor () -> Bool = { true }) {
        self.isRiding = isRiding
        self.saved = saved
        self.directionFix = directionFix
        self.walkFix = walkFix
        self.modes = modes
        self.isLocked = isLocked
        self.showFares = showFares
        self.lineID = lineID
        self.tripAutoStart = tripAutoStart
        self.includeWalk = includeWalk
    }
}

@MainActor
@Observable
public final class CommuteTabStore {
    /// The screen the Chassis draws.
    public private(set) var model: CommuteScreenModel
    /// The application layer's answer the model was built from.
    public private(set) var screen: CommuteScreen

    // The app's own screens for the controls this tab doesn't own (they change saved state there, never here).
    @ObservationIgnored public var onFlip: (@MainActor () -> Void)?
    /// End the detour or the this-trip-only route (which one: the header's end action).
    @ObservationIgnored public var onEndTrip: (@MainActor (JourneyContext.EndAction) -> Void)?
    @ObservationIgnored public var onChooseJourney: (@MainActor (JourneyContext) -> Void)?
    @ObservationIgnored public var onEditPlaces: (@MainActor () -> Void)?
    @ObservationIgnored public var onGoElsewhere: (@MainActor () -> Void)?
    /// Track was pressed but the new trip is not available (Labs `newTrip` off): the app opens its own tracker.
    @ObservationIgnored public var onTrackUnavailable: (@MainActor (Station, Departure) -> Void)?
    /// Departure row tapped with the new trip available: open the themed pre-board preview (`TripPreviewScreen`),
    /// which never starts the trip directly (T1 / #536). FLOW-3: the target carries the whole route and the journey
    /// context, so the trip "I'm on this" then starts is the same multi-leg, commute-labelled trip the direct start
    /// built before #536 (a board pick tied to no route stays a one-off: R99/R103).
    @ObservationIgnored public var onOpenRow: (@MainActor (TripPreviewTarget) -> Void)?

    @ObservationIgnored let inputs: CommuteStoreInputs
    @ObservationIgnored let provider: any TransitProvider
    @ObservationIgnored let planner: CommutePlanner
    @ObservationIgnored let commute: CommuteModel
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let bridge: @MainActor () -> TripBridge?
    @ObservationIgnored var live = CommuteLive() // internal for tests
    /// Plans by request key: the last good answer and when, and the newest failure (kept per key, so the morning's plan
    /// is never shown under the evening header).
    @ObservationIgnored private var plans: [String: PlanRecord] = [:]
    /// M0-P1-settings-2: the Transit Modes param the held plans were made under; a change drops them so the plan is made again.
    @ObservationIgnored private var plansModes: String??
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    /// The key of the plan being asked for now (nil between plans): a refresh cancels the cycle only when the trip moved on.
    @ObservationIgnored private var planningKey: String?
    @ObservationIgnored var planDeadline: Duration // internal, not private(set): tests shorten it after the first plan
    /// The planner race's timer (its own threads: see `DeadlineScheduler`).
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    /// `-qaPlanFail N` (DEBUG): the first N plan requests fail as a timeout, to see "can't plan this trip right now" and its
    /// recovery on the phone (the legacy tab's R26 check).
    @ObservationIgnored var qaPlanFailuresLeft: Int
    /// The followed route's line status, for the lines it was asked for.
    @ObservationIgnored private var lineStatus: (lines: [String], answer: LineStatusAnswer)?
    /// When the held board arrived: a stale board's age grows from here (R234).
    @ObservationIgnored private var boardReceivedAt: Date?
    /// D8: the last good plan and board kept on disk, so a cold launch with no network shows them with their time.
    @ObservationIgnored private let memory: CommutePlanMemory?
    @ObservationIgnored private var kept = CommutePlanMemory.Kept()
    @ObservationIgnored private var keptChanged = false
    @ObservationIgnored private var keptBoardAt: Date?
    /// The last board listed (this launch, or kept from the last one): the fallback when the provider holds nothing.
    @ObservationIgnored private var lastBoard: CommutePlanMemory.Kept.Board?
    /// The board is written at most this often (it is polled every 8 s); a plan is written when it answers.
    static let boardKeptEvery: TimeInterval = 30
    /// R199: the rail-calls fetch in flight (for tests to await), and which trains' calls are in flight, failed or held.
    @ObservationIgnored var railCallsPending: Task<Void, Never>?
    @ObservationIgnored private var railCallsInFlight: Set<String> = []
    @ObservationIgnored private var railCallsFailedAt: [String: Date] = [:]
    @ObservationIgnored private var railCallsFetchedAt: [String: Date] = [:]
    /// The station the held rail calls are "after" (P3-2): the calls of one station are not another's.
    @ObservationIgnored private var railCallsStationID: String?

    /// How often the board is asked for while the tab is in front (the legacy tab's 8 s).
    public static let pollEvery: Duration = .seconds(8)
    /// A plan that could not be fetched (timeout, upstream error, offline) is asked again after this, by how many times in
    /// a row it has failed (Change 250): 7.5 s after the first and second failures (so the next poll), then 15 s, and 30 s for good, so a
    /// planner that keeps failing is not hammered. A refusal (no journey, bad request) is deterministic: `planRefusedRetryAfter`.
    static let planRetryAfter: [TimeInterval] = [7.5, 7.5, 15, 30]
    /// A held plan that has aged is asked again no sooner than this after the last try.
    static let planRefreshAfter: TimeInterval = 30
    static let planRefusedRetryAfter: TimeInterval = 30
    static func retryDelay(failures: Int, refused: Bool = false) -> TimeInterval {
        if refused { return planRefusedRetryAfter }
        return planRetryAfter[min(max(failures, 1), planRetryAfter.count) - 1]
    }
    /// One plan attempt gives up after this (the planner's own calls are several round trips): a planner that never answers
    /// is a `timedOut` failure, so the last good plan stays with its age. Timed by a GCD timer, not `Task.sleep`, which
    /// starves on a saturated cooperative pool.
    public static let defaultPlanDeadline: Duration = .seconds(25)

    struct PlanRecord {
        var answer: CommutePlanAnswer?
        var at: Date?
        var failure: (reason: Reason, offline: Bool)?
        /// Failures in a row since the last answer.
        var failures = 0
        /// The newest failure was an answer (a refusal), not a failure to reach the planner.
        var refused: Bool { failure.map { !$0.offline && !CommutePlanner.isUnreachable($0.reason) } ?? false }
        var triedAt: Date
        /// D8: kept from before this launch. Asked again at once and never shown live until the planner answers.
        var restored = false
    }

    public init(provider: any TransitProvider, inputs: CommuteStoreInputs, bridge: @escaping @MainActor () -> TripBridge? = { nil },
                model commute: CommuteModel = CommuteModel(), now: @escaping @Sendable () -> Date,
                deadlines: any DeadlineScheduler,
                planDeadline: Duration = CommuteTabStore.defaultPlanDeadline,
                qaPlanFailures: Int = 0, planMemory: CommutePlanMemory? = nil) {
        self.provider = provider
        self.qaPlanFailuresLeft = qaPlanFailures
        self.planDeadline = planDeadline
        self.deadlines = deadlines
        self.planner = CommutePlanner(provider: provider)
        self.inputs = inputs
        self.bridge = bridge
        self.commute = commute
        self.now = now
        self.memory = planMemory
        if let k = planMemory?.load(now: now()) {
            kept = k
            if let p = k.plan { plans[p.key] = PlanRecord(answer: p.answer, at: p.at, failure: nil, triedAt: p.at, restored: true) }
            lastBoard = k.board
        }
        let first = commute.screen(CommuteInputs(saved: inputs.saved(), live: CommuteLive(), now: now(), isLocked: inputs.isLocked()))
        self.screen = first
        self.model = CommuteScreenModel.make(first, fare: FareDisplay.shown(first.route?.fare, showFares: inputs.showFares()), cautions: [], now: now())
        // D8: a kept plan is on screen (with its age) from the first frame, not only once the planner answers or times out.
        if kept.plan != nil { rebuild() }
    }

    // MARK: Running

    /// Polls while the calling task runs (the view's `.task`, restarted when the app comes to the front): one cycle,
    /// then one every `pollEvery`, until cancelled.
    public func run() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: Self.pollEvery) } catch { return }
        }
    }

    /// One cycle (pull to refresh too). A call while one is in flight waits for it and has one more run after it (the
    /// one in flight may have read the saved state before a flip), never two at once.
    public func refresh() async {
        if let running {
            // A plan in flight for a trip that has since changed (a flip, a pin, a detour) is cancelled (its plan job and
            // broker calls stop, nothing it was doing is recorded) and the cycle runs once more. For the same trip the
            // plan is waited for: cancelling it on every pull would mean a slow planner never finishes.
            again = true
            if let inflight = planningKey, inflight != commute.screen(CommuteInputs(saved: inputs.saved(), live: live, now: now())).needs.plan?.key {
                running.cancel()
            }
            await running.value
            return
        }
        repeat {
            again = false
            let task = Task { [weak self] in
                guard let self else { return }
                await self.cycle()
            }
            running = task
            await task.value
            running = nil
        } while again && !Task.isCancelled
    }

    /// Saved state may have changed elsewhere (Settings, a flip, a pin, a detour): evaluate again now, and fetch only when
    /// the trip, its route or its board did change (the app's store also publishes tab switches).
    public func inputsChanged() {
        let before = (screen.needs.plan?.key, screen.needs.board?.id)
        rebuild()
        guard before != (screen.needs.plan?.key, screen.needs.board?.id) else { return }
        Task { [weak self] in await self?.refresh() }
    }

    func cycle() async {
        live.location = inputs.directionFix()
        let modes = inputs.modes()
        if let held = plansModes, held != modes { plans = [:]; lastBoard = nil }
        plansModes = .some(modes)
        var screen = evaluate()
        // The plan, once per trip and route (again when it has aged, or after a failure has waited its turn). With a plan
        // already held, the board is polled while the planner works, so a slow planner never ages a live board.
        if let request = screen.needs.plan, needsPlan(request.key) {
            let held = plans[request.key]?.answer != nil
            let planner = planner, departing = now(), walk = live.walk, includeWalk = inputs.includeWalk()
            let injected = qaPlanFailuresLeft > 0
            if injected { qaPlanFailuresLeft -= 1 }
            planningKey = request.key
            let job = Task {
                injected ? CommutePlanOutcome.failed(Reason("timedOut", detail: "-qaPlanFail"), offline: false)
                    : await planner.plan(request, departing: departing, modes: modes, walk: walk, includeWalk: includeWalk)
            }
            var polled: String?
            if held, let stop = screen.needs.board {
                await fetchBoard(stop, origin: screen.context?.origin)
                polled = stop.id
            }
            // The tab leaving (or the app backgrounding) cancels the plan job and its broker calls; a cancelled answer is not recorded.
            let outcome = await Self.race(job, deadline: planDeadline, scheduler: deadlines)
            planningKey = nil
            if Task.isCancelled { return }
            record(outcome, for: request.key)
            screen = evaluate()
            if let stop = screen.needs.board, stop.id != polled { await fetchBoard(stop, origin: screen.context?.origin) }
        } else if let stop = screen.needs.board {
            await fetchBoard(stop, origin: screen.context?.origin)
        }
        // Cancelled (the trip changed): nothing below is recorded or published as if it were an answer.
        if Task.isCancelled { return }
        // D8: one write per cycle at most, plan and board together. A failed write is retried by the next answer.
        if keptChanged, let memory {
            memory.save(kept)
            keptChanged = false
        }
        if screen.needs.board == nil { live.walk = nil }
        // The followed route's line status (R39): the broker keeps it two minutes, so this is a cache hit most polls.
        let lines = LegCaution.lineIDs(evaluate().route?.legs ?? [])
        if lines.isEmpty {
            lineStatus = nil
        } else {
            let answer = await provider.lineStatus(lines)
            if Task.isCancelled { return }
            lineStatus = (lines, answer)
        }
        rebuild()
    }

    /// The plan job's outcome, or `timedOut` when it has not answered by the deadline (the job is cancelled then). Cancelling
    /// the caller cancels the job. Whichever comes first resumes once.
    nonisolated static func race(_ job: Task<CommutePlanOutcome, Never>, deadline: Duration,
                                 scheduler: any DeadlineScheduler) async -> CommutePlanOutcome {
        let gate = DeadlineGate()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<CommutePlanOutcome, Never>) in
                gate.install(c)
                let timer = scheduler.schedule(after: deadline) {
                    if gate.resume(.failed(Reason("timedOut", detail: "the planner did not answer in time"), offline: false)) { job.cancel() }
                }
                Task {
                    let outcome = await job.value
                    timer.cancel()
                    gate.resume(outcome)
                }
            }
        } onCancel: {
            // A planner that ignores cancellation must not hold the caller: release it now (the caller drops the outcome).
            gate.resume(.failed(Reason("cancelled"), offline: false))
            job.cancel()
        }
    }

    /// The board the model asks for (the planner's boarding stop, else the trip's origin), and the walk to it.
    private func fetchBoard(_ stop: Station, origin: Station?) async {
        let settingsModes = inputs.modes()
        let modes = stop.id == origin?.id ? settingsModes : nil
        var result = await provider.stationArrivals(stationID: stop.id, modes: modes)
        // M0-P1-settings-2: a row of a mode Settings > Transit Modes has switched off is never shown, whatever the broker sent
        // (and whichever stop the board is for: the planner's boarding stop is not the trip's origin).
        let before = result.value?.count ?? 0
        result = Self.dropping(modesOff: settingsModes, from: result)
        live.boardModesHidden = before > 0 && (result.value?.isEmpty ?? false)
        if Task.isCancelled { return }
        let t = now()
        if case .fresh(let rows, let asOf) = result {
            live.memory.note(rows, now: t)
            lastBoard = CommutePlanMemory.Kept.Board(stopID: stop.id, rows: rows, at: asOf, modes: modes)
            if keptBoardAt.map({ t.timeIntervalSince($0) >= Self.boardKeptEvery || t < $0 }) ?? true {
                kept.board = lastBoard
                keptBoardAt = t
                keptChanged = true
            }
        } else if result.value == nil, let held = lastBoard, held.stopID == stop.id, held.modes == modes,
                  case let age = t.timeIntervalSince(held.at), age.isFinite, age <= CommutePlanMemory.boardMaxAge, age >= -CommutePlanMemory.maxSkew {
            // D8: the provider holds nothing for this stop (a cold launch): the last board listed, with its time.
            switch result {
            case .offline: result = .offline(lastGood: held.rows, since: held.at)
            case .refused(let why) where CommutePlanner.isUnreachable(why): result = .stale(held.rows, age: .seconds(max(0, age)), because: why)
            default: break
            }
        }
        live.board = CommuteAnswer(key: stop.id, Self.ordered(result).commuteFeed)
        boardReceivedAt = now()
        if let rows = result.value { startRailCalls(rows: rows, at: stop) }
        let walk = Self.walk(from: inputs.walkFix(), to: stop, now: now(), previous: live.walk)
        // Walk-time toggle OFF: no walk reaches the model (every train catchable, hero "Departs"), unless the rider is at the stop.
        live.walk = (inputs.includeWalk() || walk?.atStop == true) ? walk : nil
    }

    // MARK: Rail calls (R193, R199)

    /// R199: where National Rail trains call after this station, so a loop train labelled with a London terminus is told from
    /// a London-bound one and the hero can offer a rail train at all (a National Rail row is never matched by its name:
    /// Change 194). The legacy Leave-by filled `TripPlan.railCallsByRID` from the app target; the Commute tab now does it.
    /// Asked OFF the refresh (it never holds the board), at most 4 at a time, each train once in flight; a failure is not
    /// asked again for 60 s; an answer is refreshed after 3 min; entries are dropped 30 min after they were fetched. A failed
    /// answer, or one without this station, leaves the calls unknown and the matcher refuses the train.
    private func startRailCalls(rows: [Departure], at stop: Station) {
        let t = now()
        // P3-2: `railCallsByRID` holds the calls AFTER the station that was shown when they were fetched. Once the board is
        // for another station, those entries are wrong for it (a London-bound train would look on-plan): drop what this
        // store fetched, and ask again for the new station.
        if railCallsStationID != stop.id {
            for rid in railCallsFetchedAt.keys { TripPlan.railCallsByRID[rid] = nil }
            railCallsFetchedAt = [:]
            railCallsFailedAt = [:]
            railCallsStationID = stop.id
        }
        for (rid, at) in railCallsFetchedAt where t.timeIntervalSince(at) > 30 * 60 || t < at {
            railCallsFetchedAt[rid] = nil
            TripPlan.railCallsByRID[rid] = nil
        }
        // (`screen` is only rebuilt at the end of a cycle: ask the model what it needs now.)
        let needs = commute.screen(CommuteInputs(saved: inputs.saved(), live: live, now: t)).needs
        guard let key = needs.plan?.key, let routes = plans[key]?.answer?.routes else { return }
        let planned = routes.compactMap(\.plannedBoarding)
        guard !planned.isEmpty else { return }
        // The plan line's trains in the next hour too, so a train after a planned one that has gone can be matched by where
        // it calls. Rows in the planned minutes first, then by time.
        let lines = Set(TripPlan(routes: routes).services.map(\.lineKey))
        let wanted = rows.compactMap { d -> (rid: String, inWindow: Bool, at: Date)? in
            guard TripPlan.isNationalRail(d), lines.contains(TripPlan.lineKey(d.line)), let rid = d.serviceId, !rid.isEmpty,
                  !railCallsInFlight.contains(rid),
                  railCallsFailedAt[rid].map({ t.timeIntervalSince($0) > 60 || t < $0 }) ?? true,
                  railCallsFetchedAt[rid].map({ t.timeIntervalSince($0) > 180 || t < $0 }) ?? true,
                  let when = TripPlan.boardTime(d), when > t.addingTimeInterval(-120) else { return nil }
            let inWindow = planned.contains { abs(when.timeIntervalSince($0)) <= TripPlan.railMatchWindow }
            guard inWindow || when <= t.addingTimeInterval(3600) else { return nil }
            return (rid, inWindow, when)
        }
        .sorted { ($0.inWindow ? 0 : 1, $0.at) < ($1.inWindow ? 0 : 1, $1.at) }
        var seen = Set<String>()
        let ids = Array(wanted.map(\.rid).filter { seen.insert($0).inserted }.prefix(max(0, 4 - railCallsInFlight.count)))
        guard !ids.isEmpty else { return }
        railCallsInFlight.formUnion(ids)
        let provider = provider, name = StationSearchCleanup.displayName(stop.name)
        railCallsPending = Task { [weak self] in
            await withTaskGroup(of: (String, [RailCall]?).self) { group in
                for rid in ids {
                    group.addTask { (rid, await provider.railCalls(rid: rid, upcoming: [name], passed: []).value) }
                }
                for await (rid, calls) in group { self?.noteRailCalls(rid, calls, at: stop) }
            }
            self?.rebuild()
        }
    }

    private func noteRailCalls(_ rid: String, _ calls: [RailCall]?, at stop: Station) {
        railCallsInFlight.remove(rid)
        // The board moved on to another stop while this was asked: the answer is for a station no longer shown.
        guard stop.id == live.board?.key else { return }
        if let calls, let after = TripPlan.callsAfter(calls, boarding: stop.name, crs: TripPlan.crs(stop.id)) {
            TripPlan.railCallsByRID[rid] = after
            railCallsFetchedAt[rid] = now()
            railCallsFailedAt[rid] = nil
        } else {
            railCallsFailedAt[rid] = now()
        }
    }

    // MARK: Intents

    public func send(_ intent: Intent) {
        guard !inputs.isLocked() else { return }
        switch intent {
        case .commute(let c): act(c)
        case .refresh, .retry: Task { [weak self] in await self?.refresh() }
        default: break // not Commute intents
        }
    }

    private func act(_ intent: CommuteIntent) {
        let offered = screen.actions
        switch intent {
        case .flip where offered.contains(.flip): onFlip?(); inputsChanged()
        case .endTrip where offered.contains(.endTrip):
            if let action = screen.context?.header.endAction { onEndTrip?(action) }
            inputsChanged()
        case .chooseJourney where offered.contains(.chooseJourney): if let c = screen.context { onChooseJourney?(c) }
        case .editPlaces where offered.contains(.editPlaces): onEditPlaces?()
        case .goElsewhere where offered.contains(.goElsewhere): onGoElsewhere?()
        case .track(let id) where offered.contains(.openRow): track(rowID: id)
        default: break // an action the screen doesn't offer now
        }
    }

    /// Track: open the preview screen for this row, or start the trip directly when auto-start is on (A134).
    /// Default (auto-start off): the preview calls "I'm on this" to start the trip (T1 fix: previewing a departure
    /// must never start the session directly without the rider's explicit step). Auto-start on: starts at once.
    /// FLOW-3: when the new trip is available the preview is the themed pre-board screen (`onOpenRow` with the row's
    /// whole route and context); with it off, the app's legacy tracker (`onTrackUnavailable`).
    @discardableResult
    func track(rowID: String) -> TripBridgeOutcome {
        guard let row = screen.departures.first(where: { $0.id == rowID }), !row.isCancelled, !row.timing.hasLeft,
              let stop = screen.needs.board else { return .unavailable }
        let departure = row.departure
        if let b = bridge(), b.isAvailable {
            let alight = row.route.flatMap { TripBridge.alight(AlightCandidate.legs(of: $0), station: stop, departure: departure) }
            let lineID = inputs.lineID(departure) ?? (departure.wireMode == .bus ? departure.line.lowercased() : nil)
            // A134: auto-start on → start the trip directly (same facts the preview's "I'm on this" would send).
            if inputs.tripAutoStart() {
                return b.track(station: stop, departure: departure, lineID: lineID, alight: alight,
                               route: row.route, context: row.route == nil ? nil : screen.context)
            }
            // A row tied to no planned route (an unmatched board, listed as information only) is a one-off pick, never
            // labelled as the commute (R99/R103).
            onOpenRow?(TripPreviewTarget(station: stop, departure: departure, lineID: lineID, alight: alight,
                                         route: row.route, context: row.route == nil ? nil : screen.context))
        } else {
            onTrackUnavailable?(stop, departure)
        }
        return .unavailable
    }

    // MARK: The model

    private func evaluate() -> CommuteScreen {
        let t = now()
        var feed = live
        // Only this request's plan: `CommuteModel` also checks the key.
        if let request = commute.screen(CommuteInputs(saved: inputs.saved(), live: live, now: t)).needs.plan {
            feed.plan = plans[request.key].flatMap { Self.feed($0, now: t) }.map { CommuteAnswer(key: request.key, $0) }
        } else {
            feed.plan = nil
        }
        live.plan = feed.plan
        // R234: a stale board is as old as it arrived plus the time it has been held.
        if let held = boardReceivedAt, let board = live.board { feed.board = CommuteAnswer(key: board.key, board.feed.aged(since: held, now: t)) }
        return commute.screen(CommuteInputs(saved: inputs.saved(), live: feed, now: t, isLocked: inputs.isLocked()))
    }

    private func rebuild() {
        let s = evaluate()
        screen = s
        model = CommuteScreenModel.make(s, fare: FareDisplay.shown(s.route?.fare, showFares: inputs.showFares()), cautions: cautions(for: s), now: now(), riding: inputs.isRiding())
    }

    /// The followed route's line cautions (R39): a line not in good service, or "couldn't check", only for the lines
    /// the answer was asked for (never another route's status).
    private func cautions(for s: CommuteScreen) -> [LegCaution] {
        guard let legs = s.route?.legs, let held = lineStatus, held.lines == LegCaution.lineIDs(legs) else { return [] }
        return LegCaution.cautions(for: legs, answer: held.answer)
    }

    private func needsPlan(_ key: String) -> Bool {
        guard let r = plans[key] else { return true }
        if r.restored { return true }
        let t = now()
        let sinceTry = t.timeIntervalSince(r.triedAt)
        // A clock that moved back: ask again rather than wait for ever.
        if !sinceTry.isFinite || sinceTry < 0 { return true }
        if r.failure != nil { return sinceTry >= Self.retryDelay(failures: r.failures, refused: r.refused) }
        guard let at = r.at else { return true }
        let age = t.timeIntervalSince(at)
        return !age.isFinite || age < 0 || (age >= commute.planLiveFor && sinceTry >= Self.planRefreshAfter)
    }

    private func record(_ outcome: CommutePlanOutcome, for key: String) {
        let t = now()
        var r = plans[key] ?? PlanRecord(answer: nil, at: nil, failure: nil, triedAt: t)
        r.triedAt = t
        r.restored = false
        switch outcome {
        case .answer(let a):
            r.answer = a
            r.at = t
            kept.plan = CommutePlanMemory.Kept.Plan(key: key, answer: a, at: t)
            keptChanged = true
            r.failure = nil
            r.failures = 0
        case .failed(let why, let offline):
            r.failure = (why, offline)
            r.failures += 1
        }
        plans[key] = r
        // Plans for other trips are not kept past the hour (a flip back within it reuses its plan).
        plans = plans.filter { $0.key == key || t.timeIntervalSince($0.value.triedAt) < 3600 }
    }

    /// A plan record as the model reads it: the answer, fresh; a failure with no network, the last good answer and
    /// when; a failure the planner could not answer (5xx, timeout, unreadable), the last good answer with its age; a
    /// refusal ("no journey", a stop it can't place), refused (the last answer is no longer true).
    static func feed(_ r: PlanRecord, now: Date) -> CommuteFeed<CommutePlanAnswer>? {
        // D8: kept from before this launch and not asked again yet: the last good plan with its age, never live.
        if r.restored, r.failure == nil, let a = r.answer, let at = r.at {
            let age = max(0, now.timeIntervalSince(at))
            return .stale(a, age: .seconds(age.isFinite ? age : 0), because: Reason("aged"))
        }
        guard let failure = r.failure else {
            guard let a = r.answer, let at = r.at else { return nil }
            return .fresh(a, asOf: at)
        }
        if failure.offline { return .offline(lastGood: r.answer, since: r.answer == nil ? nil : r.at) }
        if CommutePlanner.isUnreachable(failure.reason), let a = r.answer, let at = r.at {
            let age = max(0, now.timeIntervalSince(at))
            return .stale(a, age: .seconds(age.isFinite ? age : 0), because: failure.reason)
        }
        return .refused(failure.reason)
    }

    /// The board in time order (R267: by instant, never by the mixed "Z" / "+01:00" strings).
    static func dropping(modesOff param: String?, from result: FetchResult<[Departure]>) -> FetchResult<[Departure]> {
        guard param != nil else { return result }
        func keep(_ rows: [Departure]) -> [Departure] { rows.filter { ModeSelection.keeps(departureMode: $0.mode, param: param) } }
        switch result {
        case .fresh(let v, let at): return .fresh(keep(v), asOf: at)
        case .stale(let v, let age, let why): return .stale(keep(v), age: age, because: why)
        case .offline(let v, let since): return .offline(lastGood: v.map(keep), since: since)
        case .refused: return result
        }
    }

    static func ordered(_ result: FetchResult<[Departure]>) -> FetchResult<[Departure]> {
        switch result {
        case .fresh(let v, let at): .fresh(LeaveBy.ordered(v), asOf: at)
        case .stale(let v, let age, let why): .stale(LeaveBy.ordered(v), age: age, because: why)
        case .offline(let v, let since): .offline(lastGood: v.map(LeaveBy.ordered), since: since)
        case .refused(let why): .refused(why)
        }
    }

    // MARK: Walk

    /// The walk to the boarding stop from a trusted fix: the straight line x 1.3 at 80 m/min (the legacy tab's pace when
    /// Apple Maps can't route; never claimed as routed). Within 250 m it is "at the stop" only from a fix under 30 s old
    /// (Change 202) and within the stop's radius, with 50 m of hysteresis so standing on the edge doesn't flip the hero.
    static func walk(from fix: LocationFix?, to stop: Station, now: Date, previous: WalkEstimate?) -> WalkEstimate? {
        guard let fix, let target = stop.coordinate, target.isUsablePlace, fix.coordinate.isUsablePlace else { return nil }
        let straight = fix.distance(from: LocationFix(latitude: target.latitude, longitude: target.longitude))
        guard straight.isFinite, straight >= 0 else { return nil }
        if straight <= 250 {
            let slack = previous?.atStop == true ? 50.0 : 0
            return WalkEstimate(seconds: Int(safe: straight * 1.3 / 80 * 60), metres: Int(safe: straight), routed: false,
                                atStop: LeaveByFix.mayPlaceAtStop(fix, now: now)
                                    && WalkEstimate.isAtStop(distance: straight - slack, accuracy: fix.horizontalAccuracy))
        }
        let metres = straight * 1.3
        return WalkEstimate(seconds: Int(safe: metres / 80 * 60), metres: Int(safe: metres), routed: false)
    }
}

/// Resumes a continuation once, from whichever of the answer, the deadline and a cancellation comes first. An outcome that
/// arrives before the continuation is installed (a cancellation on entry) is kept and delivered on install.
private final class DeadlineGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CommutePlanOutcome, Never>?
    private var early: CommutePlanOutcome?
    private var done = false

    func install(_ c: CheckedContinuation<CommutePlanOutcome, Never>) {
        let pending: CommutePlanOutcome? = lock.withLock {
            if let early { return early }
            continuation = c
            return nil
        }
        if let pending { c.resume(returning: pending) }
    }

    /// True when this call decided the outcome.
    @discardableResult
    func resume(_ outcome: CommutePlanOutcome) -> Bool {
        let (decided, c) = lock.withLock { () -> (Bool, CheckedContinuation<CommutePlanOutcome, Never>?) in
            if done { return (false, nil) }
            done = true
            let c = continuation
            continuation = nil
            if c == nil { early = outcome }
            return (true, c)
        }
        c?.resume(returning: outcome)
        return decided
    }
}
