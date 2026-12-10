import Foundation

// Change 236 (R173): the trip's key moments, told to the rider even when they are not looking. Pure: the session feeds the
// detector every state it publishes and delivers what comes back (a notification and/or a haptic, `TripAlertRoute`).
// Each moment alerts once: never again on a re-tick, a flap between phases, or a relaunch (the first state the detector
// sees for a trip is its baseline, never a moment).

/// The moments that alert.
public enum TripNudgeKind: String, Sendable, CaseIterable {
    /// The clock moved the rider from "Leave by" to walking: time to go.
    case leaveNow
    /// The alighting stop is next.
    case getOffNext
    /// Off this leg, on the way to the next one.
    case changeHere
}

/// One alert to deliver.
public struct TripNudge: Sendable, Equatable {
    public let kind: TripNudgeKind
    /// Stable for one moment of one trip (trip, leg position, kind; not the leg's id, which a replan renews): the de-duplication key and the notification's identifier, so a
    /// re-sent one replaces rather than repeats.
    public let id: String
    /// The words: the trip screen's own line for the moment (CommuterCopy renders it), never a string made here.
    public let line: TripLine

    public init(kind: TripNudgeKind, id: String, line: TripLine) {
        self.kind = kind
        self.id = id
        self.line = line
    }
}

/// What the detector reads from one published state.
public struct TripNudgeInput: Sendable, Equatable {
    public var tripID: String
    /// The leg in hand (during `.interchange`, the NEXT leg, as `NowModel.leg`).
    public var legID: String
    public var legIndex: Int
    public var phase: LegPhase
    /// The phase's own line (not an issue's): "Leave by {time} · {stop}", "Get off next stop · {stop}", the change line.
    public var line: TripLine
    /// An alert-severity issue in force ("No longer calls at Charlton"): it speaks instead of the phase line, so the rider is
    /// never told to get off at a stop the vehicle no longer calls at.
    public var alertLine: TripLine?
    public var now: Date

    public init(tripID: String, legID: String, legIndex: Int, phase: LegPhase, line: TripLine, alertLine: TripLine? = nil, now: Date) {
        self.tripID = tripID; self.legID = legID; self.legIndex = legIndex; self.phase = phase
        self.line = line; self.alertLine = alertLine; self.now = now
    }
}

/// Decides when a state is a new moment. One per trip session; reset when a trip starts, resumes or ends.
public struct TripNudgeDetector: Sendable {
    /// A "leave now" seen later than this after the last "Leave by" state (the app was suspended) is not sent: the
    /// rider would be told to leave minutes after they should have.
    public static let leaveNowWindow: TimeInterval = 5 * 60

    private struct Seen: Sendable {
        var legID: String
        var phase: LegPhase
        var line: TripLine
        var at: Date
    }

    private var tripID: String?
    private var last: Seen?
    private var fired: Set<String> = []

    public init() {}

    public mutating func reset() {
        tripID = nil
        last = nil
        fired = []
    }

    /// The moment this state begins, or nil. Never the same moment twice for one trip.
    public mutating func observe(_ s: TripNudgeInput) -> TripNudge? {
        guard s.now.isFiniteInstant, !s.tripID.isEmpty, !s.legID.isEmpty, s.legIndex >= 0 else { return nil }
        let seen = Seen(legID: s.legID, phase: s.phase, line: s.line, at: s.now)
        guard tripID == s.tripID, let previous = last else {
            // The first state of this trip (a start or a relaunch): its baseline. A moment already in force is marked as
            // told, so a relaunched trip that is approaching does not say "get off next stop" a second time.
            reset()
            tripID = s.tripID
            last = seen
            if let kind = Self.standing(s.phase) { fired.insert(Self.id(kind, s)) }
            return nil
        }
        last = seen
        let kind: TripNudgeKind
        var line = s.line
        if let standing = Self.standing(s.phase) {
            kind = standing
        } else if s.phase == .walking, previous.phase == .planned, previous.legID == s.legID, s.now >= previous.at,
                  s.now.timeIntervalSince(previous.at) <= Self.leaveNowWindow,
                  Self.withinLeaveBy(previous.line, now: s.now) {
            kind = .leaveNow
            // The words the rider was shown for it ("Leave by 08:05 · Stop 1"), not the walk that follows.
            if previous.line.kind == .leaveBy { line = previous.line }
        } else {
            return nil
        }
        guard fired.insert(Self.id(kind, s)).inserted else { return nil }
        return TripNudge(kind: kind, id: Self.id(kind, s), line: s.alertLine ?? line)
    }

    /// False when the "Leave by {time}" line the rider was shown names a time more than the window ago (a relaunch long after it).
    private static func withinLeaveBy(_ line: TripLine, now: Date) -> Bool {
        guard line.kind == .leaveBy, let leaveBy = line.args.time else { return true }
        return now.timeIntervalSince(leaveBy) <= leaveNowWindow
    }

    /// The phases that are a moment for as long as they last (told once on entry).
    private static func standing(_ phase: LegPhase) -> TripNudgeKind? {
        switch phase {
        case .approaching: .getOffNext
        case .interchange: .changeHere
        default: nil
        }
    }

    private static func id(_ kind: TripNudgeKind, _ s: TripNudgeInput) -> String {
        // By the leg's position, not its id: a replan rebuilds the legs with new ids, and the same change or walk must not
        // be told twice.
        "trip.\(s.tripID).\(s.legIndex).\(kind.rawValue)"
    }
}

/// How a moment reaches the rider.
public enum TripAlertRoute: String, Sendable, CaseIterable {
    /// The trip screen is in front: the words are already there, a haptic draws the eye.
    case hapticOnly
    /// The app is in front on another screen: a banner and a haptic.
    case notificationAndHaptic
    /// Locked or in the background: a notification (its own sound and vibration; an app haptic cannot play).
    case notificationOnly

    public static func route(foreground: Bool, tripScreenShowing: Bool) -> TripAlertRoute {
        guard foreground else { return .notificationOnly }
        return tripScreenShowing ? .hapticOnly : .notificationAndHaptic
    }

    public var notifies: Bool { self != .hapticOnly }
    public var haptic: Bool { self != .notificationOnly }
}
