import Foundation

// Change 227: from the broker's line statuses and where the user rides, the notices a screen shows, each with its
// display (collapsed or expanded; hidden ones are left out), and the user's own collapse choices, remembered per notice
// until its text changes.

/// A notice a screen shows.
public struct ShownNotice: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// A TfL status of a line on the route.
        case line
        /// The status of the route's lines could not be checked: said (the words are the Chassis's), never read as
        /// "no problems". Headline and detail are empty.
        case unchecked
        /// The board's own words (R150): the departure the rider tapped has changed or gone since they looked. Headline and
        /// detail are empty; the Chassis supplies the words.
        case departureChanged
        /// The board's own words (M0-P1-settings-1): "Your commuter route only" could not tell which rows are on the route, so it
        /// shows more than the route. The headline is the words (`RouteFilter.fallbackNote`).
        case routeFallback
    }

    public let kind: Kind
    /// Stable for the same line and words; a changed text is a new notice (FNV-1a of line, severity and text).
    public let id: String
    public let lineID: String
    public let lineName: String
    /// TfL's status words ("Part Closure", "Special Service").
    public let status: String
    /// The first line: the hazard row's text.
    public let headline: String
    /// The full message; nil when there is nothing beyond the headline (no chevron then).
    public let detail: String?
    /// Collapsed or expanded by the rule (never hidden: hidden notices are left out).
    public let display: NoticeDisplay
    /// K21: the page the upstream message pointed to when that message was only a link (http or https). The headline and
    /// detail are then plain words, never the URL; the Chassis offers the link as its own action.
    public let link: URL?

    func with(display: NoticeDisplay) -> ShownNotice {
        ShownNotice(kind: kind, id: id, lineID: lineID, lineName: lineName, status: status, headline: headline, detail: detail,
                    display: display, link: link)
    }

    public init(kind: Kind = .line, id: String, lineID: String, lineName: String, status: String, headline: String, detail: String?,
                display: NoticeDisplay, link: URL? = nil) {
        self.link = link
        self.kind = kind
        self.id = id
        self.lineID = lineID
        self.lineName = lineName
        self.status = status
        self.headline = headline
        self.detail = detail
        self.display = display
    }
}

public enum ServiceNotices {
    /// One ride on a line: its id, where the user rides it (nil when the stops are unknown) and the delay evidence at
    /// the user's stop (minutes later than timetabled; nil when unknown).
    public struct Ride: Sendable, Equatable {
        public let lineID: String
        public let ride: NoticeRide?
        public let delayMinutesAtStop: Int?
        /// A National Rail train row on a station board (not a trip): a notice for its operator that names no stop
        /// is a warning to open, not a message in front (JB, 17 Oct).
        public let onNationalRailBoard: Bool

        public init(lineID: String, ride: NoticeRide?, delayMinutesAtStop: Int? = nil, onNationalRailBoard: Bool = false) {
            self.lineID = lineID
            self.ride = ride
            self.delayMinutesAtStop = delayMinutesAtStop
            self.onNationalRailBoard = onNationalRailBoard
        }
    }

    /// The rides of a plan's legs, in the order ridden (walks and legs without a line id left out).
    public static func rides(for legs: [JourneyLeg]) -> [Ride] {
        legs.compactMap { leg in
            guard !leg.isWalking, let id = LegCaution.cleanID(leg.lineId) else { return nil }
            let ride = LegCaution.words(leg.fromId).map {
                NoticeRide(boarding: $0, alighting: LegCaution.words(leg.toId), ridden: leg.stopIds ?? [])
            }
            return Ride(lineID: id, ride: ride)
        }
    }

    /// The rides of a trip's legs (the current leg and those after it): TfL's line id, or for National Rail the
    /// operator's name as TfL's line id ("Southeastern" → "southeastern"; the leg's own id is the operator code).
    public static func rides(for legs: [TripPlanLeg]) -> [Ride] {
        legs.compactMap { leg in
            guard leg.mode != .walking, let line = leg.line else { return nil }
            let id = leg.mode == .nationalRail ? slug(line.name) : LegCaution.cleanID(line.id)
            guard let id else { return nil }
            let ride = LegCaution.words(leg.board.id).map { NoticeRide(boarding: $0, alighting: LegCaution.words(leg.alight?.id)) }
            return Ride(lineID: id, ride: ride)
        }
    }

    /// The rides a board offers: each line on it, boarded at the board's stop, onward along the line (no alighting
    /// stop), once each in the order the rows list them, at most 20 lines.
    public static func boardRides(_ rows: [BoardRowWire], stopID: String) -> [Ride] {
        var seen = Set<String>()
        var out: [Ride] = []
        let ride = LegCaution.words(stopID).map { NoticeRide(boarding: $0) }
        for row in rows {
            guard let id = boardLineID(line: row.line, mode: row.mode, operatorName: row.operatorName),
                  seen.insert(id).inserted else { continue }
            out.append(Ride(lineID: id, ride: ride, onNationalRailBoard: WireMode(wire: row.mode) == .nationalRail))
            if out.count == LegCaution.maxLines { break }
        }
        return out
    }

    /// TfL's line id for a board row: a bus's route ("N89" → "n89"), a named line ("Hammersmith & City" →
    /// "hammersmith-city", "Elizabeth line" → "elizabeth"), a National Rail train's operator ("Great Western Railway"
    /// → "great-western-railway"). nil for a replacement bus or a row with nothing usable. An id TfL doesn't know is
    /// left out of its answer, never read as good.
    public static func boardLineID(line: String, mode: String, operatorName: String?) -> String? {
        switch WireMode(wire: mode) {
        case .replacementBus, .walking: return nil
        case .nationalRail:
            // The train operator Northern is TfL's "northern-rail" ("northern" is the tube line).
            return operatorName.flatMap(slug).flatMap(alias).map { $0 == "northern" ? "northern-rail" : $0 }
        case .elizabethLine: return "elizabeth"
        case .tram: return "tram"
        case .dlr: return "dlr"
        default:
            guard let id = slug(line) else { return nil }
            return alias(id)
        }
    }

    /// TfL's own id where a name slugs to something else (TfL `Line/Mode/national-rail`, 17 Oct 2026); nil for an id
    /// TfL retired ("london-overground", 2024: its lines have their own ids).
    static func alias(_ id: String) -> String? {
        var id = id
        if id.hasSuffix("-line"), id != "island-line" { id.removeLast(5) }
        switch id {
        case "": return nil
        case "london-overground", "overground": return nil
        case "lner": return "london-north-eastern-railway"
        case "west-midlands-railway", "london-northwestern-railway": return "west-midlands-trains"
        default: return id
        }
    }

    /// Words as a TfL line id: lower-cased, "&" dropped, spaces to dashes; nil when not a valid id.
    static func slug(_ name: String) -> String? {
        let words = name.lowercased().replacingOccurrences(of: "&", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "-" })
        return LegCaution.cleanID(words.joined(separator: "-"))
    }

    /// The notices for these rides, given the line-status answer, in the order ridden.
    public static func shown(_ answer: LineStatusAnswer, rides: [Ride]) -> [ShownNotice] {
        let rides = rides.compactMap { r in
            LegCaution.cleanID(r.lineID).map {
                Ride(lineID: $0, ride: r.ride, delayMinutesAtStop: r.delayMinutesAtStop, onNationalRailBoard: r.onNationalRailBoard)
            }
        }
        guard !rides.isEmpty else { return [] }
        switch answer {
        case .notAvailable:
            return []
        case .couldNotCheck:
            return [ShownNotice(kind: .unchecked, id: uncheckedID, lineID: "", lineName: "", status: "", headline: "",
                                detail: nil, display: .collapsed)]
        case .statuses(let list):
            var byID: [String: LineStatusWire] = [:]
            for s in list { if let id = LegCaution.cleanID(s.lineId), byID[id] == nil { byID[id] = s } }
            var out: [ShownNotice] = []
            var index: [String: Int] = [:]
            var severities: [Int: Int] = [:]
            for ride in rides {
                guard let s = byID[ride.lineID] else { continue }
                let name = LegCaution.words(s.lineName) ?? ride.lineID
                let routes = (s.routes ?? []).compactMap(\.stops)
                for n in notices(of: s) {
                    var display = NoticeRelevance.display(n, ride: ride.ride, routes: routes, delayMinutesAtStop: ride.delayMinutesAtStop)
                    // JB, 17 Oct: an operator-wide National Rail notice that names no stop, on a board, "deserves only
                    // a warning and the operator can expand into the message if they wish".
                    if ride.onNationalRailBoard, display == .expanded, n.wholeRoute != true,
                       !(n.affectedStops ?? []).contains(where: { LegCaution.words($0) != nil }) {
                        display = .collapsed
                    }
                    let status = LegCaution.words(n.severityDescription) ?? LegCaution.unknownStatus
                    let fallback = "\(name): \(status)"
                    let sent = LegCaution.words(n.text)
                    // K21: a message that is only a link is told in the fallback's words; the link is kept apart.
                    let address = sent.flatMap(linkOnly)
                    let link = address.flatMap(offerable)
                    let text = address == nil ? (sent ?? fallback) : fallback
                    let id = noticeID(lineID: ride.lineID, severity: n.severity, text: sent ?? fallback)
                    // K82A: TfL lists one reason under several severities (Severe and Minor Delays share it): one reason on one
                    // line is one notice. Keyed by the words, spacing ignored, not by the severity the id includes.
                    let wordsKey = ride.lineID + "|" + (sent ?? fallback).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    if let i = index[id] ?? index[wordsKey] {
                        // The same notice on another ride of the line: its most prominent display. The same words under several
                        // severities keep the WORST one (TfL: lower is worse), whatever order they are listed in.
                        let shownDisplay = max(display, out[i].display)
                        if let sev = n.severity, sev < (severities[i] ?? Int.max) {
                            severities[i] = sev
                            index[id] = i
                            out[i] = ShownNotice(id: id, lineID: ride.lineID, lineName: name, status: status, headline: headline(text),
                                                 detail: address == nil && headline(text) != text ? text : nil, display: shownDisplay, link: link)
                        } else if shownDisplay > out[i].display {
                            out[i] = out[i].with(display: shownDisplay)
                        }
                        continue
                    }
                    let head = headline(text)
                    index[id] = out.count
                    index[wordsKey] = out.count
                    if let sev = n.severity { severities[out.count] = sev }
                    out.append(ShownNotice(id: id, lineID: ride.lineID, lineName: name, status: status, headline: head,
                                           detail: address == nil && head != text ? text : nil, display: display, link: link))
                }
            }
            return out.filter { $0.display != .hidden }
        }
    }

    /// The first web address of a message that is nothing but web address(es) (K21): http or https, with a host. Brackets and
    /// sentence punctuation round an address ("<https://x>", "(https://x).") are not part of it. nil when the text has any
    /// other word, so a message with words is never mistaken for a link.
    public static func linkOnly(_ text: String) -> URL? {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        guard !parts.isEmpty else { return nil }
        let urls = parts.map { part -> URL? in
            let t = part.trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]\"',.;\u{201C}\u{201D}\u{2018}\u{2019}\u{2026}"))
            guard let u = URL(string: t), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), !(u.host ?? "").isEmpty else { return nil }
            return u
        }
        guard urls.allSatisfy({ $0 != nil }) else { return nil }
        return urls[0]
    }

    /// The address a notice may offer to open (K21): National Rail's and TfL's own sites only, always over https (an http
    /// address on one of them is offered as its https form). Any other address in an upstream message is never made a tap
    /// target (the notice says it in words alone).
    public static func offerable(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host?.lowercased(),
              ["nationalrail.co.uk", "tfl.gov.uk"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Whether `url` is a National Rail address (its words say "from National Rail").
    public static func isNationalRail(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "nationalrail.co.uk" || host.hasSuffix(".nationalrail.co.uk")
    }

    /// A line's notices: contract 2's list (problems only); from an older broker, or with none listed on a line that
    /// isn't good, the line's own status as one notice that names no place.
    static func notices(of s: LineStatusWire) -> [ServiceNoticeWire] {
        let listed = (s.notices ?? []).filter { n in n.severity.map { !LegCaution.noProblem.contains($0) } ?? true }
        if !listed.isEmpty { return listed }
        guard !LegCaution.isGood(s) else { return [] }
        return [ServiceNoticeWire(severity: s.severity, severityDescription: s.severityDescription, text: s.reason)]
    }

    /// The first line of a message: up to the first line break or sentence end, at most 140 characters.
    public static func headline(_ text: String) -> String {
        var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let br = line.firstIndex(where: \.isNewline) { line = String(line[..<br]).trimmingCharacters(in: .whitespaces) }
        // The first sentence: a full stop after a word of four or more letters (or a number), then a space. "St." and
        // "Rd." are not sentence ends.
        let chars = Array(line)
        var i = 0
        while i < chars.count - 1 {
            if chars[i] == ".", chars[i + 1] == " " {
                var k = i - 1
                while k >= 0, chars[k].isLetter || chars[k].isNumber { k -= 1 }
                let word = chars[(k + 1)..<i]
                if word.count >= 4 || (!word.isEmpty && word.allSatisfy(\.isNumber)) {
                    line = String(chars[...i])
                    break
                }
            }
            i += 1
        }
        guard line.count > maxHeadline else { return line }
        let cut = line.prefix(maxHeadline)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The longest headline, in characters, before "…".
    static let maxHeadline = 140

    /// The id of the "could not check" notice.
    public static let uncheckedID = "service-status-unchecked"

    /// A stable id for a notice: the line id and FNV-1a 64 of line, severity and text, in hex.
    public static func noticeID(lineID: String, severity: Int?, text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in "\(lineID)|\(severity.map(String.init) ?? "")|\(text)".utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        let hex = String(h, radix: 16)
        return lineID + ":" + String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// The user's own collapse and expand choices, per notice id. A notice's id changes with its text, so a changed notice
/// starts again from the rule's display. Bounded: the oldest choices go first.
public struct NoticeDisclosureMemory: Codable, Sendable, Equatable {
    public static let capacity = 100

    var choices: [String: Bool] = [:]
    var order: [String] = []

    public init() {}

    /// Expanded now: the user's choice for this notice, else the rule's display.
    public func isExpanded(_ notice: ShownNotice) -> Bool { choices[notice.id] ?? (notice.display == .expanded) }

    /// The rider's own choice for this notice, nil when they have made none.
    public func choice(for notice: ShownNotice) -> Bool? { choices[notice.id] }

    public mutating func set(_ id: String, expanded: Bool) {
        order.removeAll { $0 == id }
        order.append(id)
        choices[id] = expanded
        while order.count > Self.capacity { choices[order.removeFirst()] = nil }
    }

    /// Decodes saved choices; anything unreadable is no choices (never a crash). Tampered data is made consistent:
    /// each id once, only ids with a choice, the newest `capacity`.
    public static func decode(_ data: Data?) -> NoticeDisclosureMemory {
        guard let data, let raw = try? JSONDecoder().decode(NoticeDisclosureMemory.self, from: data) else { return NoticeDisclosureMemory() }
        var m = NoticeDisclosureMemory()
        for id in raw.order { if let c = raw.choices[id] { m.set(id, expanded: c) } }
        return m
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
}
