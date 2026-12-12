import Foundation

// Change 196 (R39, P1). JB's TO WORK plan took the 380 from Woolwich Dockyard Station, a stop the 380 is not serving:
// TfL lists route 380 "on diversion in both directions until 17:00 on Friday 30 October", and the stop had no arrivals.
// TfL's per-stop disruption feed said nothing; only the line status did. The broker passes TfL's line status on
// (`GET /v1/lines/status?ids=…`, capability `lineStatus`), and a planned ride on a line without a good service carries a
// caution with TfL's own reason: the plan is never shown as clean.

/// TfL's status for one line, as the broker passes it on. Every field but the id is optional on the wire.
public struct LineStatusWire: Codable, Sendable, Equatable {
    public let lineId: String
    public let lineName: String?
    /// TfL's severity: 10 is "Good Service"; lower is worse.
    public let severity: Int?
    public let severityDescription: String?
    public let reason: String?
    public let isGoodService: Bool?
    /// Change 227 (contract 2): each TfL status of the line with the stops it names; nil from an older broker.
    public let notices: [ServiceNoticeWire]?
    /// Change 227 (contract 2): the line's ordered routes, sent when a notice names stops; nil otherwise.
    public let routes: [LineRouteWire]?

    public init(lineId: String, lineName: String? = nil, severity: Int? = nil, severityDescription: String? = nil,
                reason: String? = nil, isGoodService: Bool? = nil, notices: [ServiceNoticeWire]? = nil,
                routes: [LineRouteWire]? = nil) {
        self.lineId = lineId
        self.lineName = lineName
        self.severity = severity
        self.severityDescription = severityDescription
        self.reason = reason
        self.isGoodService = isGoodService
        self.notices = notices
        self.routes = routes
    }

    enum CodingKeys: String, CodingKey {
        case lineId, lineName, severity, severityDescription, reason, isGoodService, notices, routes
    }

    /// Tolerant: an unreadable notice or route is dropped, never the line (Change 227).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lineId = try c.decode(String.self, forKey: .lineId)
        lineName = try? c.decodeIfPresent(String.self, forKey: .lineName)
        severity = try? c.decodeIfPresent(Int.self, forKey: .severity)
        severityDescription = try? c.decodeIfPresent(String.self, forKey: .severityDescription)
        reason = try? c.decodeIfPresent(String.self, forKey: .reason)
        isGoodService = try? c.decodeIfPresent(Bool.self, forKey: .isGoodService)
        notices = (try? c.decodeIfPresent(LossyArray<ServiceNoticeWire>.self, forKey: .notices))?.elements
        routes = (try? c.decodeIfPresent(LossyArray<LineRouteWire>.self, forKey: .routes))?.elements
    }
}

/// The line-status answer for a plan.
public enum LineStatusAnswer: Sendable, Equatable {
    /// The broker answered.
    case statuses([LineStatusWire])
    /// The broker or TfL could not answer (offline, refused, an error): said, never read as "no problems".
    case couldNotCheck
    /// The broker doesn't serve line status (an older broker): nothing is claimed either way.
    case notAvailable
}

/// What the plan says about its lines.
public enum LegCaution: Sendable, Equatable {
    /// A planned ride on a line TfL doesn't report as a good service: its own words.
    case line(name: String, status: String, reason: String?)
    /// The status of the plan's lines could not be checked.
    case couldNotCheck

    /// The lines to ask about for these legs: each ride leg's line id, lower-cased, once each, in the order ridden, at
    /// most 20 (the broker's limit). Walks, legs with no line id and ids the broker would refuse are left out.
    public static func lineIDs(_ legs: [JourneyLeg]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for leg in legs where !leg.isWalking {
            guard let id = Self.cleanID(leg.lineId), seen.insert(id).inserted else { continue }
            out.append(id)
            if out.count == maxLines { break }
        }
        return out
    }

    /// The cautions for a plan's legs, given the answer, in the order ridden.
    public static func cautions(for legs: [JourneyLeg], answer: LineStatusAnswer) -> [LegCaution] {
        let ids = lineIDs(legs)
        guard !ids.isEmpty else { return [] }
        switch answer {
        case .notAvailable: return []
        case .couldNotCheck: return [.couldNotCheck]
        case .statuses(let list):
            var byID: [String: LineStatusWire] = [:]
            for s in list { if let id = cleanID(s.lineId), byID[id] == nil { byID[id] = s } }
            var out: [LegCaution] = []
            var said = Set<String>()
            for leg in legs where !leg.isWalking {
                guard let id = cleanID(leg.lineId), said.insert(id).inserted, let s = byID[id], !isGood(s) else { continue }
                let name = words(s.lineName) ?? words(leg.lineName) ?? words(leg.label) ?? id
                // Change 227 (safety patch): with the stops each status names (contract 2), a caution about a part of
                // the line the plan doesn't ride (past the alighting stop, another branch, the other direction) is
                // left off, and the caution carries the first status that does touch the plan. Behind the boarding
                // stop still shows (no collapsed form here). Without notices: exactly as before.
                if s.notices != nil {
                    let rides = ServiceNotices.rides(for: legs).filter { $0.lineID == id }
                    let routes = (s.routes ?? []).compactMap(\.stops)
                    guard let n = ServiceNotices.notices(of: s).first(where: { n in
                        rides.contains { NoticeRelevance.display(n, ride: $0.ride, routes: routes, delayMinutesAtStop: nil) != .hidden }
                    }) else { continue }
                    out.append(.line(name: name, status: words(n.severityDescription) ?? words(s.severityDescription) ?? unknownStatus,
                                     reason: reasonWords(n.text)))
                    continue
                }
                out.append(.line(name: name, status: words(s.severityDescription) ?? unknownStatus, reason: reasonWords(s.reason)))
            }
            return out
        }
    }

    /// The same as the Commute model's disruptions feed (`CommuteLive.disruptions`): one entry per line without a good
    /// service.
    public static func disruptions(_ statuses: [LineStatusWire]) -> [Disruption] {
        statuses.filter { !isGood($0) }.map { s in
            let name = words(s.lineName) ?? s.lineId
            return Disruption(category: "\(name): \(words(s.severityDescription) ?? unknownStatus)", description: reasonWords(s.reason) ?? "")
        }
    }

    /// The broker's limit on lines per request.
    static let maxLines = 20
    /// What a line with no readable status says: it is not claimed good.
    static let unknownStatus = "Service status unknown"

    /// Good only when TfL says so: `isGoodService`, else a severity that is no problem (10 Good Service, 18 No Issues,
    /// 19 Information; TfL's numbers aren't ordered by badness above 10). Neither: not good.
    static func isGood(_ s: LineStatusWire) -> Bool {
        if let good = s.isGoodService { return good }
        return s.severity.map { noProblem.contains($0) } ?? false
    }

    /// TfL severities that are no problem: 10 Good Service, 18 No Issues, 19 Information.
    static let noProblem: Set<Int> = [10, 18, 19]

    /// A line id the broker accepts, lower-cased; nil otherwise (for the data layer).
    public static func cleanLineID(_ raw: String?) -> String? { cleanID(raw) }

    /// A line id the broker accepts (letters, digits, dashes; at most 32), lower-cased; nil otherwise.
    static func cleanID(_ raw: String?) -> String? {
        guard let id = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !id.isEmpty, id.count <= 32,
              id.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }) else { return nil }
        return id
    }

    /// A reason from the wire for a caution or a disruption: the words, or nil when blank or only a web address (K21: a bare
    /// URL is never printed as a reason).
    static func reasonWords(_ raw: String?) -> String? {
        guard let t = words(raw), ServiceNotices.linkOnly(t) == nil else { return nil }
        return t
    }

    /// Words from the wire, trimmed; nil when blank.
    static func words(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
