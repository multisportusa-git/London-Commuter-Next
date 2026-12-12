import Domain
import Foundation

// Change 236 (R96, R173): what the app does with a trip's key moments (`TripNudgeDetector` decides when; this file only
// talks to iOS), and when the trip can keep running with the phone locked. The session never touches iOS itself:
// `TripAlerting` is a protocol so tests record what would have been sent.

/// Delivers a trip's moments. TripSession is the only caller.
@MainActor
public protocol TripAlerting: AnyObject {
    /// A trip was started by the rider: permission to notify is asked now, once, never at launch. A "no" is harmless:
    /// the trip runs the same, the alerts just do not show.
    func tripStarted()
    /// `body` is the moment's words, made here in Application (the trip screen's own line): the adapter shows them as they are.
    func deliver(_ nudge: TripNudge, body: String, route: TripAlertRoute)
    /// The trip ended or was closed: its notifications are taken down (a "Get off next stop" left behind would be wrong).
    func tripEnded()
    /// Change 240 (M1): the one notification that fires by itself if the app is killed (iOS never relaunches a killed app
    /// that has "While Using" permission only). Replaced on every poll; nil takes it down.
    func replaceBackstop(_ backstop: TripBackstop?)
    /// Change 240 (M3): a plain notice outside the trip's moments ("Tracking stopped").
    func deliverNotice(_ text: String)
    /// Change 240 (M2): whether the rider allowed notifications; nil while undecided or unknown.
    var notificationsAllowed: Bool? { get }
    /// Reads the permission again (trip start, back in front).
    func refreshAuthorization()
}

extension TripAlerting {
    public func replaceBackstop(_ backstop: TripBackstop?) {}
    public func deliverNotice(_ text: String) {}
    public var notificationsAllowed: Bool? { nil }
    public func refreshAuthorization() {}
}

/// A notification set ahead of time from the live ETA.
public struct TripBackstop: Sendable, Equatable {
    public let id: String
    public let fireAt: Date
    public let body: String
    /// The one pending backstop's identifier: a new one replaces it.
    public static let pendingID = "trip.backstop"
    public init(id: String, fireAt: Date, body: String) { self.id = id; self.fireAt = fireAt; self.body = body }
}

/// No alerts (tests, and any session built without the app's).
@MainActor
public final class NoTripAlerts: TripAlerting {
    public init() {}
    public func tripStarted() {}
    public func deliver(_ nudge: TripNudge, body: String, route: TripAlertRoute) {}
    public func tripEnded() {}
}

/// Whether the trip keeps running with the phone locked.
public enum BackgroundTracking {
    /// The trip screen says "tracking pauses while your phone is locked" when it will: location refused or restricted, or
    /// allowed but this build cannot run in the background. Not while the question is still being asked.
    public static func pausesWhenLocked(status: LocationStatus, backgroundCapable: Bool) -> Bool {
        switch status {
        case .denied, .restricted: true
        case .notDetermined: false
        case .authorized, .reducedAccuracy: !backgroundCapable
        }
    }

    /// The app declares the location background mode (`UIBackgroundModes` has `location`). Setting
    /// `allowsBackgroundLocationUpdates` without it raises an exception, so it is set only when this is true.
    public static func declaresLocationMode(_ info: [String: Any]?) -> Bool {
        guard let modes = info?["UIBackgroundModes"] as? [String] else { return false }
        return modes.contains("location")
    }

}
