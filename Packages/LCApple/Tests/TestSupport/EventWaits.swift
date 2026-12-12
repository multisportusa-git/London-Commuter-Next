import Application
import CoreFoundation
import Foundation
import Observation
import Testing

// 12 Dec 2026: how a test here waits. No clock: a wait ends when what it waits for happens, however slow or busy the Mac.

/// Waits until `condition` holds; it is looked at again only when something it read changes (an `@Observable` store, or a fake's
/// `Watched` value). A condition on anything else is looked at once, so a fake's plain property cannot be waited for.
public func waitUntil(isolation: isolated (any Actor)? = #isolation, _ condition: () -> Bool) async {
    while !condition(), !Task.isCancelled {
        let (changed, signal) = AsyncStream<Void>.makeStream()
        withObservationTracking { _ = condition() } onChange: { signal.finish() }
        if condition() { return }   // changed on another thread while the tracking was being set up
        for await _ in changed {}   // ends at the change, or when the test is cancelled
    }
}

extension Trait where Self == TimeLimitTrait {
    /// Hang guard, for a suite that waits with `waitUntil`: an event that never comes ends the test, named, instead of holding
    /// the run for ever. No passing test gets near it, and none passes or fails by how long it took.
    public static var endsAHang: Self { .timeLimit(.minutes(5)) }
    /// The same for SnapshotTests, which run side by side on one main actor: longer than that whole run (about 27 min).
    public static var endsAHangInTheSnapshotRun: Self { .timeLimit(.minutes(60)) }
}

/// A fake's value that `waitUntil` can wait for, from any thread.
public final class Watched<Value: Sendable>: Observable, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    private let registrar = ObservationRegistrar()
    public init(_ value: Value) { stored = value }

    public var value: Value {
        registrar.access(self, keyPath: \.value)
        return lock.withLock { stored }
    }

    /// Changes the value, then says so (after, not before: a waiter on another thread looks at once).
    @discardableResult
    public func update<R>(_ change: (inout Value) -> R) -> R {
        let result = lock.withLock { change(&stored) }
        registrar.withMutation(of: self, keyPath: \.value) {}
        return result
    }
}

/// A fake calls this between noting a question and answering it. Whoever waited for the question has then run before the answer comes, every
/// time: a test that goes on at the question but needs the answer fails on every run, not once in many (12 Dec: GitHub's machine, a hang in
/// `theFeedAsksAgainEveryMinuteWhileTheScreenFollows`, which had been green here and there). No clock: whole turns of the main actor.
public func letTheQuestionBeSeen() async {
    for _ in 0..<8 { await MainActor.run {}; await Task.yield() }
}

/// Holds a fake's answer until the test opens it.
public final class Gate: Sendable {
    private let opened = Watched(false)
    public init() {}
    public var isOpen: Bool { opened.value }
    public func open() { opened.update { $0 = true } }
    /// `endsOnCancel` false: a call that does not look at cancellation (a stuck socket).
    public func wait(endsOnCancel: Bool = true) async {
        if endsOnCancel { await waitUntil { isOpen } } else { await Task { await waitUntil { isOpen } }.value }
    }
}

/// Holds each deadline until the test fires it.
public final class HeldDeadlines: DeadlineScheduler {
    private struct Entry { let id: Int, wait: Duration, fire: @Sendable () -> Void }
    private struct State: Sendable { var next = 0, entries: [Entry] = [] }
    private let state = Watched(State())
    private let atOnce: Set<Duration>
    /// `atOnce`: waits that fire as soon as they are asked for (a retry the test is not about); the rest are held.
    public init(atOnce: Set<Duration> = []) { self.atOnce = atOnce }

    public func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle {
        if atOnce.contains(wait) { fire(); return DeadlineHandle {} }
        let id = state.update { s in
            s.next += 1
            s.entries.append(Entry(id: s.next, wait: wait, fire: fire))
            return s.next
        }
        return DeadlineHandle { [state] in state.update { $0.entries.removeAll { $0.id == id } } }
    }
    /// The deadlines neither cancelled nor fired, oldest first.
    public var pending: [Duration] { state.value.entries.map(\.wait) }
    /// Fires the oldest pending deadline, as the adapter would when its time came.
    public func fireNext() {
        state.update { $0.entries.isEmpty ? nil : $0.entries.removeFirst() }?.fire()
    }
    /// Fires the next deadline once it has been asked for.
    public func fireWhenAsked(isolation: isolated (any Actor)? = #isolation) async {
        await waitUntil { !pending.isEmpty }
        fireNext()
    }
}

/// Fires the deadline at once, inside `schedule` (FLK-flaky-timing: no wall-clock wait; was `{ item, _ in item.perform() }`).
public struct ImmediateDeadlines: DeadlineScheduler {
    public init() {}
    public func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle {
        fire()
        return DeadlineHandle {}
    }
}

/// Runs the main run loop until it has done all it has to do and is about to sleep (its `beforeWaiting`, after SwiftUI's and Core
/// Animation's own observers): one whole turn of layout, preferences and `onAppear` for a hosted view, with no time in it.
@MainActor
public func runMainLoopUntilIdle() {
    let idle = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
        CFRunLoopStop(CFRunLoopGetMain())
    }
    // A run loop with no source returns before it gets that far; this one is never signalled.
    var context = CFRunLoopSourceContext()
    let source = CFRunLoopSourceCreate(nil, 0, &context)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    CFRunLoopAddObserver(CFRunLoopGetMain(), idle, .defaultMode)
    CFRunLoopRunInMode(.defaultMode, .greatestFiniteMagnitude, false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
}
