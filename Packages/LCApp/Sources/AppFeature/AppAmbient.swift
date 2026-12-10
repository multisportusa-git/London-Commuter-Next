import Domain
import Application
import LookFeature
import Foundation

/// T6: what v4's app-target screens read from the process (launch arguments) and the wall clock, handed in once by the
/// composition root (Composition) before the first scene is built. The screens never read the process or the clock
/// themselves: Device makes both values. Default: no launch arguments, a clock pinned at the reference date, so a screen
/// built outside the app (a preview) shows a fixed time and no QA state.
public enum AppAmbient {
    /// Set once by the composition root before the first scene; read-only after that.
    nonisolated(unsafe) public static var launch = DebugLaunch(arguments: [])
    /// The app clock (v4 `Clock.live`): follows `-now` / `-qaHour` in a QA run. Only the commute's direction and the Commute
    /// tab's store read it, as in v4.
    nonisolated(unsafe) public static var clock = Clock(fixed: Date(timeIntervalSinceReferenceDate: 0))
    /// The wall clock (v4 `Date()`), read through `now()`: ages of GPS fixes, waits, caches and motion are real time even in
    /// a QA run. Never pinned: a fix's own timestamp is real time, so an age against a pinned clock is meaningless.
    nonisolated(unsafe) public static var wallClock = Clock(fixed: Date(timeIntervalSinceReferenceDate: 0))
    /// The standard store (v4: `AppAmbient.standard`) and the app's store (v4: `AppAmbient.appStore`, a scratch copy in
    /// a QA run), both chosen by Device.
    nonisolated(unsafe) public static var standard: any KeyValueStore = MemoryKeyValueStore()
    nonisolated(unsafe) public static var appStore: any KeyValueStore = MemoryKeyValueStore()
    /// The broker as v4's legacy screens ask it (Device's `BrokerClient`).
    nonisolated(unsafe) public static var broker: any BrokerAPI = NoBroker()
    /// Labs switches, the bundled station search and gazetteer, and the recent stations (v4: process-wide singletons).
    nonisolated(unsafe) private static var _labs: LabsFlags?
    public static var labs: LabsFlags { get { _labs! } set { _labs = newValue } }
    nonisolated(unsafe) public static var search: StationSearch?
    nonisolated(unsafe) public static var gazetteer: StationGazetteer?
    nonisolated(unsafe) public static var railNetwork: RailNetwork?
    nonisolated(unsafe) private static var _recents: RecentStations?
    public static var recents: RecentStations { get { _recents! } set { _recents = newValue } }
    /// The ride recorder and its trip owner (v4: `RideRecorder.shared`, `TripRideRecording.shared`), and the continuous
    /// GPS a tracker screen makes for itself (v4: `TripLocationTracker()`).
    nonisolated(unsafe) private static var _recorder: RideRecorder?
    public static var recorder: RideRecorder { get { _recorder! } set { _recorder = newValue } }
    nonisolated(unsafe) private static var _tripRecording: TripRideRecording?
    public static var tripRecording: TripRideRecording { get { _tripRecording! } set { _tripRecording = newValue } }
    nonisolated(unsafe) public static var makeContinuousLocation: @MainActor () -> ContinuousLocation = { ContinuousLocation(now: { AppAmbient.now() }) }
    /// The board's cold-start timing (S3 acceptance 10; Device's signposts) and the timer the commute planner's deadline
    /// runs on (Device's GCD timer), both made by Composition.
    nonisolated(unsafe) public static var boardMilestones: any BoardMilestones = NoBoardMilestones()
    nonisolated(unsafe) private static var _deadlines: (any DeadlineScheduler)?
    public static var deadlines: any DeadlineScheduler { get { _deadlines! } set { _deadlines = newValue } }
    /// The watch link (v4: `PhoneConnectivityManager.shared`); nil where there is none.
    nonisolated(unsafe) public static var watch: WatchRelay?
    /// The saved look store (v4: `LabsLook()` on the standard store).
    nonisolated(unsafe) private static var _labsLook: LabsLook?
    public static var labsLook: LabsLook { get { _labsLook! } set { _labsLook = newValue } }
    nonisolated(unsafe) private static var _glyphStore: GlyphColourStore?
    public static var glyphStore: GlyphColourStore { get { _glyphStore! } set { _glyphStore = newValue } }
    /// The live look both windows draw in (v4: `LiveLook.shared`).
    nonisolated(unsafe) private static var _liveLook: LiveLook?
    public static var liveLook: LiveLook { get { _liveLook! } set { _liveLook = newValue } }
    /// The build's labels (v4: `BuildInfo.main`, read from the bundle by Device).
    nonisolated(unsafe) public static var buildLabel = ""
    nonisolated(unsafe) public static var buildLongLabel = ""
    /// Where a ride file named by the recorder is, for sharing it (Device's Documents/Rides).
    nonisolated(unsafe) public static var rideFileURL: (String) -> URL? = { _ in nil }
    /// The phone's time zone where v4 showed local time (P4 D-1), handed in by Device.
    nonisolated(unsafe) public static var timeZone = TimeZone(identifier: "Europe/London")!
    /// Apple Maps walking directions to a place (v4 `MapsLauncher`, Device), and the app's log (v4 `LCLog.context`).
    nonisolated(unsafe) public static var openWalkingDirections: @MainActor (_ to: Coordinate, _ name: String) -> Void = { _, _ in }
    nonisolated(unsafe) public static var log: (String) -> Void = { _ in }
    /// The system's Settings page for this app, and opening a URL outside the app (v4: `UIApplication` in the screens).
    nonisolated(unsafe) public static var settingsURLString = ""
    nonisolated(unsafe) public static var openURL: @MainActor (URL) -> Void = { _ in }
    /// Apple Maps transit directions between two places (v4: `MKMapItem.openMaps` in CommuteRoutes).
    nonisolated(unsafe) public static var openTransitDirections: @MainActor ((Coordinate, String), (Coordinate, String)) -> Void = { _, _ in }
    /// A bus route's road-accurate line (v4 `RoadRefiner`: Apple Maps directions, cached on the phone).
    nonisolated(unsafe) public static var refineRoad: (LineSequence, RouteGeometry) async -> [Coordinate]? = { _, _ in nil }
    /// The new journeys' provider, feed hub, request counter, scene-phase hook and nearby cache (v4: `AppServices.app`,
    /// `AppAmbient.nearbyCache`), built by the composition root.
    nonisolated(unsafe) private static var _provider: (any TransitProvider)?
    public static var provider: (any TransitProvider) { get { _provider! } set { _provider = newValue } }
    nonisolated(unsafe) private static var _hub: BoardFeedHub?
    public static var hub: BoardFeedHub { get { _hub! } set { _hub = newValue } }
    nonisolated(unsafe) private static var _counter: RequestCounter?
    public static var counter: RequestCounter { get { _counter! } set { _counter = newValue } }
    nonisolated(unsafe) public static var setActive: @MainActor (Bool) -> Void = { _ in }
    nonisolated(unsafe) private static var _nearbyCache: NearbyCacheStore?
    public static var nearbyCache: NearbyCacheStore { get { _nearbyCache! } set { _nearbyCache = newValue } }
    /// D8: the Commute tab's last good plan, kept across a launch (Device's file; a QA run its own).
    nonisolated(unsafe) public static var commutePlanMemory: CommutePlanMemory?
    /// Apple Maps walking time and path (v4: MKDirections in the screens).
    nonisolated(unsafe) public static var walkRouting: any WalkRouting = NoWalkRouting()
    /// The wall clock, now (v4 `Date()`).
    public static func now() -> Date { wallClock.now() }
}
