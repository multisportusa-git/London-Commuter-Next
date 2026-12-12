import Foundation

/// A small in-memory cache of provider responses with a time-to-live per
/// entry, and **request coalescing**: callers asking for the same key while
/// a fetch is in flight share that one fetch instead of each making a
/// request (S3.1; spec 11.3 request budget).
///
/// The shared fetch is an unstructured task, so cancelling one caller does
/// not cancel it for the others; a cancelled caller still waits for it
/// (at most the request timeout, 15 s).
public actor ResponseCache {
    private struct Entry {
        let value: any Sendable
        let storedAt: Date
        /// Set by `invalidate`: no longer served as fresh, but still the
        /// last good answer a failed refresh can fall back on.
        var expired = false
    }

    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<any Sendable, any Error>] = [:]
    /// Callers currently waiting on someone else's fetch, by key (tests).
    private(set) var waiting: [String: Int] = [:]
    private let now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date) {
        self.now = now
    }

    /// How a value was obtained, for the request counter.
    public enum Outcome: Sendable, Equatable { case fetched, cacheHit, coalesced }

    /// The cached value for `key` if younger than `ttl`; otherwise the
    /// result of `fetch` (shared with any caller already waiting on it).
    /// A failed fetch is not cached.
    public func value<T: Sendable>(
        for key: String, ttl: Duration, fetch: @escaping @Sendable () async throws -> T
    ) async throws -> (T, Outcome, storedAt: Date) {
        // R233: an answer stored in the future (the clock stepped back) has no age to trust: it is not fresh.
        if let e = entries[key], !e.expired, let v = e.value as? T, Self.isFresh(storedAt: e.storedAt, now: now(), ttl: ttl) {
            return (v, .cacheHit, e.storedAt)
        }
        if let task = inFlight[key] {
            waiting[key, default: 0] += 1
            defer { waiting[key, default: 1] -= 1 }
            let v = try await task.value
            guard let typed = v as? T else { throw CacheTypeMismatch(key: key) }
            return (typed, .coalesced, entries[key]?.storedAt ?? now())
        }
        let task = Task<any Sendable, any Error> { try await fetch() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let v = try await task.value
        let at = now()
        entries[key] = Entry(value: v, storedAt: at)
        guard let typed = v as? T else { throw CacheTypeMismatch(key: key) }
        return (typed, .fetched, at)
    }

    static func isFresh(storedAt: Date, now: Date, ttl: Duration) -> Bool {
        let age = now.timeIntervalSince(storedAt)
        return age >= 0 && age < ttl.seconds
    }

    /// The last good value for `key`, however old (kept until `prune`): what
    /// a failed refresh falls back on, marked with its age (data-honesty
    /// rule 4). nil when nothing was ever fetched for the key.
    public func lastGood<T: Sendable>(for key: String, as type: T.Type = T.self) -> (value: T, storedAt: Date)? {
        guard let e = entries[key], let v = e.value as? T else { return nil }
        return (v, e.storedAt)
    }

    /// Make one key stale (e.g. a pull-to-refresh): the next `value` fetches,
    /// but if that fails `lastGood` still has the old answer, marked by its age.
    public func invalidate(_ key: String) {
        entries[key]?.expired = true
    }

    /// Drop entries older than `age` (keeps memory bounded over a day).
    public func prune(olderThan age: Duration) {
        let cutoff = now().addingTimeInterval(-age.seconds)
        entries = entries.filter { $0.value.storedAt >= cutoff }
    }

    public struct CacheTypeMismatch: Error, Equatable {
        public let key: String
    }
}

extension Duration {
    /// Seconds as a Double.
    var seconds: Double {
        let c = components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }
}
