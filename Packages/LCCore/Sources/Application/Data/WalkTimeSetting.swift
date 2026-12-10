import Domain
import Foundation

/// Walk-time toggle (pilot): whether the Commute tab counts the walk from the rider's position to the departure stop
/// (true, the default: Leave by, Too tight) or offers every coming train from where they are (false). Missing key or a
/// value that is neither Bool nor String reads as true, so a fresh install or a damaged preference keeps today's
/// behaviour. A launch argument (`-includeWalkTime NO`) sits in the argument domain as a String, so "no"/"false"/"0"
/// (any case) read as false and any other string as true.
public enum WalkTimeSetting {
    public static let key = "includeWalkTime"

    /// The saved setting. Missing key or damaged value → true; launch-argument strings parse.
    public static func read(_ defaults: any KeyValueStore) -> Bool {
        switch defaults.object(forKey: key) {
        case nil: return true
        case let b as Bool: return b
        case let s as String: return !["no", "false", "0"].contains(s.lowercased())
        default: return true
        }
    }

    /// Persists the setting (only the Settings toggle calls this).
    public static func write(_ on: Bool, to defaults: any KeyValueStore) {
        defaults.set(on, forKey: key)
    }

    // MARK: Walk-time OFF in the journey chooser, SR-84
    // ON keeps the planner's options as they come (the walk to the stop is shown and counted). OFF offers what leaves
    // now, as if the rider were already at the stop: the leading walk is dropped and options that left too long ago go.

    /// The same early window as the Commute planner's at-origin buffer (Change 349): an option leaving up to 2 min ago
    /// is still offered.
    public static let nowWindow: TimeInterval = 120

    /// Minutes of the route's leading walking legs (the walk to the stop); 0 when the first leg is a ride.
    public static func walkToStopMinutes(_ route: JourneyRoute) -> Int {
        route.legs.prefix(while: \.isWalking).reduce(0) { $0 + ($1.durationMinutes ?? 0) }
    }

    /// The route without its leading walking legs (walks between rides stay: they are changes). nil when no ride is
    /// left, since a walk-only option is not a departure. Arrival, transfer note and fare are kept.
    public static func withoutWalkToStop(_ route: JourneyRoute, near reference: Date) -> JourneyRoute? {
        let leading = route.legs.prefix(while: \.isWalking).count
        let legs = Array(route.legs.dropFirst(leading))
        guard legs.contains(where: { !$0.isWalking }) else { return nil }
        guard leading > 0 else { return route }
        let walk = walkToStopMinutes(route)
        var departure = legs.first?.departureTime
        if departure == nil {
            if let start = DepartureFormatting.date(fromISO8601: route.departureTime, near: reference) {
                departure = ISO8601DateFormatter().string(from: start.addingTimeInterval(Double(walk) * 60))
            } else {
                departure = route.departureTime
            }
        }
        let newDeparture = departure ?? route.departureTime
        var minutes = max(0, route.durationMinutes - walk)
        if let from = DepartureFormatting.date(fromISO8601: newDeparture, near: reference),
           let to = DepartureFormatting.date(fromISO8601: route.arrivalTime, near: reference) {
            minutes = max(0, Int((to.timeIntervalSince(from) / 60).rounded()))
        }
        return JourneyRoute(durationMinutes: minutes, departureTime: newDeparture, arrivalTime: route.arrivalTime,
                            legs: legs, transferNote: route.transferNote, fare: route.fare)
    }

    /// The request time that also finds a train the rider would have caught by leaving now (now minus the longest
    /// leading walk), London wall clock. nil when no route starts with a walk.
    public static func earlierRequestTime(for routes: [JourneyRoute], now: Date) -> (time: String, date: String)? {
        let longest = routes.map(walkToStopMinutes).max() ?? 0
        guard longest > 0 else { return nil }
        return JourneyRequest.londonWallClock(now.addingTimeInterval(-Double(longest) * 60))
    }

    /// The chooser's options with the walk off: each route without its leading walk, kept when it leaves no earlier
    /// than `nowWindow` before `now` (a departure that does not parse is kept), one per id, in departure order.
    public static func offOptions(_ routes: [JourneyRoute], now: Date) -> [JourneyRoute] {
        var seen = Set<String>()
        let trimmed: [(route: JourneyRoute, at: Date?)] = routes.compactMap { route in
            guard let r = withoutWalkToStop(route, near: now) else { return nil }
            let at = DepartureFormatting.date(fromISO8601: r.departureTime, near: now)
            if let at, at < now.addingTimeInterval(-nowWindow) { return nil }
            guard seen.insert(r.id).inserted else { return nil }
            return (r, at)
        }
        return trimmed.enumerated().sorted { a, b in
            switch (a.element.at, b.element.at) {
            case let (x?, y?): return x != y ? x < y : a.offset < b.offset
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element.route)
    }
}
