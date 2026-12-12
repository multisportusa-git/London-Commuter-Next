import Domain
import Foundation

/// Which board of a station: National Rail stations also have arrivals
/// (when the provider has the `arrivalsBoard` capability).
public enum BoardKind: String, Sendable, Hashable, CaseIterable {
    case departures, arrivals
}

/// One board: a station (TfL stop point id or National Rail CRS), its kind,
/// and the transit modes it is filtered to (the broker's `modes` list; nil
/// for every mode).
public struct BoardRequest: Hashable, Sendable, CustomStringConvertible {
    public let stationID: String
    public let kind: BoardKind
    public let modes: String?

    public init(stationID: String, kind: BoardKind = .departures, modes: String? = nil) {
        self.stationID = stationID
        self.kind = kind
        self.modes = modes
    }

    /// A TfL rail-station id (`910GCRLN`, `9100CHARLTN`): the broker answers it only when the client asks for contract 2
    /// (it maps the id to the station's CRS board). Every other board keeps the request it always had.
    public var needsContract2: Bool {
        stationID.hasPrefix("910G") || stationID.hasPrefix("9100")
    }

    public var description: String {
        "\(stationID)/\(kind.rawValue)" + (modes.map { "?modes=\($0)" } ?? "")
    }
}

/// Why a provider call failed. Every failure is one of these, so a screen
/// can say which provider failed and whether the phone is offline
/// (data-honesty rule 3); nothing is swallowed.
public enum ProviderError: Error, Equatable, Sendable {
    /// No network (airplane mode, no signal): show the last good data.
    case offline
    case timedOut
    case unauthorized
    case notFound
    /// The provider says it cannot serve this (400): e.g. an arrivals
    /// board for a TfL stop.
    case badRequest
    case rateLimited
    /// The broker understood the request and refused it (422): `code` is the
    /// broker's own, e.g. "no_journey", `detail` its reason. Not a failure
    /// of the network or the broker: retrying the same request will not help.
    case refused(code: String, detail: String?)
    /// 5xx from the broker (it could not reach TfL or National Rail).
    case upstream(status: Int)
    case http(status: Int)
    case decoding(String)
    case transport(String)
    /// The broker answered, but without a part the caller asked for (R208: `X-Unavailable-Modes` on `/arrivals`).
    /// The words say what is missing ("DLR times unavailable"); the list is never treated as complete.
    case partial(String)

    /// A short machine code for `Reason`.
    public var code: String {
        switch self {
        case .offline: "offline"
        case .timedOut: "timedOut"
        case .unauthorized: "unauthorized"
        case .notFound: "notFound"
        case .badRequest: "badRequest"
        case .rateLimited: "rateLimited"
        case .refused(let code, _): code
        case .upstream: "upstream"
        case .http: "http"
        case .decoding: "decoding"
        case .transport: "transport"
        case .partial: "partial"
        }
    }

    public var reason: Reason {
        switch self {
        case .upstream(let s), .http(let s): Reason(code, detail: "HTTP \(s)")
        case .refused(_, let detail): Reason(code, detail: detail)
        case .decoding(let d), .transport(let d), .partial(let d): Reason(code, detail: d)
        default: Reason(code)
        }
    }
}

/// Everything the app reads about transit, behind its capabilities
/// (ADR-007). The broker is the one provider today; a screen never talks
/// to it directly.
public protocol TransitProvider: Sendable {
    /// R241: how far the broker's clock is ahead of the phone's, in seconds, from the last response's `Date` header.
    /// 0 for a provider that does not know.
    var clockOffset: TimeInterval { get }
    /// R241: the last response's `Date` header was readable but past `ClockOffset.limit` from the phone's clock.
    var clockUnknown: Bool { get }

    /// What this provider can serve. Never fails to "nothing": an older
    /// broker, or a `/status` that cannot be read, gives the baseline.
    func capabilities() async -> BrokerStatus

    /// One station board, with its source (live TfL or live National
    /// Rail) and the moment the provider fetched it (a cached answer keeps
    /// its original time, so "Updated 30 s" never understates the age).
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire>

    /// Forget any cached copy, so the next `board` call fetches (pull to
    /// refresh).
    func invalidate(_ request: BoardRequest) async

    /// Stations matching a name or code (find a board).
    func searchStations(_ query: String) async throws(ProviderError) -> [Station]

    /// Stations near a point, nearest first (find a board, Nearby).
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station]

    /// The same with how far to look and which kinds (the broker's `radius` metres and `types` list, Change 252a: the
    /// Near me map's two searches). Both nil is the call above. A provider that does not know the two arguments
    /// answers the plain call, so every earlier conformer keeps working.
    func nearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws(ProviderError) -> [Station]

    // The calls a trip needs (D7, cycle 1), moved out of the legacy
    // `BrokerClient`. Each ends in one of the four `FetchResult` states and
    // never throws, so "nothing" can only ever mean the provider said so.

    /// The legacy-shaped rows of a station's arrivals (`/v1/stations/{id}/arrivals`).
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]>

    /// The predicted time at every stop ahead of one bus or tube vehicle
    /// (`/v1/vehicles/{id}/calls`).
    func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]>

    /// The calling points of one National Rail train by its RID, with actual
    /// times (`/v1/rail/services/{rid}/calls`). `upcoming` and `passed` name
    /// the stops the broker finds the train on.
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]>

    /// The stations of the branch of a line that `stationID` sits on, in the
    /// direction of travel (`/v1/lines/{id}/sequence`); `towards` is the
    /// vehicle's destination, which picks the branch.
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence>

    /// Change 227: the status of these lines with their service notices and, where a notice names stops, the lines'
    /// ordered routes (`/v1/lines/status`, contract 2). Never throws: a failure is `.couldNotCheck`, a provider without
    /// the call `.notAvailable`.
    func lineStatus(_ lineIDs: [String]) async -> LineStatusAnswer

    /// Change 237: journey options between two places (`/v1/journey`, contract 2), best first as the planner ranks
    /// them. `fresh([])` only when the planner answered with none; a 422 `no_journey` is `.refused` with its reason.
    func journey(_ request: JourneyRequest) async -> FetchResult<[JourneyRoute]>
}

/// A provider that predates a call refuses it, plainly, rather than answering
/// with nothing.
extension TransitProvider {
    public func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { .refused(Reason("unsupported")) }
    public func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("unsupported")) }
    public func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("unsupported")) }
    public func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("unsupported")) }
    public func lineStatus(_ lineIDs: [String]) async -> LineStatusAnswer { .notAvailable }
    public func journey(_ request: JourneyRequest) async -> FetchResult<[JourneyRoute]> { .refused(Reason("unsupported")) }
}

extension BoardRequest {
    /// National Rail boards are keyed by a 3-letter CRS code; anything
    /// else is a TfL stop point.
    public var isNationalRail: Bool {
        stationID.count == 3 && stationID.allSatisfy { $0.isASCII && $0.isUppercase }
    }
}

extension TransitProvider {
    public func nearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws(ProviderError) -> [Station] {
        try await nearbyStations(lat: lat, lon: lon)
    }
}

extension TransitProvider {
    public var clockOffset: TimeInterval { 0 }
    public var clockUnknown: Bool { false }
}
