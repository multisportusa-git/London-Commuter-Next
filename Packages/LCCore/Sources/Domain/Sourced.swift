import Foundation

// Provenance on every value a theme can draw (ADR-003, spec 1.3, data-honesty list 11.1).
// Introduced in S2; the Station Board tracer (S3) is the first screen model built on them.

/// Where a displayed value came from.
public enum Source: Equatable, Sendable {
    case liveTfL, liveNationalRail, timetable, estimated, fromYourGPS, cached(age: Duration), userEntered, device

    public var isLive: Bool { self == .liveTfL || self == .liveNationalRail || self == .fromYourGPS }
}

/// A value with its source and the moment it was true.
public struct Sourced<T: Sendable>: Sendable {
    public let value: T
    public let source: Source
    public let asOf: Date

    public init(_ value: T, source: Source, asOf: Date) {
        self.value = value
        self.source = source
        self.asOf = asOf
    }

    /// Same source and time, different value (e.g. a formatted form of it).
    public func map<U: Sendable>(_ transform: (T) -> U) -> Sourced<U> {
        Sourced<U>(transform(value), source: source, asOf: asOf)
    }
}

extension Sourced: Equatable where T: Equatable {}

/// Why a screen has nothing to show. `failed` and `empty` read differently
/// (data-honesty rule 3: failure is not empty).
public struct Reason: Equatable, Sendable {
    public let code: String
    public let detail: String?

    public init(_ code: String, detail: String? = nil) {
        self.code = code
        self.detail = detail
    }
}

/// The state of every screen model.
public enum LoadState<T: Sendable>: Sendable {
    case loading
    case loaded(T)
    case stale(T, age: Duration)
    case offline(lastGood: T?, since: Date)
    case failed(Reason)
    case empty(Reason)

    /// The value to draw, if there is one (old data shows its age: rule 4).
    public var value: T? {
        switch self {
        case .loaded(let v), .stale(let v, _): return v
        case .offline(let v, _): return v
        case .loading, .failed, .empty: return nil
        }
    }

    public func map<U: Sendable>(_ transform: (T) -> U) -> LoadState<U> {
        switch self {
        case .loading: return .loading
        case .loaded(let v): return .loaded(transform(v))
        case .stale(let v, let age): return .stale(transform(v), age: age)
        case .offline(let v, let since): return .offline(lastGood: v.map(transform), since: since)
        case .failed(let r): return .failed(r)
        case .empty(let r): return .empty(r)
        }
    }
}

extension LoadState: Equatable where T: Equatable {}
