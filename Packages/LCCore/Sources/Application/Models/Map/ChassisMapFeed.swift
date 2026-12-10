import Domain
import Foundation

// ADR-033 PR 2: how the map host reaches the trip session without importing it (CommuterChassis sits below
// CommuterFeatures). The composition root sets one feed (`.chassisMapFeed(_:)`); a template that places the map reads
// `TripSlotViews.map`, which the trip screen builds from it. With no feed there is no map and the screen is drawn without it.

/// What a map needs from the trip session.
@MainActor
public protocol ChassisMapFeed: AnyObject, Sendable {
    /// The trip's map for the same moment as the list; nil while no map is placed, with no trip, or before the leg's line
    /// has loaded. Read from a view body, so an observable session redraws the map when it changes.
    var map: TripMapModel? { get }
    /// Worked out again as of `now`: the host calls it on every Chassis tick while it places the map, so the rider's dot and
    /// the GPS evidence step every second, not only when a poll lands (R324).
    func refreshMap(at now: Date)
    /// The app came back to the front: a fix taken before now is no evidence once it is not fresh (R321).
    func noteForeground()
    /// Says a screen is drawing the map. The map is worked out only while a token is held; releasing the token (or losing
    /// it) stops that, and one stray release cannot switch off another screen's map (R325).
    func beginPlacing() -> MapPlacingToken
    /// Defect V (JB 26 Oct): the rider's answer to the past-your-stop pop-up (continue / next / stop). Feeds without a trip ignore it.
    func choosePassedStop(_ choice: ComingVehicleChoice)
    /// Defect V (JB 26 Oct, Q4-B): "I'm on this" from the map that watches the vehicle come. Feeds without a trip ignore it.
    func imOnThis()
}

extension ChassisMapFeed {
    public func choosePassedStop(_ choice: ComingVehicleChoice) {}
    public func imOnThis() {}
}

/// Held by the screen that draws the map. Release is idempotent and happens on its own when the token is dropped.
public final class MapPlacingToken: @unchecked Sendable {
    private let lock = NSLock()
    private var onRelease: (@MainActor () -> Void)?

    public init(onRelease: @escaping @MainActor () -> Void) { self.onRelease = onRelease }

    /// A token that does nothing (a feed that has no map).
    public static var inert: MapPlacingToken { MapPlacingToken(onRelease: {}) }

    public var isReleased: Bool { lock.withLock { onRelease == nil } }

    /// Releases now. A second call, or the one at deinit, does nothing.
    @MainActor public func release() {
        let block = lock.withLock { () -> (@MainActor () -> Void)? in
            defer { onRelease = nil }
            return onRelease
        }
        block?()
    }

    deinit {
        guard let block = onRelease else { return }
        Task { @MainActor in block() }
    }
}
