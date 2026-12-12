import Foundation

// Change 227 (R366-R375). JB, 17 Oct ~11:3x: a special service notice shows ONLY when the disruption affects the
// route the user chose (the commute or trip legs, or the line at a chosen stop), "THAT APPLIES TO ALL TRANSIT":
//   1. not on the route or line: hidden;
//   2. BEHIND the user's stop (before the vehicle reaches them): shown only if it causes a noticeable delay at the
//      user's stop, collapsed (hazard sign, first line, ▸), tap to expand;
//   3. IN FRONT of the user's stop (between boarding and alighting, or onward along the viewed route): expanded with
//      the full message (▾), the user may collapse it.
// Defaults: "noticeable" is TfL reporting delays on that section, or vehicles due at the stop at least 3 minutes later (JB, 17 Oct: 3, not 5)
// than timetabled; unknown is collapsed, never hidden; when the data gives no affected stops the notice is "in front".
// The broker (contract 2) passes each TfL status of a line with the stops it names and the line's ordered routes.

/// One TfL status of a line (contract 2): what it says and the stops it names. Every field is optional on the wire.
public struct ServiceNoticeWire: Codable, Sendable, Equatable {
    public let severity: Int?
    public let severityDescription: String?
    /// TfL's full message (the status's reason).
    public let text: String?
    /// The stops TfL names as affected: its `affectedStops` plus the stops of each affected route section that is not
    /// the whole route. Empty or missing: TfL didn't say where.
    public let affectedStops: [String]?
    /// TfL marked a section as the entire route (a bus diversion lists every stop): no place to go by.
    public let wholeRoute: Bool?

    public init(severity: Int? = nil, severityDescription: String? = nil, text: String? = nil,
                affectedStops: [String]? = nil, wholeRoute: Bool? = nil) {
        self.severity = severity
        self.severityDescription = severityDescription
        self.text = text
        self.affectedStops = affectedStops
        self.wholeRoute = wholeRoute
    }
}

/// One ordered route of a line in one direction (a branch), as TfL's Route/Sequence lists it: stop ids in the order a
/// vehicle calls.
public struct LineRouteWire: Codable, Sendable, Equatable {
    public let direction: String?
    public let stops: [String]?

    public init(direction: String? = nil, stops: [String]? = nil) {
        self.direction = direction
        self.stops = stops
    }
}

/// How a notice is shown.
public enum NoticeDisplay: String, Sendable, Equatable, Codable, Comparable {
    /// Not on the user's route, or behind them with no noticeable delay.
    case hidden
    /// Hazard sign, first line and ▸; tap to expand.
    case collapsed
    /// Hazard sign, first line, ▾ and the full message; the user may collapse it.
    case expanded

    var rank: Int {
        switch self {
        case .hidden: 0
        case .collapsed: 1
        case .expanded: 2
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// Where the user rides a line: the boarding stop, the alighting stop (nil on a board: "onward along the viewed
/// route"), and the stops ridden in order, boarding to alighting (may be empty or partial).
public struct NoticeRide: Sendable, Equatable {
    public let boarding: String
    public let alighting: String?
    public let ridden: [String]

    public init(boarding: String, alighting: String? = nil, ridden: [String] = []) {
        self.boarding = boarding
        self.alighting = alighting
        self.ridden = ridden
    }
}

/// The pure relevance rule: one notice, where the user rides, the line's ordered routes and the delay evidence at the
/// user's stop give hidden, collapsed or expanded.
public enum NoticeRelevance {
    /// A delay at the user's stop of at least this many minutes is noticeable.
    public static let noticeableDelayMinutes = 3
    /// TfL severities that report delays on the section: 6 Severe Delays, 9 Minor Delays.
    public static let delaySeverities: Set<Int> = [6, 9]

    public static func display(_ notice: ServiceNoticeWire, ride: NoticeRide?, routes: [[String]]?,
                               delayMinutesAtStop: Int?) -> NoticeDisplay {
        let affected = Set((notice.affectedStops ?? []).compactMap(clean))
        // TfL names no place (or the whole route): in front.
        guard !affected.isEmpty, notice.wholeRoute != true else { return .expanded }
        // Where the user boards is unknown: the notice may be in front.
        guard let ride, let boarding = clean(ride.boarding) else { return .expanded }
        let alighting = ride.alighting.flatMap(clean)
        let ridden = ride.ridden.map { clean($0) }

        // On the stops ridden (boarding and alighting included): in front, whatever the routes say.
        var onRide = Set(ridden.compactMap { $0 })
        onRide.insert(boarding)
        if let alighting { onRide.insert(alighting) }
        if !affected.isDisjoint(with: onRide) { return .expanded }

        // Placed on the line's ordered routes: in front, behind or elsewhere. Only when the routes hold at least one
        // of the stops: a notice whose stops no route holds (an id spelt otherwise, a list cut short) can't be placed,
        // and is never hidden for it (review 1 F1).
        let cleanRoutes = (routes ?? []).map { $0.compactMap(clean) }
        var best: Placement?
        if cleanRoutes.contains(where: { !affected.isDisjoint(with: $0) }) {
            for route in cleanRoutes {
                for p in placements(route, boarding: boarding, alighting: alighting, affected: affected) {
                    best = max(best ?? p, p)
                }
            }
        }
        switch best {
        case .inFront: return .expanded
        case .behind: return behindDisplay(severity: notice.severity, delayMinutesAtStop: delayMinutesAtStop)
        case .elsewhere: return .hidden
        case nil:
            // Can't place it. With every stop ridden known (and none named), it is behind or past the end: collapsed,
            // never hidden. Otherwise it may be in front.
            let complete = alighting != nil && !ridden.isEmpty && !ridden.contains(nil) && ridden.last == alighting
            return complete ? .collapsed : .expanded
        }
    }

    /// Behind the user: shown, collapsed, only with a noticeable delay at their stop; unknown is collapsed.
    static func behindDisplay(severity: Int?, delayMinutesAtStop: Int?) -> NoticeDisplay {
        if let severity, delaySeverities.contains(severity) { return .collapsed }
        guard let delay = delayMinutesAtStop else { return .collapsed }
        return delay >= noticeableDelayMinutes ? .collapsed : .hidden
    }

    /// Where a notice sits against the user on one route; higher is more prominent.
    enum Placement: Int, Comparable {
        case elsewhere, behind, inFront
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// The placements of the affected stops on one route, one for each visit to the boarding stop from which the
    /// route reaches the alighting stop (a board has none: onward to the route's end). A closed loop (first stop =
    /// last) is followed round its end. Empty when the route doesn't carry the user.
    static func placements(_ route: [String], boarding: String, alighting: String?, affected: Set<String>) -> [Placement] {
        guard route.count > 1 else { return [] }
        let isLoop = route.first == route.last
        // Round the end of a loop once: the closing stop is the first stop again.
        let path = isLoop ? route + route.dropFirst() : route
        var out: [Placement] = []
        for i in route.indices where route[i] == boarding {
            let end: Int
            if let alighting {
                guard let j = path.indices.first(where: { $0 > i && path[$0] == alighting && $0 - i < route.count }) else { continue }
                end = j
            } else {
                // A board: onward to the route's end, or once round a loop (review 1 F8).
                end = isLoop ? i + route.count - 1 : route.count - 1
            }
            if !affected.isDisjoint(with: path[i...end]) {
                out.append(.inFront)
            } else if !affected.isDisjoint(with: route[..<i]) {
                out.append(.behind)
            } else {
                out.append(.elsewhere)
            }
        }
        return out
    }

    /// A stop id compared without case or surrounding spaces; nil when blank.
    static func clean(_ id: String) -> String? {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return t.isEmpty ? nil : t
    }
}
