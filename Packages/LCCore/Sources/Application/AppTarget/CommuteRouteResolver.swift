import Domain
import Foundation
import Observation

/// Turns a saved route into a timed journey the boards and tracker can
/// follow: each leg planned in turn from where the last one gets in,
/// keeping the option that rides the chosen line.
public struct CommuteRouteResolver: Sendable {
    private let broker: any BrokerAPI

    public init(broker: any BrokerAPI) { self.broker = broker }

    private static func london(_ format: String, _ date: Date) -> String {
        Clock.formatter(format, locale: "en_US_POSIX").string(from: date)
    }

    static func placeID(_ station: Station) -> String {
        if !station.id.isEmpty { return station.id }
        if let c = station.coordinate { return "\(c.latitude),\(c.longitude)" }
        return station.name
    }

    static func appMode(_ mode: String) -> String { mode == "national-rail" ? "rail" : mode }

    /// One leg's options, best first: the chosen line, then anything.
    func options(for leg: CommuteLeg, at time: Date) async -> [JourneyRoute] {
        guard let from = leg.from, let to = leg.to else { return [] }
        let hhmm = Self.london("HHmm", time)
        let day = Self.london("yyyyMMdd", time)
        var found = (try? await broker.fetchJourneyRoutes(from: Self.placeID(from), to: Self.placeID(to),
                                                       modes: Self.appMode(leg.mode), time: hhmm, date: day)) ?? []
        if found.isEmpty {
            found = (try? await broker.fetchJourneyRoutes(from: Self.placeID(from), to: Self.placeID(to), time: hhmm, date: day)) ?? []
        }
        guard !leg.line.isEmpty else { return found }
        let want = TripPlan.lineKey(leg.line)
        func rides(_ route: JourneyRoute) -> Bool {
            route.legs.contains { !$0.isWalking && TripPlan.lineKey($0.lineName?.isEmpty == false ? $0.lineName! : $0.label) == want }
        }
        return found.filter(rides) + found.filter { !rides($0) }
    }

    func resolve(_ route: CommuteRoute, departing: Date) async -> JourneyRoute? {
        var legs: [JourneyLeg] = []
        var cursor = departing
        var start: String?
        var end: String?
        for leg in route.legs {
            guard let pick = await options(for: leg, at: cursor).first else { return nil }
            legs += pick.legs
            start = start ?? pick.departureTime
            end = pick.arrivalTime
            cursor = DepartureFormatting.date(fromISO8601: pick.arrivalTime) ?? cursor.addingTimeInterval(Double(pick.durationMinutes) * 60)
        }
        guard let start, let end, let a = DepartureFormatting.date(fromISO8601: start),
              let b = DepartureFormatting.date(fromISO8601: end) else { return nil }
        let rides = legs.filter { !$0.isWalking }.count
        let note = rides <= 1 ? "no changes" : (rides == 2 ? "1 change" : "\(rides - 1) changes")
        // Change 11: price the whole trip (not leg by leg: pay as you go
        // charges origin to destination), computed by the broker.
        var fare: JourneyFare?
        if let from = route.legs.first?.from, let to = route.legs.last?.to {
            let rideLegs = legs.filter { !$0.isWalking }
            let lines = rideLegs.map { ($0.lineName?.isEmpty == false ? $0.lineName! : $0.label) }
            // Each ride's mode, ends and boarding time, so the broker can
            // price the trip ride by ride when no single TfL journey
            // matches (rail trips as one fare, buses with the Hopper).
            let rides = zip(rideLegs, lines).compactMap { leg, line -> String? in
                guard let mode = leg.mode, let a = leg.fromLat, let b = leg.fromLon, let c = leg.toLat, let d = leg.toLon,
                      let when = leg.departureTime.flatMap(DepartureFormatting.date(fromISO8601:)) else { return nil }
                return "\(mode),\(a),\(b),\(c),\(d),\(Self.london("yyyyMMddHHmm", when)),\(leg.fromId ?? ""),\(leg.toId ?? ""),\(line.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: ",", with: " "))"
            }
            fare = await broker.fetchFare(from: Self.placeID(from), to: Self.placeID(to), lines: lines,
                                          rides: rides.count == rideLegs.count ? rides.joined(separator: "|") : nil,
                                          time: Self.london("HHmm", departing), date: Self.london("yyyyMMdd", departing))
        }
        return JourneyRoute(durationMinutes: max(1, Int(b.timeIntervalSince(a) / 60)), departureTime: start,
                            arrivalTime: end, legs: legs, transferNote: note, fare: fare)
    }

    /// The lines the planner actually uses between a leg's two stations, best first (the Route legs editor's
    /// suggestions); none while an end is missing.
    public func linesRunning(on leg: CommuteLeg, at now: Date) async -> [String] {
        guard leg.from != nil, leg.to != nil else { return [] }
        var probe = leg
        probe.line = ""
        var seen = Set<String>()
        return await options(for: probe, at: now).flatMap { $0.legs.filter { !$0.isWalking } }
            .map { $0.lineName?.isEmpty == false ? $0.lineName! : $0.label }
            .filter { seen.insert($0).inserted }
            .prefix(8).map { $0 }
    }
}

/// The Route legs editor's suggestions for one leg: the lines the planner actually uses between its two stations, asked at
/// the store's clock and held here (none while an end is missing).
@Observable
@MainActor
public final class LegLinesStore {
    public private(set) var running: [String] = []
    @ObservationIgnored private let resolver: CommuteRouteResolver
    @ObservationIgnored private let now: () -> Date

    public init(resolver: CommuteRouteResolver, now: @escaping () -> Date) { self.resolver = resolver; self.now = now }

    public func load(_ leg: CommuteLeg) async { running = await resolver.linesRunning(on: leg, at: now()) }
}
