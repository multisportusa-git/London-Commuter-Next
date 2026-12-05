import Domain

/// What the application needs from the outside world. The Device layer implements these; the application never
/// knows whether the answer came from the broker, a recording or a test.
public protocol BoardSource: Sendable {
    func board(for station: StationID) async throws -> DepartureBoard
}
