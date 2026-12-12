/// Port: a one-shot deadline that fires on the adapter's own threads, never on Swift's cooperative pool and never on the main
/// actor. Train-c full run (16 Oct): a `Task.sleep` deadline on a pool other work had saturated fired only at the end of the run
/// (1697 s), so the planner race and the rail-calls cap keep a timer of their own. Device's adapter is a GCD timer, wired once
/// in Composition; tests may fire at once.
public protocol DeadlineScheduler: Sendable {
    /// Runs `fire` once after `wait` unless the returned handle is cancelled first.
    func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle
}

extension DeadlineScheduler {
    /// Suspends for `wait` on this port; throws when the calling task is cancelled first (a superseded debounce or poll).
    func pause(for wait: Duration) async throws {
        try Task.checkCancellation()
        let (due, signal) = AsyncStream<Void>.makeStream()
        let handle = schedule(after: wait) { signal.finish() }
        defer { handle.cancel() }
        for await _ in due {}   // ends when the deadline fires, or on cancellation
        try Task.checkCancellation()
    }
}

/// Cancels a scheduled deadline; cancelling after it fired, or twice, does nothing.
public struct DeadlineHandle: Sendable {
    private let onCancel: @Sendable () -> Void
    public init(cancel: @escaping @Sendable () -> Void) { onCancel = cancel }
    public func cancel() { onCancel() }
}

extension Duration {
    /// Whole nanoseconds, clamped to 0 ... 1 hour (a deadline is never negative and never unbounded).
    public var deadlineNanoseconds: Int {
        let (s, atto) = components
        return max(0, Int(min(Double(s) * 1e9 + Double(atto) / 1e9, 3.6e12)))
    }
}
