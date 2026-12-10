import Foundation

// Models matching the broker's normalized response shape
// (see internal/arrivals.Departure and internal/stations.Station
// in the broker — the broker returns a bare JSON array for both
// endpoints, camelCase keys, not a wrapper object).

/// Change 06 (2026-10-09): "cardinal directions for all routes" extends
/// the board's existing official-direction mandate (Departure.direction,
/// 2026-10-06) to planned routes/legs, which have no TfL platform feed
/// to read a direction from. Where there's no official listing, this
/// computes the most logical direction from the leg's own endpoints
/// (great-circle initial bearing, collapsed to the same four compass
/// points the official directions use) and is always marked as an
/// estimate -- never presented as if it were official.
public enum CardinalDirection: String, Sendable {
    case north, south, east, west

    public var label: String {
        switch self {
        case .north: return "Northbound"
        case .south: return "Southbound"
        case .east: return "Eastbound"
        case .west: return "Westbound"
        }
    }

    public var abbreviation: String {
        switch self {
        case .north: return "NB"
        case .south: return "SB"
        case .east: return "EB"
        case .west: return "WB"
        }
    }

    /// Initial great-circle bearing from `from` to `to`, collapsed to
    /// the nearest of the four points the app's official directions
    /// already use (Northbound/Southbound/Eastbound/Westbound) rather
    /// than a finer 8/16-point compass -- matching what `direction`
    /// already expresses when TfL supplies it, so an inferred direction
    /// reads the same way as an official one, just marked as an
    /// estimate by the caller.
    public static func between(_ from: Coordinate, _ to: Coordinate) -> CardinalDirection? {
        guard from.latitude.isFinite, from.longitude.isFinite, to.latitude.isFinite, to.longitude.isFinite,
              from.latitude != to.latitude || from.longitude != to.longitude else { return nil }
        let lat1 = from.latitude * .pi / 180, lat2 = to.latitude * .pi / 180
        let dLon = (to.longitude - from.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        var bearing = atan2(y, x) * 180 / .pi
        if bearing < 0 { bearing += 360 }
        switch bearing {
        case 45..<135: return .east
        case 135..<225: return .south
        case 225..<315: return .west
        default: return .north
        }
    }
}

public struct Departure: Identifiable, Codable, Sendable {
    public let line: String
    public let mode: String
    public let platform: String
    /// Cardinal/running direction (Northbound, Southbound, Eastbound,
    /// Westbound, Inner Rail, Outer Rail, Clockwise, Anti-Clockwise),
    /// already split out of TfL's platformName by the broker (see
    /// internal/arrivals.splitPlatform). Empty when the broker gave
    /// none — most National Rail platforms, some TfL stations — or for
    /// an older broker that predates this field.
    public let direction: String
    public let destination: String

    /// Live/estimated time (what the board shows by default).
    public let expectedAt: String
    /// Original timetabled time — equal to expectedAt for TfL (no
    /// separate timetable feed there), genuinely earlier than
    /// expectedAt for a delayed National Rail service. Powers the
    /// Planned/Live toggle (Main.dc.html) and the struck-through
    /// planned time next to a live delay.
    public let scheduledAt: String
    public let secondsToArrive: Int

    /// Only ever populated for National Rail departures — `nil` for
    /// TfL, which has no equivalent concepts.
    public let operatorName: String?
    public let status: String?
    /// TfL's own words for where the train is ("Left Abbey Wood",
    /// "At Platform") - nil for National Rail, buses, or an older broker.
    public var currentLocation: String? = nil
    /// TfL's id for this specific bus/train - the key to its predicted
    /// time at every stop ahead (BrokerClient.fetchVehicleCalls).
    public var vehicleId: String? = nil
    /// Darwin RID of a National Rail train (broker 2026-10-07) - the key
    /// to its calling points with actual times (BrokerClient.fetchRailCalls).
    public var serviceId: String? = nil
    /// A tube train's branch from TfL's towards ("Bank", "Charing Cross"; broker R253): the Northern line's two
    /// branches share every destination name. nil when TfL names none, or from an older broker.
    public var via: String? = nil

    enum CodingKeys: String, CodingKey {
        case line, mode, platform, direction, destination, expectedAt, scheduledAt, secondsToArrive, status, currentLocation, vehicleId, serviceId, via
        case operatorName = "operator"
    }

    /// Short initials for `direction` (Northbound -> NB, etc.) — product
    /// request 2026-10-06: every destination shown on a board should
    /// carry its cardinal/running direction, abbreviated when space is
    /// tight. Falls back to `direction` verbatim for anything this
    /// doesn't recognise (future TfL direction strings), and to "" when
    /// `direction` itself is empty (most National Rail platforms).
    public var directionAbbreviation: String {
        switch direction.lowercased() {
        case "northbound": return "NB"
        case "southbound": return "SB"
        case "eastbound": return "EB"
        case "westbound": return "WB"
        case "inner rail": return "IR"
        case "outer rail": return "OR"
        case "clockwise": return "CW"
        case "anti-clockwise": return "ACW"
        case "": return ""
        default: return direction
        }
    }

    /// `destination`, plus a trailing " · <abbreviation>" when a
    /// direction is known. The one place every board style pulls the
    /// destination+direction string from, so the abbreviation rules
    /// above only need maintaining in one spot.
    public var destinationWithDirection: String {
        let name = StationSearchCleanup.displayName(destination)
        return directionAbbreviation.isEmpty ? name : "\(name) · \(directionAbbreviation)"
    }

    // Identifiable: no stable id in the broker's payload, so derive one
    // from the fields that distinguish one departure from another.
    // R51 (Change 177): two trains are told apart by their vehicle and their direction/platform, never by line and
    // time alone. The legacy boards drop a repeated id (`LeaveBy.rows`, a hub listing one train per child stop) and
    // SwiftUI draws rows by it, so two trains that read the same must not share one. The vehicle ("000" is no vehicle,
    // R127) and the direction are added only when known, so an id without them reads as before.
    public var id: String {
        var id = "\(line)-\(platform)-\(destination)-\(expectedAt)"
        if !direction.isEmpty { id += "-\(direction)" }
        if let vehicle = Placeholder.vehicleID(vehicleId) { id += "-v\(vehicle)" }
        // R256: two National Rail trains can share line, platform, destination and time; the Darwin RID tells them apart.
        if let serviceId, !serviceId.isEmpty { id += "-r\(serviceId)" }
        return id
    }

    /// True when the live time has actually diverged from the
    /// scheduled one — the signal for showing a struck-through planned
    /// time next to the live one (Main.dc.html's row style). Never true
    /// for TfL, which sets scheduledAt == expectedAt.
    /// Seconds until the expected time, computed now rather than taken
    /// from the broker's `secondsToArrive` — which goes stale between
    /// refreshes and, before broker fix 2026-10-04, counted National Rail
    /// down to the timetabled time (a delayed train read "DUE").
    public func liveSecondsToArrive(now: Date) -> Int {
        guard let expected = DepartureFormatting.date(fromISO8601: expectedAt, near: now) else { return secondsToArrive }
        return max(0, Int(expected.timeIntervalSince(now)))
    }

    /// How far the expected time is behind the timetabled one, in
    /// seconds (0 when unknown or early). National Rail times can differ
    /// by seconds only, which the old string comparison showed as a delay
    /// ("17:05" struck through above "17:05").
    public var lateSeconds: Int {
        guard let scheduled = DepartureFormatting.date(fromISO8601: scheduledAt),
              let expected = DepartureFormatting.date(fromISO8601: expectedAt) else { return 0 }
        return max(0, Int(expected.timeIntervalSince(scheduled)))
    }

    /// Late by at least a whole minute.
    public var isDelayed: Bool { lateSeconds >= 60 }

    public init(line: String, mode: String, platform: String, direction: String, destination: String, expectedAt: String, scheduledAt: String, secondsToArrive: Int, operatorName: String?, status: String?, currentLocation: String? = nil, vehicleId: String? = nil, serviceId: String? = nil) {
        self.line = line
        self.mode = mode
        self.platform = platform
        self.direction = direction
        self.destination = destination
        self.expectedAt = expectedAt
        self.scheduledAt = scheduledAt
        self.secondsToArrive = secondsToArrive
        self.operatorName = operatorName
        self.status = status
        self.currentLocation = currentLocation
        self.vehicleId = vehicleId
        self.serviceId = serviceId
    }
}

// Declared in an extension, beside the explicit memberwise init above
// (used by the board views' sample data).
extension Departure {
    // Tolerant decode: `scheduledAt` was added to the broker in commit
    // 6a347e2. Older deployed broker revisions omit it, which made every
    // arrivals response fail with "data couldn't be read because it is
    // missing". Fall back to `expectedAt` — the same rule the broker
    // itself applies for TfL (no separate timetable, so scheduled == live).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        line = try c.decode(String.self, forKey: .line)
        mode = try c.decode(String.self, forKey: .mode)
        // TfL's "null" placeholder is no platform (Change 59); nor is "Platform Unknown", and a direction of
        // "null" or a missing destinationName is a missing value, not a row to drop (R11).
        platform = PlatformFormatting.announced(try c.decodeIfPresent(String.self, forKey: .platform) ?? "")
        direction = Placeholder.direction(try c.decodeIfPresent(String.self, forKey: .direction)) ?? ""
        destination = Placeholder.destination(try c.decodeIfPresent(String.self, forKey: .destination)) ?? ""
        expectedAt = try c.decode(String.self, forKey: .expectedAt)
        scheduledAt = try c.decodeIfPresent(String.self, forKey: .scheduledAt) ?? expectedAt
        secondsToArrive = try c.decode(Int.self, forKey: .secondsToArrive)
        operatorName = Placeholder.clean(try c.decodeIfPresent(String.self, forKey: .operatorName))
        status = Placeholder.clean(try c.decodeIfPresent(String.self, forKey: .status))
        currentLocation = Placeholder.clean(try c.decodeIfPresent(String.self, forKey: .currentLocation))
        vehicleId = Placeholder.vehicleID(try c.decodeIfPresent(String.self, forKey: .vehicleId))
        serviceId = Placeholder.clean(try c.decodeIfPresent(String.self, forKey: .serviceId))
        via = Placeholder.clean(try? c.decodeIfPresent(String.self, forKey: .via))
    }
}

/// A current issue affecting a station/line, from the broker's
/// `/disruptions` endpoint — drives the disruption banner (Main.dc.html).
public struct Disruption: Identifiable, Codable, Sendable {
    public let category: String
    public let description: String

    public var id: String { "\(category)-\(description)" }

    public init(category: String, description: String) {
        self.category = category
        self.description = description
    }
}

/// One leg of a Journey Planner route option, from the broker's
/// `/journey` endpoint.
public struct JourneyLeg: Identifiable, Codable, Sendable {
    public let label: String
    public let color: String
    /// Additive (Apple Maps integration, build 7): "walking", "tube",
    /// "dlr", etc. — nil for a route fetched without `?geometry=1`
    /// (older broker, or a pre-build-7 saved Route's decode). Only
    /// present at all behind the broker's geometry gate, same as
    /// from/to/path/durationMinutes below.
    public var mode: String? = nil
    public var from: String? = nil
    public var to: String? = nil
    /// `[[lat,lon],...]` — broker's `decodeLineString` already dropped
    /// anything malformed server-side, but this is still "whatever the
    /// broker sent", not guaranteed non-empty.
    public var path: [[Double]]? = nil
    public var durationMinutes: Int? = nil
    /// Trip detail (commute-first rebuild, build 10) - all nil against a
    /// broker that predates these fields; every use degrades to the
    /// route-level times and line-only matching.
    public var departureTime: String? = nil
    public var arrivalTime: String? = nil
    public var lineId: String? = nil
    public var lineName: String? = nil
    public var directions: [String]? = nil
    public var stops: [String]? = nil
    /// The id of each entry of `stops`, same order ("" where TfL gave none; broker `planner-stop-ids`). Change 227
    /// places a service notice against the stops ridden. nil from an older broker or a saved route.
    public var stopIds: [String]? = nil
    public var fromId: String? = nil
    /// Alighting stop's NaPTAN id (broker, Change 11); nil from older brokers.
    public var toId: String? = nil
    public var fromLat: Double? = nil
    public var fromLon: Double? = nil
    public var toLat: Double? = nil
    public var toLon: Double? = nil
    /// [lat,lon] per entry of `stops` (broker 2026-10-07); [0,0] where
    /// the broker couldn't locate a stop. nil from an older broker.
    public var stopCoords: [[Double]]? = nil

    // A pre-build-7 saved Route (UserDefaults JSON) has none of the
    // fields above — Codable's default-value decode leaves them nil,
    // which every property here treats the same as "older/undeployed
    // broker, no geometry": no crash, map/chip features just don't show.
    public var id: String { label }

    public var isWalking: Bool { mode == "walking" }

    /// The ride's compass direction from its own boarding and alighting points; nil when coordinates are absent or
    /// zero (older broker). Transit legs without coordinates and walk legs without coordinates both return nil;
    /// walk legs with fromLat/toLat return their direction (J8 walk chip). R168 (Change 183).
    public var inferredDirection: CardinalDirection? {
        guard let a = fromLat, let b = fromLon, let c = toLat, let d = toLon, a != 0, c != 0 else { return nil }
        return CardinalDirection.between(Coordinate(latitude: a, longitude: b),
                                         Coordinate(latitude: c, longitude: d))
    }

    /// Change 351 (J8): the walk leg's destination name — `to` when non-empty, else nil. Never `from`: showing the
    /// origin as a destination would be a wrong answer. Callers fall back to "Walk X min"/"Walk" when nil.
    public var walkDestination: String? {
        if let t = to, !t.isEmpty { return t }
        return nil
    }

    /// The walk leg's endpoint coordinate for the map marker; nil when absent or zero (older broker).
    public var walkMarkerCoordinate: Coordinate? {
        guard let lat = toLat, let lon = toLon, lat != 0, lon != 0 else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }

    /// Change 13 (2026-10-10): `inferredDirection` bracketed like CommuteLeg's ("[EB]"), "" if unknown. Not drawn by
    /// the Commute card any more (R168, Change 183).
    public var directionAbbreviation: String {
        guard let dir = inferredDirection else { return "" }
        return "[" + dir.abbreviation + "]"
    }

    /// Leg endpoints as Coordinate pairs, decoded from
    /// `path`. Empty (not nil) when `path` is nil/empty/malformed, so
    /// callers can unconditionally iterate rather than optional-chain.
    public var coordinates: [Coordinate] {
        (path ?? []).compactMap { pair in
            guard pair.count == 2 else { return nil }
            return Coordinate(latitude: pair[0], longitude: pair[1])
        }
    }

    public init(label: String, color: String, mode: String? = nil, from: String? = nil, to: String? = nil, path: [[Double]]? = nil, durationMinutes: Int? = nil, departureTime: String? = nil, arrivalTime: String? = nil, lineId: String? = nil, lineName: String? = nil, directions: [String]? = nil, stops: [String]? = nil, fromId: String? = nil, toId: String? = nil, fromLat: Double? = nil, fromLon: Double? = nil, toLat: Double? = nil, toLon: Double? = nil, stopCoords: [[Double]]? = nil) {
        self.label = label
        self.color = color
        self.mode = mode
        self.from = from
        self.to = to
        self.path = path
        self.durationMinutes = durationMinutes
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.lineId = lineId
        self.lineName = lineName
        self.directions = directions
        self.stops = stops
        self.fromId = fromId
        self.toId = toId
        self.fromLat = fromLat
        self.fromLon = fromLon
        self.toLat = toLat
        self.toLon = toLon
        self.stopCoords = stopCoords
    }
}

/// One journey option from the broker's `/journey` endpoint (Journey
/// Planner mode of Planner.dc.html).
public struct JourneyRoute: Identifiable, Codable, Sendable {
    public let durationMinutes: Int
    public let departureTime: String
    public let arrivalTime: String
    public let legs: [JourneyLeg]
    public let transferNote: String
    /// Change 11 (2026-10-10): the price, computed by the broker from TfL's
    /// pay-as-you-go fares (which include National Rail inside the PAYG
    /// area). nil when TfL priced nothing, or from an older broker.
    public var fare: JourneyFare? = nil

    public var id: String { "\(departureTime)-\(arrivalTime)-\(durationMinutes)" }

    /// Change 351 (J8): true when transit leg(s) follow the walk at `index`; false when the walk ends the journey.
    /// Used by JourneyView's marks() to assign .change vs .destination to the walk endpoint marker.
    public func walkHasTransitFollowing(at index: Int) -> Bool {
        legs.dropFirst(index + 1).contains { !$0.isWalking }
    }

    public init(durationMinutes: Int, departureTime: String, arrivalTime: String, legs: [JourneyLeg], transferNote: String, fare: JourneyFare? = nil) {
        self.durationMinutes = durationMinutes
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.legs = legs
        self.transferNote = transferNote
        self.fare = fare
    }
}

/// Broker `fare` object (internal/planner/fare.go). Pence throughout.
public struct JourneyFare: Codable, Hashable, Sendable {
    public let totalPence: Int
    public let display: String
    public var chargeLevel: String? = nil
    public var peakPence: Int? = nil
    public var offPeakPence: Int? = nil
    public var zones: String? = nil
    public var payment: String? = nil
    public var source: String? = nil
    /// "exact" or "trips" from `/v1/fare` (a route the app stitched
    /// together leg by leg); nil when the fare came with the journey.
    public var match: String? = nil

    /// "£4.60". Always a computed fare (TfL's own, or the broker's trip
    /// by trip sum with the Hopper), never an estimate, so no "~".
    public var shortText: String { display }

    /// "Peak · zones 1-3", for the line under the price.
    public var detailText: String {
        var parts: [String] = []
        if let chargeLevel, !chargeLevel.isEmpty { parts.append(chargeLevel) }
        if let off = offPeakPence, let peak = peakPence, off != peak, chargeLevel == "Peak" {
            parts.append("off-peak £\(off / 100).\(String(format: "%02d", off % 100))")
        }
        if let zones, !zones.isEmpty { parts.append("zones \(zones)") }
        return parts.joined(separator: " · ")
    }

    public init(totalPence: Int, display: String, chargeLevel: String? = nil, peakPence: Int? = nil, offPeakPence: Int? = nil, zones: String? = nil, payment: String? = nil, source: String? = nil, match: String? = nil) {
        self.totalPence = totalPence
        self.display = display
        self.chargeLevel = chargeLevel
        self.peakPence = peakPence
        self.offPeakPence = offPeakPence
        self.zones = zones
        self.payment = payment
        self.source = source
        self.match = match
    }
}

/// One stop still ahead of a vehicle, with TfL's predicted time there
/// (broker `/v1/vehicles/{id}/calls`).
public struct VehicleCall: Codable, Hashable, Sendable {
    public let stopId: String
    public let stopName: String
    public let expectedAt: String
    /// R185 (L0): TfL's own time for this prediction (contract 2), when the broker sends it; the trip's freshness counts
    /// from it, not from the fetch. nil from an older broker (the fetch time stands, as before).
    public var timestamp: String?

    public init(stopId: String, stopName: String, expectedAt: String, timestamp: String? = nil) {
        self.stopId = stopId
        self.stopName = stopName
        self.expectedAt = expectedAt
        self.timestamp = timestamp
    }
}

/// One calling point of a National Rail train, from the broker's
/// `/v1/rail/services/{rid}/calls` (Darwin via Rail Data Marketplace).
/// `actual*` are filled in once the train has been there.
public struct RailCall: Codable, Hashable, Sendable {
    public let name: String
    public var crs: String? = nil
    public var platform: String? = nil
    public var cancelled: Bool? = nil
    public var scheduledArrival: String? = nil
    public var expectedArrival: String? = nil
    public var actualArrival: String? = nil
    public var scheduledDeparture: String? = nil
    public var expectedDeparture: String? = nil
    public var actualDeparture: String? = nil

    /// When the train actually got here (arrival, else departure for the
    /// first stop), nil until Darwin has recorded it.
    public var actualTime: Date? {
        (actualArrival ?? actualDeparture).flatMap(DepartureFormatting.date(fromISO8601:))
    }

    /// Best live time: actual, then expected, then timetabled.
    public var bestTime: Date? {
        [actualArrival, actualDeparture, expectedArrival, expectedDeparture, scheduledArrival, scheduledDeparture]
            .compactMap { $0 }.lazy.compactMap(DepartureFormatting.date(fromISO8601:)).first
    }

    public init(name: String, crs: String? = nil, platform: String? = nil, cancelled: Bool? = nil, scheduledArrival: String? = nil, expectedArrival: String? = nil, actualArrival: String? = nil, scheduledDeparture: String? = nil, expectedDeparture: String? = nil, actualDeparture: String? = nil) {
        self.name = name
        self.crs = crs
        self.platform = platform
        self.cancelled = cancelled
        self.scheduledArrival = scheduledArrival
        self.expectedArrival = expectedArrival
        self.actualArrival = actualArrival
        self.scheduledDeparture = scheduledDeparture
        self.expectedDeparture = expectedDeparture
        self.actualDeparture = actualDeparture
    }
}

/// One station on a line-timeline, from the broker's
/// `/v1/lines/{lineId}/sequence` endpoint.
public struct LineStation: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Additive (Apple Maps integration, build 7) — nil for an older
    /// broker's response. Not yet used by LineTimelineView (STATUS open
    /// item #5 is a precondition — see apple-maps-implementation-plan
    /// §3.3), carried through now so it's available when that lands.
    public var lat: Double? = nil
    public var lon: Double? = nil
    /// Metres along `LineSequence.path` (Change 17); nil from an older broker.
    public var chainage: Double? = nil

    public init(id: String, name: String, lat: Double? = nil, lon: Double? = nil, chainage: Double? = nil) {
        self.id = id
        self.name = name
        self.lat = lat
        self.lon = lon
        self.chainage = chainage
    }
}

/// The ordered station sequence for the branch a given station sits on
/// (Line Timeline drill-down screen, from tapping a board row's
/// route/destination).
public struct LineSequence: Codable, Sendable {
    public let lineId: String
    public let lineName: String
    public let direction: String
    public let stations: [LineStation]
    /// Index of the requested station within `stations`, or -1 if it
    /// wasn't found on the chosen branch.
    public let stationIndex: Int
    /// The route's road shape as [[lat, lon], ...] in station order
    /// (Change 17); nil from an older broker or when TfL has none.
    public var path: [[Double]]? = nil

    public init(lineId: String, lineName: String, direction: String, stations: [LineStation], stationIndex: Int, path: [[Double]]? = nil) {
        self.lineId = lineId
        self.lineName = lineName
        self.direction = direction
        self.stations = stations
        self.stationIndex = stationIndex
        self.path = path
    }
}

/// A commute: an origin station, optionally paired with a destination
/// (Planner.dc.html's "from"/"to"). The App board (Main.dc.html) is
/// built around this pair; the Literal/Minimal/Widget boards only ever
/// use the origin (they mirror a real single-station bulletin board, not
/// a personalized commute view) — see ContentView's own doc comment.
public struct Route: Codable, Hashable, Sendable {
    public var origin: Station
    public var destination: Station?

    public init(origin: Station, destination: Station? = nil) {
        self.origin = origin
        self.destination = destination
    }
}

public struct Station: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Board modes from the broker's search (e.g. ["tube","dlr"]); nil
    /// for stations not from search, or from a broker that predates it.
    public var modes: [String]? = nil
    /// The official names of the lines that call there ("Bakerloo", "Elizabeth line"), from the app's own station
    /// list (Change 229), so two places of one name read differently; the broker does not send it, nil from it.
    public var lines: [String]? = nil
    /// Additive (Apple Maps integration, build 7) — `var ... = nil` so
    /// a Route saved to UserDefaults before this build still decodes
    /// (see apple-maps-implementation-plan.md §0's Models.swift L152
    /// note: Route persists Station as JSON).
    public var lat: Double? = nil
    public var lon: Double? = nil
    /// Only populated by `/v1/stations/nearby` (haversine from the
    /// query point, computed server-side) — nil for a search result.
    public var distanceM: Int? = nil
    /// Nearby only (broker 2026-10-07): "interchange", "station",
    /// "pier", "bus-station" or "bus-stop" - which map marker to draw.
    public var kind: String? = nil
    /// Bus stops from Nearby/Search (broker Change 96): which side of the
    /// road. The two sides share a name; these tell them apart.
    public var stopLetter: String? = nil
    public var towards: String? = nil
    /// TfL's compass point for the stop ("N", "SE"): the way buses leave.
    public var heading: String? = nil

    /// "Stop M · towards North Greenwich · W", or nil for a stop with
    /// none of these (and every station).
    public var sideLabel: String? {
        // R126: the sign (the flag's "towards") alone; TfL's compass point only when there is no sign, never both.
        let sign = towards.flatMap { $0.isEmpty ? nil : "towards \($0)" }
        let parts = [stopLetter.map { "Stop \($0)" }, sign,
                     sign == nil ? heading.flatMap { $0.isEmpty ? nil : $0 } : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// nil whenever either coordinate is missing (older broker, or a
    /// pre-build-7 saved Route) — callers must handle that case rather
    /// than assuming every Station is mappable.
    public var coordinate: Coordinate? {
        guard let lat, let lon else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }

    /// Rounded-up walk time from `distanceM` at an assumed 80 m/min
    /// walking pace (StationPinView's callout — see
    /// apple-maps-implementation-plan.md §2.5). nil when `distanceM`
    /// is nil (a search result, not a nearby result).
    public var walkMinutes: Int? {
        guard let distanceM else { return nil }
        return Int((Double(distanceM) / 80.0).rounded(.up))
    }

    public init(id: String, name: String, modes: [String]? = nil, lat: Double? = nil, lon: Double? = nil, distanceM: Int? = nil, kind: String? = nil) {
        self.id = id
        self.name = name
        self.modes = modes
        self.lat = lat
        self.lon = lon
        self.distanceM = distanceM
        self.kind = kind
    }
}



extension LineStation {
    public var coordinate: Coordinate? {
        guard let lat, let lon, lat != 0 || lon != 0 else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }
}

/// Same departure and arrival, same legs (CommuteRoutes uses routes as
/// selection and navigation values).
extension JourneyRoute: Hashable {
    public static func == (a: JourneyRoute, b: JourneyRoute) -> Bool { a.id == b.id && a.legs.map(\.label) == b.legs.map(\.label) }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension JourneyRoute {
    /// When the planner has you stepping onto the first train or bus:
    /// that leg's own departure time, or (older broker) the journey start
    /// plus the walk that comes before it.
    public var plannedBoarding: Date? {
        guard let index = legs.firstIndex(where: { !$0.isWalking }) else { return nil }
        if let exact = legs[index].departureTime.flatMap(DepartureFormatting.date(fromISO8601:)) { return exact }
        guard let start = DepartureFormatting.date(fromISO8601: departureTime) else { return nil }
        let walkBefore = legs[..<index].reduce(0) { $0 + ($1.durationMinutes ?? 0) }
        return start.addingTimeInterval(Double(walkBefore) * 60)
    }
}
