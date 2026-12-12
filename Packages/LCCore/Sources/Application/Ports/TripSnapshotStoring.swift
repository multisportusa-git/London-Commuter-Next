import Foundation

public protocol TripSnapshotStoring: Sendable {
    /// The file's bytes; nil when there is none or it cannot be read.
    func load() -> Data?
    /// Replaces the file atomically. false when it could not be written (the trip goes on; the next save retries).
    @discardableResult func save(_ data: Data) -> Bool
    func delete()
    /// false: nothing is ever kept (`NoTripSnapshotStore`), so the session doesn't encode a snapshot to throw away.
    var persists: Bool { get }
}

extension TripSnapshotStoring {
    public var persists: Bool { true }
}

public struct NoTripSnapshotStore: TripSnapshotStoring {
    public init() {}
    public func load() -> Data? { nil }
    public func save(_ data: Data) -> Bool { false }
    public func delete() {}
    public var persists: Bool { false }
}
