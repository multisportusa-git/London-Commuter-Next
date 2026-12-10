import Foundation

// Change 231 (JB, 17 Oct, on the route view): tapping a stop opens it in place, one stop at a time, showing what the
// data has about it; tapping it again closes it. The map zooms a little closer on the stop and rings it, and returns to
// the fitted route when it closes. This file is the pure part (no SwiftUI, no MapKit, so the Watch product still
// builds): which stop is open, when a tap counts, and where the map looks. The words and the views are the Chassis's
// (`StopExpansionController`, `ExpandableStopRow`); the map host reads `StopFocus`.

/// Which stop of the trip's list is open. At most one. A value, `Equatable`, `Sendable`.
public struct StopExpansion: Equatable, Sendable {
    /// What a tap did.
    public enum Outcome: Equatable, Sendable {
        case opened, closed
        /// The app is locked: only scrolling and the lock respond (CLAUDE.md "Lock"), so nothing changes.
        case ignoredLocked
        /// A stop the list does not have (a stale tap after the list changed).
        case ignoredUnknown
    }

    /// The open stop's key (`StopExpansion.key`); nil when every stop is closed.
    public private(set) var openKey: String?

    public init(openKey: String? = nil) { self.openKey = openKey }

    /// A stop's key: its place in the list and its id, so a loop route that calls at one stop twice opens one row
    /// (the same form as `TripMapModel.Stop.id`, so the list and the map agree).
    public static func key(position: Int, stopID: String) -> String { "\(position):\(stopID)" }

    public func isOpen(_ key: String) -> Bool { openKey == key }

    /// A tap on a row (or its chevron). Opens it, closing any other; closes it when it is the open one.
    /// `keys` are the list's keys now; a key not among them is ignored.
    @discardableResult
    public mutating func toggle(_ key: String, among keys: [String], locked: Bool) -> Outcome {
        guard !locked else { return .ignoredLocked }
        guard keys.contains(key) else { return .ignoredUnknown }
        if openKey == key {
            openKey = nil
            return .closed
        }
        openKey = key
        return .opened
    }

    /// Closes whatever is open (the trip ended, the leg changed, the screen went away).
    public mutating func close() { openKey = nil }

    /// The list changed (a leg handover, a reroute, a new answer): an open stop that is no longer in it closes, so a
    /// panel never describes a stop the list does not show. Open stays open when its key is still there.
    public mutating func reconcile(keys: [String]) {
        if let open = openKey, !keys.contains(open) { openKey = nil }
    }
}

/// Where the map looks while a stop is open: the stop, a little closer than the fitted route, and the ring drawn on it.
public struct StopFocus: Equatable, Sendable {
    /// The open stop's key (`StopExpansion.key`).
    public let key: String
    public let point: GeoPoint
    /// What to show: centred on the stop, tighter than the fitted route (never wider than it).
    public let region: GeoRegion

    /// How much of the fitted route's span the closer view shows.
    public static let zoomFraction = 0.5
    /// Never closer than this across (a stop's surroundings, not a doorstep).
    public static let minimumMetres = 350.0

    public init(key: String, point: GeoPoint, region: GeoRegion) {
        self.key = key; self.point = point; self.region = region
    }

    /// The view for a stop. `fitted` is the region the map shows for the whole leg (nil when it has none). The span is
    /// half the fitted one, at least `minimumMetres`, and never more than the fitted span (a short leg is already close).
    public static func make(key: String, point: GeoPoint, fitted: GeoRegion?) -> StopFocus {
        let floorLat = minimumMetres / 111_132
        let floorLon = minimumMetres / (111_320 * max(cos(point.latitude * .pi / 180), 0.01))
        var latDelta = floorLat, lonDelta = floorLon
        if let f = fitted, f.latitudeDelta.isFinite, f.longitudeDelta.isFinite, f.latitudeDelta > 0, f.longitudeDelta > 0 {
            latDelta = min(max(f.latitudeDelta * zoomFraction, floorLat), max(f.latitudeDelta, floorLat))
            lonDelta = min(max(f.longitudeDelta * zoomFraction, floorLon), max(f.longitudeDelta, floorLon))
        }
        return StopFocus(key: key, point: point,
                         region: GeoRegion(latitude: point.latitude, longitude: point.longitude,
                                           latitudeDelta: min(latDelta, 180), longitudeDelta: min(lonDelta, 360)))
    }
}

/// When the camera moves for the open stop: once per change of stop (never every tick, so the rider's own pan is not
/// fought), to the stop's closer view, and back to the fitted route when it closes. The host pauses following while a stop
/// is open (`pausesFollowing`) and follows again after, as the rider had it.
public struct StopFocusCamera: Equatable, Sendable {
    public enum Move: Equatable, Sendable { case toStop(GeoRegion), toFittedRoute }

    public private(set) var appliedKey: String?

    public init() {}

    /// The move for this tick, nil when there is none. `ready` is false until the map has a size: nothing is consumed then,
    /// so the move still happens once it has one.
    public mutating func next(focus: StopFocus?, ready: Bool) -> Move? {
        guard ready, focus?.key != appliedKey else { return nil }
        appliedKey = focus?.key
        return focus.map { .toStop($0.region) } ?? .toFittedRoute
    }

    public static func pausesFollowing(_ focus: StopFocus?) -> Bool { focus != nil }
}

extension TripMapModel {
    /// The focus for an open stop, from the map's own stops; nil when the stop is not on the map (no place for it) or
    /// nothing is open. The camera then stays on the fitted route, and the list still opens.
    public func focus(openKey: String?) -> StopFocus? {
        guard let openKey else { return nil }
        // The list counts positions from its first row, the map from the boarding stop: on a mid-ride list the two differ, so
        // when the exact key is not on the map the stop is found by its id (a loop route's first call).
        let id = openKey.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) ?? openKey
        guard let stop = stops.first(where: { $0.id == openKey }) ?? stops.first(where: { $0.stopID == id }) else { return nil }
        return StopFocus.make(key: openKey, point: stop.point.value, fitted: framing)
    }
}
