import Application
import Domain
import Foundation

/// One route of a planner answer, read leniently: the route needs its legs (at least one, each readable: a route with a
/// leg missing is not that route) and two readable times in order (a route that can't be timed would give a wrong
/// leave-by); a missing duration is worked out from its times, a missing transfer note is empty, and an unreadable fare
/// is no fare (the price never blocks the journey).
struct JourneyRouteWire: Decodable, Sendable {
    let route: JourneyRoute

    private enum Keys: String, CodingKey { case durationMinutes, departureTime, arrivalTime, legs, transferNote, fare }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let legs = try c.decode([JourneyLeg].self, forKey: .legs)
        guard !legs.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .legs, in: c, debugDescription: "a route with no legs")
        }
        let departure = try c.decode(String.self, forKey: .departureTime)
        let arrival = try c.decode(String.self, forKey: .arrivalTime)
        guard let start = DepartureFormatting.date(fromISO8601: departure),
              let end = DepartureFormatting.date(fromISO8601: arrival, near: start),
              end >= start, end.timeIntervalSince(start) < 24 * 3600 else {
            throw DecodingError.dataCorruptedError(forKey: .departureTime, in: c, debugDescription: "route times unreadable or out of order")
        }
        let worked = Int((end.timeIntervalSince(start) / 60).rounded())
        let minutes = ((try? c.decodeIfPresent(Int.self, forKey: .durationMinutes)) ?? nil).flatMap { $0 >= 0 ? $0 : nil } ?? worked
        let note = ((try? c.decodeIfPresent(String.self, forKey: .transferNote)) ?? nil) ?? ""
        let fare = (try? c.decodeIfPresent(JourneyFare.self, forKey: .fare)) ?? nil
        route = JourneyRoute(durationMinutes: minutes, departureTime: departure, arrivalTime: arrival, legs: legs,
                             transferNote: note, fare: fare)
    }
}
