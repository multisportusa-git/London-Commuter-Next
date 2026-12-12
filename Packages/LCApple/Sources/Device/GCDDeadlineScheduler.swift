import Application
import Dispatch

/// Device's `DeadlineScheduler`: a GCD work item on the global queue (its own threads, unaffected by Swift's cooperative pool
/// or the main-actor queue). Moved from Application (TripSession's rail-calls cap, CommuteTabStore's planner race).
public struct GCDDeadlineScheduler: DeadlineScheduler {
    private let qos: DispatchQoS.QoSClass

    /// `qos`: the rail-calls cap ran at `.userInitiated`, the planner race at `.default`.
    public init(qos: DispatchQoS.QoSClass = .default) { self.qos = qos }

    public func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle {
        // `DispatchWorkItem` is thread-safe (its `cancel()` may be called from any thread) but not marked `Sendable`.
        nonisolated(unsafe) let item = DispatchWorkItem { @Sendable in fire() }
        DispatchQueue.global(qos: qos).asyncAfter(deadline: .now() + .nanoseconds(wait.deadlineNanoseconds), execute: item)
        return DeadlineHandle { item.cancel() }
    }
}
