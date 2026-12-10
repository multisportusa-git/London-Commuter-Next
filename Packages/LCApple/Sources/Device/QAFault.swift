import Application
// DEBUG only: fault injection is for tests and the `-qaFault` launch mode, never a release build.
#if DEBUG
import Domain
import Foundation

// PR-A3 (plan A6, section 8 "Device": `-qa*` arguments that inject each state): `-qaFault <name>` breaks the trip
// calls one way, on a real phone with live data, so every Murphy row can be seen on the device without waiting for
// TfL or Darwin to misbehave. The same edits drive the TripSession tests through `ReplayTransport`, so a test and a
// QA run see the same broken answer.
//
// Only the trip's own provider is wrapped (AppServices builds it only when Labs `newTrip` is on); the board, search,
// nearby and the legacy client never see a fault.

/// A named fault on the trip calls (`-qaFault <rawValue>`).
public enum QAFault: String, CaseIterable, Sendable {
    /// Darwin drops the estimate: National Rail / Overground / Elizabeth rows say "Delayed" with no estimate, and
    /// calls lose their expected times.
    case dropEtd = "drop-etd"
    /// The soonest departure of each line on a station's arrivals is cancelled (Darwin and TfL say so on the row).
    case cancel
    /// Every live estimate is 6 minutes later.
    case plus6
    /// Every platform moves to another number.
    case platformChange = "platform-change"
    /// Every DLR row is listed twice (DLR rows have no vehicle id: one train must never become two, or merge).
    case duplicateDLR = "duplicate-dlr"
    /// A bus or tube's calls stop half way (a short-working).
    case shortTurn = "short-turn"
    /// A train's calls are cancelled from half way on (a curtailment).
    case curtailment
    /// The broker answers 502 (upstream down).
    case status502 = "502"
    /// No network.
    case offline

    /// The fault named by `-qaFault`, if any.
    public init?(launch: DebugLaunch) {
        guard let raw = launch.string(.qaFault), let fault = QAFault(rawValue: raw.lowercased()) else { return nil }
        self = fault
    }

    /// Which trip call a path is.
    enum Call {
        case arrivals, vehicleCalls, railCalls, other
        init(path: String) {
            if path.hasSuffix("/arrivals") { self = .arrivals }
            else if path.contains("/vehicles/") { self = .vehicleCalls }
            else if path.contains("/rail/services/") { self = .railCalls }
            else { self = .other }
        }
    }

    static let liveKeys = ["expectedAt", "expectedArrival", "expectedDeparture"]

    /// The body as this fault leaves it. A body that is not a JSON array is returned unchanged (a 422 or an error
    /// body is the broker's own answer, not a row list).
    public func apply(to body: Data, path: String) -> Data {
        guard var rows = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else { return body }
        let call = Call(path: path)
        switch (self, call) {
        case (.dropEtd, .arrivals):
            rows = rows.map { r in
                guard Self.isDarwin(r) else { return r }
                var r = r
                r["status"] = "Delayed"
                r["expectedAt"] = r["scheduledAt"] ?? r["expectedAt"]
                return r
            }
        case (.dropEtd, .railCalls):
            rows = rows.map { r in
                guard r["actualArrival"] == nil, r["actualDeparture"] == nil else { return r }
                var r = r
                r.removeValue(forKey: "expectedArrival"); r.removeValue(forKey: "expectedDeparture")
                return r
            }
        case (.cancel, .arrivals):
            var soonest: [String: (Int, Date)] = [:]
            for (i, r) in rows.enumerated() {
                guard let line = r["line"] as? String, let t = Self.date(r["expectedAt"]) else { continue }
                if soonest[line].map({ t < $0.1 }) ?? true { soonest[line] = (i, t) }
            }
            for (i, _) in soonest.values { rows[i]["status"] = "Cancelled" }
        case (.plus6, .arrivals), (.plus6, .vehicleCalls), (.plus6, .railCalls):
            rows = rows.map { r in
                var r = r
                for key in Self.liveKeys { if let t = Self.date(r[key]) { r[key] = Self.iso(t.addingTimeInterval(360)) } }
                if call == .railCalls, r["actualArrival"] == nil, r["actualDeparture"] == nil {
                    if r["expectedArrival"] == nil, let t = Self.date(r["scheduledArrival"]) { r["expectedArrival"] = Self.iso(t.addingTimeInterval(360)) }
                    if r["expectedDeparture"] == nil, let t = Self.date(r["scheduledDeparture"]) { r["expectedDeparture"] = Self.iso(t.addingTimeInterval(360)) }
                }
                return r
            }
        case (.platformChange, .arrivals), (.platformChange, .railCalls):
            rows = rows.map { r in
                guard let p = r["platform"] as? String, let moved = Self.moved(p) else { return r }
                var r = r
                r["platform"] = moved
                return r
            }
        case (.duplicateDLR, .arrivals):
            rows = rows.flatMap { r in (r["mode"] as? String) == WireMode.dlr.rawValue ? [r, r] : [r] }
        case (.shortTurn, .vehicleCalls):
            rows = Array(rows.prefix(max(1, (rows.count + 1) / 2)))
        case (.curtailment, .railCalls):
            let from = rows.count / 2 + rows.count % 2
            for i in rows.indices where i >= max(1, from) { rows[i]["cancelled"] = true }
        default:
            return body
        }
        return (try? JSONSerialization.data(withJSONObject: rows)) ?? body
    }

    static func isDarwin(_ row: [String: Any]) -> Bool {
        if let s = row["serviceId"] as? String, !s.isEmpty { return true }
        let mode = WireMode(wire: row["mode"] as? String ?? "")
        return mode == .nationalRail || mode == .overground || mode == .elizabethLine
    }

    static func date(_ value: Any?) -> Date? { (value as? String).flatMap(DepartureFormatting.date(fromISO8601:)) }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// "1" → "2", "Platform 4" → "Platform 5", "13/14" → "15"; a stop letter or a blank is left alone (no bus stop
    /// moves letter in this fault).
    static func moved(_ platform: String) -> String? {
        let digits = platform.split(whereSeparator: { !$0.isNumber }).last.flatMap { Int($0) }
        guard let n = digits else { return nil }
        let next = String(n % 20 + 1)
        if platform.lowercased().hasPrefix("platform ") { return "Platform " + next }
        return next
    }
}

/// Wraps the trip provider's transport and breaks its answers one way (`QAFault`).
public final class QAFaultTransport: HTTPTransport {
    private let base: any HTTPTransport
    public let fault: QAFault

    public init(base: any HTTPTransport, fault: QAFault) {
        self.base = base
        self.fault = fault
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        switch fault {
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .status502:
            let url = request.url ?? URL(fileURLWithPath: "/")
            guard let response = HTTPURLResponse(url: url, statusCode: 502, httpVersion: nil, headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            return (Data(), response)
        default:
            let (body, response) = try await base.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return (body, response) }
            return (fault.apply(to: body, path: request.url?.path ?? ""), response)
        }
    }
}
#endif
