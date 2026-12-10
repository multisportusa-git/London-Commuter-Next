import Domain
import Foundation

/// ADR-033 PR 2: the trip session as the Chassis map host sees it (`ChassisMapFeed`). The composition root sets one with
/// `.chassisMapFeed(TripMapFeed(session:))` when a template places the map; with none set, no screen has a map. The host
/// reads `map` from a view body, so the observable session redraws it when it changes.
@MainActor
public final class TripMapFeed: ChassisMapFeed {
    private let session: any TripSessionProviding

    public init(session: any TripSessionProviding) { self.session = session }

    public var map: TripMapModel? { session.currentMap }
    public func refreshMap(at now: Date) { session.refreshMap(at: now) }
    public func noteForeground() { session.noteForeground() }
    public func beginPlacing() -> MapPlacingToken { session.placeMap() }
    public func choosePassedStop(_ choice: ComingVehicleChoice) { session.choosePassedStop(choice) }
    public func imOnThis() { session.confirmBoarded() }
}

/// One `TripMapFeed` per session, kept: the map host treats a new feed object as a new feed (it releases its placing
/// token and takes another), so the composition root must hand the trip screen the same feed on every redraw (P7).
@MainActor
public final class TripMapFeedCache {
    public init() {}
    private var cached: (session: ObjectIdentifier, feed: TripMapFeed)?

    /// The session's feed; nil with no session (and the last one is let go, so a finished session isn't kept alive).
    public func feed(_ session: (any TripSessionProviding)?) -> TripMapFeed? {
        guard let session else { cached = nil; return nil }
        let id = ObjectIdentifier(session)
        if let cached, cached.session == id { return cached.feed }
        let feed = TripMapFeed(session: session)
        cached = (id, feed)
        return feed
    }
}
