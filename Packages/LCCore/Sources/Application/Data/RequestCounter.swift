import Foundation
import Domain

/// Counts what the providers did, per endpoint, for the Diagnostics page
/// (S3.4) and S3 acceptance 7 (fewer requests than the legacy board).
public actor RequestCounter {
    public struct Counts: Sendable, Equatable {
        public var requests = 0
        public var cacheHits = 0
        public var coalesced = 0
        public var failures = 0
        /// Rows or elements the broker sent that this build could not read
        /// (R23): dropped, never failing the whole answer.
        public var droppedRows = 0
        public var lastError: String?
        public var lastErrorAt: Date?
    }

    private var byEndpoint: [String: Counts] = [:]
    private let started: Date

    public init(started: Date) {
        self.started = started
    }

    public func record(_ endpoint: String, _ outcome: ResponseCache.Outcome) {
        switch outcome {
        case .fetched: byEndpoint[endpoint, default: Counts()].requests += 1
        case .cacheHit: byEndpoint[endpoint, default: Counts()].cacheHits += 1
        case .coalesced: byEndpoint[endpoint, default: Counts()].coalesced += 1
        }
    }

    /// An answer decoded but `count` of its rows were unreadable.
    public func recordDropped(_ endpoint: String, count: Int) {
        guard count > 0 else { return }
        byEndpoint[endpoint, default: Counts()].droppedRows += count
    }

    /// A request went out and failed.
    public func recordFailure(_ endpoint: String, _ error: ProviderError, at date: Date) {
        var c = byEndpoint[endpoint, default: Counts()]
        c.requests += 1
        c.failures += 1
        c.lastError = error.reason.detail.map { "\(error.code): \($0)" } ?? error.code
        c.lastErrorAt = date
        byEndpoint[endpoint] = c
    }

    public struct Snapshot: Sendable, Equatable {
        public let since: Date
        public let byEndpoint: [String: Counts]
        public var totalRequests: Int { byEndpoint.values.reduce(0) { $0 + $1.requests } }
    }

    public func snapshot() -> Snapshot {
        Snapshot(since: started, byEndpoint: byEndpoint)
    }
}
