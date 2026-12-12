import Domain
import Foundation
import Observation

// PR-A3: TripSession v1, the application layer's one trip (plan principle 1: an active trip is app state, not a
// screen). It polls only the calls the trip needs (`TripEngine.needs`), keeps the trip's memory across polls and
// launches (`TripSnapshot`, saved on every phase change, every 30 s on board and when live state changes), and publishes one value,
// `current` (`NowModel`), that the trip screen, the pill, the Watch and later the Live Activity render.
//
// Concurrency: main actor. A poll in flight carries the session's generation; if the trip ends or is replaced while
// it waits, its answers are dropped. No trip, no polling: the loop exists only while a trip runs.
// Built once, on first use (`AppServices.trip`).

@MainActor
@Observable
public final class TripSession: TripSessionProviding {
    public private(set) var current: NowModel?
    /// ADR-033: the trip's map, published with `current`; nil unless a screen places a map (`beginPlacingMap`).
    public private(set) var currentMap: TripMapModel?
    /// Change 236 (R96): a trip runs and it will pause while the phone is locked (location refused, or no background
    /// mode): the trip screen says so. False with no trip, and while the location question is still up.
    public private(set) var trackingPausesWhenLocked = false
    /// Change 240 (M2): a trip runs and the rider has refused notifications, so no alert will show.
    public private(set) var alertsAreOff = false
    /// Change 240 (M4): a trip runs on approximate location (Precise Location off): it follows the timetable, not the phone.
    public private(set) var locationIsApproximate = false
    /// Change 240 (M1): the trip was resumed after the app was closed or killed: tracking stopped at this time (the last
    /// save). Cleared by the first live answer, or when the trip ends.
    public private(set) var trackingInterruptedAt: Date?
    /// Change 240: the notes the trip screen shows about the tracking, besides the pause-when-locked one.
    public var trackingNotes: [CopyKey] {
        var notes: [CopyKey] = []
        if alertsAreOff { notes.append(.tripAlertsOff) }
        if locationIsApproximate { notes.append(.tripLocationApproximate) }
        if trackingInterruptedAt != nil { notes.append(.tripTrackingInterrupted) }
        return notes
    }
    /// Change 240 (M3): the "location turned off" notice was sent for this trip.
    @ObservationIgnored private var toldLocationOff = false
    /// A backstop notification is set this long before the estimated arrival at the stop to get off at.
    public static let backstopLead: TimeInterval = 120

    @ObservationIgnored private let provider: any TransitProvider
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let location: any LocationSource
    @ObservationIgnored private let store: any TripSnapshotStoring
    @ObservationIgnored private let autoPoll: Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    /// R254 (Change 204): the termini placed so far (the app: `TripPlan.terminusCoordinates`; tests: none, so no test
    /// reads a cache another test writes).
    @ObservationIgnored private let railTermini: @MainActor () -> [String: Coordinate]
    @ObservationIgnored private let railNetwork: @MainActor () -> RailNetwork?
    /// R254: how long a poll waits, in all, for the listed trains' calls (`railCallsCap`; tests shorten it).
    @ObservationIgnored private let railCallsWait: Duration
    /// The rider's last pull to refresh (for tests to await).
    @ObservationIgnored private(set) var refreshTask: Task<Void, Never>?
    /// R254: fires the deadline; tests inject an immediate scheduler to remove wall-clock dependency.
    /// R254: the rail-calls cap's timer (its own threads: see `DeadlineScheduler`; tests may fire it at once).
    @ObservationIgnored private let railCallsScheduler: any DeadlineScheduler
    @ObservationIgnored private(set) var engine: TripEngine?
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastSaved: Date?
    /// R81/R83: what the last write described, and when a write was last tried for it (a failed one is retried on a
    /// later poll, no sooner than `contentSaveGap`).
    @ObservationIgnored private var savedState: SavedState?
    @ObservationIgnored private var lastContentAttempt: Date?
    /// A live answer has been written for this trip: a later flap between live and stale is not "the first".
    @ObservationIgnored private var savedLive = false
    /// The last write landed (false: it failed, and the next try waits `contentSaveGap`).
    @ObservationIgnored private var lastWriteLanded = true
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var locationRunning = false
    /// The trip (generation) whose poll is running: a refresh or the loop never starts a second one alongside it,
    /// and a new trip's first poll is never held up by the old trip's.
    @ObservationIgnored private var pollingGeneration: Int?
    /// ADR-033: screens that place a map right now (calls nest), and the leg's geometry, built once per leg.
    @ObservationIgnored private var mapPlacers = 0
    @ObservationIgnored private var mapLine: (key: TripMapGeometryKey, geometry: LegLine)?
    /// How many times a leg's line was built (a test: once per leg, not per publish).
    @ObservationIgnored private(set) var mapGeometryBuilds = 0
    /// ADR-033, the legacy screen's rider evidence (`LineTimelineView.bestRiderFix`, `trackingSince`): the last fix that was
    /// good enough to place the vehicle, and when the GPS last (re)started. A fix taken before that is no evidence once it
    /// is not fresh (the phone may have gone a long way since: location refused, or the app was suspended).
    @ObservationIgnored private var lastGoodFix: RiderFix?
    @ObservationIgnored private var trackingSince: Date?
    /// Change 236 (R173): the trip's key moments (`TripNudgeDetector`) and where they go.
    @ObservationIgnored private let alerts: any TripAlerting
    @ObservationIgnored private var nudges = TripNudgeDetector()
    /// The app is in front (the scene is active): `AppServices.setActive`. In the background the poll is slower and a
    /// moment is a notification, never a haptic.
    @ObservationIgnored public private(set) var isForeground = true
    /// The trip screen is the screen in front (the composition root sets it): a moment is then a haptic only.
    @ObservationIgnored public var isTripScreenShowing: @MainActor () -> Bool = { false }

    /// In the background the poll waits this many times longer (battery; the approach still comes within a stop).
    public static let backgroundSlowdown: Double = 2

    /// On board, the snapshot is rewritten at least this often (plan A1).
    public static let saveEvery: TimeInterval = 30
    /// Live state that changed since the last write (stops, direction, the departure's basis or time) is written at most
    /// this often; the first live answer is written at once (R81, R83).
    public static let contentSaveGap: TimeInterval = 15
    /// R254 (Change 204): the listed trains' calls are asked together, and the poll waits for them at most this long in
    /// all (each call alone may take the app's 15 s timeout); a late answer is dropped and counts as refused.
    public static let railCallsCap: Duration = .seconds(8)
    /// The app's session: the live clock, real sleeps.
    public convenience init(provider: any TransitProvider, clock: Clock, location: any LocationSource,
                            store: any TripSnapshotStoring, alerts: any TripAlerting = NoTripAlerts(), railNetwork: RailNetwork?,
                            deadlines: any DeadlineScheduler) {
        self.init(provider: provider, now: { clock.now() }, location: location, store: store, autoPoll: true,
                  sleep: { try await Task.sleep(for: $0) }, alerts: alerts, railTermini: { TripPlan.terminusCoordinates },
                  railNetwork: { railNetwork }, railCallsScheduler: deadlines)
    }

    /// Tests: a clock they move, and `autoPoll: false` to drive each poll with `tick()`.
    init(provider: any TransitProvider, now: @escaping @MainActor () -> Date, location: any LocationSource,
         store: any TripSnapshotStoring, autoPoll: Bool, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         alerts: any TripAlerting = NoTripAlerts(),
         railTermini: @escaping @MainActor () -> [String: Coordinate] = { [:] },
         railNetwork: @escaping @MainActor () -> RailNetwork?,
         railCallsWait: Duration = TripSession.railCallsCap,
         railCallsScheduler: any DeadlineScheduler) {
        self.railTermini = railTermini
        self.railNetwork = railNetwork
        self.railCallsWait = railCallsWait
        self.railCallsScheduler = railCallsScheduler
        self.provider = provider
        self.alerts = alerts
        self.clock = now
        self.location = location
        self.store = store
        self.autoPoll = autoPoll
        self.sleep = sleep
        location.setStateChangeHandler { [weak self] in self?.locationStateChanged() }
    }

    /// A poll loop is running.
    public var isPolling: Bool { loop != nil }

    // MARK: TripSessionProviding

    public func start(_ request: TripStartRequest) {
        endLoop()
        generation += 1
        store.delete()
        lastSaved = nil
        savedState = nil
        lastContentAttempt = nil
        savedLive = false
        lastWriteLanded = true
        failures = 0
        mapLine = nil
        comingChoice = nil
        lastGoodFix = nil
        nudges.reset()
        toldLocationOff = false
        trackingInterruptedAt = nil
        guard !request.plan.legs.isEmpty else {
            engine = nil
            current = nil
            currentMap = nil
            stopLocation()
            alerts.tripEnded()
            publishTracking()
            return
        }
        let t = clock()
        engine = TripEngine(request, now: t)
        // A trip it replaces takes its notifications with it. Permission is asked when the rider starts a trip, never at
        // launch (a "no" changes nothing but the alerts).
        alerts.tripEnded()
        alerts.tripStarted()
        publish(at: t)
        scheduleBackstop(at: t)
        save(at: t, force: true)
        startLocation()
        if let e = engine { location.apply(e.locationPolicy(now: t, rider: RiderContext(fix: location.latest, status: location.status, now: t))) }
        if autoPoll { startLoop() }
    }

    public func send(_ intent: TripIntent) {
        guard var e = engine else { return }
        let t = clock()
        switch intent {
        case .confirmBoarded: e.confirmBoarded(now: t)
        case .madeIt: e.madeIt()
        case .undo: e.undo()
        case .acceptProposal: e.acceptProposal(now: t)
        case .declineProposal: e.declineProposal()
        case .requestClose: if !e.isFinished { e.confirmingClose = true }
        case .cancelClose: e.confirmingClose = false
        case .confirmClose: e.close(now: t)
        case .openTrip: return
        case .refresh:
            refreshTask = Task { await self.tick() }
            return
        }
        engine = e
        publish(at: t)
        if e.closed {
            // Closed by the rider: gone from every surface, never resumed, nothing more polled.
            end()
        } else {
            save(at: t, force: true)
        }
    }

    /// Change 168: the planner's new route for the rest of the trip (a replan mid-trip). Legs already ridden are kept
    /// with their memory; false when nothing changed (no trip, finished, or a route with no ride).
    @discardableResult
    public func replan(with route: JourneyRoute) -> Bool {
        guard var e = engine else { return false }
        let t = clock()
        guard e.replan(with: route, now: t) else { return false }
        engine = e
        publish(at: t)
        save(at: t, force: true)
        return true
    }

    /// R275 (Change 199): the running trip's origin, from its plan (a resumed trip's too).
    public var tripOrigin: TripOrigin? { engine?.plan.origin }

    public func resumeIfNeeded() async {
        guard engine == nil, let data = store.load() else { return }
        let t = clock()
        guard let snap = TripSnapshot.decode(data), !TripEngine.isExpired(snap, now: t) else {
            // Corrupt, from a newer build, closed, or past its ghost expiry: discarded, never shown (nor its notifications).
            store.delete()
            alerts.tripEnded()
            return
        }
        generation += 1
        nudges.reset()
        toldLocationOff = false
        let e = TripEngine(resuming: snap)
        engine = e
        // Nothing relaunches a killed app: a trip found in the store means tracking stopped when it was last saved.
        trackingInterruptedAt = e.isFinished ? nil : snap.savedAt
        if var last = snap.lastNow {
            // What the rider last saw, marked with its age until the first poll answers.
            last.freshness = e.freshness
            // R46: its times are kept, not live: drawn as such until a fresh answer comes.
            if let stops = last.progress?.stops { last.progress?.stops = stops.map(\.carried) }
            // R83: so are the departure and the arrival estimate: the last live ones, never drawn as live.
            if let departs = last.vehicle?.departs { last.vehicle?.departs = departs.carried }
            last.legArrival = last.legArrival?.carried
            last.tripArrival = last.tripArrival?.carried
            // The engine is not asking "End this trip?" after a relaunch: neither is what it shows.
            last.isConfirmingClose = false
            last.pill?.isConfirmingClose = false
            current = last
        } else {
            publish(at: t)
        }
        // A resumed trip has no line yet: its screen draws without the map until the first poll loads it.
        publishMap(at: t)
        // The state it resumes in is the alerts' baseline: a moment already told is not told again.
        observeNudges(at: t)
        if !e.isFinished { startLocation() }
        alerts.refreshAuthorization()
        publishTracking()
        if autoPoll { startLoop() }
    }

    /// Ends the trip for every surface: no model (the pill and the trip screen go), no snapshot, no polling, no
    /// location. Called when the rider closes the trip. A poll in flight is
    /// dropped (generation).
    public func end() {
        generation += 1
        endLoop()
        stopLocation()
        // R281: the file store swallows a failed delete, and a trip left on disk comes back at the next launch. A closed
        // snapshot is written first, so what a failed delete leaves is discarded at launch (`TripEngine.isExpired`).
        if let e = engine, store.persists {
            var closed = e
            closed.close(now: clock())
            if let data = closed.snapshot(now: clock(), lastNow: nil).encoded() { store.save(data) }
        }
        store.delete()
        engine = nil
        current = nil
        currentMap = nil
        mapLine = nil
        lastGoodFix = nil
        lastSaved = nil
        savedState = nil
        lastContentAttempt = nil
        savedLive = false
        lastWriteLanded = true
        failures = 0
        nudges.reset()
        trackingInterruptedAt = nil
        alerts.tripEnded()
        publishTracking()
    }

    // MARK: Background (Change 236)

    /// The scene phase (`AppServices.setActive`). Back in front, a poll runs now rather than after the background wait.
    public func setForeground(_ foreground: Bool) {
        guard foreground != isForeground else { return }
        isForeground = foreground
        if foreground { alerts.refreshAuthorization() }
        publishTracking()
        if foreground, engine != nil, autoPoll { Task { await self.tick() } }
    }

    /// Whether the screen should say tracking pauses when locked (location status is read on every publish; it is not
    /// observable itself).
    private func publishTracking() {
        let pauses = engine.map { !$0.isFinished } == true
            && BackgroundTracking.pausesWhenLocked(status: location.status, backgroundCapable: location.tracksInBackground)
        if pauses != trackingPausesWhenLocked { trackingPausesWhenLocked = pauses }
        let running = engine.map { !$0.isFinished } == true
        let off = running && alerts.notificationsAllowed == false
        if off != alertsAreOff { alertsAreOff = off }
        let approximate = running && location.status == .reducedAccuracy
        if approximate != locationIsApproximate { locationIsApproximate = approximate }
    }

    /// Change 240 (M3): the permission changed or updates stopped for good. Re-published now (no poll needed); told once by
    /// notification when the app is not in front, since the rider would not see the screen.
    private func locationStateChanged() {
        publishTracking()
        guard engine.map({ !$0.isFinished }) == true, BackgroundTracking.pausesWhenLocked(status: location.status, backgroundCapable: true),
              !toldLocationOff else { return }
        toldLocationOff = true
        if !isForeground { alerts.deliverNotice(CopyKey.tripLocationStopped.text(.full)) }
    }

    /// Change 240 (M1): the notification that still fires if iOS kills the app. Set from the live estimate of arrival at the
    /// stop to get off at, `backstopLead` before it; replaced on every poll; none when the estimate is unknown or too near.
    private func scheduleBackstop(at t: Date) {
        guard let e = engine, !e.isFinished, e.phase.isRiding, let eta = current?.legArrival?.best, eta.isFiniteInstant else {
            alerts.replaceBackstop(nil)
            return
        }
        let fire = eta.addingTimeInterval(-Self.backstopLead)
        guard fire.timeIntervalSince(t) >= 5 else {
            alerts.replaceBackstop(nil)
            return
        }
        let stop = e.leg.alight?.name ?? ""
        let body = CopyKey.tripGetOffNext.text(.full, ["stop": stop])
        alerts.replaceBackstop(TripBackstop(id: TripBackstop.pendingID, fireAt: fire, body: body))
    }

    /// Feeds the published state to the detector and delivers a new moment once (R173).
    private func observeNudges(at t: Date) {
        guard let e = engine else { return }
        guard !e.isFinished else {
            // Arrived (or closed): the trip's notifications come down now, not at the ghost expiry.
            alerts.tripEnded()
            return
        }
        let issue = current?.issues.first { $0.severity == .alert }
        let input = TripNudgeInput(tripID: e.plan.id, legID: e.leg.id, legIndex: e.legIndex, phase: e.phase,
                                   line: e.phaseLine(now: t), alertLine: issue?.message, now: t)
        guard let nudge = nudges.observe(input) else { return }
        alerts.deliver(nudge, body: nudge.line.text(.full), route: TripAlertRoute.route(foreground: isForeground, tripScreenShowing: isTripScreenShowing()))
    }

    // MARK: Polling

    /// One poll: fetch what the trip needs, take the answers in, publish, save. Dropped if the trip ended or was
    /// replaced while it waited.
    func tick() async {
        let pollGen = generation
        guard pollingGeneration != pollGen else { return }
        pollingGeneration = pollGen
        defer { if pollingGeneration == pollGen { pollingGeneration = nil } }
        guard let first = engine else { return }
        if first.isFinished {
            expireIfNeeded()
            return
        }
        let gen = generation
        let needs = first.needs(now: clock())
        var o = TripObservation(now: clock())
        let p = provider
        var answered = 0
        var failed = 0
        func count<T>(_ r: FetchResult<T>) -> FetchResult<T> {
            answered += 1
            if !r.isFresh { failed += 1 }
            return r
        }
        for need in needs {
            switch need {
            case .boardArrivals(let id, let modes): o.boardArrivals = count(await p.stationArrivals(stationID: id, modes: modes))
            case .nextStationArrivals(let id, let modes): o.nextStationArrivals = count(await p.stationArrivals(stationID: id, modes: modes))
            case .vehicleCalls(let v, let line): o.vehicleCalls = count(await p.vehicleCalls(vehicleID: v, line: line))
            case .railCalls(let rid, let upcoming, let passed): o.railCalls = count(await p.railCalls(rid: rid, upcoming: upcoming, passed: passed))
            case .sequence(let line, let station, let towards): o.sequence = await p.lineSequence(lineID: line, stationID: station, towards: towards)
            case .connectionArrivals(let id, let modes): o.connectionArrivals = await p.stationArrivals(stationID: id, modes: modes)
            case .rideArrivals(let id, let modes): o.rideArrivals[id] = count(await p.stationArrivals(stationID: id, modes: modes))
            case .altBoardArrivals(let id, let modes): o.altBoardArrivals = count(await p.stationArrivals(stationID: id, modes: modes))
            }
            guard gen == generation else { return }
        }
        // R254 (Change 204): a National Rail leg with no run yet asks where the listed trains call (bounded per poll), so
        // the rider's train is found by its calls, never its name. Read on the main actor: the termini cache is written
        // there (legacy LeaveByModel). Not counted as failures: the board's own answer says whether the trip is live.
        o.railTermini = railTermini()
        o.railNetwork = railNetwork()
        let asks = first.railCandidateAsks(o)
        if !asks.isEmpty {
            o.candidateRailCalls = await Self.railCalls(asks, provider: p, wait: railCallsWait, scheduler: railCallsScheduler)
            guard gen == generation else { return }
        }
        guard gen == generation, var e = engine, !e.isFinished else { return }
        failures = answered > 0 && failed == answered ? failures + 1 : 0
        o.now = clock()
        let before = (e.legIndex, e.phase)
        e.ingest(o, rider: RiderContext(fix: location.latest, status: location.status, now: o.now))
        engine = e
        publish(at: o.now)
        scheduleBackstop(at: o.now)
        if trackingInterruptedAt != nil, current?.freshness.kind == .live { trackingInterruptedAt = nil }
        let changed = before != (e.legIndex, e.phase)
        save(at: o.now, force: changed)
        if e.isFinished { stopLocation() } else { location.apply(e.locationPolicy(now: o.now, rider: RiderContext(fix: location.latest, status: location.status, now: o.now))) }
    }

    /// R254: the listed trains' calls, asked together; whatever has not answered within `wait` is dropped and counts as
    /// refused ("timeout"), so the engine remembers it was asked and does not ask again for a minute. The calls run as
    /// their own detached tasks and are never awaited, so one that ignores cancellation (or never answers) can't hold
    /// the poll. Train-c full run (16 Oct): the deadline was a `Task.sleep` on Swift's cooperative pool, which other
    /// suites had saturated: it fired only at the end of the run (1697 s). The default `scheduler` is a GCD timer (its own
    /// threads, Device's `GCDDeadlineScheduler`); tests inject one that fires at once, so the deadline fires inside
    /// `withCheckedContinuation` before the continuation can queue behind other main-actor work (FLK-flaky-timing, 2026-10-27).
    static func railCalls(_ asks: [RailCandidateAsk], provider: any TransitProvider, wait: Duration,
                          scheduler: any DeadlineScheduler) async
        -> [String: FetchResult<[RailCall]>] {
        let box = RailCallsBox(asks.map(\.rid))
        return await withCheckedContinuation { (c: CheckedContinuation<[String: FetchResult<[RailCall]>], Never>) in
            box.begin(c)
            for ask in asks {
                Task.detached { box.add(ask.rid, await provider.railCalls(rid: ask.rid, upcoming: ask.upcoming, passed: [])) }
            }
            // `@Sendable`: not main-actor isolated (it runs on the scheduler's thread; a main-actor closure there traps).
            box.timer = scheduler.schedule(after: wait) { @Sendable in box.finish() }
        }
    }

    private func startLoop() {
        endLoop()
        let gen = generation
        let sleep = self.sleep
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = await self?.pollOnce(gen) else { return }
                do { try await sleep(interval) } catch { return }
            }
        }
    }

    /// One turn of the loop; nil ends it (the trip was replaced, closed, or is over and expired).
    private func pollOnce(_ gen: Int) async -> Duration? {
        guard gen == generation else { return nil }
        await tick()
        guard gen == generation, let interval = interval() else {
            if gen == generation { loop = nil }
            return nil
        }
        return interval
    }

    /// How long until the next poll: sooner near a change of phase, slower after failures (up to a minute).
    func interval() -> Duration? {
        guard let e = engine else { return nil }
        if e.closed { return nil }
        if e.isFinished { return .seconds(60) }
        let base: Double = switch e.phase {
        case .boarding, .approaching: 10
        case .atStop, .onBoard: 15
        case .planned: 30
        default: 20
        }
        // Change 236: in the background, slower (the backoff's cap with it).
        let slow = isForeground ? 1 : Self.backgroundSlowdown
        let backoff = min(60, base * pow(2, Double(min(failures, 3)))) * slow
        return .seconds(failures > 0 ? backoff : base * slow)
    }

    private func endLoop() {
        loop?.cancel()
        loop = nil
    }

    private func expireIfNeeded() {
        guard let e = engine, e.isPastExpiry(now: clock()) else { return }
        // Arrival + 15 min: the trip is over for every surface.
        engine = nil
        current = nil
        currentMap = nil
        mapLine = nil
        store.delete()
        generation += 1
        endLoop()
        stopLocation()
        nudges.reset()
        trackingInterruptedAt = nil
        alerts.tripEnded()
        publishTracking()
    }

    // MARK: Output, snapshot, location

    private func publish(at t: Date) {
        current = engine?.model(now: t)
        publishMap(at: t)
        observeNudges(at: t)
        publishTracking()
    }

    // MARK: Map (ADR-033)

    public func beginPlacingMap() {
        mapPlacers += 1
        // The moment `current` describes, so list and map agree from the first frame.
        publishMap(at: current?.generatedAt ?? clock())
    }

    public func endPlacingMap() {
        mapPlacers = max(0, mapPlacers - 1)
        if mapPlacers == 0 { setMap(nil) }
    }

    /// The map for the same engine state and time as `current`; nothing is worked out while no screen places one.
    private func publishMap(at t: Date) {
        guard mapPlacers > 0, let e = engine else {
            setMap(nil)
            return
        }
        var line: LegLine?
        if let key = e.mapGeometryKey() {
            if mapLine?.key != key {
                mapLine = e.buildMapGeometry().map { (key: key, geometry: $0) }
                mapGeometryBuilds += 1
            }
            line = mapLine?.geometry
        } else {
            mapLine = nil
        }
        // The fix the legacy screen would use: the newest when it is good for this vehicle, else the last good one; and what
        // the phone has reported since it.
        let latest = location.latest
        let isBus = TripMapBuilder.isBus(e.leg)
        let goodEnough = { (f: RiderFix) in f.accuracy.isFinite && f.accuracy > 0 && f.accuracy <= VehicleMapPosition.goodAccuracy(isBus: isBus) }
        if let latest, goodEnough(latest) { lastGoodFix = latest }
        let best = latest.flatMap { goodEnough($0) ? $0 : nil } ?? lastGoodFix
        let since = VehicleMapPosition.since(latest: latest?.timestamp, good: best?.timestamp, failedAt: location.lastFailure, trackingSince: trackingSince)
        let previous: RiderMarker.Style = currentMap?.legID == e.leg.id ? (currentMap?.rider?.style ?? .dot) : .dot
        if comingChoice?.legID != e.leg.id { comingChoice = nil }
        let model = e.mapModel(now: t, rider: RiderContext(fix: latest, status: location.status, now: t), geometry: line,
                               bestFix: best, since: since, previousRiderStyle: previous, coming: comingChoice?.choice)
        // "Continue to track" belongs to the vehicle that was past the stop: once none is, the next one asks again.
        if comingChoice?.choice == .continueTracking, model?.vehicle?.passedBoardingStop != true { comingChoice = nil }
        setMap(model)
    }

    /// ADR-033 PR 2 (R324): the map as of `now`, while a screen places one (the host calls this every Chassis tick). The
    /// rider's fix is judged at `now`: a poll that backed off to 60 s no longer leaves the dot 60 s stale.
    public func refreshMap(at now: Date) {
        guard mapPlacers > 0, engine != nil, now.isFiniteInstant else { return }
        publishMap(at: now)
    }

    /// Defect V (JB 26 Oct): the rider's answer to "the bus shows past your stop". Continue and stop are remembered for the
    /// leg (continue is forgotten when the vehicle is no longer past the stop, so the next one asks again); next moves the
    /// trip to the next listed run on the line.
    public func choosePassedStop(_ choice: ComingVehicleChoice) {
        guard var e = engine else { return }
        let t = clock()
        switch choice {
        case .continueTracking, .stopShowing:
            comingChoice = (choice, e.leg.id)
        case .showNext:
            comingChoice = nil
            if e.takeNextApproaching(now: t) { engine = e; save(at: t, force: true) }
        }
        publish(at: t)
    }

    /// The answer to the pop-up and the leg it was given on.
    @ObservationIgnored private var comingChoice: (choice: ComingVehicleChoice, legID: String)?

    /// Observers are told only when the map changed.
    /// Observers are told only when the map changed.
    private func setMap(_ map: TripMapModel?) {
        if map != currentMap { currentMap = map }
    }

    /// What the snapshot holds that a poll can change without a phase change: the parts of the model worth a write.
    /// Stops are compared as "there are some" (their times move every poll and are rewritten with the rest), the
    /// departure by its basis and time.
    struct SavedState: Equatable {
        var legIndex: Int
        var phase: LegPhase
        var live: Bool
        var hasStops: Bool
        var direction: DirectionLabel?
        var departsBasis: TripTimeBasis?
        var departs: Date?
        var issues: [TripIssueKind]

        init(_ m: NowModel?) {
            legIndex = m?.legIndex ?? -1
            phase = m?.phase ?? .unknown
            live = m?.freshness.kind == .live
            hasStops = m?.progress?.stops.isEmpty == false
            direction = m?.vehicle?.direction ?? m?.leg.direction
            departsBasis = m?.vehicle?.departs?.basis
            departs = m?.vehicle?.departs?.best
            issues = m?.issues.map(\.kind) ?? []
        }

        /// Something the last write lacked altogether: the first live answer, the first stops, the first direction.
        /// Written at once, not after the gap.
        func gains(over old: SavedState, everLive: Bool) -> Bool {
            (live && !everLive) || (hasStops && !old.hasStops) || (direction != nil && old.direction == nil)
        }
    }

    /// On every phase change (and rider action), every `saveEvery` on board, and when what a poll learnt changed
    /// (`SavedState`; R81, R83): a kill between phase changes used to resume from the model of the last one. Atomic
    /// (the store); an identical poll writes nothing, a change waits at most `contentSaveGap` for its write, and a
    /// write that fails is tried again on a later poll without ever stopping the trip.
    private func save(at t: Date, force: Bool) {
        guard let e = engine, store.persists else { return }
        let state = SavedState(current)
        // No sooner than the gap after any try that did not land (a full disk is not hammered every poll), nor a change
        // after a try that did, unless it is the first of something; a clock that moved back is never held up.
        let tried = lastContentAttempt.flatMap { t >= $0 && t.timeIntervalSince($0) < Self.contentSaveGap ? $0 : nil }
        let due = e.phase.isRiding && (lastSaved.map { t.timeIntervalSince($0) >= Self.saveEvery || t < $0 } ?? true)
        var changed = true
        if let old = savedState {
            changed = state != old && (state.gains(over: old, everLive: savedLive) || tried == nil)
        }
        let retryHeldBack = tried != nil && !lastWriteLanded
        guard force || ((due || changed) && !retryHeldBack) else { return }
        guard let data = e.snapshot(now: t, lastNow: current).encoded() else { return }
        lastContentAttempt = t
        lastWriteLanded = store.save(data)
        if lastWriteLanded {
            lastSaved = t
            savedState = state
            if state.live { savedLive = true }
        }
    }

    private func startLocation() {
        guard !locationRunning else { return }
        locationRunning = true
        trackingSince = clock()
        location.start()
    }

    /// The app came back to the front: fixes taken before now are no evidence once they are not fresh (the legacy
    /// `activeSince`). The map host knows the scene phase and calls it (through `ChassisMapFeed`).
    public func noteForeground() {
        trackingSince = clock()
    }

    private func stopLocation() {
        guard locationRunning else { return }
        locationRunning = false
        location.stop()
    }
}

/// R254: collects the listed trains' calls for one poll and answers once: when all have answered, or when the wait runs
/// out (the rest as refused "timeout"). Later answers are dropped.
private final class RailCallsBox: @unchecked Sendable {
    private let lock = NSLock()
    private let rids: [String]
    private var answers: [String: FetchResult<[RailCall]>] = [:]
    private var continuation: CheckedContinuation<[String: FetchResult<[RailCall]>], Never>?
    private var done = false
    private var _timer: DeadlineHandle?

    init(_ rids: [String]) { self.rids = rids }

    var timer: DeadlineHandle? {
        get { lock.withLock { _timer } }
        set {
            let cancelNow = lock.withLock { () -> Bool in
                _timer = newValue
                return done
            }
            if cancelNow { newValue?.cancel() }
        }
    }

    func begin(_ c: CheckedContinuation<[String: FetchResult<[RailCall]>], Never>) {
        lock.withLock { continuation = c }
        if rids.isEmpty { finish() }
    }

    func add(_ rid: String, _ answer: FetchResult<[RailCall]>) {
        let complete = lock.withLock { () -> Bool in
            guard !done else { return false }
            answers[rid] = answer
            return Set(answers.keys).isSuperset(of: rids)
        }
        if complete { finish() }
    }

    func finish() {
        let resume: (CheckedContinuation<[String: FetchResult<[RailCall]>], Never>, [String: FetchResult<[RailCall]>], DeadlineHandle?)? =
            lock.withLock {
                guard !done, let c = continuation else { return nil }
                done = true
                continuation = nil
                var out = answers
                for rid in rids where out[rid] == nil { out[rid] = .refused(Reason("timeout")) }
                return (c, out, _timer)
            }
        guard let (c, out, timer) = resume else { return }
        timer?.cancel()
        c.resume(returning: out)
    }
}
