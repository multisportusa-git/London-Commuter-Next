import Foundation
import Domain

/// One row as the screen shows it: already worded, so views only lay it out.
public struct BoardRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let line: String
    public let destination: String
    public let platform: String
    public let due: String
    public let status: String?
}

/// Everything the departures screen can be.
public enum BoardScreenState: Equatable, Sendable {
    case loading
    case loaded(title: String, rows: [BoardRow], messages: [String])
    case empty(title: String)
    case failed(title: String, reason: String)
}

/// Use case: show a station's departures board.
public struct ShowDepartureBoard: Sendable {
    private let source: any BoardSource
    private let now: @Sendable () -> Date

    public init(source: any BoardSource, now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source
        self.now = now
    }

    public func callAsFunction(_ station: StationID, title: String) async -> BoardScreenState {
        do {
            let board = try await source.board(for: station)
            let at = now()
            let rows = board.upcoming(after: at).map { Self.row($0, at: at) }
            return rows.isEmpty ? .empty(title: title) : .loaded(title: title, rows: rows, messages: board.messages)
        } catch {
            return .failed(title: title, reason: "Departures could not be loaded.")
        }
    }

    static func row(_ d: Departure, at now: Date) -> BoardRow {
        let minutes = d.minutesAway(from: now)
        let due = d.cancelled ? "Cancelled" : (minutes == 0 ? "Due" : "\(minutes) min")
        let status: String? = d.cancelled ? nil : (d.isDelayed ? "Delayed \(d.delaySeconds / 60) min" : nil)
        return BoardRow(id: "\(d.line)-\(d.destination)-\(Int(d.scheduled.timeIntervalSince1970))",
                        line: d.line, destination: d.destination, platform: d.platform ?? "",
                        due: due, status: status)
    }
}
