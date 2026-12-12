import Domain
import Foundation

/// What the Commute tab is currently answering: "how do I get from
/// `origin` to `destination` right now".
public struct Trip: Equatable, Sendable {
    public let origin: Station
    public let destination: Station
    /// nil for a one-off trip (the pub detour).
    public let direction: CommuteDirection?
    /// Why this direction was picked ("Near home", "Evening", ...).
    public let reason: String
    /// Change 158 (R99): a route built "for this trip only" between other places than the commute: the origin and
    /// destination above are then that route's own.
    public var isThisTripOnly = false
    /// That one-off was made while a detour was the trip (its X goes back to the detour).
    public var thisTripOverDetour = false
    /// Change 166: the Commute tab's journey context this trip was made from (nil for a trip built elsewhere, e.g. a
    /// rail line screen). The header, card, hero, tracker and a tracked trip all read their words from it.
    public var context: JourneyContext? = nil

    public var isDetour: Bool { direction == nil }

    public init(origin: Station, destination: Station, direction: CommuteDirection?, reason: String,
         isThisTripOnly: Bool = false, thisTripOverDetour: Bool = false) {
        self.origin = origin
        self.destination = destination
        self.direction = direction
        self.reason = reason
        self.isThisTripOnly = isThisTripOnly
        self.thisTripOverDetour = thisTripOverDetour
    }

    /// The trip a journey context names: every field comes from it, so they cannot disagree.
    public init(_ context: JourneyContext) {
        self.init(origin: context.origin, destination: context.destination,
                  direction: context.purpose == .commute ? context.direction : nil, reason: context.reason,
                  isThisTripOnly: context.purpose == .thisTripOnly, thisTripOverDetour: context.madeOnDetour)
        self.context = context
    }
}

// MARK: - Commute routes, leg by leg (2026-10-07)

/// One leg of a saved commute: board at `from`, ride `line` (or anything
/// on `mode` when the line is blank), get off at `to`.
public struct CommuteLeg: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var from: Station?
    public var to: Station?
    /// tube, elizabeth-line, overground, dlr, tram, national-rail, bus, river-bus
    public var mode: String = "tube"
    public var line: String = ""

    public init(from: Station? = nil, to: Station? = nil, mode: String = "tube", line: String = "") {
        self.from = from; self.to = to; self.mode = mode; self.line = line
    }

    public var reversed: CommuteLeg { CommuteLeg(from: to, to: from, mode: mode, line: line) }
    public var isComplete: Bool { from != nil && to != nil }

    /// Change 06 (2026-10-09): a planned leg has no TfL platform feed to
    /// read an official direction from (that only exists on a live
    /// Departure), so this is always an estimate -- computed from the
    /// leg's own endpoints, never presented as official. nil when either
    /// end is missing a coordinate (e.g. a station picked before search,
    /// or the leg isn't complete yet).
    public var inferredDirection: CardinalDirection? {
        guard let a = from?.coordinate, let b = to?.coordinate else { return nil }
        return CardinalDirection.between(a, b)
    }
}

/// What the Route legs editor offers: the modes a leg may ride, the lines of each, and the mode a line's name says.
extension CommuteLeg {
    public static let modes = ["tube", "elizabeth-line", "overground", "dlr", "tram", "national-rail", "bus", "river-bus"]

    public static func lines(for mode: String) -> [String] {
        switch mode {
        case "tube": return ["Bakerloo", "Central", "Circle", "District", "Hammersmith & City", "Jubilee",
                             "Metropolitan", "Northern", "Piccadilly", "Victoria", "Waterloo & City"]
        case "elizabeth-line": return ["Elizabeth line"]
        case "dlr": return ["DLR"]
        case "tram": return ["Tram"]
        case "overground": return ["Liberty", "Lioness", "Mildmay", "Suffragette", "Weaver", "Windrush"]
        case "river-bus": return ["RB1", "RB2", "RB4", "RB6"]
        default: return []
        }
    }

    public static func mode(forLine name: String) -> String? {
        for mode in modes where lines(for: mode).contains(name) { return mode }
        if name.allSatisfy({ $0.isNumber || $0.isUppercase }) && name.first?.isNumber == true || name.hasPrefix("SL") || name.hasPrefix("N") && name.count <= 4 {
            return "bus"
        }
        return nil
    }
}

public struct CommuteRoute: Codable, Hashable, Sendable {
    public var legs: [CommuteLeg]

    public var origin: Station? { legs.first?.from }
    public var destination: Station? { legs.last?.to }
    public var reversed: CommuteRoute { CommuteRoute(legs: legs.reversed().map(\.reversed)) }
    /// Change 169: the same route as CommuterCore's Commute model reads it (same legs, same `key`).
    public var savedRoute: CommuteSavedRoute {
        CommuteSavedRoute(legs: legs.map { CommuteSavedRoute.Leg(from: $0.from, to: $0.to, mode: $0.mode, line: $0.line) })
    }
    public var isComplete: Bool { !legs.isEmpty && legs.allSatisfy(\.isComplete) }

    /// Changes whenever the route does, for restarting work that follows it.
    public var key: String { legs.map { "\($0.from?.id ?? $0.from?.name ?? "")-\($0.mode)-\($0.line)-\($0.to?.id ?? $0.to?.name ?? "")" }.joined(separator: "|") }

    /// A planner journey turned into legs to keep: each ride's line, where
    /// it is boarded and where it is left.
    public init(legs: [CommuteLeg]) { self.legs = legs }

    public init(journey: JourneyRoute, trip: Trip) {
        let rides = journey.legs.filter { !$0.isWalking }
        legs = rides.enumerated().map { index, leg in
            let from: Station = index == 0 && TripPlan.placeKey(leg.from ?? "") == TripPlan.placeKey(trip.origin.name)
                ? trip.origin
                : Station(id: leg.fromId ?? "", name: leg.from ?? "Start", lat: leg.fromLat, lon: leg.fromLon)
            let to: Station = index == rides.count - 1 && TripPlan.placeKey(leg.to ?? "") == TripPlan.placeKey(trip.destination.name)
                ? trip.destination
                : Station(id: "", name: leg.to ?? "Change", lat: leg.toLat, lon: leg.toLon)
            let mode = leg.mode ?? "tube"
            return CommuteLeg(from: from, to: to, mode: mode, line: leg.lineName?.isEmpty == false ? leg.lineName! : leg.label)
        }
    }
}

/// Change 02 (2026-10-09): a named route the person has chosen to keep,
/// beyond the two fixed morning/evening commute slots above - anyone
/// with more than one regular journey (a weekend trip to a parent's,
/// the once-a-week office they only visit Tuesdays) can build up a list
/// the same way `savedStations` already lets them collect more than one
/// regular station. Independent of `morningRoute`/`eveningRoute`: saving
/// one here never changes what the Commute tab follows.
public struct SavedRoute: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var route: CommuteRoute
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, route: CommuteRoute, createdAt: Date) {
        self.id = id
        self.name = name
        self.route = route
        self.createdAt = createdAt
    }
}

