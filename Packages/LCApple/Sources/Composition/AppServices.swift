import LookFeature
import Application
import Device
import Domain
import Foundation

/// The app layer's shared services (composition root for the new
/// journeys): one provider, one feed hub, one request counter, so every new
/// screen shares the same cache and pollers.
@MainActor
public final class AppServices {
    public let provider: BrokerProvider
    public let hub: BoardFeedHub
    public let labs: LabsFlags

    public convenience init(endpoint: BrokerEndpoint, labs: LabsFlags = .shared) {
        self.init(endpoint: endpoint, labs: labs, makeTrip: nil)
    }

    /// `makeTrip`: tests build the trip session from fakes; nil builds the app's own (`defaultTrip`).
    init(endpoint: BrokerEndpoint, labs: LabsFlags, makeTrip: (@MainActor (AppServices) -> TripSession)?) {
        provider = BrokerProvider(endpoint: endpoint, transport: Self.transport(.current))
        hub = BoardFeedHub(provider: provider, now: { Date() })  // the wall clock, as v4
        self.labs = labs
        self.makeTrip = makeTrip ?? { $0.defaultTrip() }
    }

    /// Change 227: the line statuses behind the trip screen's service notices (one cache for the app).
    public private(set) lazy var notices = ServiceNoticeFeed(provider: provider, now: { Date() })  // the wall clock, as v4 (not `-now`)

    /// The transport every provider call goes through: the app's one transport (`AppTransport.shared`: KG `-replay`,
    /// `-qaOffline`), or under DEBUG `-qaUnavailable` one over it that adds
    /// the broker's unavailable notices to the answers it names (V-D2), so they can be seen on the phone.
    /// `-qaUnavailable` is read from `launch`; the base is the process's own (`AppTransport.shared`).
    static func transport(_ launch: DebugLaunch) -> any HTTPTransport {
        #if DEBUG
        if let qa = QAUnavailable(launch: launch) { return QAUnavailableTransport(base: AppTransport.shared, qa: qa) }
        #endif
        return AppTransport.shared
    }

    /// Requests made so far, for the Diagnostics page and acceptance 7.
    public var counter: RequestCounter { provider.counter }

    /// The app's scene phase: feeds poll only in the foreground. Changes
    /// are applied in order (a quick background/foreground pair cannot
    /// arrive at the hub reversed).
    public func setActive(_ active: Bool) {
        // Change 236: the running trip keeps going in the background (slower, alerts as notifications); never built here.
        builtTrip?.setForeground(active)
        let previous = phaseChange
        let hub = hub
        phaseChange = Task {
            await previous?.value
            await hub.setActive(active)
        }
    }

    private var phaseChange: Task<Void, Never>?

    // MARK: Trip (PR-A3, Labs `newTrip`)

    /// RR: told every location the trip's own GPS delivers (the app's ride recorder listens; nil: nobody does). Set at launch,
    /// read when the trip session is built, so the app never reaches into `TripSession`.
    public var tripLocationsObserver: (@MainActor ([LocationFix]) -> Void)?

    private let makeTrip: @MainActor (AppServices) -> TripSession
    private var builtTrip: TripSession?

    /// Change 236: the trip screen is the screen in front (the composition root, `TripRoot.wired`, sets it): the trip's
    /// moments are then a haptic only, not a notification.
    public var isTripScreenShowing: @MainActor () -> Bool = { false }

    /// The one trip session, built on first use and only while Labs `newTrip` is on. With it off this is nil and
    /// nothing is built, read (no snapshot), started (no location, no polling) or resumed: the app is exactly
    /// today's. PR-C takes it as a parameter; the lead wires it after B and C merge.
    public var trip: TripSession? {
        guard labs.isOn(.newTrip) else {
            endTrip()
            return nil
        }
        if let builtTrip { return builtTrip }
        let session = makeTrip(self)
        session.isTripScreenShowing = { [weak self] in self?.isTripScreenShowing() ?? false }
        builtTrip = session
        watchLabs()
        return session
    }

    /// Labs `newTrip` switched off while a session exists: the trip ends at once (no pill, no screen, no polling,
    /// no location, no snapshot) and the session is dropped; switched on again, a fresh one is built on first use.
    private func watchLabs() {
        withObservationTracking {
            _ = labs.isOn(.newTrip)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.labsChanged() }
        }
    }

    private func labsChanged() {
        guard builtTrip != nil else { return }
        if labs.isOn(.newTrip) { watchLabs() } else { endTrip() }
    }

    private func endTrip() {
        builtTrip?.end()
        builtTrip = nil
    }

    /// At launch: resume a trip from its snapshot, only when Labs `newTrip` is on.
    public func resumeTripIfNeeded() async {
        guard labs.isOn(.newTrip), let trip else { return }
        await trip.resumeIfNeeded()
    }

    private static var qaTripStartedFresh = false

    /// The trip's provider: the shared one (one cache, one counter), or under DEBUG `-qaFault <name>` one whose
    /// transport breaks the trip calls that way (the board and everything else keep the real answers).
    private func defaultTrip() -> TripSession {
        var tripProvider: any TransitProvider = provider
        #if DEBUG
        if let fault = QAFault(launch: .current) {
            tripProvider = BrokerProvider(endpoint: provider.endpoint,
                                          transport: QAFaultTransport(base: Self.transport(.current), fault: fault),
                                          counter: provider.counter)
        }
        #endif
        // One clock for the trip and a replayed ride (`-now`, `-qaHour`), so the ride's fixes are fresh on the trip's clock.
        let clock = Clock.live
        var replayed: (any LocationSource)?
        #if DEBUG
        replayed = Self.replayLocationSource(launch: .current, clock: clock)
        if replayed == nil { replayed = Self.qaPositionLocationSource(launch: .current, clock: clock) }
        #endif
        let system = SystemLocationSource()
        system.onLocations = { [weak self] locations in self?.tripLocationsObserver?(locations) }
        let location: any LocationSource = replayed ?? system
        let file = FileTripSnapshotStore.standard(qa: DebugLaunch.current.isQASession)
        // KO / P1-C-9: a QA run's trip file is dropped at the first build of the session, so a trip left running by the last
        // QA launch never hides this one's `-qaTab` (unless `-qaResume`). Later builds (Labs toggled) keep the live trip's file.
        if !Self.qaTripStartedFresh { Self.qaTripStartedFresh = true; file?.startFresh(for: DebugLaunch.current) }
        let store: any TripSnapshotStoring = file ?? NoTripSnapshotStore()
        return TripSession(provider: tripProvider, clock: clock, location: location, store: store, alerts: SystemTripAlerts(), railNetwork: RailNetwork.shared,
                           deadlines: GCDDeadlineScheduler(qos: .userInitiated))
    }

    #if DEBUG
    /// KG (D1): `-qaRider <ride.jsonl>` (absolute, or under the app's Documents folder): the recorded ride's GPS instead
    /// of the phone's, on the trip's `clock`. nil without the option. The file is read here, at once (a QA launch only).
    /// Under `-now` or `-qaHour` the clock does not move, so the ride holds at its first row.
    static func replayLocationSource(launch: DebugLaunch, documents: URL? = AppTransport.defaultDocuments,
                                     clock: Clock = .live) -> RideReplayLocationSource? {
        guard let raw = launch.string(.qaRider) else { return nil }
        let url = raw.hasPrefix("/") || documents == nil ? URL(fileURLWithPath: raw) : documents!.appendingPathComponent(raw)
        return RideReplayLocationSource(rideFile: url, now: { clock.now() })
    }

    /// KJ3 (P2-T-1): `-qaBoardLat <lat> -qaBoardLon <lon>` also place the rider for the trip, so a trip started from a
    /// Commute row (the phone has no GPS fix indoors) offers "I'm on" and then Undo on every template. The fix is stamped
    /// on the trip's `clock` each time it is read, so it never ages. nil unless both are numbers; `-qaRider` is read first.
    static func qaPositionLocationSource(launch: DebugLaunch, clock: Clock = .live) -> (any LocationSource)? {
        guard let lat = launch.double(.qaBoardLat), let lon = launch.double(.qaBoardLon),
              lat.isFinite, lon.isFinite else { return nil }
        return FixedPositionLocationSource(latitude: lat, longitude: lon, now: { clock.now() })
    }
    #endif
}

/// The app's one live look, built from the real stores and this launch (Composition: it sees Device and LookFeature).
extension LiveLook {
    @MainActor public static let shared = LiveLook(args: .current, store: LabsLook(defaults: AppDefaults.current),
                                                   glyphStore: GlyphColourStore(defaults: AppDefaults.current))
}
