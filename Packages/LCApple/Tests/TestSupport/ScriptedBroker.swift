import Application
import Domain
import Foundation

/// The broker as the app's own screens ask it, scripted: each question is recorded as one line, and answered by the
/// closure a test sets (unset: offline).
public final class ScriptedBroker: BrokerAPI, @unchecked Sendable {
    public typealias Journeys = @Sendable (_ from: String, _ to: String, _ modes: String?, _ time: String?) throws -> [JourneyRoute]
    private let lock = NSLock()
    private let _asks = Watched<[String]>([])
    public var asks: [String] { _asks.value }
    private let journeys: Journeys?
    private let search: (@Sendable (String) async throws -> [Station])?
    private let nearby: (@Sendable (Int?) async throws -> [Station])?
    private let arrivals: (@Sendable (String) throws -> [Departure])?
    private let sequence: (@Sendable (String) throws -> LineSequence)?
    private let fare: JourneyFare?

    public init(journeys: Journeys? = nil, search: (@Sendable (String) async throws -> [Station])? = nil,
                nearby: (@Sendable (Int?) async throws -> [Station])? = nil, arrivals: (@Sendable (String) throws -> [Departure])? = nil,
                sequence: (@Sendable (String) throws -> LineSequence)? = nil, fare: JourneyFare? = nil) {
        self.journeys = journeys; self.search = search; self.nearby = nearby; self.arrivals = arrivals; self.sequence = sequence; self.fare = fare
    }

    private func note(_ parts: String?...) { _asks.update { $0.append(parts.map { $0 ?? "-" }.joined(separator: " ")) } }
    private func offline<T>() throws -> T { throw URLError(.notConnectedToInternet) }

    public func fetchArrivalsReport(for id: String, modes: String?) async throws -> (departures: [Departure], unavailableNotice: String?) {
        note("arrivals", id, modes); await letTheQuestionBeSeen()
        return (try arrivals?(id) ?? offline(), nil)
    }
    public func fetchFare(from: String, to: String, lines: [String], rides: String?, time: String?, date: String?) async -> JourneyFare? {
        note("fare", from, to, lines.joined(separator: "+"), rides, time, date); await letTheQuestionBeSeen()
        return fare
    }
    public func fetchJourneyRoutes(from: String, to: String, modes: String?, priority: String?, time: String?, date: String?) async throws -> [JourneyRoute] {
        note("journey", from, to, modes, priority, time, date); await letTheQuestionBeSeen()
        return try journeys?(from, to, modes, time) ?? offline()
    }
    public func fetchLineSequence(lineId: String, stationId: String, towards: String?) async throws -> LineSequence {
        note("sequence", lineId, stationId, towards); await letTheQuestionBeSeen()
        return try sequence?(lineId) ?? offline()
    }
    public func searchStations(query: String) async throws -> [Station] {
        note("search", query); await letTheQuestionBeSeen()
        guard let search else { return try offline() }
        return try await search(query)
    }
    public func fetchNearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws -> [Station] {
        note("nearby", "\(lat),\(lon)", radius.map(String.init), types); await letTheQuestionBeSeen()
        guard let nearby else { return try offline() }
        return try await nearby(radius)
    }
}

/// A key-value store that also records every write and removal, in order: what the app would have written to the rider's
/// preferences.
public final class RecordingKeyValueStore: KeyValueStore, @unchecked Sendable {
    private let memory: MemoryKeyValueStore
    private let lock = NSLock()
    private var _writes: [String] = []
    public var writes: [String] { lock.withLock { _writes } }
    public init(_ values: [String: Any] = [:]) { memory = MemoryKeyValueStore(values) }
    private func note(_ key: String) { lock.withLock { _writes.append(key) } }
    public func object(forKey key: String) -> Any? { memory.object(forKey: key) }
    public func data(forKey key: String) -> Data? { memory.data(forKey: key) }
    public func string(forKey key: String) -> String? { memory.string(forKey: key) }
    public func stringArray(forKey key: String) -> [String]? { memory.stringArray(forKey: key) }
    public func bool(forKey key: String) -> Bool { memory.bool(forKey: key) }
    public func double(forKey key: String) -> Double { memory.double(forKey: key) }
    public func set(_ value: Any?, forKey key: String) { note(key); memory.set(value, forKey: key) }
    public func set(_ value: Bool, forKey key: String) { note(key); memory.set(value, forKey: key) }
    public func removeObject(forKey key: String) { note("-" + key); memory.removeObject(forKey: key) }
}

/// The same JSON with its keys in order (`JSONEncoder` promises none).
public func sortedJSON(_ text: String?) -> String {
    guard let data = text?.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data),
          let out = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "not JSON" }
    return String(decoding: out, as: UTF8.self)
}
