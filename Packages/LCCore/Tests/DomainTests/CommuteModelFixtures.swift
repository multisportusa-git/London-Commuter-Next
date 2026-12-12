import Foundation
@testable import Domain

// Change 169: fixtures for the Commute model. A rider who lives by Charlton station and works at Canary Wharf; the
// morning route is Southeastern to London Bridge then the Jubilee line, the planner's fastest is the 486 bus from the
// stop by Charlton then the Jubilee from North Greenwich. Thursday 15 Oct 2026 (BST, UTC+1) unless a test says so.

enum CommuteFixtures {
    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// A London wall-clock time on 15 Oct 2026 (BST): "08:00" is 07:00Z.
    static func london(_ hhmm: String, day: String = "2026-10-15", utcOffsetHours: Int = 1) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        let base = iso.date(from: "\(day)T00:00:00Z")!
        return base.addingTimeInterval(TimeInterval((parts[0] - utcOffsetHours) * 3600 + parts[1] * 60 + (parts.count > 2 ? parts[2] : 0)))
    }

    static func stamp(_ date: Date) -> String { iso.string(from: date) }

    // Places
    static let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    static let work = Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: 51.5035, lon: -0.0187)
    static let londonBridge = Station(id: "LBG", name: "London Bridge", lat: 51.5050, lon: -0.0865)
    /// The 486's stop by Charlton station (the planner's boarding stop for TfL's fastest).
    static let busStop = Station(id: "490005183E", name: "Charlton Church Lane", lat: 51.4868, lon: 0.0320)
    static let pub = Station(id: "940GZZLUGWH", name: "Greenwich", lat: 51.4781, lon: -0.0149)
    static let charltonParkRoad = Station(id: "490005135Q", name: "Charlton Park Road", lat: 51.4826, lon: 0.0398)
    static let wyndcliffRoad = Station(id: "490014820W", name: "Wyndcliff Road", lat: 51.4812, lon: 0.0362)

    /// Southeastern to London Bridge, then the Jubilee line to Canary Wharf.
    static let morningRoute = CommuteSavedRoute(legs: [
        .init(from: home, to: londonBridge, mode: "national-rail", line: "Southeastern"),
        .init(from: londonBridge, to: work, mode: "tube", line: "Jubilee"),
    ])

    static func saved(home: Station? = Self.home, work: Station? = Self.work, morning: CommuteSavedRoute? = nil,
                      evening: CommuteSavedRoute? = nil, reverses: Bool = true, manual: CommuteSaved.Manual? = nil,
                      detour: CommuteSaved.Detour? = nil, pin: ThisTripOverride.Pin? = nil,
                      pinnedRoute: CommuteSavedRoute? = nil) -> CommuteSaved {
        CommuteSaved(home: home, work: work, morningRoute: morning, eveningRoute: evening, eveningReversesMorning: reverses,
                     manual: manual, detour: detour, pin: pin, pinnedRoute: pinnedRoute)
    }

    // Planner answers

    /// A journey whose first ride is `line` from `from` (boarding `minutesAfter` after `now`), arriving `rideMinutes` later.
    static func journey(line: String, mode: String, from: Station, to: Station, towards: String, board: Date,
                        rideMinutes: Int = 25, walkMinutes: Int = 4) -> JourneyRoute {
        let start = board.addingTimeInterval(-Double(walkMinutes) * 60)
        let arrive = board.addingTimeInterval(Double(rideMinutes) * 60)
        let walk = JourneyLeg(label: "Walk", color: "#999999", mode: "walking", from: "Here", to: from.name,
                              durationMinutes: walkMinutes, departureTime: stamp(start), arrivalTime: stamp(board))
        let ride = JourneyLeg(label: line, color: "#A0A5A9", mode: mode, from: from.name, to: to.name,
                              durationMinutes: rideMinutes, departureTime: stamp(board), arrivalTime: stamp(arrive),
                              lineId: line.lowercased(), lineName: line, directions: [towards], fromId: from.id, toId: to.id,
                              fromLat: from.lat, fromLon: from.lon, toLat: to.lat, toLon: to.lon)
        return JourneyRoute(durationMinutes: walkMinutes + rideMinutes, departureTime: stamp(start), arrivalTime: stamp(arrive),
                            legs: [walk, ride], transferNote: "")
    }

    /// TfL's fastest at `now`: the 486 from the stop by Charlton station towards North Greenwich.
    static func fastest486(now: Date, from: Station = busStop, to: Station = work) -> JourneyRoute {
        journey(line: "486", mode: "bus", from: from, to: to, towards: "North Greenwich", board: now.addingTimeInterval(15 * 60))
    }

    /// The saved morning route as planned: Southeastern from Charlton.
    static func plannedMorning(now: Date) -> JourneyRoute {
        journey(line: "Southeastern", mode: "national-rail", from: home, to: work, towards: "London Cannon Street",
                board: now.addingTimeInterval(14 * 60), rideMinutes: 30, walkMinutes: 5)
    }

    // Boards

    static func departure(line: String, mode: String = "bus", to destination: String, at: Date, direction: String = "",
                          operatorName: String? = nil) -> Departure {
        Departure(line: line, mode: mode, platform: "", direction: direction, destination: destination,
                  expectedAt: stamp(at), scheduledAt: stamp(at), secondsToArrive: 0, operatorName: operatorName, status: nil)
    }

    /// The 486 board at the stop by Charlton station: one gone, then every 8 minutes, plus a 472 that isn't the plan's.
    static func busBoard(now: Date) -> [Departure] {
        [departure(line: "486", to: "North Greenwich", at: now.addingTimeInterval(-6 * 60)),
         departure(line: "486", to: "North Greenwich", at: now.addingTimeInterval(7 * 60)),
         departure(line: "472", to: "Thamesmead", at: now.addingTimeInterval(9 * 60)),
         departure(line: "486", to: "North Greenwich", at: now.addingTimeInterval(15 * 60)),
         departure(line: "486", to: "North Greenwich", at: now.addingTimeInterval(23 * 60))]
    }

    static let walk = WalkEstimate(seconds: 300, metres: 380, routed: true)
}
