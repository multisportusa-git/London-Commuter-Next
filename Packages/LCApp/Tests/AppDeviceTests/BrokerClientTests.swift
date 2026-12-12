@testable import AppDevice
import Application
import Device
import Domain
import Foundation
import Testing

/// Answers every request with one scripted answer and keeps the requests.
final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { _requests } }
    private let answer: @Sendable (URLRequest) throws -> (Data, URLResponse)
    init(_ answer: @escaping @Sendable (URLRequest) throws -> (Data, URLResponse)) { self.answer = answer }
    convenience init(_ status: Int, _ body: String = "", headers: [String: String] = [:]) {
        self.init { (Data(body.utf8), HTTPURLResponse(url: $0.url!, statusCode: status, httpVersion: nil, headerFields: headers)!) }
    }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { _requests.append(request) }
        return try answer(request)
    }
}

/// The app's broker client through its port, over a scripted transport: what it asks, what it makes of the answer, and
/// what each failure is called.
@Suite struct BrokerClientTests {
    private static func query(_ r: URLRequest) -> String { r.url!.path + "?" + (URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.query ?? "") }
    private typealias Ask = @Sendable (any BrokerAPI) async throws -> Void
    private static let asks: [(name: String, ask: Ask)] = [
        ("arrivals", { _ = try await $0.fetchArrivalsReport(for: "X", modes: nil) }),
        ("journey", { _ = try await $0.fetchJourneyRoutes(from: "A", to: "B", modes: nil, priority: nil, time: nil, date: nil) }),
        ("sequence", { _ = try await $0.fetchLineSequence(lineId: "jubilee", stationId: "S", towards: nil) }),
        ("search", { _ = try await $0.searchStations(query: "bank") }),
        ("nearby", { _ = try await $0.fetchNearbyStations(lat: 51.5, lon: -0.1, radius: nil, types: nil) }),
    ]
    /// The error's case and code, as text (`BrokerError` is not Equatable: one case carries an error).
    private static func failure(_ transport: ScriptedTransport, _ ask: Ask) async -> String {
        do { try await ask(BrokerClient(session: transport)); return "none" }
        catch let e as BrokerError {
            if case .decodingError = e { return "decodingError" }
            return "\(e)"
        } catch let e as URLError { return "URLError \(e.code.rawValue)" }
        catch { return "other: \(error)" }
    }

    @Test func everyQuestionCarriesTheKeyTheAgentAndTheTimeLimit() async throws {
        for (name, ask) in Self.asks {
            let t = ScriptedTransport(500)
            _ = await Self.failure(t, ask)
            let r = try #require(t.requests.first, "\(name) asked nothing")
            #expect(t.requests.count == 1, "\(name) asks once, no retry")
            #expect(r.value(forHTTPHeaderField: "X-API-Key") == BrokerConfig.apiKey)
            #expect(r.value(forHTTPHeaderField: "User-Agent") == "LondonCommuter/1.0")
            #expect(r.timeoutInterval == 15, "\(name)")
            #expect(r.httpMethod == "GET")
            #expect(r.url!.absoluteString.hasPrefix(BrokerConfig.baseURL + "/v1/"))
        }
    }

    @Test func everyQuestionNamesItsFailure() async {
        for (name, ask) in Self.asks {
            #expect(await Self.failure(ScriptedTransport(401), ask) == "unauthorized", "\(name)")
            #expect(await Self.failure(ScriptedTransport(503), ask) == "serverError(503)", "\(name)")
            #expect(await Self.failure(ScriptedTransport(418), ask) == "httpError(418)", "\(name)")
            #expect(await Self.failure(ScriptedTransport(200, "{"), ask) == "decodingError", "\(name)")
            #expect(await Self.failure(ScriptedTransport { (Data(), URLResponse(url: $0.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)) }, ask)
                    == "invalidResponse", "\(name)")
            #expect(await Self.failure(ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }, ask) == "URLError -1009", "\(name): the transport's own error")
            let missing = ["arrivals", "nearby"].contains(name) ? "stationNotFound" : "httpError(404)"
            #expect(await Self.failure(ScriptedTransport(404), ask) == missing, "\(name)")
        }
    }

    @Test func arrivalsMapsTheRowsAndSaysWhatIsMissing() async throws {
        let row = #"[{"line":"Jubilee","mode":"tube","platform":"Westbound - Platform 3","direction":"Westbound","destination":"Stanmore","expectedAt":"2026-10-15T07:02:00Z","scheduledAt":"","secondsToArrive":120,"operator":"TfL"}]"#
        let t = ScriptedTransport(200, row, headers: [UnavailableModes.header: "dlr"])
        let report = try await BrokerClient(session: t).fetchArrivalsReport(for: "940GZZLUCYF", modes: "tube,dlr")
        #expect(t.requests.map(Self.query) == ["/v1/stations/940GZZLUCYF/arrivals?modes=tube,dlr"])
        #expect(report.departures.map(\.destination) == ["Stanmore"])
        #expect(report.departures.first?.operatorName == "TfL")
        #expect(report.unavailableNotice == UnavailableModes.notice(["dlr"]))
        #expect(report.unavailableNotice != nil)
        let whole = try await BrokerClient(session: ScriptedTransport(200, "[]")).fetchArrivalsReport(for: "X", modes: nil)
        #expect(whole.departures.isEmpty && whole.unavailableNotice == nil)
    }

    @Test func aJourneyAsksInUTCWithOnlyTheGivenParts() async throws {
        let route = #"[{"durationMinutes":19,"departureTime":"2026-10-15T07:07:00Z","arrivalTime":"2026-10-15T07:26:00Z","transferNote":"1 change","legs":[{"label":"Jubilee","color":"A0A5A9","mode":"tube"}]}]"#
        let t = ScriptedTransport(200, route), client = BrokerClient(session: t)
        let routes = try await client.fetchJourneyRoutes(from: "A", to: "B", modes: "tube", priority: "leasttime", time: "0830", date: "20261015")
        _ = try await client.fetchJourneyRoutes(from: "A", to: "B")
        #expect(t.requests.map(Self.query) == ["/v1/journey?from=A&to=B&modes=tube&priority=leasttime&time=0830&date=20261015", "/v1/journey?from=A&to=B"])
        #expect(t.requests.first?.value(forHTTPHeaderField: BrokerContract.clientTimesHeader) == BrokerContract.clientTimesUTC)
        #expect(routes.map(\.durationMinutes) == [19] && routes.first?.legs.map(\.label) == ["Jubilee"])
    }

    @Test func aFareIsTheAnswerOrNothing() async {
        let ok = ScriptedTransport(200, #"{"totalPence":280,"display":"£2.80"}"#)
        let fare = await BrokerClient(session: ok).fetchFare(from: "A", to: "B", lines: ["Jubilee", "DLR"], rides: "1", time: "0830", date: "20261015")
        #expect(fare?.totalPence == 280)
        #expect(ok.requests.map(Self.query) == ["/v1/fare?from=A&to=B&lines=Jubilee|DLR&rides=1&time=0830&date=20261015"])
        for t in [ScriptedTransport(500), ScriptedTransport(200, "{"), ScriptedTransport { _ in throw URLError(.timedOut) }] {
            #expect(await BrokerClient(session: t).fetchFare(from: "A", to: "B", lines: []) == nil)
            #expect(t.requests.map(Self.query) == ["/v1/fare?from=A&to=B"])
        }
    }

    @Test func aSequenceASearchAndNearbyAskAndMap() async throws {
        let line = ScriptedTransport(200, #"{"lineId":"jubilee","lineName":"Jubilee","direction":"outbound","stationIndex":0,"stations":[{"id":"S","name":"Stratford"}]}"#)
        let sequence = try await BrokerClient(session: line).fetchLineSequence(lineId: "jubilee", stationId: "S", towards: "Stanmore")
        _ = try await BrokerClient(session: line).fetchLineSequence(lineId: "jubilee", stationId: "S", towards: "")
        #expect(sequence.stations.map(\.name) == ["Stratford"])
        #expect(line.requests.map(Self.query) == ["/v1/lines/jubilee/sequence?station=S&towards=Stanmore", "/v1/lines/jubilee/sequence?station=S"])

        let stations = ScriptedTransport(200, #"[{"id":"B","name":"Bank","lat":51.5,"lon":-0.08}]"#), client = BrokerClient(session: stations)
        #expect(try await client.searchStations(query: "  ").isEmpty)
        #expect(stations.requests.isEmpty, "a blank search asks nothing")
        #expect(try await client.searchStations(query: "bank & co").map(\.name) == ["Bank"])
        #expect(try await client.fetchNearbyStations(lat: 51.5, lon: -0.1, radius: 800, types: "rail,bus").map(\.id) == ["B"])
        _ = try await client.fetchNearbyStations(lat: 51.5, lon: -0.1, radius: nil, types: "")
        #expect(stations.requests.map(Self.query) == ["/v1/stations/search?q=bank & co", "/v1/stations/nearby?lat=51.5&lon=-0.1&radius=800&types=rail,bus",
                                                      "/v1/stations/nearby?lat=51.5&lon=-0.1"])
    }
}

@Suite struct BrokerConfigTests {
    @Test func theKeyIsTheEnvironmentsThenTheBuildsThenNone() {
        let built: (String) -> Any? = { $0 == "BrokerAPIKey" ? "from-the-build" : nil }
        #expect(BrokerConfig.key(environment: ["BROKER_API_KEY": "from-the-environment"], info: built) == "from-the-environment")
        #expect(BrokerConfig.key(environment: ["BROKER_API_KEY": ""], info: built) == "from-the-build")
        #expect(BrokerConfig.key(environment: [:], info: { _ in "$(BROKER_API_KEY)" }) == "configure_api_key_here", "a setting the build did not fill is no key")
        #expect(BrokerConfig.key(environment: [:], info: { _ in "" }) == "configure_api_key_here")
        #expect(BrokerConfig.key(environment: [:], info: { _ in nil }) == "configure_api_key_here")
    }
    @Test func aSimulatorDebugRunNeverAsksTheLiveBroker() {
        #expect(BrokerConfig.apiKeyHeaderName == "X-API-Key")
        #expect(URL(string: BrokerConfig.baseURL)?.host() == "127.0.0.1")
    }
}
