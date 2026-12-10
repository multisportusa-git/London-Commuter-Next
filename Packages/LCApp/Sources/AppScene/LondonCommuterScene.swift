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

/// T6: the app's services, built once from Device and handed to the screens (v4's app target read these as singletons).
@MainActor
final class AppGraph {
    static let shared = AppGraph()
    let launch = DebugLaunch.current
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
        AppAmbient.launch = launch
        AppAmbient.clock = .live
        AppAmbient.wallClock = Clock(source: { Date() })
        AppAmbient.timeZone = .current
        AppAmbient.standard = standard
        AppAmbient.appStore = AppDefaults.current
        let broker = BrokerClient(session: AppTransport.shared)
        AppAmbient.broker = broker
        AppAmbient.labs = LabsFlags.shared
        AppAmbient.labsLook = LabsLook(defaults: AppDefaults.current)
        AppAmbient.liveLook = LiveLook.shared
        AppAmbient.glyphStore = GlyphColourStore(defaults: AppDefaults.current)
        AppAmbient.buildLabel = BuildInfo.main.label
        AppAmbient.openWalkingDirections = { MapsLauncher.openWalkingDirections(to: $0, name: $1) }
        AppAmbient.walkRouting = AppleWalkRouting()
        AppAmbient.provider = AppServices.app.provider
        AppAmbient.hub = AppServices.app.hub
        AppAmbient.counter = AppServices.app.counter
        AppAmbient.setActive = { AppServices.app.setActive($0) }
        AppAmbient.nearbyCache = NearbyCacheStore.standard
        AppAmbient.commutePlanMemory = CommutePlanMemory.standard(qa: launch.isQASession)
        AppAmbient.refineRoad = { await RoadRefiner.refine(sequence: $0, base: $1) }
        AppAmbient.openTransitDirections = { MapsLauncher.openTransitDirections(from: $0, to: $1) }
        AppAmbient.settingsURLString = UIApplication.openSettingsURLString
        AppAmbient.openURL = { UIApplication.shared.open($0) }
        AppAmbient.log = { LCLog.context.info($0) }
        AppAmbient.buildLongLabel = BuildInfo.main.longLabel
        AppAmbient.search = StationSearch.bundled
        AppAmbient.gazetteer = StationGazetteer.bundled
        AppAmbient.railNetwork = RailNetwork.shared
        AppAmbient.recents = RecentStations.session(qaSession: launch.isQASession)
        let recorder = RideRecorder(sink: RidesFolderSink(), store: standard, now: { AppAmbient.now() })
        AppAmbient.recorder = recorder
        AppAmbient.boardMilestones = SignpostBoardMilestones()
        AppAmbient.deadlines = GCDDeadlineScheduler()
        AppAmbient.tripRecording = TripRideRecording(recorder: recorder)
        AppAmbient.rideFileURL = { RidesFolderSink.directory.appendingPathComponent($0) }
        AppAmbient.makeContinuousLocation = { TripLocationDriver.make(now: { AppAmbient.now() }) }
        watch = PhoneConnectivityManager(broker: broker, defaults: standard)
        AppAmbient.watch = watch.relay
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
        location = LocationManager(launch: launch, now: { AppAmbient.now() })
    }
}

/// The root scene (v4 `LondonCommuterApp`); the shell's `@main` shows it.
public struct LondonCommuterScene: Scene {
    private let graph = AppGraph.shared
    /// Cycle 1: the trip overlay's root, drawn in the live look (`LiveLook.shared`, ADR-032).
    @State private var tripRoot = TripRoot.wired(services: AppServices.app, live: .shared, launch: AppGraph.shared.launch)

    public init() {
        // RR: the trip session's GPS reaches the ride recorder (every location the phone delivers).
        AppServices.app.tripLocationsObserver = { fixes in AppAmbient.tripRecording.locations(fixes) }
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
            }
        }
    }
}
