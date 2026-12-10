import Foundation

// `GET /v1/stations/{id}/board[?board=arrivals]` (S3.0, ADR-019): the
// Station Board as the broker sends it. Separate from the legacy
// `Departure` rows of `/arrivals` (which keep their shape for older
// builds); `BoardModel` (S3.2) is built from this. Every field added in S3
// is optional, so a row missing it decodes.
//
// Decoding is row-tolerant (R23): a row this build cannot read is dropped
// and counted in `BoardWire.droppedRows`, a field of the wrong type is read
// as absent, and the rest of the board still decodes. A board with no
// `rows` at all is malformed and still throws (never "no departures").

public struct BoardWire: Codable, Sendable, Equatable {
    /// "departures" or "arrivals".
    public let board: String
    /// When the upstream produced the board (RFC3339).
    public let generatedAt: String
    public let rows: [BoardRowWire]
    public let messages: [BoardMessageWire]
    /// National Rail has no information for this board at all.
    public let servicesUnavailable: Bool?
    /// Contract 2 only: "live" or "noSource" (the stop is known but no source the broker has can answer for it). A
    /// `noSource` board with no rows is "can't say", never "no departures" (KJ, P1-C-1). Read as absent when unreadable.
    public let stopStatus: String?
    /// Contract 2 only: the id the broker actually answered for (a TfL rail-station id served as its CRS).
    public let servedAs: String?
    /// Contract 2 only: modes the broker could not get an answer for.
    public let missingModes: [String]?

    /// Rows the broker sent that this build could not read and dropped. A
    /// board with `rows` empty and this above zero is unreadable, not empty.
    public let droppedRows: Int

    enum CodingKeys: String, CodingKey {
        case board, generatedAt, rows, messages, servicesUnavailable, stopStatus, servedAs, missingModes
    }

    public init(board: String, generatedAt: String, rows: [BoardRowWire], messages: [BoardMessageWire],
                servicesUnavailable: Bool? = nil, stopStatus: String? = nil, servedAs: String? = nil,
                missingModes: [String]? = nil, droppedRows: Int = 0) {
        self.board = board
        self.generatedAt = generatedAt
        self.rows = rows
        self.messages = messages
        self.servicesUnavailable = servicesUnavailable
        self.stopStatus = stopStatus
        self.servedAs = servedAs
        self.missingModes = missingModes
        self.droppedRows = droppedRows
    }

    /// The same answer with only `rows` (a filter of the board's own rows, M0-P1-settings-1): everything else kept.
    public func replacing(rows: [BoardRowWire]) -> BoardWire {
        BoardWire(board: board, generatedAt: generatedAt, rows: rows, messages: messages, servicesUnavailable: servicesUnavailable,
                  stopStatus: stopStatus, servedAs: servedAs, missingModes: missingModes, droppedRows: droppedRows)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        board = try c.decode(String.self, forKey: .board)
        generatedAt = try c.decode(String.self, forKey: .generatedAt)
        // `null` or a missing key throws here: an answer with no rows is not an empty board.
        let lossyRows = try c.decode(LossyArray<BoardRowWire>.self, forKey: .rows)
        rows = lossyRows.elements
        droppedRows = lossyRows.dropped
        // Messages are extra: null, missing or unreadable is "none".
        messages = (try? c.decodeIfPresent(LossyArray<BoardMessageWire>.self, forKey: .messages))?.elements ?? []
        servicesUnavailable = try? c.decodeIfPresent(Bool.self, forKey: .servicesUnavailable)
        stopStatus = (try? c.decodeIfPresent(String.self, forKey: .stopStatus)) ?? nil
        servedAs = (try? c.decodeIfPresent(String.self, forKey: .servedAs)) ?? nil
        missingModes = (try? c.decodeIfPresent([String].self, forKey: .missingModes)) ?? nil
    }

    public var isArrivals: Bool { board == "arrivals" }
}

public struct BoardMessageWire: Codable, Sendable, Equatable {
    /// "station", "train", or TfL's disruption category.
    public let category: String
    public let text: String
}

public struct BoardEndpointWire: Codable, Sendable, Equatable {
    public let name: String
    public let crs: String?
    /// "via Gatwick Airport", as the board prints it.
    public let via: String?
}

public struct BoardCallingPointWire: Codable, Sendable, Equatable {
    public let name: String
    public let crs: String?
    public let scheduledAt: String?
    public let expectedAt: String?
    public let cancelled: Bool?
}

public struct BoardRowWire: Codable, Sendable, Equatable {
    public let line: String
    public let mode: String
    /// "" when the platform is not yet announced (or not given).
    public let platform: String
    /// Official direction (TfL's platform name).
    public let direction: String?
    public let destination: String
    /// "" when there is no estimate (a delay with no estimate yet, a
    /// cancellation).
    public let expectedAt: String
    public let scheduledAt: String
    public let secondsToArrive: Int
    public let currentLocation: String?
    public let vehicleId: String?
    public let operatorName: String?
    public let status: String?
    public let serviceId: String?

    /// Estimated direction of travel, for rows with no official one
    /// (shown "[EB]", ADR-016).
    public let directionEstimate: String?
    public let destinations: [BoardEndpointWire]?
    public let origins: [BoardEndpointWire]?
    public let coaches: Int?
    public let delayReason: String?
    public let cancelReason: String?
    /// "Delay", "Cancellation" or "Other": the train may be affected.
    public let uncertainty: String?
    public let operatorCode: String?
    public let startsHere: Bool?
    public let terminatesHere: Bool?
    public let callingPoints: [BoardCallingPointWire]?

    /// The one direction value (Change 105): the sign word and the heading the broker works out. Read by
    /// `directionResolved`; absent from a broker older than Change 105.
    public let directionLabel: BoardDirectionLabelWire?
    /// A bus stop's letter ("M"), as the broker sends it beside `platform`.
    public let stopLetter: String?
    /// The "towards" words on a bus stop's flag ("Charlton or North Greenwich").
    public let towards: String?
    /// A tube train's branch from TfL's towards ("Bank", "Charing Cross"; broker R253): the Northern line's two branches share
    /// every destination name. nil when TfL names none, from an older broker, or of the wrong type (R400).
    public let via: String?
    /// Other lines TfL lists this same train under (District and Hammersmith & City; contract 2): one row is shown, so
    /// the other line's chip must still find it (R32). nil from an older broker or of the wrong type.
    public let alsoLines: [String]?
    /// `destination` is a stand-in TfL prints when it does not know ("Check Front of Train"), not a place (R304).
    public let destinationIsPlaceholder: Bool?

    enum CodingKeys: String, CodingKey {
        case line, mode, platform, direction, destination, expectedAt, scheduledAt, secondsToArrive, currentLocation,
             vehicleId, status, serviceId, directionEstimate, destinations, origins, coaches, delayReason,
             cancelReason, uncertainty, operatorCode, startsHere, terminatesHere, callingPoints, directionLabel,
             stopLetter, towards, via, alsoLines, destinationIsPlaceholder
        case operatorName = "operator"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Without these three there is no row to draw: the row is dropped (and counted) by the board.
        line = try c.decode(String.self, forKey: .line)
        mode = try c.decode(String.self, forKey: .mode)
        destination = try c.decode(String.self, forKey: .destination)
        // A null or missing platform is "not announced"; a missing time is read by the screen from the other one.
        platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? ""
        expectedAt = (try? c.decodeIfPresent(String.self, forKey: .expectedAt)) ?? ""
        scheduledAt = (try? c.decodeIfPresent(String.self, forKey: .scheduledAt)) ?? ""
        secondsToArrive = (try? c.decodeIfPresent(Int.self, forKey: .secondsToArrive)) ?? 0
        // Everything below is extra: of the wrong type, it is absent.
        func optional<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        func list<T: Decodable & Sendable>(_ key: CodingKeys, _: T.Type) -> [T]? {
            // Unreadable entries are dropped; if none is readable the list is unknown, not empty.
            guard let lossy = try? c.decodeIfPresent(LossyArray<T>.self, forKey: key) else { return nil }
            return lossy.elements.isEmpty && lossy.dropped > 0 ? nil : lossy.elements
        }
        direction = optional(.direction)
        currentLocation = optional(.currentLocation)
        // R127: TfL's "000" train number names no train.
        vehicleId = Placeholder.vehicleID(optional(.vehicleId))
        operatorName = optional(.operatorName)
        status = optional(.status)
        serviceId = optional(.serviceId)
        directionEstimate = optional(.directionEstimate)
        destinations = list(.destinations, BoardEndpointWire.self)
        origins = list(.origins, BoardEndpointWire.self)
        coaches = optional(.coaches)
        delayReason = optional(.delayReason)
        cancelReason = optional(.cancelReason)
        uncertainty = optional(.uncertainty)
        operatorCode = optional(.operatorCode)
        startsHere = optional(.startsHere)
        terminatesHere = optional(.terminatesHere)
        callingPoints = list(.callingPoints, BoardCallingPointWire.self)
        directionLabel = optional(.directionLabel)
        stopLetter = optional(.stopLetter)
        towards = optional(.towards)
        via = optional(.via)
        alsoLines = list(.alsoLines, String.self)
        destinationIsPlaceholder = optional(.destinationIsPlaceholder)
    }

    public var wireMode: WireMode { WireMode(wire: mode) }
}
