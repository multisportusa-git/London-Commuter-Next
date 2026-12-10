import Application
import Domain
import Foundation

/// The broker as a `TransitProvider` (S3.1). Every call goes through the
/// cache (coalescing, per-endpoint TTL) and the request counter. Failures
/// are `ProviderError`s, never swallowed.
///
/// The trip calls (`stationArrivals`, `vehicleCalls`, `railCalls`,
/// `lineSequence`) ask for contract level 2 (`X-Client-Contract: 2`): the
/// branch-aware line sequence, planner 422. The board, search, nearby and
/// status calls do not, so the Station Board (Labs > New Board) keeps exactly
/// today's rows until it is rebuilt for the contract-2 shapes (one train on
/// several platforms, `alsoLines`, hub bus and rail rows). One board does opt in: a TfL rail-station
/// id (`910G...`, `9100...`), which the broker answers only under contract 2 (it maps the id to its
/// CRS board); without it the answer is an empty list (KJ, P1-C-1). The legacy
/// `BrokerClient` never sends the header either.
public final class BrokerProvider: TransitProvider {
    public let endpoint: BrokerEndpoint
    public let counter: RequestCounter
    private let transport: any HTTPTransport
    let cache: ResponseCache
    private let now: @Sendable () -> Date

    /// Time-to-live per endpoint. A board is shared for a few seconds (the
    /// board, Watch and widgets asking at once make one request); status
    /// changes only on a deploy or when the broker learns a capability.
    public struct TTL: Sendable {
        public var status: Duration = .seconds(600)
        public var board: Duration = .seconds(5)
        /// Trip calls: a vehicle's next stops move every few seconds; a
        /// line's stop list changes only with the timetable.
        public var arrivals: Duration = .seconds(5)
        public var vehicleCalls: Duration = .seconds(10)
        public var railCalls: Duration = .seconds(10)
        public var lineSequence: Duration = .seconds(600)
        /// The broker keeps line status two minutes (Change 196).
        public var lineStatus: Duration = .seconds(120)
        /// Change 237: a plan is asked for once per trip and route; a minute keeps a flip back and forth to one request.
        public var journey: Duration = .seconds(60)
        public init() {}
    }

    private let ttl: TTL
    /// Change 237: the pause before the planner's one retry on a 502-504 (TfL's planner blips; tests pass zero).
    private let retryDelay: Duration

    public init(
        endpoint: BrokerEndpoint, transport: any HTTPTransport = AppTransport.shared,
        ttl: TTL = TTL(), counter: RequestCounter = RequestCounter(started: Date()),
        now: @escaping @Sendable () -> Date = { Date() },
        retryDelay: Duration = .milliseconds(600)
    ) {
        self.endpoint = endpoint
        self.transport = transport
        self.ttl = ttl
        self.counter = counter
        self.now = now
        self.retryDelay = retryDelay
        self.cache = ResponseCache(now: now)
    }

    // MARK: TransitProvider

    /// R241: seconds the broker's clock is ahead of the phone's, from the latest response's `Date` header (`ClockOffset`).
    public var clockOffset: TimeInterval { offset.value }
    /// R241: the latest readable `Date` header was past `ClockOffset.limit`: no offset is trusted, none is applied.
    public var clockUnknown: Bool { offset.unknown }
    private let offset = OffsetBox()

    public func capabilities() async -> BrokerStatus {
        do {
            return try await cached("status", key: "status", ttl: ttl.status) { [self] in
                let data = try await get(path: "status", query: [], keyed: false)
                return BrokerStatus.from(statusBody: data)
            }.value
        } catch {
            // Unreadable /status: assume what every broker revision serves,
            // never "nothing" (ADR-007 addendum). Not cached, so the next
            // call asks again.
            return BrokerStatus.baseline
        }
    }

    public func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> {
        var query: [URLQueryItem] = []
        if request.kind == .arrivals { query.append(URLQueryItem(name: "board", value: "arrivals")) }
        if let modes = request.modes { query.append(URLQueryItem(name: "modes", value: modes)) }
        let path = "v1/stations/\(request.stationID)/board"
        let items = query
        let requestSource: Source = request.isNationalRail ? .liveNationalRail : .liveTfL
        do {
            let (board, at) = try await cached("board", key: "board:\(request)", ttl: ttl.board) { [self] in
                let data = try await get(path: path, query: items, keyed: true, contract2: request.needsContract2)
                let board: BoardWire
                do {
                    board = try JSONDecoder().decode(BoardWire.self, from: data)
                } catch {
                    throw ProviderError.decoding(Self.describe(error))
                }
                await counter.recordDropped("board", count: board.droppedRows)
                // Rows came and none could be read: an error, never "no departures" (R24).
                if board.rows.isEmpty && board.droppedRows > 0 {
                    throw ProviderError.decoding("all \(board.droppedRows) rows unreadable")
                }
                return board
            }
            // A TfL rail-station id the broker served as its CRS board (contract 2) carries Darwin's rows: National Rail,
            // not TfL (KJ2, review finding 4).
            let source: Source = BoardRequest(stationID: board.servedAs ?? "").isNationalRail ? .liveNationalRail : requestSource
            return Sourced(board, source: source, asOf: at)
        } catch let error as ProviderError {
            throw error
        } catch {
            throw ProviderError.transport(String(describing: error))
        }
    }

    public func searchStations(_ query: String) async throws(ProviderError) -> [Station] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return try await stations(endpoint: "search", key: "search:\(q.lowercased())", path: "v1/stations/search",
                                  query: [URLQueryItem(name: "q", value: q)], ttl: .seconds(300))
    }

    public func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
        try await nearbyStations(lat: lat, lon: lon, radius: nil, types: nil)
    }

    public func nearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws(ProviderError) -> [Station] {
        // R242: the request carries the exact point (the distances come from it and are shown as exact); only the cache key
        // is rounded to ~100 m, so a phone standing still reuses the cached answer.
        let la = (lat * 1000).rounded() / 1000, lo = (lon * 1000).rounded() / 1000
        var query = [URLQueryItem(name: "lat", value: String(lat)), URLQueryItem(name: "lon", value: String(lon))]
        var key = "nearby:\(la),\(lo)"
        // Change 252a: how far and which kinds are part of the ask, so the bus search's answer is never the station
        // search's. Left out when absent or empty (the broker's own default), and the old key is unchanged.
        if let radius, radius > 0 {
            query.append(URLQueryItem(name: "radius", value: String(radius)))
            key += ",r\(radius)"
        }
        if let types, !types.isEmpty {
            query.append(URLQueryItem(name: "types", value: types))
            key += ",t\(Self.keyPart(types))"
        }
        return try await stations(endpoint: "nearby", key: key, path: "v1/stations/nearby", query: query, ttl: .seconds(120))
    }

    private func stations(endpoint name: String, key: String, path: String, query: [URLQueryItem], ttl: Duration) async throws(ProviderError) -> [Station] {
        do {
            return try await cached(name, key: key, ttl: ttl) { [self] in
                let data = try await get(path: path, query: query, keyed: true)
                return try await decodeRows(Station.self, endpoint: name, from: data)
            }.value
        } catch let error as ProviderError {
            throw error
        } catch {
            throw ProviderError.transport(String(describing: error))
        }
    }

    public func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> {
        guard Self.isPathSafe(stationID) else { return .refused(Reason("badRequest", detail: "bad station id")) }
        let query = modes.map { [URLQueryItem(name: "modes", value: $0)] } ?? []
        let partial = PartialArrivals()
        let result = await fetched(
            endpoint: "arrivals", key: "arrivals:\(Self.keyPart(stationID))?\(Self.keyPart(modes ?? ""))", ttl: ttl.arrivals,
            path: "v1/stations/\(stationID)/arrivals", query: query,
            // R208: a hub answer missing a mode this call asked for is not a complete list.
            check: { http throws(ProviderError) in
                let failed = UnavailableModes.parse(http.value(forHTTPHeaderField: UnavailableModes.header))
                let notice = UnavailableModes.notice(UnavailableModes.missing(failed, asked: modes))
                // R316: the stops that failed, when the broker names them: the rows of the others are kept (below).
                partial.begin(notice: notice, namesStops: !UnavailableStops.parse(http.value(forHTTPHeaderField: UnavailableStops.header)).isEmpty)
            }
        ) { [self] data in
            let rows = try await decodeRows(Departure.self, endpoint: "arrivals", from: data)
            // Thrown after decoding so the rows can be kept; a partial answer is never stored as a good one.
            if let notice = partial.notice {
                partial.keep(rows)
                throw ProviderError.partial(notice)
            }
            return rows
        }
        // R316: a stale answer ("partial", with the words) over the stops that answered; with no rows, or no stop named,
        // the refusal or the last good answer stands.
        if case .fresh = result { return result }
        if let notice = partial.notice, let rows = partial.keptRows {
            return .stale(rows, age: .zero, because: ProviderError.partial(notice).reason)
        }
        return result
    }

    public func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> {
        guard Self.isPathSafe(vehicleID) else { return .refused(Reason("badRequest", detail: "bad vehicle id")) }
        // R127 (Change 162): TfL answers "000" (a placeholder train number) with the calls of every "000" train on the
        // line: never asked, never one vehicle's stops.
        guard Placeholder.vehicleID(vehicleID) != nil else { return .refused(Reason("badRequest", detail: "placeholder vehicle id")) }
        return await fetched(
            endpoint: "vehicleCalls", key: "vehicle:\(Self.keyPart(vehicleID))?\(Self.keyPart(line))", ttl: ttl.vehicleCalls,
            path: "v1/vehicles/\(vehicleID)/calls", query: [URLQueryItem(name: "line", value: line)]
        ) { [self] data in try await decodeRows(VehicleCall.self, endpoint: "vehicleCalls", from: data) }
    }

    public func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> {
        guard Self.isPathSafe(rid) else { return .refused(Reason("badRequest", detail: "bad service id")) }
        var query: [URLQueryItem] = []
        if !upcoming.isEmpty { query.append(URLQueryItem(name: "stops", value: upcoming.joined(separator: "|"))) }
        // Stops already left: their actual times come from earlier boards.
        if !passed.isEmpty { query.append(URLQueryItem(name: "passed", value: passed.joined(separator: "|"))) }
        return await fetched(
            endpoint: "railCalls", key: "rail:\(Self.keyPart(rid))?\(upcoming.map(Self.keyPart).joined(separator: ","))&\(passed.map(Self.keyPart).joined(separator: ","))",
            ttl: ttl.railCalls, path: "v1/rail/services/\(rid)/calls", query: query
        ) { [self] data in try await decodeRows(RailCall.self, endpoint: "railCalls", from: data) }
    }

    public func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> {
        guard Self.isPathSafe(lineID) else { return .refused(Reason("badRequest", detail: "bad line id")) }
        var query = [URLQueryItem(name: "station", value: stationID)]
        // The vehicle's destination picks the branch's direction when TfL leaves this stop out of its own list.
        if let towards, !towards.isEmpty { query.append(URLQueryItem(name: "towards", value: towards)) }
        return await fetched(
            endpoint: "lineSequence", key: "sequence:\(Self.keyPart(lineID))?\(Self.keyPart(stationID))&\(Self.keyPart(towards ?? ""))", ttl: ttl.lineSequence,
            path: "v1/lines/\(lineID)/sequence", query: query
        ) { data in
            do {
                return try JSONDecoder().decode(LineSequence.self, from: data)
            } catch {
                throw ProviderError.decoding(Self.describe(error))
            }
        }
    }

    public func lineStatus(_ lineIDs: [String]) async -> LineStatusAnswer {
        let ids = Array(Set(lineIDs.compactMap { LegCaution.cleanLineID($0) })).sorted().prefix(20)
        guard !ids.isEmpty else { return .statuses([]) }
        let joined = ids.joined(separator: ",")
        let result = await fetched(
            endpoint: "lineStatus", key: "lineStatus:\(Self.keyPart(joined))", ttl: ttl.lineStatus,
            path: "v1/lines/status", query: [URLQueryItem(name: "ids", value: joined)]
        ) { [self] data in try await decodeRows(LineStatusWire.self, endpoint: "lineStatus", from: data) }
        return Self.answer(result)
    }

    /// Change 237: journey options (`/v1/journey`, contract 2: a 422 `no_journey` is refused with TfL's reason, times
    /// come as UTC instants). A 502-504 is asked again once inside the attempt; routes are read one by one
    /// (`JourneyRouteWire`): an unreadable one is dropped and counted, and an answer of which none can be read is an
    /// error, never "no journey". A failure falls back on the last good answer with its age (`fetched`).
    public func journey(_ request: JourneyRequest) async -> FetchResult<[JourneyRoute]> {
        guard !request.from.isEmpty, !request.to.isEmpty else { return .refused(Reason("badRequest", detail: "from and to are required")) }
        var query = [URLQueryItem(name: "from", value: request.from), URLQueryItem(name: "to", value: request.to)]
        if let modes = request.modes { query.append(URLQueryItem(name: "modes", value: modes)) }
        if let time = request.time { query.append(URLQueryItem(name: "time", value: time)) }
        if let date = request.date { query.append(URLQueryItem(name: "date", value: date)) }
        let key = "journey:" + [request.from, request.to, request.modes ?? "", request.time ?? "", request.date ?? ""]
            .map(Self.keyPart).joined(separator: "&")
        return await fetched(endpoint: "journey", key: key, ttl: ttl.journey, path: "v1/journey", query: query,
                             retries: 1, timeout: 20) { [self] data in
            try await decodeRows(JourneyRouteWire.self, endpoint: "journey", from: data).map(\.route)
        }
    }

    /// A 502, 503 or 504 from the broker: TfL's planner did not answer this time, and asking again may help.
    static func isRetryable(_ error: ProviderError) -> Bool {
        if case .upstream(let status) = error { return (502...504).contains(status) }
        return false
    }

    /// A line-status fetch as the notice rule takes it: a new answer is statuses; an older broker without the call (404) is nothing claimed; any
    /// other failure with nothing held is "couldn't check", never "no problems".
    static func answer(_ result: FetchResult<[LineStatusWire]>) -> LineStatusAnswer {
        // Review 1 F7 / review 2 R1: only a new answer is statuses. The caller keeps the last good one with the time
        // it really came (`ServiceNoticeFeed`), so an old answer is never passed on as if it had just arrived.
        switch result {
        case .fresh(let v, _): return .statuses(v)
        case .stale, .offline: return .couldNotCheck
        case .refused(let r): return r.code == ProviderError.notFound.reason.code ? .notAvailable : .couldNotCheck
        }
    }

    /// Forget a cached board so the next call fetches (pull to refresh).
    public func invalidate(_ request: BoardRequest) async {
        await cache.invalidate("board:\(request)")
    }

    // MARK: Plumbing

    private func cached<T: Sendable>(
        _ endpointName: String, key: String, ttl: Duration, fetch: @escaping @Sendable () async throws -> T
    ) async throws -> (value: T, at: Date) {
        do {
            let (value, outcome, at) = try await cache.value(for: key, ttl: ttl, fetch: fetch)
            await counter.record(endpointName, outcome)
            await cache.prune(olderThan: .seconds(3600))
            return (value, at)
        } catch let error as ProviderError {
            await counter.recordFailure(endpointName, error, at: now())
            throw error
        } catch {
            let e = ProviderError.transport(String(describing: error))
            await counter.recordFailure(endpointName, e, at: now())
            throw e
        }
    }

    /// A trip call ending in one of the four `FetchResult` states. A failed
    /// fetch falls back on the cache's last good answer, with its age; it is
    /// never turned into an empty list.
    private func fetched<T: Sendable>(
        endpoint name: String, key: String, ttl: Duration, path: String, query: [URLQueryItem],
        retries: Int = 0, timeout: TimeInterval = 15,
        check: (@Sendable (HTTPURLResponse) throws(ProviderError) -> Void)? = nil,
        decode: @escaping @Sendable (Data) async throws -> T
    ) async -> FetchResult<T> {
        do {
            let (value, at) = try await cached(name, key: key, ttl: ttl) { [self] in
                var attempt = 0
                while true {
                    do {
                        let (data, http) = try await response(path: path, query: query, keyed: true, contract2: true, timeout: timeout)
                        try check?(http)
                        return try await decode(data)
                    } catch let failure as ProviderError where attempt < retries && Self.isRetryable(failure) {
                        attempt += 1
                        // Cancelled while waiting: the first failure stands.
                        do { try await Task.sleep(for: retryDelay) } catch { throw failure }
                    }
                }
            }
            return .fresh(value, asOf: at)
        } catch {
            // `cached` only throws `ProviderError`s; anything else is a transport fault.
            let e = error as? ProviderError ?? .transport(String(describing: type(of: error)))
            return await failed(e, key: key, as: T.self)
        }
    }

    private func failed<T: Sendable>(_ error: ProviderError, key: String, as type: T.Type) async -> FetchResult<T> {
        let last = await cache.lastGood(for: key, as: T.self)
        let at = now()
        switch error {
        case .offline:
            // With no older answer there is no "last updated" time to claim (it may have been pruned).
            return .offline(lastGood: last?.value, since: last?.storedAt)
        case .refused, .notFound, .badRequest, .unauthorized:
            // The broker answered "no": an older answer would claim otherwise.
            return .refused(error.reason)
        default:
            // Broker error, timeout, rate limit, an answer this build cannot read.
            guard let last else { return .refused(error.reason) }
            return .stale(last.value, age: .seconds(max(0, at.timeIntervalSince(last.storedAt))), because: error.reason)
        }
    }

    /// Decodes a JSON array row by row: an unreadable row is dropped and counted (R23); a
    /// non-empty array of which no row can be read is an error, not an empty list.
    private func decodeRows<T: Decodable & Sendable>(_ type: T.Type, endpoint name: String, from data: Data) async throws(ProviderError) -> [T] {
        let rows: LossyArray<T>
        do {
            rows = try JSONDecoder().decode(LossyArray<T>.self, from: data)
        } catch {
            throw ProviderError.decoding(Self.describe(error))
        }
        await counter.recordDropped(name, count: rows.dropped)
        if rows.elements.isEmpty && rows.dropped > 0 { throw ProviderError.decoding("all \(rows.dropped) rows unreadable") }
        return rows.elements
    }

    /// One part of a cache key, percent-encoded so a station called
    /// "Elephant & Castle" or "A|B" can never join its neighbours into another key.
    static func keyPart(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? part
    }

    /// An id that is safe to put in a URL path: not empty, and not a way to reach another route.
    static func isPathSafe(_ id: String) -> Bool {
        !id.isEmpty && !id.contains("/") && id != "." && id != ".."
    }

    private func get(path: String, query: [URLQueryItem], keyed: Bool, contract2: Bool = false) async throws(ProviderError) -> Data {
        try await response(path: path, query: query, keyed: keyed, contract2: contract2).data
    }

    /// `get`, with the response's headers.
    private func response(path: String, query: [URLQueryItem], keyed: Bool, contract2: Bool = false,
                          timeout: TimeInterval = 15) async throws(ProviderError) -> (data: Data, http: HTTPURLResponse) {
        var components = URLComponents(url: endpoint.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw ProviderError.transport("bad URL for \(path)") }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        if contract2 {
            request.setValue(String(BrokerContract.clientContractLevel), forHTTPHeaderField: BrokerContract.clientContractHeader)
        }
        if keyed { request.setValue(endpoint.apiKey, forHTTPHeaderField: endpoint.apiKeyHeader) }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError {
            throw Self.map(error)
        } catch {
            // The type only: the error's text can carry the request URL.
            throw ProviderError.transport(String(describing: type(of: error)))
        }
        guard let http = response as? HTTPURLResponse else { throw ProviderError.transport("not an HTTP response") }
        // R241: every answer is a reading of the phone's clock against the broker's; an unreadable one keeps the last.
        let serverDate = ClockOffset.parse(http.value(forHTTPHeaderField: "Date"))
        if let offset = ClockOffset.estimate(serverDate: serverDate, phoneNow: now()) {
            self.offset.set(offset)
        } else if ClockOffset.isPastLimit(serverDate: serverDate, phoneNow: now()) {
            self.offset.setUnknown()
        }
        switch http.statusCode {
        case 200: return (data, http)
        case 400: throw ProviderError.badRequest
        case 401, 403: throw ProviderError.unauthorized
        case 404: throw ProviderError.notFound
        case 422: throw Self.refusal(from: data)
        case 429: throw ProviderError.rateLimited
        case 500...599: throw ProviderError.upstream(status: http.statusCode)
        default: throw ProviderError.http(status: http.statusCode)
        }
    }

    /// A 422 body, `{"error":"no_journey","reason":"..."}` (contract 2).
    static func refusal(from body: Data) -> ProviderError {
        struct Body: Decodable { let error: String?; let reason: String? }
        let parsed = try? JSONDecoder().decode(Body.self, from: body)
        let code = parsed?.error.flatMap { $0.isEmpty ? nil : $0 } ?? "unprocessable"
        return .refused(code: code, detail: parsed?.reason.map { String($0.prefix(200)) })
    }

    static func map(_ error: URLError) -> ProviderError {
        switch error.code {
        // The phone has no network. A broker that cannot be found or
        // reached while the phone is online is the broker's fault, not
        // "Offline".
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return .offline
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return .transport("broker unreachable")
        case .timedOut:
            return .timedOut
        default:
            return .transport("URLError \(error.code.rawValue)")
        }
    }

    /// Names the failing field, so a wire mismatch is diagnosable.
    static func describe(_ error: any Error) -> String {
        guard let d = error as? DecodingError else { return String(describing: error) }
        func path(_ keys: [any CodingKey]) -> String {
            keys.isEmpty ? "root" : keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch d {
        case .keyNotFound(let key, let ctx): return "missing \(key.stringValue) at \(path(ctx.codingPath))"
        case .valueNotFound(_, let ctx), .typeMismatch(_, let ctx), .dataCorrupted(let ctx):
            return "\(ctx.debugDescription) at \(path(ctx.codingPath))"
        @unknown default: return String(describing: d)
        }
    }
}

/// One `stationArrivals` call's partial-answer notes (R316), written by the fetch closures and read after `fetched`.
private final class PartialArrivals: @unchecked Sendable {
    private let lock = NSLock()
    private var _notice: String?
    private var _namesStops = false
    private var _rows: [Departure]?

    /// The notice of the answer in hand (nil when it is whole), and whether the broker named the failed stops.
    func begin(notice: String?, namesStops: Bool) {
        lock.withLock { _notice = notice; _namesStops = namesStops; _rows = nil }
    }
    var notice: String? { lock.withLock { _notice } }
    func keep(_ rows: [Departure]) { lock.withLock { _rows = rows } }
    /// The rows to keep: only when stops were named and some answered.
    var keptRows: [Departure]? { lock.withLock { _namesStops && !(_rows ?? []).isEmpty ? _rows : nil } }
}

/// The latest clock offset (R241), written by any response and read by the feed.
private final class OffsetBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: TimeInterval = 0
    private var _unknown = false
    var value: TimeInterval { lock.withLock { _value } }
    var unknown: Bool { lock.withLock { _unknown } }
    func set(_ v: TimeInterval) { lock.withLock { _value = v; _unknown = false } }
    /// A reading past the limit: the old offset is no longer true either, so none is applied.
    func setUnknown() { lock.withLock { _value = 0; _unknown = true } }
}
