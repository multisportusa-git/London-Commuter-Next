import Foundation
import Domain

/// The broker's `GET /v1/stations/{id}/board` answer, only the fields this slice uses. Wire format stays in Device;
/// the rest of the app sees `DepartureBoard`.
struct BoardWire: Decodable {
    struct Row: Decodable {
        let line: String
        let mode: String
        let platform: String?
        let destination: String
        let expectedAt: String
        let scheduledAt: String
        let status: String?
    }
    struct Message: Decodable { let text: String }

    let generatedAt: String
    let rows: [Row]
    let messages: [Message]?

    func board(for station: StationID, shiftedBy shift: TimeInterval = 0) throws -> DepartureBoard {
        guard let generated = Self.date(generatedAt) else { throw BoardWireError.badDate(generatedAt) }
        let departures: [Departure] = rows.compactMap { row in
            guard let expected = Self.date(row.expectedAt), let scheduled = Self.date(row.scheduledAt) else { return nil }
            return Departure(line: row.line, mode: row.mode, destination: row.destination,
                             platform: (row.platform?.isEmpty ?? true) ? nil : row.platform,
                             scheduled: scheduled.addingTimeInterval(shift), expected: expected.addingTimeInterval(shift),
                             cancelled: row.status?.lowercased() == "cancelled")
        }
        return DepartureBoard(station: station, generatedAt: generated.addingTimeInterval(shift),
                              departures: departures, messages: (messages ?? []).map(\.text))
    }

    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

enum BoardWireError: Error { case badDate(String), badStatus(Int), missingResource }
