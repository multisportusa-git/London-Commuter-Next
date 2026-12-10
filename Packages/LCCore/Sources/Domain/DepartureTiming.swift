import Foundation

// "Has it left?" and "Delayed" in one place (ledger R21 and R22; robustness audit P1-4 and P1-5).
//
// Two ways the board told the rider something untrue:
//
// R21. A departure whose time had passed stayed on the board as "Due" (the countdown clamps at zero) and as
//      catchable (with no walk time every row is `.unknown`, which counts as catchable). Underground or offline,
//      the hero said "Next train 08:03 · Due now" at 08:15.
// R22. National Rail drops the estimate and says "Delayed" for a late train it has no estimate for. The app fell
//      back to the timetable time, counted down to it, showed "Due", and two minutes later hid the train as too
//      tight. A train that is late with no estimate is not "due" and not "too tight": it is late, we don't know
//      when, and the last estimate we saw is the honest anchor ("Delayed · last expected 09:17").
//
// Every screen asks `DepartureTiming.resolve` (or `Departure.timing`) instead of subtracting times itself.

public enum DepartureTiming: Equatable, Sendable {
    /// Leaves at this time: the live estimate, or the timetable for a service that has no estimate to lose.
    case due(Date)
    /// Gone: its time passed more than `leftGrace` ago. Never "Due", never catchable.
    case left(Date)
    /// Late with no estimate. `lastExpected` is the last estimate seen for this service (nil if none was). It is
    /// never counted down to, and never replaced by the timetable.
    case delayed(lastExpected: Date?)
    case cancelled
    /// No time could be read.
    case unknown

    /// A departure this far past its time has gone. TfL's "due" is a prediction and the vehicle may still be at
    /// the stop for a moment, so this matches the at-the-stop rule in `LeaveBy` (-90 s), and is one rule for
    /// every screen.
    public static let leftGrace: TimeInterval = 90

    /// How recent a listing must be to say a train past its time is still there.
    public static let listingFreshness: TimeInterval = 120

    public var hasLeft: Bool {
        if case .left = self { return true }
        return false
    }

    public var isDelayedWithoutEstimate: Bool {
        if case .delayed = self { return true }
        return false
    }

    /// The one time to show and count down to, nil when there is none to count down to.
    public var countdownTarget: Date? {
        if case .due(let date) = self { return date }
        return nil
    }

    /// - Parameters:
    ///   - listedAt: when the data that lists this train was fetched. Rail times are whole minutes and Darwin often
    ///     keeps a train "On time" until its departure is reported, so a train 90 s past its time is `.left` only if
    ///     no fresh data fetched after that time still lists it. "Fresh" is `listingFreshness`: a board fetched just
    ///     after the time but looked at 25 minutes later (offline) is no evidence. Nil: the age of the data is
    ///     unknown, so it counts for nothing (R21).
    ///   - expected: the live estimate; nil when the provider has none.
    ///   - scheduled: the timetabled time.
    ///   - isDelayed: the provider's status says "Delayed".
    ///   - lastExpected: the last real estimate seen for this service (see `ExpectedMemory`).
    public static func resolve(expected: Date?, scheduled: Date?, isCancelled: Bool, isDelayed: Bool,
                               now: Date, lastExpected: Date? = nil, listedAt: Date? = nil) -> DepartureTiming {
        if isCancelled { return .cancelled }
        let expected = expected.flatMap { $0.isFiniteInstant ? $0 : nil }
        let scheduled = scheduled.flatMap { $0.isFiniteInstant ? $0 : nil }
        // "Delayed" with no estimate: nothing, or only the timetable time (the older broker path fills the
        // estimate with the timetable when it has none, and an estimate that is not later than the timetable
        // is not an estimate of a delay).
        if isDelayed, !isRealEstimate(expected: expected, scheduled: scheduled, isDelayed: true) {
            return .delayed(lastExpected: lastExpected.flatMap { $0.isFiniteInstant ? $0 : nil })
        }
        guard let when = expected ?? scheduled, now.isFiniteInstant else { return .unknown }
        guard when < now.addingTimeInterval(-leftGrace) else { return .due(when) }
        if let listedAt, listedAt.isFiniteInstant, listedAt >= when, now.timeIntervalSince(listedAt) <= listingFreshness { return .due(when) }
        return .left(when)
    }

    /// The one rule for the provider's status "Delayed" (case and spaces aside; "Not delayed" is not it), used by
    /// the departures, the board rows and the new board's builder.
    public static func isDelayedStatus(_ status: String?) -> Bool {
        status?.trimmingCharacters(in: .whitespaces).lowercased() == "delayed"
    }

    /// The provider's status "Cancelled" (a status that mentions it, as the legacy boards always read it).
    public static func isCancelledStatus(_ status: String?) -> Bool { status?.lowercased().contains("cancel") ?? false }

    /// True when `expected` is a live estimate worth remembering as "last expected".
    public static func isRealEstimate(expected: Date?, scheduled: Date?, isDelayed: Bool) -> Bool {
        guard let expected, expected.isFiniteInstant else { return false }
        if isDelayed, let scheduled, expected <= scheduled { return false }
        return true
    }
}

extension Departure {
    /// The provider's status says the train is late.
    public var statusIsDelayed: Bool { DepartureTiming.isDelayedStatus(status) }
    public var statusIsCancelled: Bool { DepartureTiming.isCancelledStatus(status) }

    public func timing(now: Date, lastExpected: Date? = nil, listedAt: Date? = nil) -> DepartureTiming {
        DepartureTiming.resolve(
            expected: DepartureFormatting.date(fromISO8601: expectedAt, near: now), scheduled: DepartureFormatting.date(fromISO8601: scheduledAt, near: now),
            isCancelled: statusIsCancelled, isDelayed: statusIsDelayed, now: now, lastExpected: lastExpected, listedAt: listedAt)
    }

    /// Its time has passed beyond the grace: never "Due", never catchable.
    public func hasLeft(now: Date, listedAt: Date? = nil) -> Bool { timing(now: now, listedAt: listedAt).hasLeft }

    /// What a countdown column of the board styles says, in capitals: "DUE", "7M", "LEFT", "DELAYED" or
    /// "CANCELLED". Replaces `minutesLabel(secondsToArrive: liveSecondsToArrive)`, which clamped a gone train to
    /// "DUE" for ever and counted a late one down to its timetable (R21, R22).
    /// Minutes only, as the legacy boards always read (seconds are the new board's, `BoardRowModel.countdown`).
    /// `listedAt`: when the board that lists this train was fetched (see `DepartureTiming.resolve`).
    public func countdownWord(now: Date, listedAt: Date? = nil) -> String {
        switch timing(now: now, listedAt: listedAt) {
        case .due(let when): return DepartureFormatting.minutesLabel(secondsToArrive: Int(safe: when.timeIntervalSince(now)))
        case .left: return "LEFT"
        case .delayed: return "DELAYED"
        case .cancelled: return "CANCELLED"
        case .unknown: return DepartureFormatting.minutesLabel(secondsToArrive: secondsToArrive)
        }
    }

    /// The same for lists in sentence case: "Due", "7 min", "Left", "Delayed", "Cancelled".
    public func countdownText(now: Date, listedAt: Date? = nil) -> String {
        switch timing(now: now, listedAt: listedAt) {
        case .due(let when):
            let seconds = Int(safe: when.timeIntervalSince(now))
            return seconds < 60 ? "Due" : "\(seconds / 60) min"
        case .left: return "Left"
        case .delayed: return "Delayed"
        case .cancelled: return "Cancelled"
        case .unknown: return secondsToArrive < 60 ? "Due" : "\(secondsToArrive / 60) min"
        }
    }

    /// Key for remembering this service between polls: the Darwin RID, else the vehicle. nil when the row has
    /// neither (a tube or DLR row: nothing to follow).
    public var memoryKey: String? {
        if let id = Placeholder.clean(serviceId) { return id }
        if let id = Placeholder.vehicleID(vehicleId) { return "\(line)/\(id)" }
        return nil
    }
}

extension BoardRowWire {
    public var statusIsDelayed: Bool { DepartureTiming.isDelayedStatus(status) }

    /// Same key as `Departure.memoryKey`.
    public var memoryKey: String? {
        if let id = Placeholder.clean(serviceId) { return id }
        if let id = Placeholder.vehicleID(vehicleId) { return "\(line)/\(id)" }
        return nil
    }
}

/// The last real estimate seen for each service, so "Delayed" can say what it last expected instead of
/// falling back to the timetable (R22). A value type the owner of the poll loop keeps between polls.
public struct ExpectedMemory: Equatable, Sendable {
    public private(set) var byKey: [String: Date]

    public init(_ byKey: [String: Date] = [:]) { self.byKey = byKey }

    public func lastExpected(for departure: Departure) -> Date? { departure.memoryKey.flatMap { byKey[$0] } }

    /// Takes a whole new board: services on it keep their last estimate (the new one if it has one), services
    /// that have gone from the board are forgotten.
    public mutating func note(_ departures: [Departure], now: Date) {
        var next: [String: Date] = [:]
        var seen = Set<String>(), repeated = Set<String>()
        for key in departures.compactMap(\.memoryKey) where !seen.insert(key).inserted { repeated.insert(key) }
        for d in departures {
            guard let key = d.memoryKey, !repeated.contains(key) else { continue }
            let expected = DepartureFormatting.date(fromISO8601: d.expectedAt, near: now)
            let scheduled = DepartureFormatting.date(fromISO8601: d.scheduledAt, near: now)
            if DepartureTiming.isRealEstimate(expected: expected, scheduled: scheduled, isDelayed: d.statusIsDelayed), let expected {
                next[key] = expected
            } else if let kept = byKey[key] {
                next[key] = kept
            }
        }
        byKey = next
    }

    /// The same for the new board's wire rows.
    public static func carry(previous: [String: Date], board: BoardWire, now: Date) -> [String: Date] {
        var next: [String: Date] = [:]
        // A key on more than one row has no single estimate to remember.
        let repeated = board.rows.keysListedMoreThanOnce
        for r in board.rows {
            guard let key = r.memoryKey, !repeated.contains(key) else { continue }
            let expected = r.expectedAt.isEmpty ? nil : DepartureFormatting.date(fromISO8601: r.expectedAt, near: now)
            let scheduled = DepartureFormatting.date(fromISO8601: r.scheduledAt, near: now)
            if DepartureTiming.isRealEstimate(expected: expected, scheduled: scheduled, isDelayed: r.statusIsDelayed), let expected {
                next[key] = expected
            } else if let kept = previous[key] {
                next[key] = kept
            }
        }
        return next
    }
}
