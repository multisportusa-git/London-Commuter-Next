import Foundation

// Cycle 1 trip contract (docs/handover/briefs/CYCLE1_CONTRACT.md; trip confidence plan sections 2, 3 A1, 5).
// Pure value types: what a trip is (legs, stops, direction labels, run identity). No tracking logic here; PR-A3's
// TripSession fills these in. Every enum decodes an unknown value to `.unknown` (TolerantWireEnum), every type is
// Sendable and Codable, so a snapshot or a Watch relay written by a newer build never fails as a whole.

// MARK: Decoding helpers

extension KeyedDecodingContainer {
    /// An optional field that is dropped (nil) rather than failing the parent when it is unreadable.
    func tolerant<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    /// A list whose unreadable elements are dropped (R23), and that is empty when the key is missing or not a list.
    func lossy<T: Decodable & Sendable>(_ type: T.Type, _ key: Key) -> [T] {
        tolerant(LossyArray<T>.self, key)?.elements ?? []
    }
}

// MARK: Direction label (D4; CLAUDE.md "the direction label is the rider's sanity check")

/// The eight compass points of a computed heading ("heading N").
public enum CompassPoint8: String, TolerantWireEnum, CaseIterable {
    case n, ne, e, se, s, sw, w, nw
    case unknown

    /// The nearest of eight points to a bearing in degrees (0 = north, clockwise). Total: NaN or infinity gives
    /// nil; any finite bearing, negative or above 360, is folded into 0..<360 first.
    public static func from(bearing: Double) -> CompassPoint8? {
        guard bearing.isFinite else { return nil }
        var b = bearing.truncatingRemainder(dividingBy: 360)
        if b < 0 { b += 360 }
        let points: [CompassPoint8] = [.n, .ne, .e, .se, .s, .sw, .w, .nw]
        let index = Int(safe: (b + 22.5) / 45) % 8
        return points[index]
    }
}

/// How a heading was worked out (D4 `basis`).
public enum HeadingBasis: String, TolerantWireEnum, CaseIterable {
    /// From the sign word itself ("Northbound" → N): the heading adds nothing and is not drawn.
    case signWord
    /// From the stop's own bearing (TfL `bearing` on bus stops).
    case stopBearing
    /// From the route geometry ahead of the boarding stop.
    case routeGeometry
    /// From the boarding and destination coordinates (the least informed).
    case endpoints
    case unknown
}

/// The direction a rider checks against ("Platform 3 · Eastbound · *heading N*"). The sign word is drawn in
/// regular type, first; the computed heading in italics; VoiceOver says which is which (copy keys
/// `trip.direction.sign` and `trip.heading`).
public struct DirectionLabel: Codable, Sendable, Hashable {
    /// The word printed on the stop or station sign, as the provider gives it ("Eastbound", "Inner Rail"). Data,
    /// not copy. Stored per call, not per run: the tube's word changes along the line (data spike).
    public var sign: String?
    /// The general direction from the boarding stop to where the vehicle is going.
    public var heading: CompassPoint8?
    public var basis: HeadingBasis
    /// Degrees, when known (for maps and tests; never drawn).
    public var bearing: Double?
    /// The "towards" words on a bus stop's flag ("Woolwich Or Queen Elizabeth Hospital"): official signage (JB, 14 Oct:
    /// "a bus stop flag's 'towards Charlton'"), shown alone in regular type as "towards …" when there is no sign word.
    /// Display only (R163, Change 179): never the `sign` a run is matched on or a line direction is guessed from.
    public var flag: String?

    public init(sign: String? = nil, heading: CompassPoint8? = nil, basis: HeadingBasis = .unknown, bearing: Double? = nil,
                flag: String? = nil) {
        self.sign = Placeholder.direction(sign)
        self.heading = heading
        self.basis = basis
        self.bearing = bearing.flatMap { $0.isFinite ? $0 : nil }
        self.flag = Placeholder.destination(flag)
    }

    /// Whether the italic computed heading is drawn. JB, 14 Oct: "THE OFFICIAL SIGNAGE OR TFL DESCRIPTOR TAKES
    /// PRECEDENT; IF THERE IS NO OFFICIAL SIGNAGE OR TFL DESCRIPTOR, THEN AND ONLY THEN RENDER A CALCULATED CARDINAL
    /// DIRECTION." So: only with no sign word, and only for a known point. The heading is still kept (for tracking).
    public var showsComputedHeading: Bool {
        guard let heading, heading != .unknown else { return false }
        return sign == nil && flag == nil
    }

    /// Nothing to show at all.
    public var isEmpty: Bool { sign == nil && flag == nil && !showsComputedHeading }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sign: c.tolerant(String.self, .sign), heading: c.tolerant(CompassPoint8.self, .heading),
                  basis: c.tolerant(HeadingBasis.self, .basis) ?? .unknown, bearing: c.tolerant(Double.self, .bearing),
                  flag: c.tolerant(String.self, .flag))
    }
}

// MARK: Stops and lines

/// Which side of the road a bus stop is on, relative to where the rider is now (M1, M2: "Stop M across the road").
public enum SideOfRoad: String, TolerantWireEnum, CaseIterable {
    case thisSide, acrossTheRoad
    case unknown
}

/// What the boarding point is called on the street or the station.
public enum BoardingPointKind: String, TolerantWireEnum, CaseIterable {
    case stopLetter, platform, stand, pier
    case unknown
}

/// A stop the rider uses, by its provider id (NaPTAN 490…, 940GZZ…, 910G…, CRS) and name.
public struct StopRef: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    /// "M" (bus stop letter), "3" (platform), "A" (Elizabeth line at Woolwich). Placeholders ("null",
    /// "Platform Unknown", "") are dropped to nil on the way in.
    public var point: String?
    public var pointKind: BoardingPointKind
    public var side: SideOfRoad
    public var latitude: Double?
    public var longitude: Double?

    public init(id: String, name: String, point: String? = nil, pointKind: BoardingPointKind = .unknown,
                side: SideOfRoad = .unknown, latitude: Double? = nil, longitude: Double? = nil) {
        self.id = id
        self.name = name
        self.point = Placeholder.platform(point)
        self.pointKind = pointKind
        self.side = side
        self.latitude = latitude.flatMap { $0.isFinite ? $0 : nil }
        self.longitude = longitude.flatMap { $0.isFinite ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), name: c.tolerant(String.self, .name) ?? "",
                  point: c.tolerant(String.self, .point), pointKind: c.tolerant(BoardingPointKind.self, .pointKind) ?? .unknown,
                  side: c.tolerant(SideOfRoad.self, .side) ?? .unknown,
                  latitude: c.tolerant(Double.self, .latitude), longitude: c.tolerant(Double.self, .longitude))
    }
}

/// A line or route: its id (for the official line colour and glyph) and its official name as text.
public struct LineRef: Codable, Sendable, Hashable {
    /// TfL line id ("jubilee", "486", "dlr", "elizabeth") or the National Rail operator code ("SE").
    public var id: String
    /// "Jubilee", "486", "Southeastern".
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: Run identity (data spike "Run key per mode")

/// What kind of key follows one vehicle along its run.
public enum RunKeyKind: String, TolerantWireEnum, CaseIterable {
    /// Bus: line + registration + direction; stop following at the terminus (the registration carries on).
    case busRegistration
    /// Tube: line + train number, never the number alone (numbers repeat across lines).
    case tubeTrainNumber
    /// Overground, Elizabeth line, National Rail: the Darwin RID (TfL's vehicleId is the RID).
    case darwinRID
    /// Tram: fleet number, reused for the next trip after the terminus.
    case tramFleetNumber
    /// River bus: the trip id (not the boat).
    case riverTripID
    /// DLR (and anything else with no vehicle id): no key; the trip is held on the planned train (A2).
    case held
    case unknown
}

/// One run, as TripSession follows it across polls. `wire` is the broker's runId (D5,
/// "bus:486:YX61DPF:inbound", "tube:jubilee:361", "rail:202610146736991").
///
/// **Identity is `isSameRun(_:)`, never `==`.** Two keys for one run differ while the session learns more (PR-C
/// builds a key from a board row with no terminus; A3 adds it later; a bus row's direction or destination is often
/// empty; one tube train is listed under two lines). `==`/`Hashable` compare every field and are for storage only.
public struct RunKey: Codable, Sendable, Hashable {
    public var kind: RunKeyKind
    public var mode: WireMode
    public var line: String?
    /// Tube: the other lines the same train number is listed under at once (train 403 under H&C and Metropolitan).
    public var alsoLines: [String]
    /// Registration, train number, RID, fleet number or trip id; nil when held.
    public var vehicle: String?
    /// Bus trip direction ("inbound"/"outbound").
    public var direction: String?
    /// Stop id where following must stop (bus and tram terminus), so the next trip is never mistaken for this one.
    /// Never part of identity.
    public var stopFollowingAt: String?
    /// Held runs (DLR): the boarding stop, which with the line identifies the planned train.
    public var boardingStopID: String?

    public init(kind: RunKeyKind, mode: WireMode, line: String? = nil, alsoLines: [String] = [], vehicle: String? = nil,
                direction: String? = nil, stopFollowingAt: String? = nil, boardingStopID: String? = nil) {
        self.kind = kind
        self.mode = mode
        self.line = Placeholder.clean(line)
        self.alsoLines = alsoLines.compactMap { Placeholder.clean($0) }
        // R127: a placeholder ("000") is no vehicle: the key is held, never the same run as another "000".
        self.vehicle = Placeholder.vehicleID(vehicle)
        self.direction = Placeholder.clean(direction)
        self.stopFollowingAt = Placeholder.clean(stopFollowingAt)
        self.boardingStopID = Placeholder.clean(boardingStopID)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.tolerant(RunKeyKind.self, .kind) ?? .unknown, mode: c.tolerant(WireMode.self, .mode) ?? .unknown,
                  line: c.tolerant(String.self, .line), alsoLines: c.lossy(String.self, .alsoLines),
                  vehicle: c.tolerant(String.self, .vehicle), direction: c.tolerant(String.self, .direction),
                  stopFollowingAt: c.tolerant(String.self, .stopFollowingAt), boardingStopID: c.tolerant(String.self, .boardingStopID))
    }

    /// Whether two keys name the same run (see the type's note). Bus: line + registration, and direction only when
    /// both know it. Tube: train number + any line in common (a train under two lines is one run). Darwin RID: the
    /// RID. Tram: fleet number (+ line). River: trip id. Held (DLR): same line + boarding stop. `stopFollowingAt` and
    /// a missing direction never break identity; an unknown kind or a missing vehicle id is never the same run.
    public func isSameRun(_ other: RunKey) -> Bool {
        func eq(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b else { return false }
            return a.caseInsensitiveCompare(b) == .orderedSame
        }
        func lines(_ k: RunKey) -> Set<String> { Set(([k.line].compactMap { $0 } + k.alsoLines).map { $0.lowercased() }) }
        switch (kind, other.kind) {
        case (.busRegistration, .busRegistration):
            guard eq(line, other.line), eq(vehicle, other.vehicle) else { return false }
            if let d = direction, let e = other.direction { return eq(d, e) }
            return true
        case (.tubeTrainNumber, .tubeTrainNumber):
            return eq(vehicle, other.vehicle) && !lines(self).isDisjoint(with: lines(other))
        case (.darwinRID, .darwinRID):
            return eq(vehicle, other.vehicle)
        case (.tramFleetNumber, .tramFleetNumber), (.riverTripID, .riverTripID):
            guard eq(vehicle, other.vehicle) else { return false }
            return line == nil || other.line == nil || eq(line, other.line)
        case (.held, .held):
            return eq(line, other.line) && eq(boardingStopID, other.boardingStopID)
        default:
            return false
        }
    }

    public static func bus(line: String, registration: String, direction: String?, terminus: String?) -> RunKey {
        RunKey(kind: .busRegistration, mode: .bus, line: line, vehicle: registration, direction: direction, stopFollowingAt: terminus)
    }
    public static func tube(line: String, train: String, alsoLines: [String] = []) -> RunKey {
        RunKey(kind: .tubeTrainNumber, mode: .tube, line: line, alsoLines: alsoLines, vehicle: train)
    }
    public static func rail(rid: String, mode: WireMode = .nationalRail, line: String? = nil) -> RunKey {
        RunKey(kind: .darwinRID, mode: mode, line: line, vehicle: rid)
    }
    public static func tram(fleet: String, terminus: String?) -> RunKey {
        RunKey(kind: .tramFleetNumber, mode: .tram, line: "tram", vehicle: fleet, stopFollowingAt: terminus)
    }
    public static func river(line: String, trip: String) -> RunKey {
        RunKey(kind: .riverTripID, mode: .riverBus, line: line, vehicle: trip)
    }
    /// DLR: no vehicle id; held on the planned train until its prediction is gone and it is seen at the next station.
    public static func held(mode: WireMode = .dlr, line: String? = "dlr", boardingStopID: String?) -> RunKey {
        RunKey(kind: .held, mode: mode, line: line, boardingStopID: boardingStopID)
    }

    /// No vehicle to follow: the trip is held on the plan.
    public var isHeld: Bool { kind == .held || vehicle == nil }

    /// The broker's runId (D5). Held runs have none.
    public var wire: String? {
        guard let vehicle else { return nil }
        switch kind {
        case .busRegistration: return ["bus", line ?? "", vehicle, direction ?? ""].joined(separator: ":")
        case .tubeTrainNumber: return ["tube", line ?? "", vehicle].joined(separator: ":")
        case .darwinRID: return "rail:\(vehicle)"
        case .tramFleetNumber: return ["tram", vehicle, stopFollowingAt ?? ""].joined(separator: ":")
        case .riverTripID: return ["river", line ?? "", vehicle].joined(separator: ":")
        case .held, .unknown: return nil
        }
    }
}

// MARK: Legs and the planned trip

/// One leg of a planned trip, by stop ids (A1). Walking legs have `mode == .walking` and no line; a walking leg
/// starts from a stop, never from Home or Work coordinates (no saved place is ever copied into a trip or a snapshot).
public struct TripPlanLeg: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var mode: WireMode
    public var line: LineRef?
    public var board: StopRef
    /// nil: where the rider gets off is not known (legacy "Track" / "I'm on this" start a leg from a board row).
    /// On such a leg A3 never claims `.approaching`, never compares a short-working or "no longer calls at" with an
    /// alighting stop (no `curtailed` / `skipsYourStop`), has no `legArrival`; progress shows the line onward and
    /// lines use `towards` ("On the 486 towards North Greenwich").
    public var alight: StopRef?
    /// Direction from the boarding stop, sign word and computed heading.
    public var direction: DirectionLabel?
    /// The words on the front of the vehicle ("North Greenwich", "Woolwich Arsenal").
    public var towards: String?
    // Change 127: an unreadable time (NaN, ±infinity) is no time, however it is set; it never decides a bound or a
    // connection.
    public var plannedDeparture: Date? { didSet { plannedDeparture = Self.finite(plannedDeparture) } }
    public var plannedArrival: Date? { didSet { plannedArrival = Self.finite(plannedArrival) } }
    /// Walk to the boarding point, in seconds (nil: already there, or unknown).
    public var walkSeconds: Double?
    /// Known when the leg was started from a board row ("I'm on this"); otherwise found by TripSession.
    public var run: RunKey?

    public init(id: String, mode: WireMode, line: LineRef?, board: StopRef, alight: StopRef?, direction: DirectionLabel? = nil,
                towards: String? = nil, plannedDeparture: Date? = nil, plannedArrival: Date? = nil,
                walkSeconds: Double? = nil, run: RunKey? = nil) {
        self.id = id
        self.mode = mode
        self.line = line
        self.board = board
        self.alight = alight
        self.direction = direction
        self.towards = Placeholder.destination(towards)
        self.plannedDeparture = Self.finite(plannedDeparture)
        self.plannedArrival = Self.finite(plannedArrival)
        self.walkSeconds = walkSeconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.run = run
    }

    private static func finite(_ d: Date?) -> Date? { d.flatMap { $0.isFiniteInstant ? $0 : nil } }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), mode: c.tolerant(WireMode.self, .mode) ?? .unknown,
                  line: c.tolerant(LineRef.self, .line), board: try c.decode(StopRef.self, forKey: .board),
                  alight: c.tolerant(StopRef.self, .alight), direction: c.tolerant(DirectionLabel.self, .direction),
                  towards: c.tolerant(String.self, .towards), plannedDeparture: c.tolerant(Date.self, .plannedDeparture),
                  plannedArrival: c.tolerant(Date.self, .plannedArrival), walkSeconds: c.tolerant(Double.self, .walkSeconds),
                  run: c.tolerant(RunKey.self, .run))
    }
}

/// Where a trip came from (PR-C's bridge passes `.legacyTrack` / `.legacyImOnThis`).
public enum TripOrigin: String, TolerantWireEnum, CaseIterable {
    case legacyTrack, legacyImOnThis, savedCommute, manualEntry, planner, newBoard
    case unknown
}

/// The trip the rider is making: legs in order. Strict on its legs (a trip with a leg missing is the wrong trip,
/// so a snapshot that cannot read every leg is discarded, never resumed).
public struct PlannedTrip: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var legs: [TripPlanLeg]
    public var origin: TripOrigin
    public var createdAt: Date
    /// Change 166: the journey context the trip was started in (which trip, which route, where it came from), so the
    /// trip screen and a resumed trip name the same trip as the Commute tab. nil for a trip from a plain station board
    /// or a file written before Change 166 (additive: no version bump; an unreadable one is dropped, not the trip).
    public var context: JourneyContext?

    public init(id: String, legs: [TripPlanLeg], origin: TripOrigin, createdAt: Date, context: JourneyContext? = nil) {
        self.id = id
        self.legs = legs
        self.origin = origin
        self.createdAt = createdAt
        self.context = context
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), legs: try c.decode([TripPlanLeg].self, forKey: .legs),
                  origin: c.tolerant(TripOrigin.self, .origin) ?? .unknown, createdAt: c.tolerant(Date.self, .createdAt) ?? .distantPast,
                  context: c.tolerant(JourneyContext.self, .context))
    }
}

/// What starts a session (PR-C's bridge, later the commute and the planner).
public struct TripStartRequest: Sendable, Hashable {
    public var plan: PlannedTrip
    /// Start already on board (legacy "I'm on this"): the session skips to `.onBoard` on leg 0.
    public var alreadyOnBoard: Bool

    public init(plan: PlannedTrip, alreadyOnBoard: Bool = false) {
        self.plan = plan
        self.alreadyOnBoard = alreadyOnBoard
    }
}
