import Application
// DEBUG only: replay and fault injection are for tests and the `-replay` / `-qaFault` launch modes, never a release build.
#if DEBUG
import Domain
import Foundation

/// An `HTTPTransport` that answers from recorded broker responses instead of
/// the network (D7, plan A6). Replay tests use it, and so do the DEBUG `-replay`
/// and `-qaFault` launch modes: a recorded morning played back with its
/// times moved to now, with failures injected on demand.
///
/// A request is matched by path and query (the query order does not matter),
/// then by path alone. A request nothing was recorded for answers 404 (and is
/// listed in `unmatched`), so a missing recording is loud, never a silent
/// empty answer.
public final class ReplayTransport: HTTPTransport, @unchecked Sendable {
    /// One recorded response.
    public struct Recording: Sendable {
        /// The request path, e.g. "/v1/stations/CTN/board" (a leading slash is optional).
        public let path: String
        /// The query items it was recorded with; nil matches any query.
        public let query: [String: String]?
        public let status: Int
        public let body: Data
        /// D7: response headers as recorded (`X-Unavailable-Stops`, `X-API-Version`), returned with the answer. A recorded
        /// `Content-Type` replaces the default JSON one.
        public let headers: [String: String]
        /// L2R: seconds after the transport started (app launch, for `-replay`) from which this answer is served; nil is
        /// from the start. A ride's calls recorded over time play back in step with its GPS (`-qaRider`).
        public let at: TimeInterval?

        public init(path: String, query: [String: String]? = nil, status: Int = 200, headers: [String: String] = [:],
                    at: TimeInterval? = nil, body: Data) {
            self.path = path.hasPrefix("/") ? path : "/" + path
            self.query = query
            self.status = status
            self.headers = headers
            self.at = at
            self.body = body
        }

        public init(path: String, query: [String: String]? = nil, status: Int = 200, headers: [String: String] = [:],
                    at: TimeInterval? = nil, json: String) {
            self.init(path: path, query: query, status: status, headers: headers, at: at, body: Data(json.utf8))
        }

        /// A recording whose body is a fixture file.
        public init(path: String, query: [String: String]? = nil, status: Int = 200, fixture: URL) throws {
            self.init(path: path, query: query, status: status, body: try Data(contentsOf: fixture))
        }
    }

    /// A failure to inject.
    public enum Fault: Sendable, Equatable {
        /// The broker answers this status with an empty body (e.g. 502).
        case status(Int)
        /// No network: the request throws `URLError.notConnectedToInternet`.
        case offline
        /// The request throws `URLError.timedOut`.
        case timeout
        /// Every JSON object loses this key (e.g. "expectedAt": Darwin dropping its estimate).
        case dropField(String)
        /// Every JSON object has this key set to null.
        case nullField(String)
        /// The body is cut in half: not JSON any more.
        case truncated
        /// A captive-portal page: 200 with HTML.
        case html
    }

    private struct Injected {
        let pathContains: String?
        let fault: Fault
        var remaining: Int?
    }

    private let lock = NSLock()
    private var recordings: [Recording]
    private var injected: [Injected] = []
    private var _requests: [URLRequest] = []
    private var _unmatched: [String] = []
    /// Seconds added to every timestamp in a replayed body.
    private var shift: TimeInterval
    /// L2R: the clock timed recordings (`Recording.at`) are read against, and when it started.
    private let now: @Sendable () -> Date
    private let startedAt: Date

    /// - Parameter timeOffset: seconds added to every timestamp in the recorded
    ///   bodies, so a morning recorded on 14 Oct replays as "now".
    /// - Parameter now: the clock for timed recordings (`Recording.at` counts from the moment this transport is made).
    public init(_ recordings: [Recording], timeOffset: TimeInterval = 0, now: @escaping @Sendable () -> Date = { Date() }) {
        self.recordings = recordings
        self.shift = timeOffset
        self.now = now
        self.startedAt = now()
    }

    /// Every request made, in order.
    public var requests: [URLRequest] { lock.withLock { _requests } }
    /// Paths (with query) nothing was recorded for.
    public var unmatched: [String] { lock.withLock { _unmatched } }

    /// Move the replayed times (e.g. to keep a recording "live" as a test advances a clock).
    public func setTimeOffset(_ seconds: TimeInterval) { lock.withLock { shift = seconds } }

    /// Add or replace a recording (the later one wins).
    public func record(_ recording: Recording) { lock.withLock { recordings.append(recording) } }

    /// Inject a failure on requests whose path contains `pathContains` (nil: every request),
    /// for the next `times` requests (nil: until `clearFaults`).
    public func inject(_ fault: Fault, on pathContains: String? = nil, times: Int? = nil) {
        lock.withLock { injected.append(Injected(pathContains: pathContains, fault: fault, remaining: times)) }
    }

    public func clearFaults() { lock.withLock { injected = [] } }

    // MARK: HTTPTransport

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url ?? URL(string: "https://replay.invalid")!
        let (recorded, fault, offset) = lock.withLock { () -> (Recording?, Fault?, TimeInterval) in
            _requests.append(request)
            let r = match(url)
            if r == nil { _unmatched.append(url.path + (url.query.map { "?" + $0 } ?? "")) }
            return (r, takeFault(for: url.path), shift)
        }

        var status = recorded?.status ?? 404
        var body = recorded?.body ?? Data(#"{"error":"not_recorded"}"#.utf8)
        if offset != 0, status == 200 { body = Self.shifted(body, by: offset) }

        switch fault {
        case .none: break
        case .offline: throw URLError(.notConnectedToInternet)
        case .timeout: throw URLError(.timedOut)
        case .status(let s): status = s; body = Data()
        case .truncated: body = body.prefix(body.count / 2)
        case .html: status = 200; body = Data("<html><body>Please sign in to the Wi-Fi</body></html>".utf8)
        case .dropField(let key): body = Self.editing(body) { $0.removeValue(forKey: key) }
        case .nullField(let key): body = Self.editing(body) { if $0[key] != nil { $0[key] = NSNull() } }
        }
        var fields = ["Content-Type": "application/json"]
        // D7: a recorded header comes back with the recorded answer; an injected fault's answer is the fault's own.
        if let recorded, fault == nil { fields.merge(recorded.headers) { _, new in new } }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields)!
        return (body, response)
    }

    // Both run under `lock`.
    private func match(_ url: URL) -> Recording? {
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first })
        let onPath = recordings.filter { $0.path == url.path }
        // L2R: of the timed answers, those due by the clock (latest `at` wins; untimed ones count as due from the start,
        // and the later recording wins among equals). Before the first timed answer is due, the earliest one, never a 404.
        let elapsed = now().timeIntervalSince(startedAt)
        let ordered = onPath.enumerated().sorted { ($0.element.at ?? 0, $0.offset) < ($1.element.at ?? 0, $1.offset) }.map(\.element)
        let due = ordered.filter { ($0.at ?? 0) <= (elapsed.isFinite ? max(0, elapsed) : 0) }
        let pool = due.isEmpty ? Array(ordered.prefix { ($0.at ?? 0) == (ordered.first?.at ?? 0) }) : due
        return pool.last { $0.query == query } ?? pool.last { $0.query == nil }
            ?? ordered.first { $0.query == query } ?? ordered.first { $0.query == nil }
    }

    private func takeFault(for path: String) -> Fault? {
        guard let i = injected.firstIndex(where: { $0.pathContains.map(path.contains) ?? true }) else { return nil }
        let fault = injected[i].fault
        if let n = injected[i].remaining {
            if n <= 1 { injected.remove(at: i) } else { injected[i].remaining = n - 1 }
        }
        return fault
    }

    // MARK: Body edits

    /// Apply `edit` to every JSON object in the body; a body that is not JSON is returned unchanged.
    static func editing(_ body: Data, _ edit: (inout [String: Any]) -> Void) -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) else { return body }
        func walk(_ node: Any) -> Any {
            if var object = node as? [String: Any] {
                edit(&object)
                return object.mapValues(walk)
            }
            if let array = node as? [Any] { return array.map(walk) }
            return node
        }
        return (try? JSONSerialization.data(withJSONObject: walk(root), options: [.fragmentsAllowed])) ?? body
    }

    /// Every timestamp in the body ("2026-10-14T08:13:00+01:00", "…Z", or London local with no offset)
    /// moved by `seconds`, in the same form.
    static func shifted(_ body: Data, by seconds: TimeInterval) -> Data {
        guard var text = String(data: body, encoding: .utf8),
              let pattern = try? NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})?"#)
        else { return body }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for m in matches.reversed() {
            guard let range = Range(m.range, in: text) else { continue }
            let stamp = String(text[range])
            if let moved = move(stamp, by: seconds) { text.replaceSubrange(range, with: moved) }
        }
        return Data(text.utf8)
    }

    private static func move(_ stamp: String, by seconds: TimeInterval) -> String? {
        let zoneStart = stamp.index(stamp.startIndex, offsetBy: 19)
        var rest = stamp[zoneStart...]
        var fraction = ""
        if rest.first == "." {
            let digits = rest.dropFirst().prefix { $0.isNumber }
            fraction = "." + digits
            rest = rest.dropFirst(1 + digits.count)
        }
        let zone = String(rest)
        guard let date = DepartureFormatting.date(fromISO8601: stamp) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        switch zone {
        case "Z": f.timeZone = .gmt
        case "": f.timeZone = TimeZone(identifier: "Europe/London")
        default:
            let sign = zone.hasPrefix("-") ? -1 : 1
            let hh = Int(zone.dropFirst().prefix(2)) ?? 0, mm = Int(zone.suffix(2)) ?? 0
            f.timeZone = TimeZone(secondsFromGMT: sign * (hh * 3600 + mm * 60))
        }
        return f.string(from: date.addingTimeInterval(seconds)) + fraction + zone
    }
}

#endif
