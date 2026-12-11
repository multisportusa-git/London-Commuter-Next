import Domain
import Application
import LookFeature
import Foundation

/// What v4's app-target screens took from the process, the clock and process-wide singletons (T6). The composition root
/// (AppScene) implements it once, before the first scene, from what Device makes. No member has a default and none can be
/// written: a value the root does not hand in, or a screen that sets one, does not compile (v3.2 review m1).
public protocol AppAmbient {
    /// This run's launch arguments.
    var launch: DebugLaunch { get }
    /// The wall clock (v4 `Date()`), read through `now()`: ages of GPS fixes, waits, caches and motion are real time even in
    /// a QA run. Never pinned: a fix's own timestamp is real time, so an age against a pinned clock is meaningless.
    var wallClock: Clock { get }
    /// Each screen's store or model, made over the composition root's adapters: a screen asks these, never a port.
    var stores: ScreenStores { get }
    /// The ride recorder and its trip owner (v4: `RideRecorder.shared`, `TripRideRecording.shared`).
    var recorder: RideRecorder { get }
    var tripRecording: TripRideRecording { get }
    /// The watch link (v4: `PhoneConnectivityManager.shared`); nil where there is none.
    var watch: WatchRelay? { get }
    /// The saved look, the glyph colour choice, and the live look both windows draw in (v4: `LiveLook.shared`).
    var labsLook: LabsLook { get }
    var glyphStore: GlyphColourStore { get }
    var liveLook: LiveLook { get }
    /// What the rider owns and can buy (goal 3).
    var shop: ShopStore { get }
    /// The build's labels (v4: `BuildInfo.main`, read from the bundle by Device).
    var buildLabel: String { get }
    var buildLongLabel: String { get }
    /// The system's Settings page for this app, and opening a URL outside the app (v4: `UIApplication` in the screens).
    var settingsURLString: String { get }
    var openURL: @MainActor (URL) -> Void { get }
    /// Apple Maps transit directions between two places (v4: `MKMapItem.openMaps` in CommuteRoutes).
    var openTransitDirections: @MainActor ((Coordinate, String), (Coordinate, String)) -> Void { get }
    /// The new journeys' request counter and scene-phase hook (v4: `AppServices.app`).
    var counter: RequestCounter { get }
    var setActive: @MainActor (Bool) -> Void { get }
}

extension AppAmbient {
    /// The wall clock, now (v4 `Date()`).
    public func now() -> Date { wallClock.now() }
}

nonisolated(unsafe) private var installed: (any AppAmbient)?

/// The app's one set of values. Read before the root installs it: a programming error, stopped at once.
public var ambient: any AppAmbient {
    guard let installed else { fatalError("ambient read before the composition root installed it") }
    return installed
}

/// The composition root only (LayerRules), once, before the first scene.
public func installAmbient(_ values: any AppAmbient) {
    precondition(installed == nil, "ambient is installed once")
    installed = values
}
