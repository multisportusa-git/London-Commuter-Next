import Application
import CoreLocation
import Domain
import Foundation


/// Change 240 (M3): the parts of `CLLocationManager` the source uses, so its error and authorization paths can be tested.
@MainActor
public protocol LocationManaging: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    var accuracyAuthorization: CLAccuracyAuthorization { get }
    var distanceFilter: Double { get set }
    var desiredAccuracy: Double { get set }
    func install(delegate: any CLLocationManagerDelegate)
    func requestWhenInUseAuthorization()
    func startUpdatingLocation()
    func stopUpdatingLocation()
    func requestLocation()
    /// The flags that keep updates coming with the phone locked (only called when the app declares the mode).
    func setBackgroundUpdates(_ on: Bool)
    func requestTemporaryFullAccuracy(purposeKey: String)
}

/// The real manager.
@MainActor
public final class SystemLocationManager: LocationManaging {
    private let manager = CLLocationManager()
    public init() {
        #if os(iOS)
        manager.activityType = .otherNavigation
        #endif
    }
    public var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }
    public var accuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }
    public var distanceFilter: Double { get { manager.distanceFilter } set { manager.distanceFilter = newValue } }
    public var desiredAccuracy: Double { get { manager.desiredAccuracy } set { manager.desiredAccuracy = newValue } }
    public func install(delegate: any CLLocationManagerDelegate) { manager.delegate = delegate }
    public func requestWhenInUseAuthorization() { manager.requestWhenInUseAuthorization() }
    public func startUpdatingLocation() { manager.startUpdatingLocation() }
    public func stopUpdatingLocation() { manager.stopUpdatingLocation() }
    public func requestLocation() { manager.requestLocation() }
    public func setBackgroundUpdates(_ on: Bool) {
        #if os(iOS)
        manager.pausesLocationUpdatesAutomatically = !on
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        #endif
    }
    public func requestTemporaryFullAccuracy(purposeKey: String) {
        #if os(iOS)
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: purposeKey)
        #endif
    }
}


/// The phone's GPS (Core Location), for the app. Built only inside a TripSession, which exists only when Labs `newTrip`
/// is on, and started only while a trip runs. Change 236 (R96): while it runs, updates continue with the phone locked
/// (the location background mode, the blue indicator, and on iOS 17 a `CLBackgroundActivitySession`), so the trip keeps
/// polling; with "While Using" permission only, never "Always" (never asked for). Stopped, nothing runs in the background.
@MainActor
public final class SystemLocationSource: NSObject, LocationSource {
    public private(set) var latest: RiderFix?
    public private(set) var status: LocationStatus
    public private(set) var lastFailure: Date?
    public let tracksInBackground: Bool
    /// The key under `NSLocationTemporaryUsageDescriptionDictionary` in Info.plist (Change 240, M4).
    public static let fullAccuracyPurposeKey = "TripTracking"
    private let manager: any LocationManaging
    private var running = false
    private var askedFullAccuracy = false
    private var onChange: (@MainActor () -> Void)?
    /// RR (JB 13 Nov): told every location the phone delivers, in order, on the main actor, before and apart from
    /// `RiderFixGate` (a fix too coarse or old to decide the trip is still a true record of where the phone was). Nil by
    /// default: the trip behaves as before. The ride recorder listens here; it never feeds back into the trip.
    public var onLocations: (@MainActor ([LocationFix]) -> Void)?
    private let now: @Sendable () -> Date
    private var lastPolicy = LocationPolicy.precise
    private var pokedAt: Date?
    #if os(iOS)
    /// Held while a trip runs: keeps "While Using" location alive when the app leaves the screen.
    private var backgroundActivity: CLBackgroundActivitySession?
    #endif

    public init(manager: any LocationManaging = SystemLocationManager(), tracksInBackground: Bool? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.manager = manager
        self.now = now
        status = Self.status(of: manager)
        #if os(iOS)
        self.tracksInBackground = tracksInBackground ?? BackgroundTracking.appDeclaresLocationMode
        #else
        self.tracksInBackground = tracksInBackground ?? false
        #endif
        super.init()
        manager.install(delegate: self)
        apply(.precise)
    }

    public func setStateChangeHandler(_ handler: (@MainActor () -> Void)?) { onChange = handler }

    public func start() {
        guard !running else { return }
        running = true
        askedFullAccuracy = false
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        setBackground(true)
        manager.startUpdatingLocation()
        askForFullAccuracyIfNeeded()
    }

    /// Change 240 (M4): "Precise Location" off makes every fix coarse, so a trip could never place the rider. Once per
    /// trip, iOS is asked to allow precise location for it (the rider may say no: the screen says it runs on the timetable).
    private func askForFullAccuracyIfNeeded() {
        guard running, !askedFullAccuracy, status == .reducedAccuracy else { return }
        askedFullAccuracy = true
        manager.requestTemporaryFullAccuracy(purposeKey: Self.fullAccuracyPurposeKey)
    }

    /// On only while a trip runs. Guarded by the declared mode: without it, `allowsBackgroundLocationUpdates = true`
    /// raises an exception (a crash), so a build without the mode simply pauses when locked.
    private func setBackground(_ on: Bool) {
        #if os(iOS)
        guard tracksInBackground else { return }
        manager.setBackgroundUpdates(on)
        if on {
            if backgroundActivity == nil { backgroundActivity = CLBackgroundActivitySession() }
        } else {
            backgroundActivity?.invalidate()
            backgroundActivity = nil
        }
        #endif
    }

    /// Every move is reported when precise (kCLDistanceFilterNone), so a phone standing still at the stop keeps a
    /// fresh fix; coarser when no fix decides anything soon (battery).
    public func apply(_ policy: LocationPolicy) {
        if manager.distanceFilter != policy.distanceFilter { manager.distanceFilter = policy.distanceFilter }
        if manager.desiredAccuracy != policy.accuracy { manager.desiredAccuracy = policy.accuracy }
        lastPolicy = policy
        refreshIfStationary()
    }

    /// Change 240 (M5): iOS delivers nothing while the phone stands still, so a fix ages past the gate's 30 s at a stop or a
    /// train held at a signal. TripSession applies the policy after every poll; if the last fix is nearing the limit
    /// (or is stamped in the future), one fresh fix is asked for.
    static let refreshAfter: TimeInterval = 25
    private func refreshIfStationary() {
        guard running, lastPolicy != .coarse, let latest else { return }
        let t = now()
        guard t.isFiniteInstant, latest.timestamp.isFiniteInstant else { return }
        let age = t.timeIntervalSince(latest.timestamp)
        if age >= Self.refreshAfter || age < 0 {
            pokedAt = t
            manager.requestLocation()
        }
    }

    public func stop() {
        guard running else { return }
        running = false
        manager.stopUpdatingLocation()
        setBackground(false)
    }

    static func status(of manager: any LocationManaging) -> LocationStatus {
        switch manager.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        default: return manager.accuracyAuthorization == .reducedAccuracy ? .reducedAccuracy : .authorized
        }
    }

    func received(_ fix: RiderFix) { latest = fix; pokedAt = nil }
    /// One delivery from Core Location: all of it to the observer, then the newest alone as the trip's `latest`.
    func received(locations: [LocationFix]) {
        guard let last = locations.last else { return }
        onLocations?(locations)
        received(RiderFix(last))
    }
    func authorizationChanged() {
        let before = status
        status = Self.status(of: manager)
        askForFullAccuracyIfNeeded()
        if status != before { onChange?() }
    }

    /// No fix this time (underground, no signal): only noted. A refusal is a state change: updates have stopped for good.
    func failed(_ error: any Error) {
        let t = now()
        // A poke of ours that finds nothing new ends in .locationUnknown: not a lost signal (R321), only noted once.
        if (error as? CLError)?.code == .locationUnknown, let p = pokedAt, t.timeIntervalSince(p) < 20 {
            pokedAt = nil
        } else {
            lastFailure = t
        }
        guard (error as? CLError)?.code == .denied else { return }
        let before = status
        status = Self.status(of: manager)
        if status != before { onChange?() }
    }
}

/// A delivery crossing to the main actor: LocationFix is immutable, so sharing it is safe.
private struct Delivery: @unchecked Sendable {
    let locations: [LocationFix]
}

extension SystemLocationSource: CLLocationManagerDelegate {
    public nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !locations.isEmpty else { return }
        let delivery = Delivery(locations: locations.map(LocationFix.init))
        Task { @MainActor [weak self] in self?.received(locations: delivery.locations) }
    }

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.authorizationChanged() }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // No fix this time (underground, no signal): the last one ages out through RiderFixGate, and the map holds a bus
        // after the failure (R321).
        Task { @MainActor [weak self] in self?.failed(error) }
    }
}

