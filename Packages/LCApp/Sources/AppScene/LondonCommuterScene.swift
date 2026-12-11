import Composition
import Presentation
import Application
import Domain
import Device
import AppDevice
import AppFeature
import LookFeature
import CommuterThemes
import SwiftUI
import UIKit
import Foundation

/// Every value the screens take from outside, made here from Device. A member of `AppAmbient` missing here does not compile.
@MainActor
struct LiveAmbient: @preconcurrency AppAmbient {
    let launch: DebugLaunch
    let wallClock: Clock
    let stores: ScreenStores
    let recorder: RideRecorder
    let tripRecording: TripRideRecording
    let watch: WatchRelay?
    let labsLook = LabsLook(defaults: AppDefaults.current)
    let glyphStore = GlyphColourStore(defaults: AppDefaults.current)
    let liveLook = LiveLook.shared
    let shop = ShopStore.shared
    let buildLabel = BuildInfo.main.label
    let buildLongLabel = BuildInfo.main.longLabel
    let settingsURLString = UIApplication.openSettingsURLString
    let openURL: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }
    let openTransitDirections: @MainActor ((Coordinate, String), (Coordinate, String)) -> Void = { MapsLauncher.openTransitDirections(from: $0, to: $1) }
    let counter = AppServices.app.counter
    let setActive: @MainActor (Bool) -> Void = { active in
        AppServices.app.setActive(active)
        Task { await ShopStore.shared.setActive(active) }
    }

    init(launch: DebugLaunch, standard: UserDefaults, broker: any BrokerAPI, watch: WatchRelay, clock: Clock, wallClock: Clock) {
        self.launch = launch
        self.watch = watch
        self.wallClock = wallClock
        let search = StationSearch.bundled
        let recents = RecentStations.session(qaSession: launch.isQASession)
        stores = ScreenStores(launch: launch, standard: standard, broker: broker, provider: AppServices.app.provider, hub: AppServices.app.hub,
                              weather: WeatherKitSource(), deadlines: GCDDeadlineScheduler(), boardMilestones: SignpostBoardMilestones(),
                              search: search, gazetteer: StationGazetteer.bundled, network: RailNetwork.shared, recents: recents,
                              nearbyCache: NearbyCacheStore.standard, planMemory: CommutePlanMemory.standard(qa: launch.isQASession),
                              clock: clock, wallClock: wallClock)
        recorder = RideRecorder(sink: RidesFolderSink(), store: standard, now: { wallClock.now() })
        tripRecording = TripRideRecording(recorder: recorder)
    }
}

/// T6: the app's services, built once from Device and handed to the screens (v4's app target read these as singletons).
@MainActor
final class AppGraph {
    static let shared = AppGraph()
    let launch = DebugLaunch.current
    let values: LiveAmbient
    let settings: AppSettings
    let commute: CommuteStore
    let landing: LandingConfig
    let prefs: AppPrefs
    let location: LocationManager
    let watch: PhoneConnectivityManager

    private init() {
        let standard = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier ?? ""
        let broker = BrokerClient(session: AppTransport.shared)
        watch = PhoneConnectivityManager(broker: broker, defaults: standard)
        let clock = Clock.live, wallClock = Clock(source: { Date() })
        values = LiveAmbient(launch: launch, standard: standard, broker: broker, watch: watch.relay, clock: clock, wallClock: wallClock)
        installAmbient(values)
        #if DEBUG
        // R277: a QA run works on Device's scratch copies of the prefs; `-qaResume` keeps the run's scratch.
        settings = AppSettings(defaults: SavedPrefs.settingsStore(for: standard, domain: domain, qaSession: launch.isQASession,
                                                                  resume: launch.resumesQASession, once: true))
        commute = CommuteStore(defaults: SavedPrefs.commuteStore(for: standard, qaSession: launch.isQASession,
                                                                 resume: launch.resumesQASession),
                               launch: launch, gazetteer: .bundled, clock: clock, wallClock: wallClock)
        #else
        settings = AppSettings(defaults: standard)
        commute = CommuteStore(defaults: standard, launch: launch, gazetteer: .bundled, clock: clock, wallClock: wallClock)
        #endif
        landing = LandingConfig(defaults: standard)
        prefs = AppPrefs(app: AppDefaults.current, standard: standard)
        location = LocationManager(launch: launch, now: { wallClock.now() })
    }
}

/// The root scene (v4 `LondonCommuterApp`); the shell's `@main` shows it.
public struct LondonCommuterScene: Scene {
    private let graph = AppGraph.shared
    /// Cycle 1: the trip overlay's root, drawn in the live look (`LiveLook.shared`, ADR-032).
    @State private var tripRoot = TripRoot.wired(services: AppServices.app, live: .shared, launch: AppGraph.shared.launch)

    public init() {
        // RR: the trip session's GPS reaches the ride recorder (every location the phone delivers).
        AppServices.app.tripLocationsObserver = { fixes in ambient.tripRecording.locations(fixes) }
        AppRootView.configure()
    }

    public var body: some Scene {
        WindowGroup {
            AppRootView(settings: graph.settings, commute: graph.commute, location: graph.location.model, landing: graph.landing,
                        prefs: graph.prefs, tripRoot: tripRoot) {
                // S2.2: MetricKit payloads (all builds), DEBUG log mirror and -qa.crashTest.
                if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    Diagnostics.start(documents: documents)
                }
                // Start listening for the Watch app's WatchConnectivity requests (Phase 5).
                graph.watch.activate()
                // Goal 3: what is owned, from now on (a purchase approved later arrives here).
                Task { await ShopStore.shared.run() }
            }
        }
    }
}
