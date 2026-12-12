import Domain
import Foundation

/// What the app's screens are given instead of the ports: each screen's store or model, made here over the adapters the
/// composition root hands in. The ports stay private, so a view can ask a store and nothing else (the layer rule: "a view
/// draws `row.due` and calls `store.send`").
@MainActor
public final class ScreenStores {
    private let launch: DebugLaunch
    private let standard: any KeyValueStore
    private let broker: any BrokerAPI
    private let provider: any TransitProvider
    private let hub: BoardFeedHub
    private let weather: any WeatherSource
    private let deadlines: any DeadlineScheduler
    private let boardMilestones: any BoardMilestones
    private let search: StationSearch?
    private let gazetteer: StationGazetteer?
    private let recents: RecentStations
    private let nearbyCache: NearbyCacheStore
    /// D8: the Commute tab's last good plan, kept across a launch (Device's file; a QA run its own).
    private let planMemory: CommutePlanMemory?
    /// The app clock (follows `-now` / `-qaHour`): the Commute tab's. Everything else reads the wall clock.
    private let clock: Clock
    private let now: @Sendable () -> Date
    /// The station the rider is standing at.
    public let nearestStation: NearestStation
    /// The track a planned ride is drawn on (the journey tracker's).
    private let tracks: JourneyTracks
    /// The app's ride recorder, built by the root before the stores.
    private let recorder: RideRecorder
    /// The planner's answers for a leg (the Route legs editor's lines).
    private let legs: CommuteRouteResolver

    /// `standard`: the standard store. `search`, `gazetteer`, `network`: the bundled data (nil when unreadable).
    public init(launch: DebugLaunch, standard: any KeyValueStore, broker: any BrokerAPI, provider: any TransitProvider, hub: BoardFeedHub,
                weather: any WeatherSource, deadlines: any DeadlineScheduler, boardMilestones: any BoardMilestones,
                search: StationSearch?, gazetteer: StationGazetteer?, network: RailNetwork?, recents: RecentStations,
                nearbyCache: NearbyCacheStore, planMemory: CommutePlanMemory?, recorder: RideRecorder, clock: Clock, wallClock: Clock) {
        self.launch = launch; self.standard = standard; self.broker = broker; self.provider = provider; self.hub = hub
        self.weather = weather; self.deadlines = deadlines; self.boardMilestones = boardMilestones
        self.search = search; self.gazetteer = gazetteer; self.recents = recents
        self.nearbyCache = nearbyCache; self.planMemory = planMemory; self.recorder = recorder
        self.clock = clock
        now = { wallClock.now() }
        nearestStation = NearestStation(broker: broker)
        tracks = JourneyTracks(broker: broker, network: network)
        legs = CommuteRouteResolver(broker: broker)
    }

    /// The Station Board's store; every one shares the app's one feed hub (S3.2).
    public func board(_ station: Station, modes: String?) -> BoardStore {
        #if DEBUG
        let pin = BoardPin.qa(launch)
        #else
        let pin: BoardPin? = nil
        #endif
        return BoardStore(hub: hub, provider: provider, stationID: station.id, stationName: station.name, modes: modes, pin: pin,
                          gazetteer: gazetteer, milestones: boardMilestones, deadlines: deadlines, now: now)
    }

    /// Find a board, and the Stations tab's search.
    public func find(favourites: [Station], modes: String?) -> FindBoardStore {
        let store = FindBoardStore(provider: provider, favourites: favourites, search: search, recents: recents, deadlines: deadlines, now: now)
        store.modesParam = modes
        return store
    }

    public func nearMe(find: FindBoardStore, settings: NearMeStore.Settings, modes: String?,
                       boardModes: @escaping (Station) -> String?) -> NearMeStore {
        let store = NearMeStore(provider: provider, find: find, cache: nearbyCache, settings: settings, boardModes: boardModes, deadlines: deadlines, now: now)
        store.modesParam = modes
        return store
    }

    /// The Commute tab's store. `inputs`: what the screens' own state says; the two saved switches are read here.
    /// `location`: the rider's; the direction's fix and the walk's are read from it here, on the wall clock.
    public func commuteTab(_ inputs: CommuteStoreInputs, location: RiderLocation,
                           bridge: @escaping @MainActor () -> TripBridge?) -> CommuteTabStore {
        var inputs = inputs
        let standard = standard, clock = clock, now = now
        inputs.tripAutoStart = { TripAutostart.read(standard) }
        inputs.includeWalk = { WalkTimeSetting.read(standard) }
        inputs.directionFix = {
            location.directionFix(now: now()).map { CommuteFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, at: $0.timestamp) }
        }
        inputs.walkFix = {
            // A fresh fix every cycle: the rider is moving, so the walk and "at the stop" must keep up.
            location.requestIfNeeded()
            return location.trustedFix(now: now())
        }
        return CommuteTabStore(provider: provider, inputs: inputs, bridge: bridge, now: { clock.now() }, deadlines: deadlines,
                               planMemory: planMemory)
    }

    /// The planned journey's tracker, recording to the app's ride recorder; `verify`: where DEBUG `[LC-VERIFY]` lines go.
    public func journeyTracking(_ route: JourneyRoute, verify: @escaping (String) -> Void) -> JourneyTrackingStore {
        #if DEBUG
        // `-qaTrainOffset 600` views the journey as if it were 600 s later, so in-transit tracking can be verified
        // without waiting.
        let offset = launch.double(.qaTrainOffset) ?? 0
        #else
        let offset: TimeInterval = 0
        #endif
        let now = now, recorder = recorder
        return JourneyTrackingStore(route: route, tracks: tracks, recorder: recorder, offset: offset, verify: verify, now: { now() })
    }

    public func journeyChooser() -> JourneyChooserStore {
        #if DEBUG
        let opensEditor = launch.string(.qaEditor) != nil   // `-qaEditor`: Choose journey opens on the leg editor
        #else
        let opensEditor = false
        #endif
        return JourneyChooserStore(broker: broker, defaults: standard, opensEditor: opensEditor, now: now)
    }
    /// One leg card's lines running, at the wall clock.
    public func legLines() -> LegLinesStore { LegLinesStore(resolver: legs, now: now) }
    /// The themed pre-board preview's trip for `target`, at the wall clock (FLOW-3; it starts nothing).
    public func tripPreview(_ target: TripPreviewTarget) -> NowModel { TripPreview.nowModel(target, now: now()) }
    /// DEBUG `-qaSplashAt 1.3`: the splash holds on that moment, so each beat can be screenshotted; nil: it runs.
    public var splashFrozenAt: Double? {
        #if DEBUG
        if let raw = launch.string(.qaSplashAt) { return Double(raw) }
        #endif
        return nil
    }
    public func boardJourneys() -> BoardJourneys { BoardJourneys(broker: broker, deadlines: deadlines) }
    public func planner() -> PlannerStore { PlannerStore(broker: broker, defaults: standard) }
    public func stationSearch() -> StationSearchStore { StationSearchStore(broker: broker, search: search, recents: recents) }
    public func smartStart() -> SmartStartStore { SmartStartStore(broker: broker, now: now) }
    public func bannerWeather() -> BannerWeather { BannerWeather(source: weather, now: now) }
    /// The Weather page's forecast; `verify`: where DEBUG `[LC-VERIFY]` lines go.
    public func forecast(verify: @escaping (String) -> Void) -> ForecastStore {
        #if DEBUG
        let failures = launch.int(.qaWeatherFail) ?? 0
        #else
        let failures = 0
        #endif
        return ForecastStore(source: weather, deadlines: deadlines, qaFailures: failures, verify: verify, now: now)
    }
}
