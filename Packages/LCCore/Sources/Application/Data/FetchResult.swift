import Domain
import Foundation

/// How a fetch ended, for the calls a trip depends on (plan section 8,
/// "Data": every fetch ends in one of four states). "Empty" is never one of
/// them: an answer of nothing is `fresh([])`, and a failure never becomes it.
public enum FetchResult<Value: Sendable>: Sendable {
    /// The provider answered, now (or within the cache's time-to-live).
    /// `asOf` is when it was fetched.
    case fresh(Value, asOf: Date)
    /// The provider could not answer this time, so this is the last good
    /// answer, `age` old. `because` says why the new one failed.
    case stale(Value, age: Duration, because: Reason)
    /// The provider answered "no", or cannot be read, and there is no older
    /// answer to fall back on: a 422 `no_journey` (with its reason), a 404,
    /// a broker error, an answer this build cannot read. Never shown as an
    /// empty list.
    case refused(Reason)
    /// The phone has no network. `lastGood` is the last answer, if any, and
    /// `since` when it was fetched; both nil when nothing is held (never
    /// fetched, or too old to keep), because then no time can be claimed.
    case offline(lastGood: Value?, since: Date?)

    /// The value to draw, if there is one (old data is marked by its case).
    public var value: Value? {
        switch self {
        case .fresh(let v, _), .stale(let v, _, _): v
        case .offline(let v, _): v
        case .refused: nil
        }
    }

    /// The screen-model state for this result (`LoadState` has the same
    /// four cases). `now` stands in for `since` only when there is no
    /// last good answer, where a screen draws no time anyway.
    public func loadState(now: Date) -> LoadState<Value> {
        switch self {
        case .fresh(let v, _): .loaded(v)
        case .stale(let v, let age, _): .stale(v, age: age)
        case .refused(let r): .failed(r)
        case .offline(let v, let since): .offline(lastGood: v, since: since ?? now)
        }
    }
}

extension FetchResult: Equatable where Value: Equatable {}

extension FetchResult {
    /// The same result over a transformed value.
    public func map<U: Sendable>(_ transform: (Value) -> U) -> FetchResult<U> {
        switch self {
        case .fresh(let v, let at): .fresh(transform(v), asOf: at)
        case .stale(let v, let age, let why): .stale(transform(v), age: age, because: why)
        case .refused(let r): .refused(r)
        case .offline(let v, let since): .offline(lastGood: v.map(transform), since: since)
        }
    }
}
