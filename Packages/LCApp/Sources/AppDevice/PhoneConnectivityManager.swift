import Device
import Domain
import Application
import Foundation
import WatchConnectivity

/// What the link asks of `WCSession`, which cannot be made or subclassed in a test.
protocol WatchSession: AnyObject {
    var delegate: (any WCSessionDelegate)? { get set }
    var activationState: WCSessionActivationState { get }
    var isPaired: Bool { get }
    var isWatchAppInstalled: Bool { get }
    var isReachable: Bool { get }
    func activate()
    func updateApplicationContext(_ context: [String: Any]) throws
}
extension WCSession: WatchSession {}

/// Handles the Apple Watch app's data requests via WatchConnectivity relay. Per JB's decision (2026-10-03), the Watch
/// never talks to the broker directly — it asks the phone, the phone fetches through the existing authenticated
/// `BrokerClient`, and replies. This keeps the broker API key off the Watch entirely.
///
/// Change 185 (R17, P0): this used to keep the station, mode filter, trip, journeys and last board itself, as a plain
/// class. WatchConnectivity calls the delegate below on a background queue while ContentView writes the same state on
/// the main thread: a data race. That state now lives in `WatchRelay` (CommuterFeatures), on the main actor; this class
/// is only the WCSession glue, and every delegate callback hops to the main actor before touching it. What the Watch
/// receives is unchanged (`WatchRelayTests` pins the keys, values and error texts).
@MainActor
public final class PhoneConnectivityManager: NSObject, WCSessionDelegate {
    public let relay: WatchRelay

    private let session: @Sendable () -> (any WatchSession)?

    /// Built once by the composition root (v4: `shared`), with the app's broker client and standard store.
    public convenience init(broker: any BrokerAPI, defaults: any KeyValueStore) {
        self.init(broker: broker, defaults: defaults, session: { WCSession.isSupported() ? WCSession.default : nil })
    }

    /// Over a given session, nil where the phone has none (the seam for `AppDeviceTests`).
    init(broker: any BrokerAPI, defaults: any KeyValueStore, session: @escaping @Sendable () -> (any WatchSession)?) {
        self.session = session
        relay = WatchRelay(currentStation: Self.savedStation(defaults), fetch: { stationID, modes in
            do {
                let report = try await broker.fetchArrivalsReport(for: stationID, modes: modes)
                // R208: a board missing a mode is said, never shown as whole (the Watch keeps its last board).
                if let notice = report.unavailableNotice { throw WatchRelay.Failure(notice) }
                return report.departures
            } catch let error as BrokerError {
                // The same text the Watch was always shown for a broker error.
                throw WatchRelay.Failure(error.errorDescription ?? "Broker error")
            }
        }, link: WatchRelay.Link(canSend: {
            guard let watch = session() else { return false }
            #if DEBUG
            print("[LC-VERIFY] watch push attempt activation=\(watch.activationState.rawValue) paired=\(watch.isPaired) appInstalled=\(watch.isWatchAppInstalled) reachable=\(watch.isReachable)")
            #endif
            return watch.activationState == .activated && watch.isPaired && watch.isWatchAppInstalled
        }, send: { context in
            try session()?.updateApplicationContext(context)
            #if DEBUG
            // v4's verification line (moved from Application's WatchRelay: logging is device work, P2), same text.
            func count(_ key: String) -> Int {
                guard let data = context[key] as? Data else { return 0 }
                return ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.count ?? 0
            }
            print("[LC-VERIFY] watch push OK trip=\(context["tripLabel"] as? String ?? "none") from=\(context["tripFrom"] as? String ?? "-") to=\(context["tripTo"] as? String ?? "-") journeys=\(count("journeysJSON")) departures=\(count("departuresJSON")) station=\(context["stationName"] as? String ?? "")")
            #endif
        }), now: { Date() })
        super.init()
    }

    /// The station to serve a Watch request for, from the same persisted keys `AppSettings` reads on launch (unified
    /// product audit, 2026-10-06, finding 9), not a hardcoded fallback: `WCSession` can background-launch the app purely
    /// to answer a Watch message without SwiftUI ever composing `ContentView`, whose `.task` would otherwise correct it.
    /// Includes `AppSettings.init`'s Euston/Ealing-Broadway correction.
    private static func savedStation(_ defaults: any KeyValueStore) -> Station {
        let id = defaults.string(forKey: "lastStation.id") ?? "940GZZLUEUS"
        var name = defaults.string(forKey: "lastStation.name") ?? "Euston"
        if id == "940GZZLUEUS" && name == "Ealing Broadway" { name = "Euston" }
        let lat = defaults.object(forKey: "lastStation.lat") as? Double
        let lon = defaults.object(forKey: "lastStation.lon") as? Double
        return Station(id: id, name: name, lat: lat, lon: lon)
    }

    // MARK: ContentView's side (the main actor)

    /// Kept in sync with `AppSettings.lastStation*` by `ContentView`.
    var currentStation: Station {
        get { relay.currentStation }
        set { relay.currentStation = newValue }
    }

    /// Kept in sync with `AppSettings.enabledModesQueryParam` by `ContentView`; nil means every mode.
    var enabledModesQueryParam: String? {
        get { relay.enabledModesQueryParam }
        set { relay.enabledModesQueryParam = newValue }
    }

    func setJourneys(_ routes: [JourneyRoute]) { relay.setJourneys(routes) }

    func setTrip(label: String?, from: String?, to: String?) { relay.setTrip(label: label, from: from, to: to) }

    func pushApplicationContext(departures: [Departure], stationName: String, dataAsOf: Date? = nil) {
        relay.pushApplicationContext(departures: departures, stationName: stationName, dataAsOf: dataAsOf)
    }

    public func activate() {
        guard let session = self.session() else { return }
        session.delegate = self
        session.activate()
    }

    // MARK: WCSessionDelegate (WatchConnectivity's queue: hop to the main actor before touching any state)

    nonisolated public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.relay.resendLast() }
    }

    /// Fires when the Watch is paired/unpaired or the Watch app is installed/removed: send the board then, so a freshly
    /// installed Watch app has data on its first launch.
    nonisolated public func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.relay.resendLast() }
    }

    nonisolated public func sessionReachabilityDidChange(_ session: WCSession) {
        reachabilityChanged(session.isReachable)
    }

    nonisolated func reachabilityChanged(_ isReachable: Bool) {
        guard isReachable else { return }
        Task { @MainActor in self.relay.resendLast() }
    }

    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated public func sessionDidDeactivate(_ session: WCSession) {
        self.session()?.activate()
    }

    /// Every message gets exactly one reply (`WatchRelay.respond`), its errors included.
    nonisolated public func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in await self.relay.respond(to: message, reply: replyHandler) }
    }
}
