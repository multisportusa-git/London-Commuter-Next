import Domain
import Foundation

// Cycle 1 trip contract: a fetch's honest state, as the trip's one output carries it (Core `TripFreshness`, so the
// Watch can read it without CommuterData). The trip-only cases (`offlineFromGPS`, `timetable`, `loading`) are set
// by TripSession, never by a fetch.
extension FetchResult {
    public func tripFreshness(now: Date, isNationalRail: Bool = false) -> TripFreshness {
        switch self {
        case .fresh(_, let asOf):
            return TripFreshness(kind: .live, asOf: asOf, isNationalRail: isNationalRail)
        case .stale(_, let age, let why):
            let seconds = Double(age.components.seconds) + Double(age.components.attoseconds) / 1e18
            return TripFreshness(kind: .stale, asOf: now.addingTimeInterval(-max(0, seconds)), reasonCode: why.code, isNationalRail: isNationalRail)
        case .refused(let why):
            return TripFreshness(kind: .refused, reasonCode: why.code, isNationalRail: isNationalRail)
        case .offline(_, let since):
            return TripFreshness(kind: .offline, asOf: since, isNationalRail: isNationalRail)
        }
    }
}
