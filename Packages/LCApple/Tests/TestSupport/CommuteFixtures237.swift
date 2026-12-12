@testable import Domain
@testable import Application
@testable import Device
import Foundation

// Change 237: fixtures for the new Commute tab, shared by the unit tests (CommuteStoreChange237Tests) and the renders
// (CommuteScreenChange237Tests).

// MARK: Fixtures (a rider by Charlton station who works at Canary Wharf; Thursday 15 Oct 2026, BST)

enum C237 {
    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// London wall clock on 15 Oct 2026 (BST): "08:00" is 07:00Z.
    static func london(_ hhmm: String) -> Date {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return iso.date(from: "2026-10-15T00:00:00Z")!.addingTimeInterval(TimeInterval((p[0] - 1) * 3600 + p[1] * 60))
    }

    static func stamp(_ d: Date) -> String { iso.string(from: d) }

    static let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    static let work = Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: 51.5035, lon: -0.0187)
    static let busStop = Station(id: "490005183E", name: "Charlton Church Lane", lat: 51.4868, lon: 0.0320)
    static let northGreenwich = Station(id: "940GZZLUNGW", name: "North Greenwich", lat: 51.5005, lon: 0.0039)

    static func ride(_ line: String, _ mode: String, _ from: Station, _ to: Station, at board: Date, minutes: Int) -> JourneyLeg {
        JourneyLeg(label: line, color: "#A0A5A9", mode: mode, from: from.name, to: to.name, durationMinutes: minutes,
                   departureTime: stamp(board), arrivalTime: stamp(board.addingTimeInterval(Double(minutes) * 60)),
                   lineId: line.lowercased(), lineName: line, fromId: from.id, toId: to.id,
                   fromLat: from.lat, fromLon: from.lon, toLat: to.lat, toLon: to.lon)
    }

    /// TfL's fastest: the 486 from the stop by Charlton to North Greenwich, then the Jubilee to Canary Wharf.
    static func fastest(now: Date) -> JourneyRoute {
        let board = now.addingTimeInterval(7 * 60)
        let bus = ride("486", "bus", busStop, northGreenwich, at: board, minutes: 12)
        let tube = ride("Jubilee", "tube", northGreenwich, work, at: board.addingTimeInterval(15 * 60), minutes: 4)
        return JourneyRoute(durationMinutes: 19, departureTime: stamp(board), arrivalTime: stamp(board.addingTimeInterval(19 * 60)),
                            legs: [bus, tube], transferNote: "1 change", fare: JourneyFare(totalPence: 280, display: "£2.80"))
    }

    static func departure(_ line: String, to destination: String, at: Date, mode: String = "bus", vehicle: String? = nil) -> Departure {
        var d = Departure(line: line, mode: mode, platform: "", direction: "", destination: destination,
                          expectedAt: stamp(at), scheduledAt: stamp(at), secondsToArrive: 0, operatorName: nil, status: nil)
        d.vehicleId = vehicle
        return d
    }

    static func busBoard(now: Date) -> [Departure] {
        [departure("486", to: "North Greenwich", at: now.addingTimeInterval(15 * 60), vehicle: "LJ15AAB"),
         departure("486", to: "North Greenwich", at: now.addingTimeInterval(7 * 60), vehicle: "LJ15AAA"),
         departure("472", to: "Thamesmead", at: now.addingTimeInterval(9 * 60), vehicle: "LJ15CCC")]
    }
}

/// A provider the test scripts: the planner and the arrivals, each recorded.
final class CommuteFakeProvider: TransitProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var _journeys: [JourneyRequest] = []
    private var _boards: [(id: String, modes: String?)] = []
    private var _journey: @Sendable (JourneyRequest) -> FetchResult<[JourneyRoute]>
    private var _arrivals: @Sendable (String) -> FetchResult<[Departure]>
    /// When set, answers the planner instead of `_journey` and may suspend (Change 237 follow-ups: a planner that hangs).
    private var _journeyAsync: (@Sendable (JourneyRequest) async -> FetchResult<[JourneyRoute]>)?
    /// When set, answers the board instead of `_arrivals` and may suspend (a board call that is in flight when the trip changes).
    private var _arrivalsAsync: (@Sendable (String) async -> FetchResult<[Departure]>)?
    private var _lineStatus: LineStatusAnswer = .notAvailable
    private var _lineAsks: [[String]] = []
    private var _railCalls: @Sendable (String) -> FetchResult<[RailCall]> = { _ in .refused(Reason("unsupported")) }
    private var _railAsks: [String] = []

    init(journey: @escaping @Sendable (JourneyRequest) -> FetchResult<[JourneyRoute]>,
         arrivals: @escaping @Sendable (String) -> FetchResult<[Departure]>) {
        _journey = journey
        _arrivals = arrivals
    }

    var journeys: [JourneyRequest] { lock.withLock { _journeys } }
    var boards: [(id: String, modes: String?)] { lock.withLock { _boards } }
    func setJourney(_ f: @escaping @Sendable (JourneyRequest) -> FetchResult<[JourneyRoute]>) { lock.withLock { _journey = f } }
    func setJourneyAsync(_ f: (@Sendable (JourneyRequest) async -> FetchResult<[JourneyRoute]>)?) { lock.withLock { _journeyAsync = f } }
    func setArrivalsAsync(_ f: (@Sendable (String) async -> FetchResult<[Departure]>)?) { lock.withLock { _arrivalsAsync = f } }
    func setArrivals(_ f: @escaping @Sendable (String) -> FetchResult<[Departure]>) { lock.withLock { _arrivals = f } }
    func setLineStatus(_ a: LineStatusAnswer) { lock.withLock { _lineStatus = a } }
    var lineAsks: [[String]] { lock.withLock { _lineAsks } }
    func lineStatus(_ lineIDs: [String]) async -> LineStatusAnswer { lock.withLock { _lineAsks.append(lineIDs); return _lineStatus } }

    func setRailCalls(_ f: @escaping @Sendable (String) -> FetchResult<[RailCall]>) { lock.withLock { _railCalls = f } }
    var railAsks: [String] { lock.withLock { _railAsks } }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> {
        let f = lock.withLock { _railAsks.append(rid); return _railCalls }
        return f(rid)
    }

    func capabilities() async -> BrokerStatus { .baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func journey(_ request: JourneyRequest) async -> FetchResult<[JourneyRoute]> {
        let (f, g) = lock.withLock { _journeys.append(request); return (_journey, _journeyAsync) }
        if let g { return await g(request) }
        return f(request)
    }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> {
        let (f, g) = lock.withLock { _boards.append((stationID, modes)); return (_arrivals, _arrivalsAsync) }
        if let g { return await g(stationID) }
        return f(stationID)
    }
}

/// A flag a test sets from a `@Sendable` closure.
final class C237Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var isSet: Bool { lock.withLock { v } }
    func set() { lock.withLock { v = true } }
}

final class C237Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ t: Date) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}


extension C237 {
    /// The live morning screen: TfL's fastest planned, the 486 board live, by the clock.
    static func liveScreen(now: Date) -> CommuteScreen {
        let model = CommuteModel()
        let saved = CommuteSaved(home: home, work: work)
        let request = model.screen(CommuteInputs(saved: saved, now: now)).needs.plan!
        var live = CommuteLive()
        live.plan = CommuteAnswer(key: request.key, .fresh(CommutePlanAnswer(routes: [fastest(now: now)]), asOf: now))
        live.board = CommuteAnswer(key: busStop.id, .fresh(LeaveBy.ordered(busBoard(now: now)), asOf: now))
        live.walk = WalkEstimate(seconds: 240, metres: 300, routed: false)
        return model.screen(CommuteInputs(saved: saved, live: live, now: now))
    }

    static func setupScreen(now: Date) -> CommuteScreen {
        CommuteModel().screen(CommuteInputs(saved: CommuteSaved(), now: now))
    }
}
