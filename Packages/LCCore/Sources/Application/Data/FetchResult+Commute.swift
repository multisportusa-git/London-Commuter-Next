import Domain
import Foundation

// Change 169: a fetch's result as the Commute model reads it (CommuterCore cannot import this module, so it mirrors
// the four cases in `CommuteFeed`). The app keys it with what it fetched: `CommuteAnswer(key:_:)`.
extension FetchResult {
    public var commuteFeed: CommuteFeed<Value> {
        switch self {
        case .fresh(let v, let asOf): .fresh(v, asOf: asOf)
        case .stale(let v, let age, let why): .stale(v, age: age, because: why)
        case .refused(let why): .refused(why)
        case .offline(let v, let since): .offline(lastGood: v, since: since)
        }
    }
}
