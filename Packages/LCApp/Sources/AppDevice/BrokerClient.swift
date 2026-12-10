import Device
import Domain
import Application
import Foundation

/// v4's legacy-screen HTTP client (Device): Application's `BrokerAPI`, built once by the composition root.
public final class BrokerClient: BrokerAPI {

    /// R245: how long any request waits on a dead network before failing (the system's default is 60 s, a spinner for a minute).
    static let requestTimeout: TimeInterval = 15

    /// KG (D1, D6): the app's one transport, so DEBUG `-replay` and `-qaOffline` reach the legacy screens too.
    private let session: any HTTPTransport
    /// Change 196 (R39): the line-status answers this client holds (v4: one shared actor; the app builds one client).
    private let lineStatus = LineStatusMemory()

    public init(session: any HTTPTransport) {
        self.session = session
    }

    /// Fetch live arrivals for a station
    /// - Parameters:
    ///   - stopPointId: TfL stop point ID (e.g., "940GZZLUEUS" for Euston)
    ///   - modes: optional comma list for the broker's `modes` filter
    ///     (Settings' transit-mode toggles — see
    ///     AppSettings.enabledModesQueryParam). nil omits the param
    ///     entirely, matching the broker's own "no filter" default.
    /// - Returns: Array of Departure objects, sorted by soonest first
    public func fetchArrivals(for stopPointId: String, modes: String? = nil) async throws -> [Departure] {
        try await fetchArrivalsReport(for: stopPointId, modes: modes).departures
    }

    /// `fetchArrivals`, with what the broker could not fetch (R208): a hub whose DLR station or National Rail board
    /// failed answers with the rest and names the missing modes in `X-Unavailable-Modes`. `unavailableNotice` is the
    /// line to show ("DLR times unavailable"), nil when nothing is missing.
    /// An unavailable-notice header of an `/arrivals` answer: the broker's, plus under DEBUG what `-qaUnavailable` adds
    /// for this station (V-D2), so the legacy board's notice can be seen on the phone.
    private func arrivalsHeader(_ name: String, _ response: HTTPURLResponse) -> String? {
        let real = response.value(forHTTPHeaderField: name)
        #if DEBUG
        if let qa = QAUnavailable(launch: .current), qa.applies(toPath: response.url?.path ?? "") { return qa.value(name, real: real) }
        #endif
        return real
    }

    public func fetchArrivalsReport(for stopPointId: String, modes: String? = nil) async throws -> (departures: [Departure], unavailableNotice: String?) {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/stations/\(stopPointId)/arrivals")
        if let modes {
            components?.queryItems = [URLQueryItem(name: "modes", value: modes)]
        }
        guard let url = components?.url else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200:
            // The broker returns a bare JSON array of departures, not a
            // wrapper object — see internal/arrivals.Handler.GetArrivals.
            let departures: [Departure]
            do {
                departures = try JSONDecoder().decode([Departure].self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
            let failed = UnavailableModes.parse(arrivalsHeader(UnavailableModes.header, httpResponse))
            // R212: an empty list from a National Rail station is not "no departures" when Darwin has no board or only
            // replacement buses run; the broker says which in X-Board-Unavailable.
            let board = BoardUnavailable.parse(arrivalsHeader(BoardUnavailable.header, httpResponse))
            return (departures, BoardUnavailable.joined(board, UnavailableModes.notice(UnavailableModes.missing(failed, asked: modes))))
        case 401:
            throw BrokerError.unauthorized
        case 404:
            throw BrokerError.stationNotFound
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }

    /// Fetch current disruptions for a station from the broker's
    /// `/disruptions` endpoint. An empty array means no current
    /// disruption - never treated as an error on its own.
    public func fetchDisruptions(for stopPointId: String) async throws -> [Disruption] {
        guard let url = URL(string: "\(BrokerConfig.baseURL)/v1/stations/\(stopPointId)/disruptions") else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode([Disruption].self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
        case 401:
            throw BrokerError.unauthorized
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }

    /// Change 196 (R39): TfL's status for these lines (`/v1/lines/status`). An older broker without the endpoint (404)
    /// is `.notAvailable`: nothing is claimed either way. Any other failure is `.couldNotCheck`, said on the card, never
    /// read as "no problems". Answers are kept for two minutes per set of lines (the broker caches as long).
    public func fetchLineStatus(_ lineIDs: [String]) async -> LineStatusAnswer {
        guard !lineIDs.isEmpty else { return .statuses([]) }
        let key = lineIDs.joined(separator: ",")
        if let held = await lineStatus.answer(for: key, now: Date()) { return held }
        var parts = URLComponents(string: "\(BrokerConfig.baseURL)/v1/lines/status")
        parts?.queryItems = [URLQueryItem(name: "ids", value: key)]
        guard let url = parts?.url else { return .couldNotCheck }
        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        // Change 227: this header asks for each status's affected stops, so a caution for a part of the line the plan
        // doesn't use is left off (`LegCaution.cautions`). Its own header, not the broker's contract level: this client
        // never opts in to that (a test guards it). The endpoint's other fields are unchanged by it.
        request.setValue("1", forHTTPHeaderField: "X-Client-Notices")
        let answer: LineStatusAnswer
        do {
            let (data, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200?:
                if let list = try? JSONDecoder().decode([LineStatusWire].self, from: data) { answer = .statuses(list) }
                else { answer = .couldNotCheck }
            case 404?: answer = .notAvailable
            default: answer = .couldNotCheck
            }
        } catch {
            // A cancelled request (the card went away) is not an answer.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return .couldNotCheck }
            answer = .couldNotCheck
        }
        await lineStatus.keep(answer, for: key, now: Date())
        return answer
    }

    /// Change 11 (2026-10-10): the broker's price for a route the app
    /// stitched together leg by leg (`/v1/fare`). nil on 204 (TfL has no
    /// pay-as-you-go fare, e.g. outside London) or on any failure: a
    /// missing price never blocks the journey itself.
    public func fetchFare(from: String, to: String, lines: [String], rides: String? = nil, time: String? = nil, date: String? = nil) async -> JourneyFare? {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/fare")
        var items = [URLQueryItem(name: "from", value: from), URLQueryItem(name: "to", value: to)]
        if !lines.isEmpty { items.append(URLQueryItem(name: "lines", value: lines.joined(separator: "|"))) }
        if let rides, !rides.isEmpty { items.append(URLQueryItem(name: "rides", value: rides)) }
        if let time { items.append(URLQueryItem(name: "time", value: time)) }
        if let date { items.append(URLQueryItem(name: "date", value: date)) }
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(JourneyFare.self, from: data)
    }

    /// Fetch Journey Planner route options between two stations from the
    /// broker's `/journey` endpoint (Planner.dc.html's "Journey Planner"
    /// mode).
    /// - Parameters:
    ///   - modes: optional comma list for the broker's `modes` filter
    ///     (Settings' transit-mode toggles). nil omits the param.
    ///   - priority: optional trip-priority token (Route Setup's
    ///     priority picker — AppSettings.JourneyPriority's rawValue).
    ///     nil omits the param, so the broker/TfL apply their own
    ///     default ranking ("leasttime").
    public func fetchJourneyRoutes(from: String, to: String, modes: String? = nil, priority: String? = nil, time: String? = nil, date: String? = nil) async throws -> [JourneyRoute] {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/journey")
        var queryItems = [URLQueryItem(name: "from", value: from), URLQueryItem(name: "to", value: to)]
        if let modes {
            queryItems.append(URLQueryItem(name: "modes", value: modes))
        }
        if let priority {
            queryItems.append(URLQueryItem(name: "priority", value: priority))
        }
        // Departing at a set London time ("HHmm", "yyyyMMdd") instead of now.
        if let time { queryItems.append(URLQueryItem(name: "time", value: time)) }
        if let date { queryItems.append(URLQueryItem(name: "date", value: date)) }
        // No longer sends geometry=1 (product audit fix E, 2026-10-06):
        // the broker always includes walking-leg path/mode/from/to/
        // durationMinutes now (internal/planner/handler.go's old
        // build-6-compatibility gate was removed server-side), so this
        // param stopped doing anything the day the broker redeployed.
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        // R251: journey times as UTC instants, so the repeated hour of 25 Oct is never guessed here.
        request.setValue(BrokerContract.clientTimesUTC, forHTTPHeaderField: BrokerContract.clientTimesHeader)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode([JourneyRoute].self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
        case 401:
            throw BrokerError.unauthorized
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }

    /// Fetch the ordered station sequence for the branch of `lineId`
    /// that `stationId` sits on, from the broker's `/v1/lines/{id}/sequence`
    /// endpoint — backs the Line Timeline drill-down screen.
    public func fetchLineSequence(lineId: String, stationId: String, towards: String? = nil) async throws -> LineSequence {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/lines/\(lineId)/sequence")
        components?.queryItems = [URLQueryItem(name: "station", value: stationId)]
        // The vehicle's destination picks the branch's direction when TfL
        // leaves this stop out of its own list (Change 17).
        if let towards, !towards.isEmpty {
            components?.queryItems?.append(URLQueryItem(name: "towards", value: towards))
        }
        guard let url = components?.url else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode(LineSequence.self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
        case 401:
            throw BrokerError.unauthorized
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }

    /// Search for stations by free-text name via the broker (which proxies
    /// TfL's StopPoint search — the app never calls TfL directly).
    /// - Parameter query: free-text station name fragment, e.g. "Ealing"
    /// - Returns: matching stations, as returned by TfL (unsorted)
    /// Predicted time at every stop ahead of one vehicle. Returns nil
    /// (not an error) against a broker that predates the endpoint, so
    /// callers fall back to estimated tracking.
    public func fetchVehicleCalls(vehicleId: String, line: String) async -> [VehicleCall]? {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/vehicles/\(vehicleId)/calls")
        components?.queryItems = [URLQueryItem(name: "line", value: line)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode([VehicleCall].self, from: data)
    }

    /// Calling points of one National Rail train with actual times; nil
    /// on any failure (older broker, upstream error), so the tracker
    /// falls back to its own estimates.
    /// `upcoming`: names of the stops the train has yet to leave, in
    /// order - the broker finds the train on those stations' boards.
    public func fetchRailCalls(serviceId: String, upcoming: [String] = [], passed: [String] = [], timeout: TimeInterval? = nil) async -> [RailCall]? {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/rail/services/\(serviceId)/calls")
        var items: [URLQueryItem] = []
        if !upcoming.isEmpty { items.append(URLQueryItem(name: "stops", value: upcoming.joined(separator: "|"))) }
        // Stops already left: their actual times come from earlier boards.
        if !passed.isEmpty { items.append(URLQueryItem(name: "passed", value: passed.joined(separator: "|"))) }
        if !items.isEmpty { components?.queryItems = items }
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = BrokerClient.requestTimeout
        // R193 review: the Leave-by match asks for calls off its refresh; a slow broker must not hold it.
        if let timeout { request.timeoutInterval = timeout }
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode([RailCall].self, from: data)
    }

    public func searchStations(query: String) async throws -> [Station] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return []
        }
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/stations/search")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components?.url else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        // Change 229 (R382): give up after 15 s, as nearby does (the 60 s default left a spinner for a minute).
        request.timeoutInterval = 15
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode([Station].self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
        case 401:
            throw BrokerError.unauthorized
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }

    /// Fetch stations within `radius` metres of (lat, lon) via the
    /// broker's `/v1/stations/nearby` endpoint (Apple Maps integration,
    /// build 7) — merged TfL + National Rail results, sorted by
    /// distance, each carrying `distanceM`. Same error handling as
    /// `searchStations`; an older broker that predates this endpoint
    /// returns 404, surfaced as `.stationNotFound` (a slight misnomer
    /// here, but it's the existing case that fits "the broker doesn't
    /// have this route" without adding a new BrokerError case for one
    /// call site).
    public func fetchNearbyStations(lat: Double, lon: Double, radius: Int? = nil, types: String? = nil) async throws -> [Station] {
        var components = URLComponents(string: "\(BrokerConfig.baseURL)/v1/stations/nearby")
        var queryItems = [
            URLQueryItem(name: "lat", value: String(lat)),
            URLQueryItem(name: "lon", value: String(lon)),
        ]
        if let radius {
            queryItems.append(URLQueryItem(name: "radius", value: String(radius)))
        }
        // `types` (product audit item K, 2026-10-06): comma list of
        // "rail","underground","bus","national-rail" — Settings'
        // Nearby-map section. Omitted entirely (not an empty string)
        // when nil, so an older broker that's never seen this param,
        // or a request with every toggle off, gets the broker's own
        // documented default rather than an explicit empty-filter 400.
        if let types, !types.isEmpty {
            queryItems.append(URLQueryItem(name: "types", value: types))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw BrokerError.invalidURL
        }

        var request = URLRequest(url: url)
        // Change 97 (F4): give up after 15 s (the 60 s default left the
        // Stations map empty for a minute on a hung TfL search).
        request.timeoutInterval = 15
        request.setValue(BrokerConfig.apiKey, forHTTPHeaderField: BrokerConfig.apiKeyHeaderName)
        request.setValue("LondonCommuter/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BrokerError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200:
            do {
                return try JSONDecoder().decode([Station].self, from: data)
            } catch {
                throw BrokerError.decodingError(error)
            }
        case 401:
            throw BrokerError.unauthorized
        case 404:
            throw BrokerError.stationNotFound
        case 500...599:
            throw BrokerError.serverError(httpResponse.statusCode)
        default:
            throw BrokerError.httpError(httpResponse.statusCode)
        }
    }
}

