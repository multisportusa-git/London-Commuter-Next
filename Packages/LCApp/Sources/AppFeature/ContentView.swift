import Combine
import Application
import Presentation
import Domain
import LookFeature
import CommuterThemes
import CoreLocation
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    /// Settings > Weather tab. Off by default.
    @State private var banner = BannerWeather()
    @Environment(\.weatherSource) private var weatherSource
    /// v4 BannerWeather's format ("14°"), now the screen's job.
    static func bannerTemperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
    @Environment(\.colorScheme) private var systemScheme
    /// Cycle 1 PR-C: the trip overlay's root (nil outside the app). Used only by the inert overlay hook below.
    @Environment(\.tripRoot) private var tripRoot
    @State private var departures: [Departure] = []
    @State private var disruptions: [Disruption] = []
    /// R208: what the broker could not fetch for this board ("DLR times unavailable"), nil when nothing is missing.
    @State private var unavailableNotice: String?
    @State private var journeyRoutes: [JourneyRoute] = []
    /// PLANNED mode: the timetabled journeys for the commute window,
    /// from the Journey Planner asked at the window's times - not live
    /// arrivals filtered by time, which is empty whenever "now" is
    /// outside the window.
    @State private var plannedRoutes: [JourneyRoute] = []
    @State private var plannedLoadedKey = ""
    @State private var plannedLoading = false
    @State private var plannedFailed = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedStation = Station(id: "940GZZLUEUS", name: "Euston")
    /// Set once `startBoard()` has replaced the Euston placeholder above with
    /// the saved station and commute. Until then nothing refreshes, so the
    /// Watch is never fed the placeholder (Change 39).
    @State private var boardStarted = false
    @State private var showStationSearch = false
    /// The new Station Board's store (Labs: new Board), made when the
    /// flag is on; it shares the app's one feed hub (S3.2).
    @State private var boardStore: BoardStore?
    /// Find a board (the new board's station picker), made per presentation.
    @State private var findStore: FindBoardStore?
    /// Change 239: the Stations tab's Find / Near me (Labs `newNearMe`); made on first use.
    @State private var nearMeStore: NearMeStore?
    @State private var nearMeFix: LocationFix?
    /// A departure row opened on the new Board while no trip bridge is available (Labs `newTrip` off): the legacy
    /// tracker, pushed inside the Board tab's navigation (R89).
    @State private var legacyTrackTarget: LegacyTrackTarget?
    // T6: Theme Lab (DEBUG QA tool, `-themeLab` / `-qaScreen`) not carried: J item.
    @State private var showRouteSetup = false
    @State private var isLiveMode = true
    @State private var notifyOn = true
    @Environment(\.scenePhase) private var scenePhase
    /// When the board last loaded successfully; drives the footer.
    @State private var lastUpdated: Date?
    @State private var lastRefreshFailed = false
    @State private var askCommuteDirection = false
    @State private var showWeather = false
    @State private var showSmartStart = false
    @State private var smartStation: Station?
    @State private var smartDirection: CommuteDirection?
    @State private var smartCheckedAt = Date.distantPast
    @State private var smartAsked: [String: Date] = [:]
    /// Q5: the tabs left behind, newest last; the upper-left arrow pops it.
    @State private var tabHistory: [AppTab] = []
    @State private var lastTab: AppTab = .commute
    @State private var goingBack = false
    @Environment(AppPrefs.self) private var prefs
    private var tabOrder: String { prefs.tabOrder }
    @State private var isRefreshing = false
    /// Board auto-refresh while the app is in the foreground: every this many nanoseconds while the board is on screen.
    private static let refreshEvery: UInt64 = 8_000_000_000

    // MARK: - Theme/appearance (Phase 6: App board only — Literal,
    // Minimal, and Widget are each fixed-look ports of a specific
    // Design canvas mockup and intentionally keep their own hardcoded
    // palettes, per JB's decision. Theme/Palette/Font/Text size apply
    // here and to the Settings preview card only.)

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }
    private var resolvedTheme: AppTheme {
        ThemeManager.resolvedTheme(settings.theme, systemScheme: systemScheme)
    }
    private var textScale: CGFloat { CGFloat(settings.textScale / 100) }

    var body: some View {
        // Build 10: the app opens on the commute, not on a station board.
        TabView(selection: tabSelection) {
            // Q5: the standard bar's order is the rider's (Settings > Button bar order; default Near Me, Planner, Commute, Board,
            // Settings). Commute is one button that asks To Work or To Home; those two are the Commute screen in that direction.
            ForEach(TabBarItem.parse(tabOrder), id: \.self) { item in tabContent(item).environment(\.chassisFloatingBar, true) }
        }
        .confirmationDialog("Commute", isPresented: $askCommuteDirection, titleVisibility: .visible) {
            Button("To Work") { commute.choose(.toWork, location: location.directionFix(now: AppAmbient.now())) }
            Button("To Home") { commute.choose(.toHome, location: location.directionFix(now: AppAmbient.now())) }
            Button("To Custom Leg(s)") { commute.openCustomLegs(location: location.directionFix(now: AppAmbient.now())) }
            Button("Cancel", role: .cancel) {}
        }
        .environment(\.chassisBannerInfo, bannerInfo)
        .environment(\.chassisWeatherAction, weatherAction)
        .environment(\.chassisBackAction, backAction)
        .fullScreenCover(isPresented: $showWeather) { weatherCover }
        .sheet(isPresented: $commute.wantsCustomLegs) { customLegsSheet }
        .sheet(isPresented: $showSmartStart) {
            if let smartStation {
                SmartStartSheet(station: smartStation, knownDirection: smartDirection) { showSmartStart = false }
                    .liveLookUnlessClassic()
            }
        }
        .onChange(of: location.location) { fix in smartCheck(fix) }
        .task(id: bannerTaskKey) { await banner.refresh(home: commute.home, location: location.location, source: weatherSource, now: { AppAmbient.now() }) }
        .onAppear { selectionChanged(commute.selectedTab) }
        // Leaving for another tab before "I'm on" ends a trip started from a new-Board row (R89; the same rule as Back).
        .onChange(of: commute.selectedTab) { tab in
            recordHistory(tab)
            selectionChanged(tab)
            tripRoot?.riderLeftTrip()
        }
        // At launch, whichever tab opens (Commute, since build 10): the Board
        // tab's own .task only runs once that tab is shown, but the board
        // feeds the Watch from launch (Change 39).
        .task { startBoard() }
        // Cycle 1 PR-C, R136 (Change 165): installs the pass-through overlay window for every rider and keeps the
        // legacy lock and the root lock as one. The locked cover, its press-and-hold badge and the window shields
        // (only a page scrolls up and down; nothing else responds) are every rider's; the On board pill and the trip
        // screen appear only with Labs `newTrip` on.
        .overlay {
            if let tripRoot {
                TripRootHook(root: tripRoot, legacyLocked: $settings.isLocked)
            }
        }
        #if DEBUG
        .overlay(alignment: .topTrailing) {
            QASessionBadge(active: AppAmbient.launch.isQASession)
        }
        #endif
    }

    private var weatherAction: (@MainActor () -> Void)? { { showWeather = true } }
    private var backAction: (@MainActor () -> Void)? {
        return { goBack() }
    }
    private var customLegsSheet: some View {
        NavigationView {
            CommuteRouteEditor(trip: nil,
                               initial: settings.commutePeriod == .morning ? commute.morningRoute
                                   : (commute.eveningRoute ?? commute.morningRoute?.reversed),
                               purpose: settings.commutePeriod == .morning ? .morning : .evening)
        }
        .liveLookUnlessClassic()
    }
    /// K82A: Done has its own bar above the forecast, so it can never print over the temperature (at any text size), and the
    /// cover is drawn in the live look (its Done, ground and status bar agree with it).
    private var weatherCover: some View {
        let style = LCStyle(settings: settings, scheme: systemScheme)
        return VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Done") { showWeather = false }
                    .font(style.f(17, .semibold)).foregroundColor(style.tokens.accent)
                    .frame(minHeight: 44).padding(.horizontal, 16)
            }
            .background(style.tokens.background)
            WeatherView()
        }
        .background(style.tokens.background.ignoresSafeArea())
        .liveLookUnlessClassic()
    }

    /// Q5: at a TfL or rail stop the app ASKS whether to start; no position, at home, at work or anywhere, starts a journey.
    private func smartCheck(_ fix: LocationFix?) {
        guard let fix, SmartStart.mayCheck(enabled: SmartStart.isEnabled, locked: smartLocked, onBoard: smartOnBoard,
                                           sheetOpen: showSmartStart, horizontalAccuracy: fix.horizontalAccuracy,
                                           speed: fix.speed, secondsSinceCheck: AppAmbient.now().timeIntervalSince(smartCheckedAt))
        else { return }
        smartCheckedAt = AppAmbient.now()
        Task {
            guard let near = try? await AppAmbient.broker.fetchNearbyStations(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                                                radius: Int(SmartStart.atStopMetres)),
                  let here = DetourOrigin.nearest(to: fix, among: near),
                  let c = here.coordinate,
                  RoutePath.metres(fix.coordinate, Coordinate(latitude: c.latitude, longitude: c.longitude)) <= SmartStart.atStopMetres,
                  SmartStart.mayAsk(lastAsked: smartAsked[here.id], now: AppAmbient.now()),
                  !showSmartStart, !smartLocked, !smartOnBoard else { return }
            smartAsked[here.id] = AppAmbient.now()
            let trip = commute.trip(location: location.directionFix(now: AppAmbient.now()))
            smartDirection = (trip?.direction != nil && trip?.origin.id == here.id) ? trip?.direction : nil
            smartStation = here
            showSmartStart = true
        }
    }

    /// Q5: the rider is locked, or on board or tracking a trip; no stop question then.
    private var smartLocked: Bool { settings.isLocked || tripRoot?.environmentLock.isLocked == true }
    private var smartOnBoard: Bool { tripRoot?.showsTripScreen == true || tripRoot?.isPillShowing == true }

    private func recordHistory(_ tab: AppTab) {
        defer { lastTab = tab; goingBack = false }
        guard !goingBack, tab != lastTab, !(tab == .commute || lastTab == .commute) else { return }
        tabHistory.append(lastTab)
        if tabHistory.count > 20 { tabHistory.removeFirst() }
    }

    private func goBack() {
        guard let previous = tabHistory.popLast() else { commute.reopenLanding = true; return }
        goingBack = true
        commute.selectedTab = previous
    }

    /// Q5: To Work and To Home are internal selections of the one Commute button; the bar highlights Commute for both, and
    /// pressing Commute opens the To Work / To Home choice instead of selecting it.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { (commute.selectedTab == .toWork || commute.selectedTab == .toHome) ? .commute : commute.selectedTab },
            set: { tab in
                if tab == .commute { askCommuteDirection = true } else { commute.selectedTab = tab }
            })
    }

    @ViewBuilder private func tabContent(_ item: TabBarItem) -> some View {
        switch item {
        case .nearMe:
            stationsOrNearMeTab.tabItem { tabLabel("Near Me", "mappin.and.ellipse", id: A11yID.tabStations) }.tag(AppTab.nearby)
        case .board:
            boardTab.tabItem { tabLabel("Board", "tram.fill", id: A11yID.tabBoard) }.tag(AppTab.board)
        case .planner:
            plannerPlaceholder
                .tabItem { tabLabel("Planner", "point.topleft.down.curvedto.point.bottomright.up", id: A11yID.tabPlanner) }
                .tag(AppTab.planner)
        case .commute:
            Group {
                if commute.selectedTab == .toWork || commute.selectedTab == .toHome { CommuteTab() } else { Color.clear }
            }
            .tabItem { tabLabel("Commute", "arrow.left.arrow.right", id: A11yID.tabCommute) }
            .tag(AppTab.commute)
        case .settings:
            settingsTab.tabItem { tabLabel("Settings", "gearshape.fill", id: A11yID.tabSettings) }.tag(AppTab.settings)
        }
    }

    /// Q3: the Planner tab is the one-off trip planner (destination, start at the phone's position, mode pills, Search).
    /// M0-K81 (theme-1): drawn in the live look like Board and Near Me, so its colours, nav title and sheets follow the look's scheme.
    private var plannerPlaceholder: some View { PlannerView().liveLookUnlessClassic() }

    /// Q1: the banner's place line ("at home, Charlton") and weather, from the saved Home/Work and the phone's fix.
    /// Refetch when the app comes forward or the place moves (coarse, `BannerWeatherPolicy.placeKey`).
    private var bannerTaskKey: String {
        let here: Coordinate? = location.location?.coordinate ?? commute.home.flatMap { s in s.coordinate.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) } }
        let place = here.map { BannerWeatherPolicy.placeKey(latitude: $0.latitude, longitude: $0.longitude) } ?? "none"
        return "\(scenePhase == .active)|\(place)"
    }

    private var bannerInfo: ChassisBannerInfo {
        var place: String?
        // M0 audit U-3: the nearer of Home and Work, the commute's own rule, so the banner and "You're near work" agree.
        if let near = CommuteResolver.nearestPlace(location: location.location, home: commute.home, work: commute.work) {
            place = "\(near.isHome ? "at home" : "at work"), \(lcDisplayName(near.station.name))"
        }
        return ChassisBannerInfo(place: place, temperature: banner.shownCelsius(now: AppAmbient.now()).map(Self.bannerTemperature), weatherSymbol: banner.shownSymbol(now: AppAmbient.now()))
    }

    /// Q1: the Planner tab is an action, and `commute`/`weather` (QA launch arguments, older call sites) map onto the
    /// Commute screen; the mapping is `TabSelection.plan` (CommuterCore, tested). To Work / To Home set the direction through
    /// the same flip the Commute screen's own control uses.
    private func selectionChanged(_ tab: AppTab) {
        let plan = TabSelection.plan(tab: tab, current: commute.trip(location: location.directionFix(now: AppAmbient.now()))?.direction)
        if plan.flip { commute.flip(location: location.directionFix(now: AppAmbient.now())) }
        if plan.openPlanner { commute.plannerPending = true }
        if plan.selected != tab { commute.selectedTab = plan.selected }
    }

    /// A tab's label: its word is the accessibility label and the symbol is hidden from VoiceOver, so the tab reads "Stations"
    /// and never the symbol's own description ("remove map pin", M0-FIX1, P2-S-2).
    private func tabLabel(_ title: String, _ symbol: String, id: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
            .accessibilityLabel(title)
            .a11yID(id)
    }

    /// iOS 26 Liquid Glass tab bar (product request 2026-10-06): three
    /// tabs replace what used to be a single always-on board screen
    /// plus a buried gear icon into Settings and no dedicated entry
    /// point for multi-station management at all. No glass-specific
    /// modifiers are needed here — a stock `TabView` picks up the
    /// system's Liquid Glass tab bar material automatically when built
    /// against the iOS 26 SDK; the explicit `.glassEffect()`/
    /// `.glassBackgroundEffect()` APIs are only for custom chrome this
    /// app doesn't have. Each tab keeps its own `NavigationView` — the
    /// Board tab's internal NavigationLink chain (Countdown/Platform
    /// board/Line timeline) is completely unchanged from before this
    /// restructuring, just renamed from `body`'s direct content to this
    /// computed property.
    private enum Tab: Hashable { case board, stations, settings }

    /// Labs: new Board swaps the Board tab's contents (the Router never
    /// nests the legacy and new boards, AR4).
    private var newBoardOn: Bool { AppAmbient.labs.isOn(.newBoard) }

    /// DEBUG: a `-qaBoardId` run pins the new board to that station.
    private var qaBoardOverride: Bool {
        #if DEBUG
        // Chosen (Labs or -labs), not the Change 222 default: the Nearby recipe `-qaTab nearby -qaBoardId X` keeps its meaning.
        return AppAmbient.labs.isChosenOn(.newBoard) && AppAmbient.launch.string(.qaBoardId) != nil
        #else
        return false
        #endif
    }

    private var boardTab: some View {
        Group {
            if newBoardOn {
                newBoardTab
            } else {
                legacyBoardTab
            }
        }
        // Lifecycle of the board (both boards): load at launch, follow the
        // station, modes and scene phase.
        // Turning Labs: new Board on or off swaps who loads the board: the
        // new board's feed, or the legacy calls (which reload at once).
        .onChange(of: newBoardOn) { on in
            if on {
                makeBoardStore()
                boardStore?.start()
            } else {
                boardStore?.stop()
            }
            refreshArrivals()
        }
        .task { startBoard() }
        .onChange(of: boardTripKey) { _ in followCommute() }
        .onChange(of: commute.boardingStopID) { _ in followCommute() }
        .onChange(of: journeyRoutes.map(\.id)) { _ in AppAmbient.watch?.setJourneys(journeyRoutes) }
        .task(id: isLiveMode ? "live" : plannedKey) { await loadPlanned() }
        .onChange(of: selectedStation) { newStation in
            settings.lastStationId = newStation.id
            settings.lastStationName = newStation.name
            settings.lastStationLat = newStation.lat
            settings.lastStationLon = newStation.lon
            AppAmbient.watch?.currentStation = newStation
            if !qaBoardOverride {
                boardStore?.stationModes = newStation.modes
                boardStore?.setStation(id: newStation.id, name: newStation.name, modes: settings.enabledModesQueryParam)
            }
            refreshArrivals()
        }
        .onChange(of: settings.enabledModes) { _ in
            // Keep the Watch relay's filter in sync with Settings'
            // transit-mode toggles — see PhoneConnectivityManager.
            // enabledModesQueryParam's doc comment.
            AppAmbient.watch?.enabledModesQueryParam = settings.enabledModesQueryParam
            findStore?.modesParam = settings.enabledModesQueryParam
            nearMeStore?.find.modesParam = settings.enabledModesQueryParam
            nearMeStore?.modesParam = settings.nearMeModesQueryParam
            if !qaBoardOverride {
                boardStore?.setStation(id: selectedStation.id, name: selectedStation.name, modes: settings.enabledModesQueryParam)
            }
            refreshArrivals()
        }
        .onChange(of: settings.boardContentMode) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.selectedLineName) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.destinationStationName) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.journeyPriority) { _ in
            // Re-fetch the journey projection (projectedArrivalTime)
            // under the newly chosen priority.
            refreshArrivals()
        }
        // Keep the board live: every 30s while open, and immediately on
        // returning to the foreground. Silent refreshes keep the current
        // rows on screen instead of blanking them.
        .task {
            // A UI wait (Task.sleep), not a run-loop timer; cancelled when the board leaves the screen.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.refreshEvery)
                if Task.isCancelled { break }
                if scenePhase == .active, boardStarted { refreshArrivals(silent: true) }
            }
        }
        .onChange(of: scenePhase) { phase in
            // The new board's feeds poll only while the app is in front.
            AppAmbient.setActive(phase == .active)
            if phase == .active, boardStarted { refreshArrivals(silent: true) }
        }
    }

    private var newBoardTab: some View {
        NavigationView {
            Group {
                if let store = boardStore {
                    NewBoardScreen(store: store)
                } else {
                    ProgressView()
                }
            }
            .background(
                NavigationLink(
                    isActive: Binding(get: { legacyTrackTarget != nil }, set: { if !$0 { legacyTrackTarget = nil } }),
                    destination: {
                        if let target = legacyTrackTarget {
                            LineTimelineView(station: target.station, departure: target.departure)
                        }
                    },
                    label: { EmptyView() })
                .hidden())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showStationSearch, onDismiss: { findStore = nil }) {
                Group {
                    if let findStore {
                        FindBoardSheet(store: findStore)
                    } else {
                        ProgressView()
                    }
                }
                .liveLook(AppAmbient.liveLook)
                .environment(\.chassisFloatingBar, false)
                .presentationDragIndicator(.visible)
                .task { makeFindStore() }
            }
        }
        .liveLook(AppAmbient.liveLook)
        .task { makeBoardStore() }
    }


    /// Settings > Boards "Your commuter route only" for the new Board (M0-P1-settings-1); nil for "All transits & platforms".
    private var boardRouteScope: BoardRouteScope? {
        guard settings.boardContentMode == .routeOnly else { return nil }
        return BoardRouteScope(isOnRoute: { [settings] in settings.isOnRoute($0) }, hasSavedLine: settings.hasSavedLine,
                               isOnLine: { [settings] in settings.isOnSavedLine($0) })
    }

    private func makeFindStore() {
        guard findStore == nil else { return }
        let store = FindBoardStore(provider: AppAmbient.provider, favourites: settings.savedStations, search: AppAmbient.search, recents: AppAmbient.recents,
                                       now: { AppAmbient.wallClock.now() })
        store.modesParam = settings.enabledModesQueryParam
        store.onOpen = { station in
            selectedStation = station
            showStationSearch = false
        }
        store.onDismiss = { showStationSearch = false }
        switch location.status {
        case .denied, .restricted:
            // P1-C-11: "Nearby" says location is off (it said nothing: the store was never told).
            store.updateLocation(.denied)
        default:
            if let here = location.location {
                store.loadNearby(lat: here.coordinate.latitude, lon: here.coordinate.longitude)
            }
        }
        findStore = store
    }

    /// The store for the current station, made once; later station and
    /// mode changes go to it (see the onChange handlers below).
    private func makeBoardStore() {
        guard boardStore == nil else { return }
        var id = selectedStation.id
        var name = selectedStation.name
        #if DEBUG
        // QA: `-labs newBoard -qaBoardId LBG -qaBoardName "London Bridge"` opens
        // the new board on that station for one run; the saved station is
        // not changed (see qaBoardOverride).
        if qaBoardOverride, let qaID = AppAmbient.launch.string(.qaBoardId) {
            id = qaID
            name = AppAmbient.launch.string(.qaBoardName) ?? qaID
        }
        #endif
        let store = BoardStore(
            hub: AppAmbient.hub, provider: AppAmbient.provider,
            stationID: id, stationName: name,
            modes: settings.enabledModesQueryParam, gazetteer: AppAmbient.gazetteer, milestones: AppAmbient.boardMilestones,
            now: { AppAmbient.wallClock.now() })
        store.stationModes = selectedStation.modes
        store.routeScope = boardRouteScope
        store.onSearch = { showStationSearch = true }
        // The Watch gets the same rows the board shows: no request of its own.
        store.onLiveBoard = { data, name in
            // A QA run pinned to another station must not change JB's Watch.
            guard !qaBoardOverride else { return }
            // R186: the board's own time (a board already stale at the fetch is sent as old).
            AppAmbient.watch?.pushApplicationContext(departures: data.watchDepartures, stationName: name, dataAsOf: data.dataAsOf)
        }
        store.onOpenDeparture = { request in openBoardDeparture(request) }
        // Locked: the board's rows, "Stops", tabs and filters do not respond (only scrolling and the hold do).
        store.isLocked = { settings.isLocked || tripRoot?.environmentLock.isLocked == true }
        boardStore = store
    }

    /// A departure row was opened on the new Board (R89). The same code as the legacy Track button
    /// (`LeaveByBoardView`): with the trip bridge available the new trip starts (not yet on board, origin
    /// `.newBoard`); otherwise the legacy tracker opens. Nothing happens while the app is locked.
    private func openBoardDeparture(_ request: BoardOpenRequest) {
        if settings.isLocked || tripRoot?.environmentLock.isLocked == true { return }
        var station = Station(id: request.stationID, name: request.stationName)
        if selectedStation.id == request.stationID {
            station = selectedStation
        } else {
            #if DEBUG
            if qaBoardOverride, let lat = AppAmbient.launch.double(.qaBoardLat), let lon = AppAmbient.launch.double(.qaBoardLon) {
                station.lat = lat
                station.lon = lon
            }
            #endif
        }
        let departure = request.departure
        var lineID = LineColors.tflLineID(for: departure.line)
        if lineID == nil, departure.mode.lowercased() == "bus" { lineID = departure.line.lowercased() }
        if let bridge = tripRoot?.bridge, bridge.isAvailable {
            bridge.trackFromBoard(station: station, departure: departure, lineID: lineID, direction: request.direction)
        } else {
            legacyTrackTarget = LegacyTrackTarget(station: station, departure: departure)
        }
    }

    private var legacyBoardTab: some View {
        NavigationView {
            Group {
                switch settings.boardStyle {
                case .app:
                    appBoard
                case .literal:
                    SplitFlapBoardView(
                        station: selectedStation,
                        departures: visibleDepartures,
                        isLoading: isLoading,
                        errorMessage: errorMessage,
                        boardColor: settings.boardColor,
                        isLiveMode: isLiveMode,
                        disruptions: boardDisruptions,
                        projectedArrivalTime: projectedArrivalTime,
                        onTapStation: { showStationSearch = true },
                        onRefresh: { refreshArrivals() },
                        onSetLiveMode: { isLiveMode = $0 },
                        onSetDestination: { showRouteSetup = true },
                        routeNote: routeFilteredBoard.note
                    )
                    // R136: not `.disabled` while locked (a disabled ScrollView doesn't scroll, and a page must);
                    // the window's lock shield lets only its vertical scroll through.
                case .minimal:
                    MinimalBoardView(
                        station: selectedStation,
                        departures: visibleDepartures,
                        isLoading: isLoading,
                        errorMessage: errorMessage,
                        isLiveMode: isLiveMode,
                        disruptions: boardDisruptions,
                        projectedArrivalTime: projectedArrivalTime,
                        onTapStation: { showStationSearch = true },
                        onRefresh: { refreshArrivals() },
                        onSetLiveMode: { isLiveMode = $0 },
                        onSetDestination: { showRouteSetup = true },
                        routeNote: routeFilteredBoard.note
                    )
                    // R136: not `.disabled` while locked (a disabled ScrollView doesn't scroll, and a page must);
                    // the window's lock shield lets only its vertical scroll through.
                case .widget:
                    WidgetBoardView(
                        station: selectedStation,
                        departures: visibleDepartures,
                        isLoading: isLoading,
                        errorMessage: errorMessage,
                        isLiveMode: isLiveMode,
                        disruptions: boardDisruptions,
                        projectedArrivalTime: projectedArrivalTime,
                        onTapStation: { showStationSearch = true },
                        onRefresh: { refreshArrivals() },
                        onSetLiveMode: { isLiveMode = $0 },
                        onSetDestination: { showRouteSetup = true },
                        routeNote: routeFilteredBoard.note
                    )
                    // R136: not `.disabled` while locked (a disabled ScrollView doesn't scroll, and a page must);
                    // the window's lock shield lets only its vertical scroll through.
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Lock control (feature: "available on all screens with an
                // active transit board/feed") — the .app style has its own
                // inline lock in appHeader since its nav bar is hidden; the
                // other three styles use the real nav bar, so the shared
                // LockButton goes there instead.
                if settings.boardStyle != .app {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        LockButton(activeColor: toolbarIconColor, inactiveColor: toolbarIconColor)
                    }
                    // Overflow menu (iOS 26 Liquid Glass pass,
                    // 2026-10-06): replaces a plain gearshape link —
                    // Settings is now its own tab (see `body`), so this
                    // slot is free for the secondary actions that don't
                    // need a permanent nav-bar icon of their own.
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button {
                                showRouteSetup = true
                            } label: {
                                Label("Edit Journey", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            }
                            Button {
                                refreshArrivals()
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundColor(toolbarIconColor)
                        }
                        .disabled(settings.isLocked)
                    }
                }
            }
            .toolbar(settings.boardStyle == .app ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(settings.boardStyle == .app ? Color.clear : Color.clear, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(isPresented: $showStationSearch) {
                StationSearchView { station in
                    selectedStation = station
                }
                .environment(\.chassisFloatingBar, false)
            }
            .sheet(isPresented: $showRouteSetup) {
                RouteSetupView(route: settings.route,
                               windowStartMinutes: settings.activeWindowStartMinutes,
                               windowEndMinutes: settings.activeWindowEndMinutes,
                               selectedLine: settings.selectedLineName) { newRoute, start, end in
                    settings.route = newRoute
                    settings.activeWindowStartMinutes = start
                    settings.activeWindowEndMinutes = end
                    selectedStation = newRoute.origin
                }
                .environment(\.chassisFloatingBar, false)
            }
        }
    }

    /// Pick up the last station used (also what the Watch app's
    /// WatchConnectivity relay request will be served) and the commute, then
    /// fetch. Runs once, from whichever `.task` comes first: the root view at
    /// launch or the Board tab.
    private func startBoard() {
        guard !boardStarted else { return }
        boardStarted = true
        selectedStation = Station(id: settings.lastStationId, name: settings.lastStationName, lat: settings.lastStationLat, lon: settings.lastStationLon)
        followCommute()
        #if DEBUG
        if AppAmbient.launch.bool(.qaPlanned) { isLiveMode = false }
        #endif
        AppAmbient.watch?.currentStation = selectedStation
        AppAmbient.watch?.enabledModesQueryParam = settings.enabledModesQueryParam
        // With Labs: new Board on, its feed feeds the Watch from launch, as the
        // legacy load does (Change 39), even while the app opens on Commute.
        if newBoardOn {
            makeBoardStore()
            boardStore?.start()
        }
        refreshArrivals()
    }

    /// Change 239 (E3): Labs `newNearMe` opens the Stations tab on the new Find / Near me (Change 229's smart search),
    /// in the live Look (`LiveLook.shared`, Change 295); off, the original screen exactly as it was (Classic always off).
    @ViewBuilder private var stationsOrNearMeTab: some View {
        if AppAmbient.labs.isOn(.newNearMe) {
            newNearMeTab
        } else {
            NearbyView()
        }
    }

    private var newNearMeTab: some View {
        Group {
            if let nearMeStore {
                NearMeSheet(store: nearMeStore, appleTransit: settings.mapAppleTransit, walkPills: settings.mapMarkerStyle == .walkPills, saved: settings.savedStations, modesParam: settings.nearMeModesQueryParam,
                            detours: { nearMeDetours(from: $0) },
                            onDetour: { detour, station in setNearMeDetour(detour, from: station) },
                            onRemoveSaved: { id in
                                if let i = settings.savedStations.firstIndex(where: { $0.id == id }) { settings.removeSavedStations(at: IndexSet(integer: i)) }
                            },
                            onOpenSettings: {
                                if let url = URL(string: AppAmbient.settingsURLString) { AppAmbient.openURL(url) }
                            })
            } else {
                ProgressView()
            }
        }
        .liveLook(AppAmbient.liveLook)
        .onAppear { refreshNearMe(); nearMeStore?.setActive(scenePhase == .active) }
        .onDisappear { nearMeStore?.setActive(false) }
        .onChange(of: scenePhase) { phase in nearMeStore?.setActive(phase == .active) }
        .onChange(of: location.location) { _, _ in pushNearMeLocation() }
        .onChange(of: location.status) { _, _ in pushNearMeLocation() }
        .onChange(of: settings.nearbyRadiusM) { _, _ in nearMeStore?.update(settings: nearMeSettings()) }
        .onChange(of: settings.nearbyIncludeBus) { _, _ in nearMeStore?.update(settings: nearMeSettings()) }
        // M0-FIX1 (P2-M-3): Maps > Underground nearby changes the lists' mode param and the lookup's kinds at once.
        .onChange(of: settings.nearbyIncludeUnderground) { _, _ in
            nearMeStore?.modesParam = settings.nearMeModesQueryParam
            nearMeStore?.update(settings: nearMeSettings())
        }
    }

    private func nearMeSettings() -> NearMeStore.Settings {
        NearMeStore.Settings(radiusM: settings.nearbyRadiusM, includeBus: settings.nearbyIncludeBus,
                             stationTypes: settings.nearbyStationTypesQueryParam)
    }

    /// Home or Work from a station that is not that place, as the legacy Stations card offered it (NearbyView.onwardTarget).
    private func nearMeDetours(from station: Station) -> [NearMeCard.Detour] {
        guard let home = commute.home, let work = commute.work else { return [] }
        let heading = commute.trip(location: location.directionFix(now: AppAmbient.now()))?.direction ?? .toHome
        let preferred = heading == .toWork ? work : home
        let target = preferred.id == station.id ? (heading == .toWork ? home : work) : preferred
        guard target.id != station.id else { return [] }
        return [target.id == home.id ? .home : .work]
    }

    private func setNearMeDetour(_ detour: NearMeCard.Detour, from station: Station) {
        guard let target = detour == .home ? commute.home : commute.work else { return }
        commute.setDetour(origin: station, destination: target)
        commute.selectedTab = .commute
    }

    /// The store is made on first use (its rows stay, marked old if a lookup fails, rather than flashing empty); coming back
    /// to the tab asks again, with the phone's permission and fix. Asking for location here is the rider opening Near me.
    private func refreshNearMe() {
        if nearMeStore == nil {
            let find = FindBoardStore(provider: AppAmbient.provider, favourites: settings.savedStations, search: AppAmbient.search, recents: AppAmbient.recents,
                                       now: { AppAmbient.wallClock.now() })
            find.modesParam = settings.enabledModesQueryParam
            let store = NearMeStore(provider: AppAmbient.provider, find: find, cache: AppAmbient.nearbyCache,
                                    settings: nearMeSettings(), boardModes: { [settings] in settings.boardModesQueryParam(for: $0) },
                                    now: { AppAmbient.wallClock.now() })
            store.modesParam = settings.nearMeModesQueryParam
            let open: (Station) -> Void = { station in
                selectedStation = station
                commute.selectedTab = .board
            }
            find.onOpen = open
            store.onOpen = open
            nearMeStore = store
        } else {
            nearMeStore?.find.refresh(favourites: settings.savedStations)
            nearMeStore?.update(settings: nearMeSettings())
        }
        nearMeFix = nil
        location.requestIfNeeded()
        pushNearMeLocation()
    }

    /// The permission and fix go to the store as they are: denied or restricted drops the rows and says so; every fix goes through (the dot, its accuracy and the
    /// walk times follow the rider); the store itself skips a new lookup for a move under 150 m.
    private func pushNearMeLocation() {
        guard let store = nearMeStore else { return }
        switch location.status {
        case .denied, .restricted:
            nearMeFix = nil
            store.updateLocation(.denied)
        default:
            guard let here = location.location else {
                store.updateLocation(.waiting)
                return
            }
            nearMeFix = here
            store.updateLocation(.fix(.init(lat: here.coordinate.latitude, lon: here.coordinate.longitude,
                                            accuracy: here.horizontalAccuracy >= 0 ? here.horizontalAccuracy : nil, at: here.timestamp)))
        }
    }

    /// My Stations tab (manual multi-station entry, 2026-10-06) — a
    /// saved list the person builds up via Station Search's "Add"
    /// mode, so switching between more than one regular commuter
    /// station doesn't mean re-searching from scratch every time.
    /// Picking a row here sets it as the live board's station exactly
    /// like the old single-select Station Search sheet did.
    private var stationsTab: some View {
        NavigationView {
            MyStationsView(currentStationId: selectedStation.id) { station in
                selectedStation = station
            }
        }
    }

    private var settingsTab: some View {
        // Settings S0 (2026-10-07): SettingsHubView owns its own
        // NavigationStack (for commute.settingsPath, incl. -qaSettings
        // deep links), so it replaces the NavigationView{SettingsView()}
        // wrapper rather than nesting inside it.
        // K82A: in the live look, so the hub, its pages and its bar draw in the look (a dark-only look is no light page).
        SettingsHubView().liveLookUnlessClassic()
    }

    /// Gear-icon tint for the board styles that hide the native nav
    /// bar background, so it doesn't disappear against a dark or light
    /// board. `.app` draws its own header (below) instead of using the
    /// native nav bar at all.
    private var toolbarIconColor: Color {
        switch settings.boardStyle {
        case .literal: return Color(hex: settings.boardColor.hex)
        case .minimal, .widget: return Color(hex: "#14171C")
        case .app: return .primary
        }
    }

    // MARK: - App (Night) board — full port of Main.dc.html: custom
    // header with lock toggle, route chip + title, Planned/Live
    // segmented control, disruption banner, board table, and an
    // arrival-projection card. Themed via ThemeManager (Theme +
    // Palette); Night + Classic resolves to the exact mockup hex
    // values, other themes/palettes recolor consistently.

    private var appBoard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                appHeader
                if settings.isLocked {
                    lockedBanner
                }
                // Lock = scroll only: every control below the header is
                // disabled while locked. The ScrollView itself is not, so
                // the board still scrolls.
                Group {
                    routeChip
                    routeTitle
                    plannedLiveToggle
                    if let unavailableNotice {
                        unavailableBanner(unavailableNotice)
                    }
                    if isLiveMode && !disruptions.isEmpty {
                        disruptionBanner(disruptions[0])
                    }
                    boardTable
                    if settings.route.destination != nil {
                        arrivalProjectionCard
                    } else {
                        Button { showRouteSetup = true } label: {
                            Text("Set a destination to see arrival time")
                                .font(settings.font.font(size: 12 * textScale))
                                .foregroundColor(tokens.muted)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                }
                .disabled(settings.isLocked)
                Text(sourceCaption)
                    .font(settings.font.font(size: 10.5 * textScale))
                    .foregroundColor(Color(hex: "#5C5C56"))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 28)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
        .refreshable { await loadBoard(silent: true); await loadPlanned() }
        .background(tokens.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            if isLoading {
                ProgressView().tint(tokens.accent).padding(.top, 60)
            } else if let errorMessage {
                errorOverlay(errorMessage)
            }
        }
    }

    private var appHeader: some View {
        HStack(spacing: 10) {
            BrandMark(size: 24)
            (Text("London").fontWeight(.medium) + Text("Commuter").fontWeight(.bold).foregroundColor(tokens.wordmarkAccent))
                .font(settings.font.font(size: 13 * textScale))
                .foregroundColor(tokens.ink)
            Spacer()
            Button {
                // R136: unlocking is the badge's one-second hold; a tap while locked is put back to locked by the
                // root unless no cover is installed (fail-safe, TripRoot.legacyLockChanged).
                settings.isLocked.toggle()
            } label: {
                Image(systemName: settings.isLocked ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 14))
                    .foregroundColor(settings.isLocked ? tokens.accent : tokens.muted)
                    .frame(width: 32, height: 32)
                    .background(settings.isLocked ? tokens.accent.opacity(0.18) : Color.clear)
                    .cornerRadius(9)
            }
            // Overflow menu (iOS 26 Liquid Glass pass, 2026-10-06):
            // same role as the ellipsis menu the other three board
            // styles now have in the native nav bar — this style draws
            // its own header instead of using that bar, so it gets its
            // own copy here. Settings is also reachable via the tab
            // bar now, but keeping it here too costs nothing and keeps
            // this header's own affordance set complete on its own.
            Menu {
                Button {
                    showRouteSetup = true
                } label: {
                    Label("Edit Journey", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                }
                Button {
                    refreshArrivals()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16))
                    .foregroundColor(tokens.muted)
                    .frame(width: 32, height: 32)
                    .opacity(settings.isLocked ? 0.45 : 1)
            }
            .disabled(settings.isLocked)
        }
    }

    /// R208: the other board styles show a part that could not be fetched as their first notice.
    private var boardDisruptions: [Disruption] {
        guard let unavailableNotice else { return disruptions }
        return [Disruption(category: "Times unavailable", description: unavailableNotice)] + disruptions
    }

    /// R208: a hub whose DLR station (or National Rail board) failed says so, not a list that looks complete.
    private func unavailableBanner(_ notice: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.circle")
                .foregroundColor(Color(hex: "#F0A3B0"))
                .font(.system(size: 13))
                .accessibilityHidden(true)
            Text(notice)
                .font(settings.font.font(size: 12.5 * textScale, weight: .semibold))
                .foregroundColor(Color(hex: "#D9B2B9"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tokens.surface)
        .cornerRadius(12)
        .accessibilityElement(children: .combine)
    }

    private var lockedBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "lock.fill")
                .foregroundColor(tokens.accent)
                .font(.system(size: 13))
            Text("Screen locked — board still updates, nothing can be changed by accident")
                .font(settings.font.font(size: 11 * textScale))
                .foregroundColor(Color(hex: "#C9C9C1"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tokens.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: "#3A3A3C"), lineWidth: 1))
        .cornerRadius(12)
    }

    /// The commute the Board tab is showing, from the same store as the
    /// Commute tab.
    /// Change 214 (R25): the same direction fix as the Commute tab (Change 166: every screen names the same trip).
    private var boardTrip: Trip? { commute.trip(location: location.directionFix(now: AppAmbient.now())) }
    private var boardTripKey: String { boardTrip.map { "\($0.origin.id)>\($0.destination.id)" } ?? "none" }
    private var boardDirectionLabel: String {
        guard let trip = boardTrip else { return settings.commutePeriod.label }
        if trip.isDetour { return "One-off trip" }
        return trip.direction == .toWork ? "To work" : "Home"
    }
    private var boardDirectionSymbol: String {
        guard let trip = boardTrip, !trip.isDetour else { return "mappin.and.ellipse" }
        return trip.direction == .toWork ? "briefcase.fill" : "house.fill"
    }

    /// Point the board at the commute's current origin, with the window
    /// that goes with that direction.
    private func followCommute() {
        syncTripToWatch()
        guard let trip = boardTrip else { return }
        if let direction = trip.direction {
            if let period = CommutePeriod(rawValue: CommuteChoice.boardPeriodName(for: direction)) { settings.commutePeriod = period }
        }
        // The stop the Commute tab boards at, when it is not the origin
        // (field test 2026-10-13: the Board tab showed Charlton's trains
        // while the trip started with the 486 from Anchor and Hope Lane).
        let board = commute.boardingStop(for: trip) ?? trip.origin
        settings.route = Route(origin: board, destination: trip.destination)
        if selectedStation.id != board.id { selectedStation = board }
    }

    /// Tells the Watch which trip this is (Change 10): one-off, to work
    /// or home, with both ends, so it can show the same trip as the phone.
    private func syncTripToWatch() {
        guard let trip = boardTrip else {
            AppAmbient.watch?.setTrip(label: nil, from: nil, to: nil)
            return
        }
        let label = trip.isDetour ? "ONE-OFF TRIP" : (trip.direction == .toWork ? "TO WORK" : "HOME")
        AppAmbient.watch?.setTrip(label: label,
                                                from: lcDisplayName(trip.origin.name),
                                                to: lcDisplayName(trip.destination.name))
    }

    private var routeChip: some View {
        HStack(spacing: 8) {
            // Build 10: this chip is the same direction the Commute tab
            // shows (worked out from where you are and the time), and
            // tapping it flips both - not a separate morning/evening label.
            Button {
                if commute.isConfigured {
                    commute.flip(location: location.directionFix(now: AppAmbient.now()))
                } else {
                    settings.commutePeriod = settings.commutePeriod == .morning ? .evening : .morning
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: boardDirectionSymbol).font(.system(size: 9 * textScale, weight: .bold))
                    Text(boardDirectionLabel)
                        .font(settings.font.font(size: 10 * textScale, weight: .bold))
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 8 * textScale, weight: .bold))
                }
                .foregroundColor(tokens.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minHeight: 30)
                .background(tokens.surface)
                .cornerRadius(100)
            }
            .buttonStyle(.plain)
            .disabled(settings.isLocked)
            .accessibilityLabel("\(boardDirectionLabel). Tap to switch direction.")
            Button { showRouteSetup = true } label: {
                HStack(spacing: 4) {
                    Text("WINDOW \(settings.activeWindowLabel)")
                        .font(settings.font.font(size: 10 * textScale))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8 * textScale, weight: .semibold))
                }
                .foregroundColor(Color(hex: "#8E8E86"))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(tokens.surface)
                .cornerRadius(100)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Commute window \(settings.activeWindowLabel). Edit route.")
        }
    }

    private var routeTitle: some View {
        Button { showRouteSetup = true } label: {
            HStack(spacing: 10) {
                Text(settings.route.origin.name)
                    .font(settings.font.font(size: 21 * textScale, weight: .bold))
                    .foregroundColor(tokens.ink)
                Image(systemName: "arrow.right")
                    .foregroundColor(Color(hex: "#6F6F68"))
                if let destination = settings.route.destination {
                    WordSafeText(text: destination.name, font: settings.font,
                                 size: 21 * textScale, weight: .bold)
                        .foregroundColor(tokens.ink)
                } else {
                    WordSafeText(text: "Set destination", font: settings.font,
                                 size: 21 * textScale, weight: .bold)
                        .foregroundColor(tokens.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var plannedLiveToggle: some View {
        HStack(spacing: 0) {
            Button { if !settings.isLocked { isLiveMode = false } } label: {
                Text("PLANNED")
                    .font(settings.font.font(size: 13 * textScale, weight: .bold))
                    .foregroundColor(isLiveMode ? tokens.muted : tokens.onFill)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(isLiveMode ? Color.clear : tokens.fill)
                    .cornerRadius(9)
            }
            Button { if !settings.isLocked { isLiveMode = true } } label: {
                HStack(spacing: 6) {
                    FreshnessDot(updated: lastUpdated, size: 8)
                    Text("LIVE")
                        .font(settings.font.font(size: 13 * textScale, weight: .bold))
                }
                .foregroundColor(isLiveMode ? tokens.onFill : tokens.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(isLiveMode ? tokens.fill : Color.clear)
                .cornerRadius(9)
            }
        }
        .padding(4)
        .background(tokens.surface)
        .cornerRadius(12)
        .opacity(settings.isLocked ? 0.45 : 1)
        .disabled(settings.isLocked)
    }

    /// The known line name a disruption opens with, if any ("Central line:
    /// severe delays…" → ("Central line", "severe delays…")). Longest key
    /// wins so "elizabeth line" is not cut to "elizabeth". Nil when no
    /// TransitPalette line leads the text.
    static func leadingLine(_ text: String) -> (line: String, rest: String)? {
        let lower = text.lowercased()
        guard let key = TransitPalette.line.keys.sorted(by: { $0.count > $1.count })
            .first(where: { lower.hasPrefix($0) }) else { return nil }
        // "Central line: …" — swallow the word "line" after the name too.
        var after = String(text.dropFirst(key.count))
        if after.lowercased().hasPrefix(" line") { after = String(after.dropFirst(5)) }
        let rest = after.trimmingCharacters(in: CharacterSet(charactersIn: " :-–—"))
        // The chip's name must equal the TransitPalette key so its colour
        // resolves (identityHex matches the whole name), so show the key
        // in title case rather than the raw disruption wording.
        let display = key == "dlr" ? "DLR" : key.capitalized
        return (display, rest)
    }

    private func disruptionBanner(_ disruption: Disruption) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color(hex: "#E2667A"))
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text(disruption.category)
                    .font(settings.font.font(size: 13 * textScale, weight: .bold))
                    .foregroundColor(Color(hex: "#F0A3B0"))
                // Phase 2.6: a line name leading the text becomes that
                // line's chip; the words after it stay as text.
                if let lead = Self.leadingLine(disruption.description) {
                    HStack(spacing: 6) {
                        LineChip(line: lead.line, mode: nil, style: LCStyle(settings: settings, scheme: systemScheme), compact: true)
                        if !lead.rest.isEmpty {
                            Text(lead.rest)
                                .font(settings.font.font(size: 12.5 * textScale))
                                .foregroundColor(Color(hex: "#D9B2B9"))
                        }
                    }
                } else {
                    Text(disruption.description)
                        .font(settings.font.font(size: 12.5 * textScale))
                        .foregroundColor(Color(hex: "#D9B2B9"))
                }
            }
            Spacer()
            Button { if !settings.isLocked { notifyOn.toggle() } } label: {
                Image(systemName: notifyOn ? "bell.fill" : "bell")
                    .foregroundColor(Color(hex: "#F0A3B0"))
            }
            .disabled(settings.isLocked)
        }
        .padding(12)
        .background(Color(hex: "#A6192E").opacity(0.16))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "#A6192E").opacity(0.4), lineWidth: 1))
        .cornerRadius(14)
    }

    // TIME holds "15:07" and STATUS "ON TIME"/"DUE"/"+3 MIN". These are
    // *minimum* widths, not fixed ones — the time must never truncate or
    // wrap, so the column grows to fit it instead (JB, 2026-10-04).
    private static let timeColumnWidth: CGFloat = 58
    private static let statusColumnWidth: CGFloat = 66

    /// Departures actually shown on the board, after the Planned/Live and
    /// All/Route-only filters:
    /// - PLANNED shows the saved route's scheduled board for the active
    ///   commute WINDOW (JB, 2026-10-04) — live departures outside that
    ///   time-of-day window don't belong on a "planned" board.
    /// - LIVE always shows real-time next arrivals regardless of window,
    ///   same as before.
    /// - "Your commuter route only" filters to `settings.isOnRoute`
    ///   either way.
    private var visibleDepartures: [Departure] { routeFilteredBoard.departures }

    /// The departures to list and, when "Your commuter route only" matched none of them, the note saying every row
    /// is shown instead of an empty board that read "No departures" while trains ran (B9, `RouteFilter`).
    private var routeFilteredBoard: (departures: [Departure], note: String?) {
        if !isLiveMode, settings.route.destination != nil { return (plannedDepartures, nil) }
        var rows = departures
        if !isLiveMode {
            rows = rows.filter(isWithinActiveWindow)
        }
        if settings.boardContentMode == .routeOnly {
            let filtered = RouteFilter.apply(rows, isOnRoute: settings.isOnRoute, hasSavedLine: settings.hasSavedLine,
                                                  isOnLine: settings.isOnSavedLine)
            return (filtered.rows, filtered.note)
        }
        return (rows, nil)
    }

    /// Whether a departure's scheduled time-of-day falls inside the
    /// active commute window (Planned mode's filter). Windows that wrap
    /// past midnight aren't something Route Setup's pickers can express,
    /// so this assumes start <= end.
    private func isWithinActiveWindow(_ departure: Departure) -> Bool {
        guard let date = DepartureFormatting.date(fromISO8601: departure.scheduledAt) else { return true }
        return Clock.isWithin(window: settings.activeWindowStartMinutes, settings.activeWindowEndMinutes, at: date)
    }

    // MARK: - Planned window (timetable for the commute window)

    /// The day the window refers to (tomorrow once today's has passed) and
    /// the first minute of it still ahead.
    private var plannedWindow: (day: Date, startMinute: Int, isToday: Bool) {
        Clock.plannedWindow(now: AppAmbient.now(), start: settings.activeWindowStartMinutes, end: settings.activeWindowEndMinutes)
    }

    private var plannedKey: String {
        guard let destination = settings.route.destination else { return "none" }
        let w = plannedWindow
        return "\(settings.route.origin.id)|\(destination.id)|\(Self.dayString(w.day))|\(w.startMinute)|\(settings.activeWindowEndMinutes)|\(settings.journeyPriority.rawValue)"
    }

    private static func dayString(_ date: Date) -> String {
        Clock.dayString(date)
    }

    private func londonMinute(_ date: Date) -> Int {
        Clock.minuteOfDay(date)
    }

    /// Walks the Journey Planner through the window (it returns a few
    /// journeys per request) and keeps every journey that leaves inside it.
    @MainActor
    private func loadPlanned() async {
        guard !isLiveMode, let destination = settings.route.destination else { return }
        let key = plannedKey
        if key == plannedLoadedKey && !plannedFailed { return }
        let w = plannedWindow
        let end = settings.activeWindowEndMinutes
        let day = Self.dayString(w.day)
        let isPreferredMode = settings.journeyPriority == .preferredMode
        plannedLoading = true
        plannedFailed = false
        plannedRoutes = []
        var found: [JourneyRoute] = []
        var minute = w.startMinute
        var answered = false
        for _ in 0..<8 where minute <= end {
            let hhmm = String(format: "%02d%02d", minute / 60, minute % 60)
            guard let routes = try? await AppAmbient.broker.fetchJourneyRoutes(
                from: settings.route.origin.id, to: destination.id,
                modes: isPreferredMode ? settings.enabledModesQueryParam : nil,
                priority: isPreferredMode ? nil : settings.journeyPriority.rawValue,
                time: hhmm, date: day) else { break }
            if Task.isCancelled || key != plannedKey { return }
            answered = true
            var latest = minute
            for route in routes {
                guard let leaves = DepartureFormatting.date(fromISO8601: route.departureTime),
                      Self.dayString(leaves) == day else { continue }
                let m = londonMinute(leaves)
                latest = max(latest, m)
                if m >= w.startMinute, m <= end, !found.contains(where: { $0.id == route.id }) {
                    found.append(route)
                }
            }
            // A broker that ignores the time answers "from now": nothing
            // lands in the window and the clock never advances.
            if latest <= minute { minute += 15 } else { minute = latest + 1 }
            plannedRoutes = found.sorted { $0.departureTime < $1.departureTime }
        }
        plannedRoutes = found.sorted { $0.departureTime < $1.departureTime }
        plannedFailed = !answered
        plannedLoadedKey = key
        plannedLoading = false
    }

    /// Planned journeys as board rows: the time you board the first
    /// train or bus, its line, and where you get off it.
    private var plannedDepartures: [Departure] {
        plannedRoutes.compactMap { route in
            guard let leg = route.legs.first(where: { !$0.isWalking }),
                  let boards = route.plannedBoarding else { return nil }
            let iso = ISO8601DateFormatter().string(from: boards)
            return Departure(line: leg.lineName ?? leg.label, mode: leg.mode ?? "", platform: "",
                             direction: "", destination: leg.to ?? (settings.route.destination?.name ?? ""),
                             expectedAt: iso, scheduledAt: iso,
                             secondsToArrive: max(0, Int(boards.timeIntervalSinceNow)),
                             operatorName: nil, status: nil)
        }
    }

    /// "Direct" / "1 change" for a planned row.
    private func plannedNote(for departure: Departure) -> String? {
        guard !isLiveMode,
              let route = plannedRoutes.first(where: {
                  $0.plannedBoarding.map { ISO8601DateFormatter().string(from: $0) } == departure.scheduledAt
              }) else { return nil }
        let changes = max(0, route.legs.filter { !$0.isWalking }.count - 1)
        let how = changes == 0 ? "Direct" : (changes == 1 ? "1 change" : "\(changes) changes")
        return how
    }

    /// When a planned row's journey reaches the destination ("ARR 17:10").
    private func plannedArrival(for departure: Departure) -> String? {
        plannedRoutes.first(where: {
            $0.plannedBoarding.map { ISO8601DateFormatter().string(from: $0) } == departure.scheduledAt
        }).map { "ARR \(DepartureFormatting.clockTime(fromISO8601: $0.arrivalTime))" }
    }

    private var plannedDayWord: String { plannedWindow.isToday ? "today" : "tomorrow" }

    private var emptyBoardText: String {
        if !isLiveMode, settings.route.destination != nil {
            if plannedLoading { return "Loading the timetable for \(settings.activeWindowLabel)…" }
            if plannedFailed { return "Couldn't load the timetable. Pull down to try again." }
            return "No journeys found leaving \(settings.activeWindowLabel) \(plannedDayWord)"
        }
        return departures.isEmpty ? "No departures" : "No departures match this filter"
    }

    private var boardTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("TIME").frame(minWidth: Self.timeColumnWidth, alignment: .leading)
                // Change 131: "STOP" at a bus or tram stop, never "PLAT".
                let point = routeFilteredBoard.departures.pointColumnHeading
                Text(point.text).lineLimit(1).minimumScaleFactor(0.6).accessibilityLabel(point.spoken)
                    .frame(width: 40, alignment: .leading)
                Text("DESTINATION").frame(maxWidth: .infinity, alignment: .leading)
                Text("STATUS").frame(width: Self.statusColumnWidth, alignment: .trailing)
            }
            .font(settings.font.font(size: 10 * textScale))
            .foregroundColor(Color(hex: "#6F6F68"))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(Rectangle().frame(height: 1).foregroundColor(Color(hex: "#323234")), alignment: .bottom)

            let board = routeFilteredBoard
            if let note = board.note {
                Text(note)
                    .font(settings.font.font(size: 12 * textScale))
                    .foregroundColor(tokens.muted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if board.departures.isEmpty && !isLoading && errorMessage == nil {
                Text(emptyBoardText)
                    .multilineTextAlignment(.center)
                    .font(settings.font.font(size: 13 * textScale))
                    .foregroundColor(tokens.muted)
                    .padding(20)
            }

            // "Grey the rest" only means something when some row is on the route (B9).
            let anyOnRoute = RouteFilter.anyOnRoute(board.departures, isOnRoute: settings.isOnRoute)
            ForEach(board.departures) { departure in
                boardRow(departure, anyOnRoute: anyOnRoute)
            }
        }
        .background(tokens.surface)
        .cornerRadius(16)
    }

    /// PLAT text color: the mockup's light gray (#C9C9C1) reads fine on
    /// Night's dark surface, but is low-contrast on Day's near-white one
    /// — darken it there (JB, 2026-10-04). High Contrast uses ink so the
    /// badge stays pure white-on-black.
    private var platformTextColor: Color {
        switch resolvedTheme {
        case .day: return Color(hex: "#40484F")
        case .highContrast: return tokens.ink
        case .night, .auto: return Color(hex: "#C9C9C1")
        }
    }

    private func boardRow(_ departure: Departure, anyOnRoute: Bool) -> some View {
        let onRoute = settings.isOnRoute(departure)
        let emphasize = settings.boardContentMode == .all && settings.highlightRouteBold && onRoute
        let dim = settings.boardContentMode == .all && settings.dimNonRouteGray
            && RouteFilter.isDimmed(onRoute: onRoute, anyOnRoute: anyOnRoute)
        let rowInk = dim ? tokens.muted : tokens.ink
        let platform = PlatformFormatting.cleanPlatform(departure.platform)

        return HStack(alignment: .center) {
            // Phase 2.1: mode glyph leads the row, before the time (spec §2.1).
            ModeGlyph(badge: ModeBadge.forMode(departure.mode ?? ""), size: 22, style: LCStyle(settings: settings, scheme: systemScheme))
                .frame(width: 30, alignment: .leading)
                .opacity(dim ? 0.5 : 1)
            NavigationLink(destination: CountdownView(departure: departure, station: selectedStation)) {
                VStack(alignment: .leading, spacing: 0) {
                    if isLiveMode && departure.isDelayed {
                        Text(DepartureFormatting.clockTime(fromISO8601: departure.scheduledAt))
                            .font(settings.font.font(size: 12 * textScale))
                            .foregroundColor(Color(hex: "#5C5C56"))
                            .strikethrough()
                    }
                    Text(DepartureFormatting.clockTime(fromISO8601: isLiveMode ? departure.expectedAt : departure.scheduledAt))
                        .font(settings.font.font(size: 16 * textScale, weight: .bold))
                        .foregroundColor(rowInk)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(minWidth: Self.timeColumnWidth, alignment: .leading)
            }
            .buttonStyle(.plain)

            NavigationLink(destination: PlatformBoardView(station: selectedStation, platform: departure.platform, departures: departures)) {
                Text(platform.isEmpty ? "—" : platform)
                    .font(settings.font.font(size: 12 * textScale))
                    .foregroundColor(platformTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .truncationMode(.tail)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tokens.background)
                    .cornerRadius(6)
                    .frame(width: 40, alignment: .leading)
            }
            .buttonStyle(.plain)

            NavigationLink(destination: LineTimelineView(station: selectedStation, departure: departure)) {
                VStack(alignment: .leading, spacing: 3) {
                    WordSafeText(text: departure.destinationWithDirection, font: settings.font,
                                 size: 13.5 * textScale, weight: emphasize ? .heavy : .semibold)
                        .foregroundColor(rowInk)
                    HStack(spacing: 5) {
                        let style = LCStyle(settings: settings, scheme: systemScheme)
                        IdentityChip(line: departure.line, mode: departure.mode, style: style, compact: true)
                        // Chip already shows the line name, so only add text when
                        // there's something beyond that: a planned-time note, or a
                        // direction string. Avoids repeating the line name twice.
                        if let note = plannedNote(for: departure) {
                            Text(note)
                                .font(settings.font.font(size: 11 * textScale))
                                .foregroundColor(dim ? tokens.muted.opacity(0.7) : tokens.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        } else if !departure.direction.isEmpty {
                            Text(departure.direction)
                                .font(settings.font.font(size: 11 * textScale))
                                .foregroundColor(dim ? tokens.muted.opacity(0.7) : tokens.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            // One line, shrink-to-fit: short labels in a narrow column must
            // never split mid-word ("SCHEDUL/ED" at large text sizes).
            Text(statusText(for: departure))
                .font(settings.font.font(size: 12 * textScale, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundColor(statusColor(for: departure))
                .frame(width: Self.statusColumnWidth, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .overlay(Rectangle().frame(height: 1).foregroundColor(Color(hex: "#2B2B2D")), alignment: .bottom)
    }

    /// Product audit 2026-10-06, item J follow-up: this card's time
    /// comes from the Journey Planner (`journeyRoutes`, coordinate-
    /// based), a different data source from the departures board above
    /// it — during the Station Search bus-group bug, a station could
    /// show "No departures" on the board while this card still showed
    /// a plausible-looking time, because the two never agreed with each
    /// other. Rather than make the board defer to the Journey Planner
    /// (or vice versa — neither is strictly more correct), this card
    /// now grays itself out and says so whenever the board itself has
    /// no departures, instead of silently disagreeing with it.
    private var arrivalProjectionCard: some View {
        let planned = !isLiveMode
        // Live: greyed out unless a journey to the destination backs the time.
        let boardHasNoDepartures = planned ? plannedRoutes.isEmpty : (departures.isEmpty || journeyRoutes.isEmpty)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(planned ? "PLANNED ARRIVAL" : "EXPECTED ARRIVAL")
                    .font(settings.font.font(size: 10 * textScale, weight: .bold))
                    .foregroundColor(boardHasNoDepartures ? tokens.muted : Color(hex: "#C9A227"))
                Text(settings.route.destination?.name ?? "")
                    .font(settings.font.font(size: 14 * textScale, weight: .semibold))
                    .foregroundColor(boardHasNoDepartures ? tokens.muted : tokens.ink)
                if boardHasNoDepartures {
                    Text(planned ? "No planned journey in this window"
                         : (departures.isEmpty ? "No live departures to confirm this" : "No journey found to work this out"))
                        .font(settings.font.font(size: 10 * textScale))
                        .foregroundColor(tokens.muted)
                }
            }
            Spacer()
            Text(boardHasNoDepartures ? "—" : projectedArrivalTime)
                .font(settings.font.font(size: 26 * textScale, weight: .bold))
                .foregroundColor(boardHasNoDepartures ? tokens.muted : tokens.ink)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(
            boardHasNoDepartures
            ? LinearGradient(colors: [tokens.surface, tokens.surface],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color(hex: "#2B2214"), tokens.surface],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(hex: "#3A2E1C"), lineWidth: 1))
        .cornerRadius(16)
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 36))
                .foregroundColor(Color(hex: "#FF3B30"))
            Text(message)
                .font(settings.font.font(size: 13 * textScale))
                .foregroundColor(tokens.muted)
                .multilineTextAlignment(.center)
            Button("Retry") { refreshArrivals() }
                .font(settings.font.font(size: 14 * textScale, weight: .semibold))
                .foregroundColor(tokens.onFill)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(tokens.fill)
                .cornerRadius(8)
        }
        .padding(16)
        .background(tokens.surface)
        .cornerRadius(14)
        .padding(.top, 60)
    }

    // MARK: - Status/time derivation (Main.dc.html's liveRows/plannedRows
    // sample-data color mapping: late = #E2667A, on-time = #8FC97A,
    // due/scheduled = #9B9B93 / #6F6F68).

    private var sourceCaption: String {
        let mode = isLiveMode ? "Live" : "Planned"
        guard let lastUpdated else { return isLoading ? "\(mode) — loading…" : "\(mode) — not loaded yet" }
        let time = Self.captionTime.string(from: lastUpdated)
        if lastRefreshFailed { return "\(mode) — update failed, showing \(time)" }
        if !isLiveMode, settings.route.destination != nil {
            return "Planned — timetable for \(plannedDayWord) \(settings.activeWindowLabel)"
        }
        return "\(mode) — updated \(time) · refreshes every 8s"
    }

    private static let captionTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func statusText(for departure: Departure) -> String {
        guard isLiveMode else { return plannedArrival(for: departure) ?? "PLANNED" }
        // Gone or late with no estimate: never "DUE" (R21, R22).
        // Left only if the board that lists it is stale: a fresh fetch (every 8 s) that still lists a train keeps it.
        switch departure.timing(now: AppAmbient.now(), listedAt: lastUpdated) {
        case .left: return "LEFT"
        case .delayed: return "DELAYED"
        case .cancelled: return "CANCELLED"
        default: break
        }
        if departure.liveSecondsToArrive(now: AppAmbient.now()) < 60 { return "DUE" }
        if departure.isDelayed {
            let minutes = lateMinutes(departure)
            return "+\(minutes) MIN"
        }
        return "ON TIME"
    }

    private func statusColor(for departure: Departure) -> Color {
        guard isLiveMode else { return Color(hex: "#6F6F68") }
        if departure.liveSecondsToArrive(now: AppAmbient.now()) < 60 { return Color(hex: "#9B9B93") }
        if departure.isDelayed { return Color(hex: "#E2667A") }
        return Color(hex: "#8FC97A")
    }

    /// Whole minutes the live time has slipped past the scheduled time.
    private func lateMinutes(_ departure: Departure) -> Int {
        departure.lateSeconds / 60
    }

    /// Simplification (flagged per STATUS.md): the Journey Planner's
    /// first route result gives the real projected arrival time when a
    /// destination is set; absent a successful /v1/journey call (e.g.
    /// still loading), falls back to the next departure's own expected
    /// time rather than blocking the whole card on that one extra call.
    private var projectedArrivalTime: String {
        if !isLiveMode, settings.route.destination != nil {
            return plannedRoutes.first.map { DepartureFormatting.clockTime(fromISO8601: $0.arrivalTime) } ?? "—"
        }
        if let route = journeyRoutes.first {
            return DepartureFormatting.clockTime(fromISO8601: route.arrivalTime)
        }
        // Change 15 (2026-10-10): no fallback to the first departure's
        // time - that is when a train LEAVES this station, not when you
        // reach the destination (seen on the phone: Liverpool Street ->
        // Charlton showed "Expected arrival 03:10" = a Central line
        // departure to Hainault).
        return "—"
    }

    /// Loads the board. `silent` (timer, foreground, pull-to-refresh)
    /// keeps the current rows visible and skips the spinner; a full load
    /// (launch, station change, Retry) clears the board first.
    private func refreshArrivals(silent: Bool = false) {
        Task { await loadBoard(silent: silent) }
    }

    @MainActor
    private func loadBoard(silent: Bool) async {
        if silent && (isRefreshing || isLoading) { return }
        let station = selectedStation
        isRefreshing = true
        defer { isRefreshing = false }
        if !silent {
            isLoading = true
            errorMessage = nil
            lastUpdated = nil          // footer says "loading…", not the old station's time
            lastRefreshFailed = false
            departures = []
            disruptions = []
            journeyRoutes = []
            unavailableNotice = nil
        }

        // Labs: new Board loads the board (and feeds the Watch) from its own
        // shared feed: the legacy arrivals and disruptions calls are skipped,
        // so one open board costs one poller (S3 acceptance 7). The journey
        // projection below still runs for the Watch's planned journeys.
        if !newBoardOn {
        do {
            let report = try await AppAmbient.broker.fetchArrivalsReport(for: station.id, modes: settings.enabledModesQueryParam)
            let arrivals = report.departures
            guard station == selectedStation else { return } // station changed mid-load
            departures = arrivals
            unavailableNotice = report.unavailableNotice
            errorMessage = nil
            lastUpdated = AppAmbient.now()
            lastRefreshFailed = false
            // Item I (unified product audit, 2026-10-06): piggyback the
            // Watch Complication's refresh on every successful phone
            // board load, so it stays fresh without the Watch app ever
            // being opened. See PhoneConnectivityManager.
            // pushApplicationContext's doc comment for why this is
            // updateApplicationContext rather than sendMessage.
            // R208 (review): a board missing a mode is not pushed as if whole; the Watch keeps its last board, with its age.
            if report.unavailableNotice == nil {
                AppAmbient.watch?.pushApplicationContext(departures: arrivals, stationName: station.name)
            }
            #if DEBUG
            print("[LC-VERIFY] arrivals OK station=\(station.id) count=\(arrivals.count) silent=\(silent)")
            #endif
        } catch {
            guard station == selectedStation else { return }
            let message = (error as? BrokerError)?.errorDescription ?? "Unknown error: \(error.localizedDescription)"
            if silent && !departures.isEmpty {
                // Keep showing the last good board; the footer says it failed.
                lastRefreshFailed = true
            } else {
                errorMessage = message
            }
            #if DEBUG
            print("[LC-VERIFY] arrivals FAILED station=\(station.id) error=\(message) silent=\(silent)")
            #endif
        }

        // Disruptions and the journey projection are best-effort —
        // neither should blank the board if they fail.
        if let fetched = try? await AppAmbient.broker.fetchDisruptions(for: station.id) {
            disruptions = fetched
        } else if !silent {
            disruptions = []
        }
        }

        if let destination = settings.route.destination {
            // .preferredMode restricts to Settings' enabled modes, same
            // as the board's own arrivals call above; unlike Route
            // Setup's fetchRoutesForCurrentPriority, this doesn't retry
            // unfiltered if that comes back empty — this call is
            // already best-effort (wrapped in `try?`, never blocks the
            // board) feeding just the projectedArrivalTime fallback, so
            // an empty result here simply falls through to the
            // next-departure fallback already in projectedArrivalTime.
            let isPreferredMode = settings.journeyPriority == .preferredMode
            if let routes = try? await AppAmbient.broker.fetchJourneyRoutes(
                from: station.id, to: destination.id,
                modes: isPreferredMode ? settings.enabledModesQueryParam : nil,
                priority: isPreferredMode ? nil : settings.journeyPriority.rawValue
            ) {
                journeyRoutes = routes
            } else if !silent {
                journeyRoutes = []
            }
        } else {
            journeyRoutes = []
        }

        isLoading = false
    }
}

#Preview {
    ContentView().environmentObject(AppSettings(defaults: MemoryKeyValueStore())).environmentObject(CommuteStore(defaults: MemoryKeyValueStore())).environment(RiderLocation(request: {}))
}

#Preview("High Contrast") {
    let s = AppSettings(defaults: MemoryKeyValueStore())
    s.theme = .highContrast
    return ContentView().environmentObject(s).environmentObject(CommuteStore(defaults: MemoryKeyValueStore())).environment(RiderLocation(request: {}))
}

/// Multi-line text that never breaks a word mid-letter: it measures its
/// available width and, if the longest word wouldn't fit at `size`,
/// shrinks the font (down to `minScale`) until it does. Lines still wrap
/// normally between words, e.g. "Walthamstow Central / Underground Station".
struct WordSafeText: View {
    let text: String
    let font: AppFont
    let size: CGFloat
    var weight: Font.Weight = .regular
    var minScale: CGFloat = 0.45
    var alignment: HorizontalAlignment = .leading

    @State private var availableWidth: CGFloat = 0

    private var fittedSize: CGFloat {
        guard availableWidth > 0 else { return size }
        // Font.custom(_:size:) scales with Dynamic Type (relative to
        // .body), so measure at the size it will actually render at —
        // measuring the nominal size let "SCHEDULED" overflow and split
        // on a phone with a larger text size.
        let renderedSize = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        let measuringFont = font.uiFont(size: renderedSize, weight: weight)
        let widestWord = text
            .split(whereSeparator: { $0.isWhitespace })
            .map { (String($0) as NSString).size(withAttributes: [.font: measuringFont]).width }
            .max() ?? 0
        guard widestWord > availableWidth else { return size }
        // 0.98 leaves a hair of slack for rounding in SwiftUI's layout.
        return max(size * minScale, size * (availableWidth / widestWord) * 0.98)
    }

    var body: some View {
        Text(text)
            .font(font.font(size: fittedSize, weight: weight))
            .multilineTextAlignment(alignment == .trailing ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: WordSafeWidthKey.self, value: proxy.size.width)
                }
            )
            .onPreferenceChange(WordSafeWidthKey.self) { availableWidth = $0 }
    }
}

private struct WordSafeWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The departure the legacy tracker opens for a row of the new Board (R89).
struct LegacyTrackTarget {
    let station: Station
    let departure: Departure
}
