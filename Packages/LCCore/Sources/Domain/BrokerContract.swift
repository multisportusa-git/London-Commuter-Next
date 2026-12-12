import Foundation

// The broker's wire contract (S2.3, F5). The broker stamps `X-API-Version`
// on every response and lists what it can serve on `GET /status`
// (`version.go`). Golden fixtures written by the Go tests
// (`internal/golden`) are decoded by `BrokerContractTests`.
//
// Wire values the broker may grow (modes, capabilities, marker kinds) are
// read through `TolerantWireEnum`: a value this build does not know becomes
// `.unknown` instead of failing the whole response.

public enum BrokerContract {
    /// Response header carrying the broker's contract version.
    public static let versionHeader = "X-API-Version"
    /// The contract version this build was written against.
    public static let apiVersion = "1"
    /// Request header a client sends to opt in to contract level 2 (Change 105,
    /// `internal/contract`): planner 422 `no_journey`, hub boards with bus stops
    /// and rail. Only the new layer (`BrokerProvider`) sends it; the legacy
    /// `BrokerClient` never does, so older builds keep today's behaviour.
    public static let clientContractHeader = "X-Client-Contract"
    /// The contract level this build asks for.
    public static let clientContractLevel = 2
    /// Request header with which the planner client asks for journey times as UTC instants (R251,
    /// `internal/contract.TimesHeader`): the broker resolves the repeated hour of 25 Oct from the journey's order and
    /// the time asked for. Contract 2 implies it; the legacy `BrokerClient` sends it alone (it cannot take the rest of
    /// contract 2). A build that sends neither gets TfL's offset-less London strings.
    public static let clientTimesHeader = "X-Client-Times"
    /// The value that asks for UTC times.
    public static let clientTimesUTC = "utc"
}

/// A `String`-backed enum whose decode never fails on an unknown value.
public protocol TolerantWireEnum: RawRepresentable, Codable, Sendable, Hashable where RawValue == String {
    static var unknown: Self { get }
}

extension TolerantWireEnum {
    /// `.unknown` for any value this build does not know (a newer broker).
    public init(wire: String) { self = Self(rawValue: wire) ?? .unknown }

    public init(from decoder: Decoder) throws {
        self.init(wire: try decoder.singleValueContainer().decode(String.self))
    }
}

/// What a provider can serve (ADR-007). A screen slot whose capability is
/// absent is hidden, not drawn empty.
public enum BrokerCapability: String, TolerantWireEnum {
    case arrivals, arrivalsBoard, vehiclePositions, routeGeometry, lineStatus, fares, platforms, callingPoints, coaches, reasons
    /// `GET /v1/stations/{id}/board` (S3.0, ADR-019).
    case board
    /// Change 105 (14 Oct 2026, "data at the source"). Additive: an older app decodes them as `.unknown`.
    /// `directionLabel` objects on rows, line sequences and journey legs.
    case directionLabel = "direction-label"
    /// Journeys planned between stop ids; legs carry `stopIds`, exact bus stops and stop letters.
    case plannerStopIds = "planner-stop-ids"
    /// A planner 404 is `422 {"error":"no_journey","reason":...}`, not a 502.
    case plannerNoJourney = "planner-no-journey"
    /// Hub boards include the bus stops inside the hub's bus stop clusters; rows that end at the station are left out.
    case boardHubBuses = "board-hub-buses"
    /// National Rail rows on a hub's board when the request's `modes` include `rail` (only with a rail key).
    case boardHubRail = "board-hub-rail"
    /// The line sequence is the branch through the station, in the direction of travel.
    case lineSequenceBranch = "line-sequence-branch"
    /// The broker honours the request header `X-Client-Contract: 2`. `planner-no-journey` (422), `board-hub-buses` and
    /// `board-hub-rail` are served only to a client that sent it; any other client gets the older behaviour.
    case clientContract2 = "client-contract-2"
    /// Change 178 (contract 2): the board's `stopStatus`, `servedAs`, `missingModes` and `lines`.
    case boardStopStatus = "board-stop-status"
    /// Change 178 (contract 2): `timeBasis` (live, timetable, placeholder) on board rows and vehicle calls.
    case rowTimeBasis = "row-time-basis"
    /// Change 178 (contract 2): a stop the broker cannot place is `404 {"error":"unknown_stop"}`, not an empty board.
    case unknownStop404 = "unknown-stop-404"
    /// R208 (every client): `/arrivals` names a part that failed in `X-Unavailable-Modes` ("dlr,national-rail").
    case arrivalsUnavailableModes = "arrivals-unavailable-modes"
    /// R253 (every client): a tube row's branch, `via` ("Bank", "Charing Cross"), from TfL's towards.
    case tubeVia = "tube-via"
    case unknown
}

/// `GET /status`.
///
/// Brokers from before S2.3 (every rollback revision: 00031-8tx, 00036-hh7,
/// 00037-c2h) answer `/status` with plain `ok`, which does not decode. Read
/// the body with `BrokerStatus.from(statusBody:)`, never with a bare decode:
/// it falls back to `baseline`, so a broker rollback never hides every slot.
public struct BrokerStatus: Codable, Sendable, Equatable {
    /// What every broker revision in use serves (00031-8tx onward): the
    /// capabilities the first versioned broker (S2.3) lists.
    public static let baselineCapabilities: [BrokerCapability] =
        [.arrivals, .callingPoints, .fares, .platforms, .routeGeometry, .vehiclePositions]

    /// A pre-S2.3 broker: no version header, plain `ok` on `/status`.
    public static let baseline = BrokerStatus(status: "ok", apiVersion: "0", capabilities: baselineCapabilities)

    /// The `/status` body decoded, or `baseline` when it is not JSON (an
    /// older broker).
    public static func from(statusBody data: Data) -> BrokerStatus {
        (try? JSONDecoder().decode(BrokerStatus.self, from: data)) ?? baseline
    }

    public let status: String
    public let apiVersion: String
    public let capabilities: [BrokerCapability]

    public init(status: String, apiVersion: String, capabilities: [BrokerCapability]) {
        self.status = status
        self.apiVersion = apiVersion
        self.capabilities = capabilities
    }

    public func has(_ capability: BrokerCapability) -> Bool { capabilities.contains(capability) }
}

/// The broker's mode strings (`Departure.mode`, `JourneyLeg.mode`,
/// `Station.modes`).
public enum WireMode: String, TolerantWireEnum {
    case tube, dlr, overground, tram, bus, walking
    case elizabethLine = "elizabeth-line"
    case riverBus = "river-bus"
    case nationalRail = "national-rail"
    case cableCar = "cable-car"
    /// A rail replacement bus on a National Rail board (`/board` only).
    case replacementBus = "replacement-bus"
    case unknown
}

/// `Station.kind` from `/v1/stations/nearby`: which map marker to draw.
public enum StationKind: String, TolerantWireEnum {
    case interchange, station, pier
    case busStation = "bus-station"
    case busStop = "bus-stop"
    case unknown
}

// Typed views of the raw strings. The stored fields stay `String` so saved
// routes and older broker responses decode exactly as before.
extension Departure {
    public var wireMode: WireMode { WireMode(wire: mode) }
}

extension JourneyLeg {
    public var wireMode: WireMode? { mode.map(WireMode.init(wire:)) }
}

extension Station {
    public var wireModes: [WireMode]? { modes?.map(WireMode.init(wire:)) }
    public var stationKind: StationKind? { kind.map(StationKind.init(wire:)) }
}
