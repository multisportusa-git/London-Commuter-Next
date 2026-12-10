import Foundation

// The direction of a Station Board row (CLAUDE.md "the direction label is the rider's sanity check"; audit C1-C3, D11).
//
// The broker sends one `directionLabel` per row (Change 105): `sign`, the word printed on the platform (tube and tram
// only), and `heading`, the 8-point direction it works out from the stop to where the vehicle is going (a bus: from
// the stop to the last stop of its route, found in the line's route sequence, which the broker caches per line and
// direction; failing that, the stop's own compass bearing). The app used to read only the older `direction` and
// `directionEstimate` strings, and TfL leaves a bus's destination id empty, so a bus row had neither: no direction at
// all (Nadine Street, 14 Oct). Here the board row's wire fields become one `DirectionLabel`; nothing is guessed.

/// `directionLabel` on a board row, as the broker sends it. Every member may be null; a member of the wrong type is
/// read as absent (R23).
public struct BoardDirectionLabelWire: Codable, Sendable, Equatable {
    public let sign: String?
    /// "N", "NE" ... "NW".
    public let heading: String?
    /// "destination", "stopBearing" or "alighting".
    public let headingBasis: String?
    public let bearingDeg: Double?

    public init(sign: String? = nil, heading: String? = nil, headingBasis: String? = nil, bearingDeg: Double? = nil) {
        self.sign = sign
        self.heading = heading
        self.headingBasis = headingBasis
        self.bearingDeg = bearingDeg
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sign: c.tolerant(String.self, .sign), heading: c.tolerant(String.self, .heading),
                  headingBasis: c.tolerant(String.self, .headingBasis), bearingDeg: c.tolerant(Double.self, .bearingDeg))
    }
}

/// Official direction words printed on a platform or stop sign. Anything else (TfL's "inbound"/"outbound" trip
/// direction, a placeholder, a word this build does not know) is not a sign word and is never drawn as one.
public enum SignWord: Sendable {
    /// Lower-cased, spaces and hyphens removed, mapped to its compass point (nil for a running direction that is not
    /// a compass point, such as "Inner Rail").
    private static let known: [String: CompassPoint8?] = [
        "northbound": .n, "southbound": .s, "eastbound": .e, "westbound": .w,
        "northeastbound": .ne, "northwestbound": .nw, "southeastbound": .se, "southwestbound": .sw,
        "innerrail": nil, "outerrail": nil, "clockwise": nil, "anticlockwise": nil,
    ]

    private static func normalised(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter }
    }

    /// The sign word as given (trimmed), or nil when it is not an official sign word.
    public static func clean(_ raw: String?) -> String? {
        guard let word = Placeholder.direction(raw), known.keys.contains(normalised(word)) else { return nil }
        return word
    }

    /// The compass point a sign word names ("Eastbound" → E); nil for "Inner Rail", "Clockwise" or a non-sign word.
    public static func compassPoint(_ raw: String?) -> CompassPoint8? {
        guard let word = clean(raw) else { return nil }
        return known[normalised(word)] ?? nil
    }
}

extension CompassPoint8 {
    /// The broker's point ("N", "nw"), any case; nil for anything else (never `.unknown`).
    public init?(wireHeading raw: String?) {
        guard let raw = Placeholder.clean(raw), let p = CompassPoint8(rawValue: raw.lowercased()), p != .unknown else { return nil }
        self = p
    }
}

extension HeadingBasis {
    /// The broker's `headingBasis`: "destination" and "alighting" are worked out between two stops' coordinates.
    init(boardWire raw: String?) {
        switch raw?.lowercased() {
        case "destination", "alighting": self = .endpoints
        case "stopbearing": self = .stopBearing
        case "routegeometry": self = .routeGeometry
        default: self = .unknown
        }
    }
}

extension DirectionLabel {
    /// A board row's direction from its wire fields; nil when there is nothing true to say.
    ///
    /// - The sign word: `directionLabel.sign` when a label is sent, else the older `direction` field; only an
    ///   official sign word.
    /// - The heading: `directionLabel.heading` (8-point), else its `bearingDeg` when it is a real bearing (0-360). Only
    ///   when the broker sends no `directionLabel` at all (a broker older than Change 105) the 4-point
    ///   `directionEstimate` stands in. A heading that only repeats the sign word's own point is marked `.signWord`,
    ///   so it is not drawn twice ("Eastbound", not "Eastbound · heading E").
    public static func board(direction: String?, estimate: String?, label: BoardDirectionLabelWire?) -> DirectionLabel? {
        // With a label, its sign is the sign: the broker leaves DLR, Overground and Elizabeth line rows unsigned on
        // purpose, so the older `direction` (TfL's platformName words) is read only when no label is sent.
        let sign = label.map { SignWord.clean($0.sign) } ?? SignWord.clean(direction)
        var heading: CompassPoint8?
        var basis = HeadingBasis.unknown
        var bearing: Double?
        if let label {
            if let b = label.bearingDeg, b.isFinite, (0...360).contains(b) { bearing = b }
            heading = CompassPoint8(wireHeading: label.heading) ?? bearing.flatMap { CompassPoint8.from(bearing: $0) }
            if heading != nil { basis = HeadingBasis(boardWire: label.headingBasis) }
        } else if let p = SignWord.compassPoint(estimate) {
            heading = p
            basis = .endpoints
        }
        if let heading, heading == SignWord.compassPoint(sign) { basis = .signWord }
        let out = DirectionLabel(sign: sign, heading: heading, basis: basis, bearing: heading == nil ? nil : bearing)
        return out.isEmpty ? nil : out
    }
}

extension BoardRowWire {
    /// The row's direction: sign word and computed heading (see `DirectionLabel.board`).
    public var directionResolved: DirectionLabel? {
        DirectionLabel.board(direction: direction, estimate: directionEstimate, label: directionLabel)
    }

    /// The row's direction as the board shows it, and as the trip opened from the row shows it (R163, Change 179): one
    /// rule for both. Official signage takes precedence (JB, 14 Oct): the sign word as printed, or at a bus stop the
    /// "towards" on its flag (unless it only repeats `destination`, the row's destination as drawn), shown alone; only
    /// with neither, the heading the broker worked out. The heading is kept either way (for tracking), never drawn
    /// beside a sign. nil when there is nothing true to say.
    public func shownDirection(destination: String) -> DirectionLabel? {
        var label = directionResolved ?? DirectionLabel()
        if label.sign == nil, boardingPointKind == .stopLetter, let towards = Placeholder.destination(towards),
           Self.normalised(towards) != Self.normalised(destination) {
            label.flag = towards
        }
        return label.isEmpty ? nil : label
    }

    /// One or two destinations as the board draws them ("Luton & Rainham (Kent)"). A placeholder name ("null") is no
    /// destination (R11).
    public var shownDestination: String {
        let listed = (destinations?.compactMap { Placeholder.destination($0.name) }).flatMap { $0.isEmpty ? nil : $0 }
        // R304: TfL's stand-in ("Check Front of Train", flagged by the broker; matched by its words too for a broker that
        // does not flag) is no place. The row then has no destination to draw (the board says so in words).
        let names = listed ?? (destinationIsStandIn ? [] : [Placeholder.destination(destination)].compactMap { $0 })
        return names.map(StationSearchCleanup.displayName).joined(separator: " & ")
    }

    /// R304: `destination` is TfL's stand-in for "don't know" ("Check Front of Train"), flagged by the broker and matched
    /// by its words for a broker that does not flag.
    public var destinationIsStandIn: Bool {
        destinationIsPlaceholder == true || Self.normalised(destination) == Self.normalised("Check Front of Train")
    }

    static func normalised(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// What the vehicle stops at: a stop letter at a bus stop, a platform elsewhere, a pier's own name.
    public var boardingPointKind: BoardingPointKind { wireMode.boardingPointKind }
}

extension WireMode {
    /// What the place a rider boards this mode at is called: "Stop M" for a bus (and a rail replacement bus) and a tram
    /// (JB, 14 Oct), "Platform 3" for a train, the pier's name for a boat; unknown for anything else.
    public var boardingPointKind: BoardingPointKind {
        switch self {
        case .bus, .replacementBus: .stopLetter
        case .riverBus: .pier
        case .tram: .stopLetter
        case .tube, .dlr, .overground, .elizabethLine, .nationalRail: .platform
        case .walking, .cableCar, .unknown: .unknown
        }
    }
}

extension CompassPoint8 {
    /// A legacy 4-point bound (`CardinalDirection`) as one of the eight compass points.
    public init(_ cardinal: CardinalDirection) {
        switch cardinal {
        case .north: self = .n
        case .east: self = .e
        case .south: self = .s
        case .west: self = .w
        }
    }
}

extension DirectionLabel {
    /// R168 (Change 183): a legacy screen's direction in the Change 124 form, to draw with `TripDirectionText` like the
    /// new screens: TfL's own sign word (an official one only: never "inbound", a placeholder or a guess) alone, else the
    /// 4-point bound the app worked out from the leg's end points. nil when there is nothing true to say.
    public static func legacy(sign raw: String?, workedOut: CardinalDirection?) -> DirectionLabel? {
        if let sign = SignWord.clean(raw) {
            let point = SignWord.compassPoint(sign)
            return DirectionLabel(sign: sign, heading: point, basis: point == nil ? .unknown : .signWord)
        }
        guard let workedOut else { return nil }
        return DirectionLabel(heading: CompassPoint8(workedOut), basis: .endpoints)
    }
}
