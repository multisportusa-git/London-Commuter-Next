import Foundation

// Honest precision and steady times (ledger R12, data spike 14 Oct).
//
// What TfL's clocks really resolve:
// - Tube, DLR, Overground, Elizabeth line, tram and National Rail give whole minutes. The seconds in a prediction
//   are the snapshot's (a constant offset: every Jubilee time at North Greenwich ended :22), so showing or using them
//   is fake precision. Elizabeth line times went 10:00:00, 10:00:08, 10:00:00 across polls; the tube's flip
//   by +-60 s from one poll to the next (West Ham, 14 Oct, 26 polls).
// - Buses give seconds, and so do river boats once under way (before that, whole minutes).
//
// Two consequences, both here:
// 1. `ArrivalPrecision` says which a mode is and how a countdown is worded: whole minutes, or seconds under a minute.
// 2. `SteadyTimes` keeps a time from flipping back and forth by a minute between polls, and from being pulled
//    around by a few seconds of revision. On 14 Oct a stop's prediction moved 13 s (Jubilee) and 23 s (the 486)
//    just after the app had drawn the vehicle past that stop; the evidence jumped back to "held at the stop" and the
//    drawn vehicle stopped dead from 7 m/s.

public enum ArrivalPrecision: Sendable, Equatable {
    case minutes
    case seconds

    /// bus is live in seconds; river boats only once under way (the caller knows; a board row does not, so it
    /// stays on minutes); every rail mode is whole minutes.
    public static func of(mode: String, underWay: Bool = false) -> ArrivalPrecision {
        switch WireMode(wire: mode) {
        case .bus, .replacementBus: .seconds
        case .riverBus: underWay ? .seconds : .minutes
        default: .minutes
        }
    }

    /// A move this small is not a change: it is the clock's resolution or a revision of a few seconds.
    public var deadband: TimeInterval { self == .minutes ? 45 : 10 }
    /// A move this large is certainly a change, shown at once; between the two it must be seen on two polls running.
    public var confirmBand: TimeInterval { self == .minutes ? 90 : 60 }

    /// The words for a countdown of `seconds`: "Due", "N min", and for second-precision modes "N s" under a minute.
    public func countdown(seconds: Int) -> Countdown {
        if seconds < 0 { return .due }
        if self == .seconds, seconds < 60 { return seconds <= 10 ? .due : .seconds(seconds) }
        return seconds < 60 ? .due : .minutes(seconds / 60)
    }

    public enum Countdown: Equatable, Sendable {
        case due
        case seconds(Int)
        case minutes(Int)
    }
}

/// What a steady time is for. The two need opposite things of an EARLIER reading.
public enum SteadyPolicy: Sendable, Equatable {
    /// A time the rider reads (boards, countdowns, leave-by): an earlier reading past the dead band is shown at
    /// once ("Hurry" never waits).
    case rider
    /// The evidence a vehicle is drawn by (the tracker): a move either way in the middle band waits for the next
    /// poll, so a flip doesn't pull the drawn vehicle off a stop it should come to rest on.
    case motion
}

/// Keeps displayed times steady between polls. Feed it every poll's readings (key to time); it returns the times to
/// show:
/// - the first reading of a key is shown as it is;
/// - a reading within the precision's `deadband` of what is shown changes nothing;
/// - one `confirmBand` or more away is shown at once (a real change);
/// - between the two, `.rider`: an EARLIER reading is shown at once (a flip settles on the earlier, safe side) and a
///   LATER one only when the next poll agrees; `.motion`: either way waits for the next poll to agree, so a time that
///   flips +-60 s every poll never moves, and a real move of a minute shows one poll later.
/// A key that is not in a poll is forgotten.
public struct SteadyTimes: Equatable, Sendable {
    public let precision: ArrivalPrecision
    public let policy: SteadyPolicy
    public private(set) var shown: [String: Date] = [:]
    private var pending: [String: Date] = [:]

    public init(precision: ArrivalPrecision, policy: SteadyPolicy) {
        self.precision = precision
        self.policy = policy
    }

    @discardableResult
    public mutating func update(_ readings: [String: Date]) -> [String: Date] {
        var next: [String: Date] = [:]
        var nextPending: [String: Date] = [:]
        for (key, reading) in readings where reading.isFiniteInstant {
            guard let current = shown[key] else { next[key] = reading; continue }
            let move = abs(reading.timeIntervalSince(current))
            if move < precision.deadband {
                next[key] = current
            } else if (policy == .rider && reading < current) || move >= precision.confirmBand {
                next[key] = reading
            } else if let seen = pending[key], abs(reading.timeIntervalSince(seen)) < precision.deadband {
                next[key] = reading
            } else {
                next[key] = current
                nextPending[key] = reading
            }
        }
        shown = next
        pending = nextPending
        return next
    }
}

/// `SteadyTimes` for a vehicle's per-stop predictions (`VehicleCall`), the evidence the tracker draws the vehicle by.
/// The owner of the poll loop keeps one per tracked vehicle and passes each fetch through `ingest` before building a
/// `RouteTrack`.
public struct PredictionSmoother: Equatable, Sendable {
    private var times: SteadyTimes
    /// The vehicle whose times `times` holds; another vehicle starts afresh.
    private var vehicle: String?

    /// `policy`: `.motion` for the tracker that draws the vehicle, `.rider` for a time the rider reads. No default:
    /// the call site says which.
    public init(mode: String, underWay: Bool = false, policy: SteadyPolicy) {
        times = SteadyTimes(precision: .of(mode: mode, underWay: underWay), policy: policy)
    }
    public init(precision: ArrivalPrecision, policy: SteadyPolicy) { times = SteadyTimes(precision: precision, policy: policy) }

    /// `vehicle` names the vehicle these calls are for: when it changes, what was held for the last one is dropped,
    /// so one vehicle's times never apply to another.
    public mutating func ingest(_ calls: [VehicleCall], vehicle: String? = nil) -> [VehicleCall] {
        if vehicle != self.vehicle { times = SteadyTimes(precision: times.precision, policy: times.policy); self.vehicle = vehicle }
        // A stop listed twice in one fetch (the Elizabeth line terminus appears under two ids' worth of rows) has no
        // single time to hold: both are passed as they came.
        var count: [String: Int] = [:]
        for call in calls { count[call.stopId, default: 0] += 1 }
        var readings: [String: Date] = [:]
        for call in calls where count[call.stopId] == 1 {
            if let date = DepartureFormatting.date(fromISO8601: call.expectedAt) { readings[call.stopId] = date }
        }
        let steady = times.update(readings)
        return calls.map { call in
            guard let reading = readings[call.stopId], let date = steady[call.stopId], date != reading else { return call }
            let whole = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0
            return VehicleCall(stopId: call.stopId, stopName: call.stopName, expectedAt: (whole ? Self.iso : Self.isoFraction).string(from: date))
        }
    }

    nonisolated(unsafe) private static let iso = ISO8601DateFormatter()
    nonisolated(unsafe) private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

/// `SteadyTimes` for the rows of a board: the feed keeps one and passes every poll through it, and the board draws
/// the steady time for any row that has a key (`memoryKey`: the Darwin RID, or line and vehicle). Rows with no key
/// (a DLR row has no vehicle id at all) are drawn as they come.
public struct SteadyBoard: Equatable, Sendable {
    // What the rider reads: `.rider`.
    private var minutes = SteadyTimes(precision: .minutes, policy: .rider)
    private var seconds = SteadyTimes(precision: .seconds, policy: .rider)

    public init() {}

    public mutating func update(_ board: BoardWire) -> [String: Date] {
        var inMinutes: [String: Date] = [:], inSeconds: [String: Date] = [:]
        // A key on more than one row (this trip and the next of a bus registration, a tram fleet number, a hub's
        // repeated train) has no single time: those rows are drawn as they came, never smoothed.
        let repeated = board.rows.keysListedMoreThanOnce
        for r in board.rows {
            guard let key = r.memoryKey, !repeated.contains(key), !r.expectedAt.isEmpty, let date = DepartureFormatting.date(fromISO8601: r.expectedAt) else { continue }
            if ArrivalPrecision.of(mode: r.mode) == .seconds { inSeconds[key] = date } else { inMinutes[key] = date }
        }
        return minutes.update(inMinutes).merging(seconds.update(inSeconds)) { first, _ in first }
    }
}

extension Array where Element == BoardRowWire {
    /// The `memoryKey`s that appear on more than one row of this board.
    var keysListedMoreThanOnce: Set<String> {
        var seen = Set<String>(), repeated = Set<String>()
        for key in compactMap(\.memoryKey) where !seen.insert(key).inserted { repeated.insert(key) }
        return repeated
    }
}
