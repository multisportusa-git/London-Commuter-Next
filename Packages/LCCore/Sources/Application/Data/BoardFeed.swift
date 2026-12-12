import Domain
import Foundation

/// One poller per board, shared by every screen showing it (S3.1): the
/// board, the Watch relay and later widgets subscribe to the same feed and
/// cause one request per interval between them. It polls only while it has
/// a subscriber and the app is in the foreground, stops on a failure that
/// polling cannot fix, and backs off when rate-limited.
public actor BoardFeed {
    public nonisolated let request: BoardRequest
    private let provider: any TransitProvider
    private let interval: Duration
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    private var subscribers: [UUID: AsyncStream<LoadState<BoardData>>.Continuation] = [:]
    private var state: LoadState<BoardData> = .loading
    private var lastGood: BoardData?
    /// R160 (Change 190): the last board was stale by its data's age (the hysteresis memory).
    private var staleByAge = false
    /// Holds each service's time steady between polls (R12).
    private var steady = SteadyBoard()
    private var active: Bool
    private(set) var loop: Task<Void, Never>?
    /// R236: each started loop has a number; a loop that ends clears the handle only if it is still the current one.
    public private(set) var loopGeneration = 0
    /// Set by a failure polling cannot fix (unauthorized, not found, bad
    /// request); cleared by `refresh()` or a new subscriber.
    private var halted = false
    private var backoff = false
    /// Polls are numbered; a result older than one already published is
    /// dropped (a slow poll must not overwrite a newer board).
    private var nextSeq = 0
    private var publishedSeq = -1
    /// How many polls this feed has started (diagnostics, tests).
    public private(set) var polls = 0

    public init(
        request: BoardRequest, provider: any TransitProvider, interval: Duration = .seconds(10), active: Bool = true,
        now: @escaping @Sendable () -> Date,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.request = request
        self.provider = provider
        self.interval = interval
        self.active = active
        self.now = now
        self.sleep = sleep
    }

    /// The board's states, starting with the current one (an old board
    /// arrives as stale, never as live). Polling starts with the first
    /// subscriber and stops when the last stream ends.
    public func updates() -> AsyncStream<LoadState<BoardData>> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<LoadState<BoardData>>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        subscribers[id] = continuation
        continuation.yield(presentable(state))
        halted = false
        startIfNeeded()
        return stream
    }

    public var subscriberCount: Int { subscribers.count }
    public var isPolling: Bool { loop != nil }
    public var current: LoadState<BoardData> { presentable(state) }

    /// Foreground (true) or background (false). In the background nothing
    /// is fetched. Back in the foreground an old board is marked stale at
    /// once, and the next poll comes when the interval since the last one
    /// has run out (a glance at Control Center costs no request).
    public func setActive(_ isActive: Bool) {
        guard isActive != active else { return }
        active = isActive
        if isActive {
            let shown = presentable(state)
            if shown != state { publish(shown) }
            startIfNeeded()
        } else {
            stop()
        }
    }

    /// Fetch now, bypassing the provider's cache (pull to refresh).
    public func refresh() async {
        halted = false
        await provider.invalidate(request)
        await poll()
        startIfNeeded()
    }

    // MARK: Loop

    private func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
        if subscribers.isEmpty { stop() }
    }

    private func startIfNeeded() {
        guard loop == nil, active, !halted, !subscribers.isEmpty else { return }
        let firstWait = initialWait()
        loopGeneration += 1
        let generation = loopGeneration
        loop = Task { [weak self] in
            var wait = firstWait
            while !Task.isCancelled {
                if let w = wait {
                    do {
                        try await self?.sleep(w)
                    } catch {
                        break // cancelled
                    }
                }
                guard let self, !Task.isCancelled else { return }
                guard let next = await self.pollAndPlan() else { break }
                wait = next
            }
            await self?.loopEnded(generation: generation)
        }
    }

    /// R236: a quick inactive/active during a slow fetch starts a newer loop before the cancelled one finishes; its late
    /// end must not clear the newer loop's handle (an orphan loop nothing could stop).
    func loopEnded(generation: Int) {
        guard generation == loopGeneration else { return }
        loop = nil
    }

    private func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Wait before the first poll of a (re)started loop: none if there is
    /// no board yet or it is older than the interval, else the rest of it.
    private func initialWait() -> Duration? {
        guard let lastGood else { return nil }
        let elapsed = now().timeIntervalSince(lastGood.fetchedAt)
        // R233: a clock stepped back makes `elapsed` negative; the wait is never more than one interval.
        let left = min(interval.seconds - elapsed, interval.seconds)
        return left > 0 ? .milliseconds(Int(left * 1000)) : nil
    }

    /// One timer poll; returns the wait before the next one, or nil to stop.
    private func pollAndPlan() async -> Duration? {
        await poll()
        if halted || !active || subscribers.isEmpty { return nil }
        return backoff ? interval * 3 : interval
    }

    private func poll() async {
        polls += 1
        let seq = nextSeq
        nextSeq += 1
        let result: Result<Sourced<BoardWire>, ProviderError>
        do {
            result = .success(try await provider.board(request))
        } catch {
            result = .failure(error)
        }
        guard seq > publishedSeq else { return } // a newer poll already published
        publishedSeq = seq
        switch result {
        case .success(let sourced):
            backoff = false
            var data = BoardData(
                board: sourced.value, source: sourced.source, fetchedAt: sourced.asOf,
                platformChanges: Self.changes(from: lastGood, to: sourced.value, at: sourced.asOf),
                lastExpected: ExpectedMemory.carry(previous: lastGood?.lastExpected ?? [:], board: sourced.value, now: sourced.asOf),
                steadyExpected: steady.update(sourced.value),
                lastPlatform: Self.lastPlatforms(previous: lastGood, board: sourced.value))
            data.clockOffset = provider.clockOffset
            data.clockUnknown = provider.clockUnknown
            lastGood = data
            // R160: data already old when it arrived is stale, never "Live"; live again only once it is clearly fresh.
            staleByAge = data.isStaleAtFetch(afterStale: staleByAge)
            publish(staleByAge ? .stale(data, age: .seconds(max(0, data.ageAtFetch))) : .loaded(data))
        case .failure(let error):
            switch error {
            case .unauthorized, .notFound, .badRequest: halted = true
            case .rateLimited: backoff = true
            default: backoff = false
            }
            publish(Self.failureState(error, lastGood: lastGood, at: now()))
        }
    }

    private func publish(_ new: LoadState<BoardData>) {
        state = new
        for c in subscribers.values { c.yield(new) }
    }

    /// A loaded board older than two intervals (the app was away) is shown
    /// as stale with its age until a fresh one arrives.
    private func presentable(_ s: LoadState<BoardData>) -> LoadState<BoardData> {
        guard case .loaded(let d) = s else { return s }
        let age = now().timeIntervalSince(d.fetchedAt)
        // R233: fetched in the future (the clock stepped back more than a few seconds): its age is unknown, never "live".
        if age < -Self.clockStepTolerance { return .stale(d, age: .zero) }
        return age > 2 * interval.seconds ? .stale(d, age: .milliseconds(Int(age * 1000))) : s
    }

    // MARK: Rules (pure, tested)

    /// A fetch time this far ahead of the clock is a clock that stepped back, not two clocks a few seconds apart.
    static let clockStepTolerance: TimeInterval = 5

    /// A failure keeps the last good board on screen, marked: offline when
    /// the phone has no network (with the time it was last updated), stale
    /// when the provider failed. With nothing to show, the reason is said.
    static func failureState(_ error: ProviderError, lastGood: BoardData?, at: Date) -> LoadState<BoardData> {
        if error == .offline {
            // R187: when the data was current (it lags the fetch by TfL's own delay), as the live and stale lines say.
            return .offline(lastGood: lastGood, since: lastGood?.dataAsOf ?? at)
        }
        if let lastGood {
            return .stale(lastGood, age: .seconds(max(0, at.timeIntervalSince(lastGood.fetchedAt))))
        }
        return .failed(error.reason)
    }

    /// Platform changes: a train (same `serviceId`) whose platform was
    /// announced earlier and is now a different one. A platform appearing
    /// (blank to "4") is an announcement, not a change. Earlier changes are
    /// kept while the train is still on the board, also through a poll that
    /// shows its platform blank. The last board may be old after a
    /// background gap; the change is still real.
    ///
    /// R27 (Change 215): "before" is the last platform the train was
    /// announced at (`lastPlatform`), not the last board, so "4, blank, 5"
    /// is a change from 4 (Darwin hides a platform for a poll or two).
    static func changes(from previous: BoardData?, to board: BoardWire, at: Date) -> [String: PlatformChange] {
        var result: [String: PlatformChange] = [:]
        let before = announced(previous)
        for (key, row) in rowKeys(board.rows) {
            let platform = PlatformFormatting.announced(row.platform)
            let kept = previous?.platformChanges[key]
            if let old = before[key], !platform.isEmpty, old != platform {
                result[key] = PlatformChange(from: old, to: platform, seenAt: at) // 4 to 5, or back again 5 to 4
            } else if let kept, platform.isEmpty || kept.to == platform {
                // Kept through a blank poll as memory (its first-seen time, no re-announce), not as a claim: the board
                // draws it only while the row says that platform again (review 1 of Change 215).
                result[key] = kept
            }
        }
        return result
    }

    /// The last announced platform of every train on `board`: this board's
    /// own platform, else (blank or a placeholder) the one it was last
    /// announced at. A train that left the board is forgotten (R27).
    static func lastPlatforms(previous: BoardData?, board: BoardWire) -> [String: String] {
        let before = announced(previous)
        var result: [String: String] = [:]
        for (key, row) in rowKeys(board.rows) {
            let platform = PlatformFormatting.announced(row.platform)
            if !platform.isEmpty { result[key] = platform } else if let old = before[key] { result[key] = old }
        }
        return result
    }

    /// The key of each row with a service id, in board order: the id, and for a train on the board twice (a loop
    /// train calling twice at one station) "#1", "#2"... on the repeats, the same numbering as the board's row ids
    /// (`BoardRowIdentity.id`), so each call has its own memory and the board finds its change by the row id.
    static func rowKeys(_ rows: [BoardRowWire]) -> [(key: String, row: BoardRowWire)] {
        var seen: [String: Int] = [:]
        return rows.compactMap { r in
            guard let id = Placeholder.clean(r.serviceId) else { return nil }
            if let n = seen[id] { seen[id] = n + 1; return (key: "\(id)#\(n + 1)", row: r) }
            seen[id] = 0
            return (key: id, row: r)
        }
    }

    /// What `previous` knew of each train's platform: its carried memory, and for a row missing from it, its own
    /// platform (a board built without the memory, as in a fixture, still counts). Blank and placeholder platforms say
    /// nothing.
    private static func announced(_ previous: BoardData?) -> [String: String] {
        var known = previous?.lastPlatform ?? [:]
        for (key, r) in rowKeys(previous?.board.rows ?? []) {
            let p = PlatformFormatting.announced(r.platform)
            if !p.isEmpty, known[key] == nil { known[key] = p }
        }
        return known
    }
}

/// Every board feed in the app, one per `BoardRequest`, so two screens on
/// the same board share one poller.
///
/// The feeds pause with the app. The Watch relay, which needs a board while
/// the phone app is in the background, asks the provider directly (one
/// request, through its cache) rather than waking a feed (S3.2).
public actor BoardFeedHub {
    private let provider: any TransitProvider
    private let interval: Duration
    private var feeds: [BoardRequest: BoardFeed] = [:]
    private var active = true
    /// Where "now" comes from (Device's clock, wired by Composition): each feed's ages.
    private let now: @Sendable () -> Date

    public init(provider: any TransitProvider, interval: Duration = .seconds(10), now: @escaping @Sendable () -> Date) {
        self.provider = provider
        self.interval = interval
        self.now = now
    }

    /// The one feed for this board (created without suspending, so two
    /// callers at once get the same feed).
    public func feed(for request: BoardRequest) -> BoardFeed {
        if let f = feeds[request] { return f }
        let f = BoardFeed(request: request, provider: provider, interval: interval, active: active, now: now)
        feeds[request] = f
        return f
    }

    /// The app's scene phase: false pauses every feed. Each feed is set to
    /// the latest value, so a quick background/foreground pair cannot
    /// leave some feeds paused.
    public func setActive(_ isActive: Bool) async {
        active = isActive
        for f in feeds.values { await f.setActive(active) }
    }
}
