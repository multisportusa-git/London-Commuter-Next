import Foundation
import Application
import Domain

/// A recorded broker answer, replayed with its times moved to "now", so the board looks live without network or key.
public struct RecordedBoardSource: BoardSource {
    private let data: Data
    private let now: @Sendable () -> Date

    public init(data: Data, now: @escaping @Sendable () -> Date = { Date() }) {
        self.data = data
        self.now = now
    }

    /// The rail board recorded from the broker (copied from the old app's test fixtures).
    public static func bundledRail() throws -> RecordedBoardSource {
        guard let url = Bundle.module.url(forResource: "recorded-board-rail", withExtension: "json") else {
            throw BoardWireError.missingResource
        }
        return RecordedBoardSource(data: try Data(contentsOf: url))
    }

    public func board(for station: StationID) async throws -> DepartureBoard {
        let wire = try JSONDecoder().decode(BoardWire.self, from: data)
        guard let generated = BoardWire.date(wire.generatedAt) else { throw BoardWireError.badDate(wire.generatedAt) }
        return try wire.board(for: station, shiftedBy: now().timeIntervalSince(generated))
    }
}
