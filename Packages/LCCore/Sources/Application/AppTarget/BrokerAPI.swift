import Domain
import Foundation

/// T6: what v4's app-target screens ask the broker (v4 `BrokerClient.shared`). Device's `BrokerClient` answers.
public protocol BrokerAPI: Sendable {
    func fetchArrivalsReport(for stopPointId: String, modes: String?) async throws -> (departures: [Departure], unavailableNotice: String?)
    func fetchDisruptions(for stopPointId: String) async throws -> [Disruption]
    func fetchLineStatus(_ lineIDs: [String]) async -> LineStatusAnswer
    func fetchFare(from: String, to: String, lines: [String], rides: String?, time: String?, date: String?) async -> JourneyFare?
    func fetchJourneyRoutes(from: String, to: String, modes: String?, priority: String?, time: String?, date: String?) async throws -> [JourneyRoute]
    func fetchLineSequence(lineId: String, stationId: String, towards: String?) async throws -> LineSequence
    func fetchVehicleCalls(vehicleId: String, line: String) async -> [VehicleCall]?
    func fetchRailCalls(serviceId: String, upcoming: [String], passed: [String], timeout: TimeInterval?) async -> [RailCall]?
    func searchStations(query: String) async throws -> [Station]
    func fetchNearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws -> [Station]
}

/// v4's default arguments, kept at the call sites' side.
extension BrokerAPI {
    public func fetchArrivals(for stopPointId: String, modes: String? = nil) async throws -> [Departure] {
        try await fetchArrivalsReport(for: stopPointId, modes: modes).departures
    }
    public func fetchArrivalsReport(for stopPointId: String) async throws -> (departures: [Departure], unavailableNotice: String?) {
        try await fetchArrivalsReport(for: stopPointId, modes: nil)
    }
    public func fetchFare(from: String, to: String, lines: [String], rides: String? = nil, time: String? = nil, date: String? = nil) async -> JourneyFare? {
        await fetchFare(from: from, to: to, lines: lines, rides: rides, time: time, date: date)
    }
    public func fetchJourneyRoutes(from: String, to: String, modes: String? = nil, priority: String? = nil, time: String? = nil,
                                   date: String? = nil) async throws -> [JourneyRoute] {
        try await fetchJourneyRoutes(from: from, to: to, modes: modes, priority: priority, time: time, date: date)
    }
    public func fetchLineSequence(lineId: String, stationId: String) async throws -> LineSequence {
        try await fetchLineSequence(lineId: lineId, stationId: stationId, towards: nil)
    }
    public func fetchRailCalls(serviceId: String, upcoming: [String] = [], passed: [String] = [], timeout: TimeInterval? = nil) async -> [RailCall]? {
        await fetchRailCalls(serviceId: serviceId, upcoming: upcoming, passed: passed, timeout: timeout)
    }
    public func fetchNearbyStations(lat: Double, lon: Double, radius: Int? = nil, types: String? = nil) async throws -> [Station] {
        try await fetchNearbyStations(lat: lat, lon: lon, radius: radius, types: types)
    }
}

/// No broker (previews): every question fails as offline.
public struct NoBroker: BrokerAPI {
    public init() {}
    public func fetchArrivalsReport(for stopPointId: String, modes: String?) async throws -> (departures: [Departure], unavailableNotice: String?) { throw URLError(.notConnectedToInternet) }
    public func fetchDisruptions(for stopPointId: String) async throws -> [Disruption] { throw URLError(.notConnectedToInternet) }
    public func fetchLineStatus(_ lineIDs: [String]) async -> LineStatusAnswer { .couldNotCheck }
    public func fetchFare(from: String, to: String, lines: [String], rides: String?, time: String?, date: String?) async -> JourneyFare? { nil }
    public func fetchJourneyRoutes(from: String, to: String, modes: String?, priority: String?, time: String?, date: String?) async throws -> [JourneyRoute] { throw URLError(.notConnectedToInternet) }
    public func fetchLineSequence(lineId: String, stationId: String, towards: String?) async throws -> LineSequence { throw URLError(.notConnectedToInternet) }
    public func fetchVehicleCalls(vehicleId: String, line: String) async -> [VehicleCall]? { nil }
    public func fetchRailCalls(serviceId: String, upcoming: [String], passed: [String], timeout: TimeInterval?) async -> [RailCall]? { nil }
    public func searchStations(query: String) async throws -> [Station] { throw URLError(.notConnectedToInternet) }
    public func fetchNearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws -> [Station] { throw URLError(.notConnectedToInternet) }
}

public enum BrokerError: LocalizedError {
    case invalidURL
    case invalidResponse
    case unauthorized
    case stationNotFound
    case serverError(Int)
    case httpError(Int)
    case decodingError(Error)

    private static func path(_ keys: [CodingKey]) -> String {
        keys.isEmpty ? "root" : keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid broker URL"
        case .invalidResponse:
            return "Invalid response from broker"
        case .unauthorized:
            return "API key is missing or invalid"
        case .stationNotFound:
            return "Station not found"
        case .serverError(let code):
            return "Broker server error: \(code)"
        case .httpError(let code):
            return "HTTP error: \(code)"
        case .decodingError(let error):
            // Name the exact field/path so a broker/app schema mismatch is
            // diagnosable from the on-screen message alone.
            if let d = error as? DecodingError {
                switch d {
                case .keyNotFound(let key, let ctx):
                    return "Failed to parse response: missing field '\(key.stringValue)' at \(Self.path(ctx.codingPath))"
                case .valueNotFound(_, let ctx), .typeMismatch(_, let ctx), .dataCorrupted(let ctx):
                    return "Failed to parse response: \(ctx.debugDescription) at \(Self.path(ctx.codingPath))"
                @unknown default: break
                }
            }
            return "Failed to parse response: \(error.localizedDescription)"
        }
    }
}

/// Change 196 (R39): line-status answers for two minutes per set of lines, so a card that redraws doesn't ask again. A
/// failed check is kept for 30 s only, so the card tries again soon.
public actor LineStatusMemory {
    public init() {}
    private var held: [String: (answer: LineStatusAnswer, until: Date)] = [:]

    public func answer(for key: String, now: Date) -> LineStatusAnswer? {
        guard let h = held[key], h.until > now else { return nil }
        return h.answer
    }

    public func keep(_ answer: LineStatusAnswer, for key: String, now: Date) {
        if held.count > 64 { held = held.filter { $0.value.until > now } }
        held[key] = (answer, now.addingTimeInterval(answer == .couldNotCheck ? 30 : 120))
    }
}
