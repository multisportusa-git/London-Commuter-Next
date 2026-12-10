import Domain
import Foundation

// PR-A3 (plan A6): the rider's position as TripSession reads it. A protocol so tests (and PR-A4's `-qaRider`
// replay of recorded rides) can stand in for the GPS. The session pulls `latest` on each evaluation; a source never
// pushes into the trip.
//
// Every fix goes through `RiderFixGate` before it decides anything: a fix that is missing, stale, coarse, (0, 0),
// NaN or from a denied permission is never taken as "the rider is here" (R25, R28). With no usable fix the trip
// runs on the data and the clock alone.

/// What the system allows.
public enum LocationStatus: String, Sendable, CaseIterable {
    case notDetermined
    case denied
    case restricted
    /// Allowed, but only approximate ("Precise Location" off): never used to place the rider at a stop.
    case reducedAccuracy
    case authorized
}

/// A source of the rider's GPS fixes.
@MainActor
public protocol LocationSource: AnyObject {
    var status: LocationStatus { get }
    /// The most recent fix, nil before the first.
    var latest: RiderFix? { get }
    /// Starts updates for a trip (called by TripSession only, and only while a trip runs).
    func start()
    func stop()
    /// How hard to work now (TripSession sets it after every poll).
    func apply(_ policy: LocationPolicy)
    /// When the phone last failed to give a location (no signal, underground): the map holds a bus rather than carry it on
    /// (R321). nil when it never has, or the source does not say.
    var lastFailure: Date? { get }
    /// Change 236 (R96): updates keep coming with the phone locked or the app in the background while a trip runs (the
    /// app declares the location background mode). False: the trip pauses when locked and its screen says so.
    var tracksInBackground: Bool { get }
    /// Change 240 (M3): told when the permission changed or updates failed for good (denied), so the session re-publishes
    /// its tracking note without waiting for a poll. A source with nothing to say keeps the default.
    func setStateChangeHandler(_ handler: (@MainActor () -> Void)?)
}

extension LocationSource {
    public func apply(_ policy: LocationPolicy) {}
    public var lastFailure: Date? { nil }
    public var tracksInBackground: Bool { false }
    public func setStateChangeHandler(_ handler: (@MainActor () -> Void)?) {}
}


/// How hard the GPS works (battery): precise only when a fix decides something soon.
public struct LocationPolicy: Sendable, Equatable {
    /// Metres between updates (-1 = every move: CoreLocation's `kCLDistanceFilterNone`, Device maps it).
    public let distanceFilter: Double
    /// Desired accuracy in metres (`kCLLocationAccuracyBest` = -1).
    public let accuracy: Double

    public static let precise = LocationPolicy(distanceFilter: -1, accuracy: -1)
    public static let coarse = LocationPolicy(distanceFilter: 20, accuracy: 100)
    /// On board: every move (a train standing a minute at a surface station keeps a fresh fix, so it isn't taken for
    /// "underground" and arrival by fix still works), at ten-metre accuracy (not "best") so fixes stay within the
    /// gate's 50 m.
    public static let riding = LocationPolicy(distanceFilter: -1, accuracy: 10)
    /// J5 (JB 27 Oct): on a fast rail service the train delivers a fix every 1–2 s at 100 km/h with kCLDistanceFilterNone,
    /// draining 50% battery in 55 min. 500 m filter ≈ one fix per 30 s at 60 km/h. 10 m accuracy (not 100 m) keeps
    /// fixes within the gate's 50 m so arrival detection stays fix-based, not timed. refreshAfter keeps fixes fresh
    /// at surface stations.
    public static let rail = LocationPolicy(distanceFilter: 500, accuracy: 10)

    /// Precise (every move, best accuracy) only from 10 minutes before the departure through boarding, when a fix
    /// decides "at the stop" and "on board"; coarse before; on board every move at a relaxed accuracy.
    public static let preciseBefore: TimeInterval = 10 * 60

    /// A fix (even a coarse one) this close to the boarding stop is worth the precise GPS when no departure time is known:
    /// "at the stop" needs a 50 m fix and a 100 m one never gets there (Change 241).
    public static let nearBoardMetres: Double = 500

    public static func `for`(phase: LegPhase, departure: Date?, now: Date, isHighSpeedRail: Bool = false, nearBoard: Bool = false) -> LocationPolicy {
        switch phase {
        case .atStop, .boarding: return .precise
        case .onBoard, .approaching: return isHighSpeedRail ? .rail : .riding
        case .planned, .walking, .interchange:
            guard let departure, departure.isFiniteInstant, now.isFiniteInstant else { return nearBoard ? .precise : .coarse }
            return departure.timeIntervalSince(now) <= preciseBefore ? .precise : .coarse
        case .arrived, .ended, .abandoned, .unknown: return .coarse
        }
    }
}

/// How good a fix is for a trip decision.
public enum FixQuality: String, Sendable, Equatable {
    /// Fresh and precise: may place the rider at or away from a stop.
    case usable
    /// Fresh but approximate (accuracy over the limit, or reduced accuracy): never used to place the rider.
    case coarse
    /// Older than `maxAge`, or stamped in the future (the clock moved back).
    case stale
    /// Not a place: NaN, infinity, out of range, (0, 0), or an accuracy iOS marks invalid.
    case invalid
    /// No fix, or no permission.
    case none
}

/// The one rule for whether a fix may decide anything (plan decision 3: ≤ 30 s old, ≤ 50 m accuracy).
public enum RiderFixGate {
    public static let maxAge: TimeInterval = 30
    public static let maxAccuracy: Double = 50

    public static func assess(_ fix: RiderFix?, status: LocationStatus, now: Date) -> FixQuality {
        switch status {
        case .denied, .restricted, .notDetermined: return .none
        case .reducedAccuracy, .authorized: break
        }
        guard let fix else { return .none }
        guard fix.coordinate.isUsablePlace, fix.accuracy.isFinite, fix.accuracy > 0 else { return .invalid }
        guard fix.timestamp.isFiniteInstant, now.isFiniteInstant else { return .stale }
        let age = now.timeIntervalSince(fix.timestamp)
        guard age <= maxAge, age >= -maxAge else { return .stale }
        guard status == .authorized, fix.accuracy <= maxAccuracy else { return .coarse }
        return .usable
    }

    /// Metres from a usable fix to a stop with a known position; nil otherwise (never a guess).
    public static func distance(from fix: RiderFix?, quality: FixQuality, to stop: StopRef) -> Double? {
        guard quality == .usable, let fix, let lat = stop.latitude, let lon = stop.longitude else { return nil }
        let place = Coordinate(latitude: lat, longitude: lon)
        guard place.isUsablePlace else { return nil }
        let d = RoutePath.metres(fix.coordinate, place)
        return d.isFinite ? d : nil
    }

    /// A fix from its parts (tests, replays). Invalid parts stay invalid: the gate rejects them.
    public static func fix(latitude: Double, longitude: Double, accuracy: Double, speed: Double = -1, at timestamp: Date) -> RiderFix {
        RiderFix(LocationFix(coordinate: Coordinate(latitude: latitude, longitude: longitude), altitude: 0,
                            horizontalAccuracy: accuracy, verticalAccuracy: -1, course: -1, speed: speed, timestamp: timestamp))
    }
}
