import Foundation

public enum CommuteDirection: String, Codable, Sendable {
    case toWork, toHome

    public var flipped: CommuteDirection { self == .toWork ? .toHome : .toWork }
    public var title: String { self == .toWork ? "TO WORK" : "HOME" }
}

/// Which way the commute goes right now, from where you are and the time
/// (CommuteStore asks this unless you picked a direction yourself).
public enum CommuteResolver {
    /// Within this of home or work counts as "near" it.
    public static let nearMetres: Metres = 1500

    /// How long a fix may decide the direction (Change 214 review 1): CommuteModel's default `fixMaxAge` too. Longer
    /// than the walk's 2 min, so going underground keeps the way the location settled (the trip does not flip and drop
    /// its route), and the Change 97 seed (at most 10 min) still decides on opening.
    public static let fixMaxAge: TimeInterval = 15 * 60
    /// A fix stamped further ahead than this (a clock that moved) is not now.
    public static let fixFutureSkew: TimeInterval = 60

    /// The fix the direction may use: Change 202's permission, precise and accuracy rules (`LeaveByFix`), with the
    /// direction's own age (`fixMaxAge`) instead of the walk's.
    public static func directionFix(_ location: LocationFix?, permission: LeaveByFix.Permission, precise: Bool, now: Date) -> LocationFix? {
        guard permission == .allowed, precise, let location, location.coordinate.isUsablePlace else { return nil }
        let accuracy = location.horizontalAccuracy
        guard accuracy.isFinite, accuracy > 0, accuracy <= LeaveByFix.maxAccuracy else { return nil }
        guard location.timestamp.isFiniteInstant, now.isFiniteInstant else { return nil }
        let age = now.timeIntervalSince(location.timestamp)
        guard age.isFinite, age < fixMaxAge, age >= -fixFutureSkew else { return nil }
        return location
    }

    /// Pure resolver - location first, then time of day.
    ///
    /// Change 214 (R25): the location decides only when it can support the answer: the fix, Home and Work are usable
    /// places (not (0,0), finite, in range), the fix's accuracy is valid and no worse than Change 202's limit
    /// (`LeaveByFix.maxAccuracy`, 100 m), and the two distances differ by more than twice the accuracy, so the accuracy
    /// circle cannot flip the answer. Otherwise the clock decides, and the reason ("Morning") says so. The fix's age and
    /// permission are the caller's gate (the legacy tab passes `LocationManager.trustedFix()`; CommuteModel `usableFix`).
    public static func autoDirection(now: Date, location: LocationFix?, home: Station?, work: Station?) -> (CommuteDirection, String) {
        let r = resolve(now: now, location: location, home: home, work: work)
        return (r.direction, r.reason)
    }

    /// `autoDirection`, and whether the location decided it (false: the clock did). CommuteModel's basis reads this, so
    /// it never says "location" when the resolver refused the fix (review 1 of Change 214).
    ///
    /// An accuracy of 0 is accepted: CommuteModel builds its fix with `LocationFix(latitude:longitude:)`, which carries
    /// accuracy 0 (`CommuteFix` has no accuracy); the legacy path's fixes are already gated to 0 < accuracy <= 100 m.
    public static func resolve(now: Date, location: LocationFix?, home: Station?, work: Station?)
        -> (direction: CommuteDirection, reason: String, byLocation: Bool) {
        if let location, location.coordinate.isUsablePlace,
           let h = home?.coordinate, h.isUsablePlace, let w = work?.coordinate, w.isUsablePlace {
            let accuracy = location.horizontalAccuracy
            if accuracy.isFinite, accuracy >= 0, accuracy <= LeaveByFix.maxAccuracy {
                // You cannot be commuting home from where you already are:
                // with a location, whichever end you are nearer decides it.
                let dHome = location.distance(from: LocationFix(latitude: h.latitude, longitude: h.longitude))
                let dWork = location.distance(from: LocationFix(latitude: w.latitude, longitude: w.longitude))
                if dHome.isFinite, dWork.isFinite, abs(dHome - dWork) > 2 * accuracy {
                    if dWork < dHome { return (.toHome, dWork <= nearMetres ? "You're near work" : "You're nearer work", true) }
                    return (.toWork, dHome <= nearMetres ? "You're near home" : "You're nearer home", true)
                }
            }
        }
        let hour = Clock.hour(of: now)
        // 03:00-11:59 is the way in; the rest of the day (and the small
        // hours after a night out) is the way home.
        if hour >= 3 && hour < 12 { return (.toWork, "Morning", false) }
        return (.toHome, hour < 3 ? "Late night" : (hour < 17 ? "Afternoon" : "Evening"), false)
    }

    /// M0 audit U-3: where the rider is, for the banner's place line ("at home, Charlton"): the nearer of Home and Work when
    /// the fix is within `nearMetres` of it (the resolver's own rule, so the banner and "You're near work" never disagree
    /// when the two places are close together). nil when the fix is near neither.
    public struct NearPlace: Equatable, Sendable {
        public let isHome: Bool
        public let station: Station
    }

    public static func nearestPlace(location: LocationFix?, home: Station?, work: Station?) -> NearPlace? {
        guard let location, location.coordinate.isUsablePlace else { return nil }
        // The resolver's accuracy gate: a fix it would not use to decide names no place either (card and banner never differ).
        let accuracy = location.horizontalAccuracy
        guard accuracy.isFinite, accuracy >= 0, accuracy <= LeaveByFix.maxAccuracy else { return nil }
        func distance(_ s: Station?) -> Metres? {
            guard let s, let c = s.coordinate, c.isUsablePlace else { return nil }
            let d = location.distance(from: LocationFix(latitude: c.latitude, longitude: c.longitude))
            return d.isFinite && d <= nearMetres ? d : nil
        }
        // Both close (Home and Work a few km apart): the nearer one, the resolver's own comparison; a tie names Home.
        switch (distance(home), distance(work)) {
        case let (h?, w?):
            // Too close to call (the resolver's 2 x accuracy margin): the clock decides there, so no place is named.
            if abs(h - w) <= 2 * accuracy { return nil }
            return w < h ? NearPlace(isHome: false, station: work!) : NearPlace(isHome: true, station: home!)
        case (_?, nil): return NearPlace(isHome: true, station: home!)
        case (nil, _?): return NearPlace(isHome: false, station: work!)
        default: return nil
        }
    }
}
