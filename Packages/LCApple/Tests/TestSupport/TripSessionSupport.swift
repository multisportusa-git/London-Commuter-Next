@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
import CoreLocation
import Foundation

// PR-A3 test support: a clock the tests move, a GPS they set, a snapshot store in memory, and a provider whose
// answers each test scripts (or the real BrokerProvider over ReplayTransport + QAFault, for the Murphy rows).

/// A clock shared by the session (main actor) and the BrokerProvider's cache (any thread).
final class TripTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ start: Date) { value = start }
    var now: Date { lock.withLock { value } }
    func set(_ d: Date) { lock.withLock { value = d } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

@MainActor
final class FakeLocation: LocationSource {
    var status: LocationStatus
    var latest: RiderFix?
    var lastFailure: Date?
    private(set) var starts = 0
    private(set) var stops = 0
    init(status: LocationStatus = .authorized, latest: RiderFix? = nil) { self.status = status; self.latest = latest }
    func start() { starts += 1 }
    func stop() { stops += 1 }
    private(set) var policy: LocationPolicy?
    func apply(_ policy: LocationPolicy) { self.policy = policy }

    func put(_ lat: Double, _ lon: Double, accuracy: Double = 10, at t: Date) {
        latest = RiderFixGate.fix(latitude: lat, longitude: lon, accuracy: accuracy, at: t)
    }
}

final class MemoryStore: TripSnapshotStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private(set) var loads = 0
    private(set) var saves = 0
    private(set) var deletes = 0
    init(_ data: Data? = nil) { self.data = data }
    var contents: Data? { lock.withLock { data } }
    var snapshot: TripSnapshot? { contents.flatMap(TripSnapshot.decode) }
    func load() -> Data? { lock.withLock { loads += 1; return data } }
    func save(_ d: Data) -> Bool { lock.withLock { saves += 1; data = d }; return true }
    func delete() { lock.withLock { deletes += 1; data = nil } }
}

/// A provider each test scripts. Unscripted calls are refused (loud, never an empty answer).
final class ScriptedProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    var arrivals: @Sendable (String) -> FetchResult<[Departure]> = { _ in .refused(Reason("unscripted")) }
    var vehicle: @Sendable (String, String) -> FetchResult<[VehicleCall]> = { _, _ in .refused(Reason("unscripted")) }
    var rail: @Sendable (String) -> FetchResult<[RailCall]> = { _ in .refused(Reason("unscripted")) }
    var sequence: @Sendable (String, String) -> FetchResult<LineSequence> = { _, _ in .refused(Reason("unscripted")) }
    private var _log: [String] = []
    var log: [String] { lock.withLock { _log } }
    private func note(_ s: String) { lock.withLock { _log.append(s) } }

    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { note("arrivals:\(stationID)"); return arrivals(stationID) }
    func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { note("vehicle:\(vehicleID):\(line)"); return vehicle(vehicleID, line) }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { note("rail:\(rid)"); return rail(rid) }
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { note("sequence:\(lineID)"); return sequence(lineID, stationID) }
}

/// A provider whose arrivals call waits until the test lets it answer (a poll in flight).
final class GatedProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<FetchResult<[Departure]>, Never>] = []
    private var entered: CheckedContinuation<Void, Never>?
    private var hasEntered = false
    private let _entries = Watched(0)
    /// How many polls have entered `stationArrivals`.
    var entries: Int { _entries.value }

    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("none")) }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> {
        await withCheckedContinuation { c in
            lock.withLock {
                waiting.append(c)
                hasEntered = true
                entered?.resume()
                entered = nil
            }
            _entries.update { $0 += 1 }
        }
    }
    /// Waits until a poll is inside `stationArrivals`.
    func untilEntered() async {
        await withCheckedContinuation { c in
            let resumeNow = lock.withLock { () -> Bool in
                if hasEntered { return true }
                entered = c
                return false
            }
            if resumeNow { c.resume() }
        }
    }
    func answer(_ r: FetchResult<[Departure]>) {
        let c = lock.withLock { () -> CheckedContinuation<FetchResult<[Departure]>, Never>? in
            waiting.isEmpty ? nil : waiting.removeFirst()
        }
        c?.resume(returning: r)
    }
}

enum T {
    /// 14 Oct 2026 08:05 London.
    static let t0 = TripFixtures.referenceNow
    static func at(_ minutes: Double, from base: Date = t0) -> Date { base.addingTimeInterval(minutes * 60) }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    static func row(line: String, mode: WireMode, at t: Date, scheduled: Date? = nil, platform: String = "", direction: String = "",
                    destination: String = "North Greenwich", vehicle: String? = nil, service: String? = nil, status: String? = nil,
                    location: String? = nil) -> Departure {
        Departure(line: line, mode: mode.rawValue, platform: platform, direction: direction, destination: destination,
                  expectedAt: iso(t), scheduledAt: iso(scheduled ?? t), secondsToArrive: 0, operatorName: nil, status: status,
                  currentLocation: location, vehicleId: vehicle, serviceId: service)
    }

    static func call(_ id: String, _ name: String, _ t: Date) -> VehicleCall { VehicleCall(stopId: id, stopName: name, expectedAt: iso(t)) }

    // A small bus route: stops S0..S6 northwards, board S1, alight S5.
    static let busStops: [(id: String, name: String, lat: Double, lon: Double)] = (0..<7).map { i in
        ("S\(i)", "Stop \(i)", 51.48 + Double(i) * 0.003, 0.03)
    }
    static let busSequence = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                          stations: busStops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                                          stationIndex: 1)

    static func busLeg(walk: Double? = 240, alight: Bool = true, run: RunKey? = .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: "S6"),
                       departure: Date? = at(8), arrival: Date? = at(20), id: String = "leg-bus") -> TripPlanLeg {
        TripPlanLeg(id: id, mode: .bus, line: LineRef(id: "486", name: "486"),
                    board: StopRef(id: "S1", name: "Stop 1", point: "M", pointKind: .stopLetter, latitude: busStops[1].lat, longitude: busStops[1].lon),
                    alight: alight ? StopRef(id: "S5", name: "Stop 5", point: "E", pointKind: .stopLetter, latitude: busStops[5].lat, longitude: busStops[5].lon) : nil,
                    direction: DirectionLabel(heading: .n, basis: .stopBearing, bearing: 0), towards: "North Greenwich",
                    plannedDeparture: departure, plannedArrival: arrival, walkSeconds: walk, run: run)
    }

    static func plan(_ legs: [TripPlanLeg], id: String = "trip-1") -> PlannedTrip {
        PlannedTrip(id: id, legs: legs, origin: .planner, createdAt: t0)
    }

    /// Calls of the bus ahead of `fromIndex`, one stop every 2 minutes from `first`.
    static func busCalls(from fromIndex: Int, first: Date, through last: Int = 6) -> [VehicleCall] {
        guard fromIndex <= last else { return [] }
        return (fromIndex...last).map { i in call(busStops[i].id, busStops[i].name, first.addingTimeInterval(Double(i - fromIndex) * 120)) }
    }
}

@MainActor
struct Rig {
    let clock: TripTestClock
    let provider: ScriptedProvider
    let location: FakeLocation
    let store: MemoryStore
    let session: TripSession

    init(now: Date = T.t0, location: FakeLocation = FakeLocation(status: .denied), store: MemoryStore = MemoryStore(),
         provider: ScriptedProvider = ScriptedProvider()) {
        clock = TripTestClock(now)
        self.provider = provider
        self.location = location
        self.store = store
        let c = clock
        session = TripSession(provider: provider, now: { c.now }, location: location, store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
    }

    func at(_ d: Date) async { clock.set(d); await session.tick() }
    var phase: LegPhase? { session.current?.phase }
    var text: String? { session.current?.instruction.text() }
}
