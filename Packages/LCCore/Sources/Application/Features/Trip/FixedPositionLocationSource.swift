// DEBUG only: a rider held at one place (`-qaBoardLat` / `-qaBoardLon`), never a release build.
#if DEBUG
import Domain
import Foundation

/// KJ3 (P2-T-1): the trip's location when a QA launch names a position but no recorded ride. The rider stays at that place
/// and the fix is stamped "now" on the trip's clock, so it passes `RiderFixGate` however long the check takes. It is
/// never the phone's real GPS.
@MainActor
public final class FixedPositionLocationSource: LocationSource {
    public let latitude: Double
    public let longitude: Double
    private let now: @Sendable () -> Date
    private var started = false

    public var status: LocationStatus { .authorized }
    public var tracksInBackground: Bool { true }

    public init(latitude: Double, longitude: Double, now: @escaping @Sendable () -> Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.now = now
    }

    public func start() { started = true }
    public func stop() {}

    /// The place, stamped now; nil before `start()` (as the real source has no fix before it runs).
    public var latest: RiderFix? {
        guard started else { return nil }
        return RiderFixGate.fix(latitude: latitude, longitude: longitude, accuracy: 10, speed: 0, at: now())
    }
}
#endif
