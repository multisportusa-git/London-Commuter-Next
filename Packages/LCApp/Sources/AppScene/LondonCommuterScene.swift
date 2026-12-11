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
    let clock = Clock.live
    let wallClock = Clock(source: { Date() })
    let standard: any KeyValueStore
    let broker: any BrokerAPI
    let search = StationSearch.bundled
    let gazetteer = StationGazetteer.bundled
    let railNetwork: RailNetwork? = .shared
    let recents: RecentStations
    let recorder: RideRecorder
    let tripRecording: TripRideRecording
    let boardMilestones: any BoardMilestones = SignpostBoardMilestones()
    let deadlines: any DeadlineScheduler = GCDDeadlineScheduler()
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
    let provider: any TransitProvider = AppServices.app.provider
    let hub = AppServices.app.hub
    let counter = AppServices.app.counter
    let setActive: @MainActor (Bool) -> Void = { AppServices.app.setActive($0) }
    let nearbyCache = NearbyCacheStore.standard
    let commutePlanMemory: CommutePlanMemory?

    init(launch: DebugLaunch, standard: UserDefaults, broker: any BrokerAPI, watch: WatchRelay) {
        self.launch = launch
        self.standard = standard
        self.broker = broker
        self.watch = watch
        recents = RecentStations.session(qaSession: launch.isQASession)
        commutePlanMemory = CommutePlanMemory.standard(qa: launch.isQASession)
        let wallClock = wallClock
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
    let weather: any WeatherSource = WeatherKitSource()

    private init() {
        let standard = UserDefaults.standard
        let domain = Bundle.main.bundleIdentifier ?? ""
        let broker = BrokerClient(session: AppTransport.shared)
        watch = PhoneConnectivityManager(broker: broker, defaults: standard)
        values = LiveAmbient(launch: launch, standard: standard, broker: broker, watch: watch.relay)
        installAmbient(values)
        #if DEBUG
        // R277: a QA run works on Device's scratch copies of the prefs; `-qaResume` keeps the run's scratch.
        settings = AppSettings(defaults: SavedPrefs.settingsStore(for: standard, domain: domain, qaSession: launch.isQASession,
                                                                  resume: launch.resumesQASession, once: true))
        commute = CommuteStore(defaults: SavedPrefs.commuteStore(for: standard, qaSession: launch.isQASession,
                                                                 resume: launch.resumesQASession))
        #else
        settings = AppSettings(defaults: standard)
        commute = CommuteStore(defaults: standard)
        #endif
        landing = LandingConfig(defaults: standard)
        prefs = AppPrefs(app: AppDefaults.current, standard: standard)
        location = LocationManager(launch: launch, now: { [wallClock = values.wallClock] in wallClock.now() })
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
                        prefs: graph.prefs, weather: graph.weather, tripRoot: tripRoot) {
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
