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
    /// The planner's journeys from the board's station to the trip's destination, for the Watch's planned journeys.
    @State private var journeyRoutes: [JourneyRoute] = []
    @State private var selectedStation = Station(id: "940GZZLUEUS", name: "Euston")
    /// Set once `startBoard()` has replaced the Euston placeholder above with
    /// the saved station and commute. Until then nothing refreshes, so the
    /// Watch is never fed the placeholder (Change 39).
    @State private var boardStarted = false
    @State private var showStationSearch = false
    /// The Station Board's store, made once; it shares the app's one feed hub (S3.2).
    @State private var boardStore: BoardStore?
    /// Find a board (the new board's station picker), made per presentation.
    @State private var findStore: FindBoardStore?
    /// Change 239: the Stations tab's Find / Near me; made on first use.
    @State private var nearMeStore: NearMeStore?
    @State private var nearMeFix: LocationFix?
    // T6: Theme Lab (DEBUG QA tool, `-themeLab` / `-qaScreen`) not carried: J item.
    @Environment(\.scenePhase) private var scenePhase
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
    /// The journey projection's refresh while the app is in the foreground: every this many nanoseconds.
    private static let refreshEvery: UInt64 = 8_000_000_000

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
                SmartStartSheet(station: smartStation, knownDirection: smartDirection) { showSmartStart = false }
                    .liveLook(AppAmbient.liveLook)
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
        // (only a page scrolls up and down; nothing else responds), the On board pill and the trip screen are every rider's.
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
        .liveLook(AppAmbient.liveLook)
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
        .liveLook(AppAmbient.liveLook)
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
            nearMeTab.tabItem { tabLabel("Near Me", "mappin.and.ellipse", id: A11yID.tabStations) }.tag(AppTab.nearby)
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
    private var plannerPlaceholder: some View { PlannerView().liveLook(AppAmbient.liveLook) }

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

    /// DEBUG: a `-qaBoardId` run pins the board to that station.
    private var qaBoardOverride: Bool {
        #if DEBUG
        return AppAmbient.launch.string(.qaBoardId) != nil
        #else
        return false
        #endif
    }

    private var boardTab: some View {
        boardScreen
        // Lifecycle of the board: load at launch, follow the station, modes and scene phase.
        .task { startBoard() }
        .onChange(of: boardTripKey) { _ in followCommute() }
        .onChange(of: commute.boardingStopID) { _ in followCommute() }
        .onChange(of: journeyRoutes.map(\.id)) { _ in AppAmbient.watch?.setJourneys(journeyRoutes) }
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
            refreshJourneys()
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
            refreshJourneys()
        }
        .onChange(of: settings.boardContentMode) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.selectedLineName) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.destinationStationName) { _ in boardStore?.routeScope = boardRouteScope }
        .onChange(of: settings.journeyPriority) { _ in
            // Re-fetch the journey projection under the newly chosen priority.
            refreshJourneys()
        }
        // Keep the projection live while open, and at once on returning to the foreground.
        .task {
            // A UI wait (Task.sleep), not a run-loop timer; cancelled when the board leaves the screen.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.refreshEvery)
                if Task.isCancelled { break }
                if scenePhase == .active, boardStarted { refreshJourneys(silent: true) }
            }
        }
        .onChange(of: scenePhase) { phase in
            // The board's feeds poll only while the app is in front.
            AppAmbient.setActive(phase == .active)
            if phase == .active, boardStarted { refreshJourneys(silent: true) }
        }
    }

    private var boardScreen: some View {
        NavigationView {
            Group {
                if let store = boardStore {
                    NewBoardScreen(store: store)
                } else {
                    ProgressView()
                }
            }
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

    /// Settings > Boards "Your commuter route only" (M0-P1-settings-1); nil for "All transits & platforms".
    private var boardRouteScope: BoardRouteScope? {
        guard settings.boardContentMode == .routeOnly else { return nil }
        return BoardRouteScope(isOnRoute: { [settings] in settings.isOnRoute($0) }, hasSavedLine: settings.hasSavedLine,
                               isOnLine: { [settings] in settings.isOnSavedLine($0) })
    }

    private func makeFindStore() {
        guard findStore == nil else { return }
        let store = FindBoardStore(provider: AppAmbient.provider, favourites: settings.savedStations, search: AppAmbient.search, recents: AppAmbient.recents,
                                       now: { AppAmbient.now() })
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
        // QA: `-qaBoardId LBG -qaBoardName "London Bridge"` opens the board on that station for one run; the saved
        // station is not changed (see qaBoardOverride).
        if qaBoardOverride, let qaID = AppAmbient.launch.string(.qaBoardId) {
            id = qaID
            name = AppAmbient.launch.string(.qaBoardName) ?? qaID
        }
        #endif
        let store = BoardStore(
            hub: AppAmbient.hub, provider: AppAmbient.provider,
            stationID: id, stationName: name,
            modes: settings.enabledModesQueryParam, gazetteer: AppAmbient.gazetteer, milestones: AppAmbient.boardMilestones,
            now: { AppAmbient.now() })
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

    /// A departure row was opened on the Board (R89): the new trip starts (not yet on board, origin `.newBoard`).
    /// Nothing happens while the app is locked.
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
        tripRoot?.bridge.trackFromBoard(station: station, departure: departure, lineID: lineID, direction: request.direction)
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
        AppAmbient.watch?.currentStation = selectedStation
        AppAmbient.watch?.enabledModesQueryParam = settings.enabledModesQueryParam
        // The board's feed feeds the Watch from launch (Change 39), even while the app opens on Commute.
        makeBoardStore()
        boardStore?.start()
        refreshJourneys()
    }

    /// Change 239 (E3): the Stations tab is Find / Near me (Change 229's smart search), in the live Look (`LiveLook.shared`, Change 295).
    private var nearMeTab: some View {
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

    /// Home or Work from a station that is not that place.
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
                                       now: { AppAmbient.now() })
            find.modesParam = settings.enabledModesQueryParam
            let store = NearMeStore(provider: AppAmbient.provider, find: find, cache: AppAmbient.nearbyCache,
                                    settings: nearMeSettings(), boardModes: { [settings] in settings.boardModesQueryParam(for: $0) },
                                    now: { AppAmbient.now() })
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

    private var settingsTab: some View {
        // Settings S0 (2026-10-07): SettingsHubView owns its own
        // NavigationStack (for commute.settingsPath, incl. -qaSettings
        // deep links), so it replaces the NavigationView{SettingsView()}
        // wrapper rather than nesting inside it.
        // K82A: in the live look, so the hub, its pages and its bar draw in the look (a dark-only look is no light page).
        SettingsHubView().liveLook(AppAmbient.liveLook)
    }

    /// The commute the Board tab is showing, from the same store as the
    /// Commute tab.
    /// Change 214 (R25): the same direction fix as the Commute tab (Change 166: every screen names the same trip).
    private var boardTrip: Trip? { commute.trip(location: location.directionFix(now: AppAmbient.now())) }
    private var boardTripKey: String { boardTrip.map { "\($0.origin.id)>\($0.destination.id)" } ?? "none" }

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

    /// The journey projection (best-effort). `silent` (timer, foreground) keeps the current journeys and skips a refresh
    /// already under way; a full load (launch, station change) clears them first.
    private func refreshJourneys(silent: Bool = false) {
        Task { await loadJourneys(silent: silent) }
    }

    @MainActor
    private func loadJourneys(silent: Bool) async {
        if silent && isRefreshing { return }
        let station = selectedStation
        isRefreshing = true
        defer { isRefreshing = false }
        if !silent { journeyRoutes = [] }

        guard let destination = settings.route.destination else {
            journeyRoutes = []
            return
        }
        // .preferredMode restricts to Settings' enabled modes, same as the board's own arrivals call.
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
