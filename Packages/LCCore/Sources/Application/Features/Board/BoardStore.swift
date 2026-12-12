import Domain
import Foundation
import Observation

/// The saved route on the new Board (M0-P1-settings-1): how a departure is judged against it, and what Settings › Boards does
/// with the answer. The host builds it from Settings (`isOnRoute`, `hasSavedLine`, `isOnSavedLine`) when there is a saved
/// route; the store only applies `RouteFilter`.
public struct BoardRouteScope {
    public enum Show: Equatable, Sendable {
        /// "Your commuter route only".
        case routeOnly
        /// "All transits & platforms", with the rows on the route bold and the others grey, each when its toggle is on.
        case all(bold: Bool, gray: Bool)
    }
    public let show: Show
    public let isOnRoute: (Departure) -> Bool
    public let hasSavedLine: Bool
    public let isOnLine: (Departure) -> Bool
    public init(show: Show = .routeOnly, isOnRoute: @escaping (Departure) -> Bool, hasSavedLine: Bool, isOnLine: @escaping (Departure) -> Bool) {
        self.show = show
        self.isOnRoute = isOnRoute
        self.hasSavedLine = hasSavedLine
        self.isOnLine = isOnLine
    }
}

/// A departure row the rider opened on the new Board (R89): the departure as the tracker takes it, and the board's station.
public struct BoardOpenRequest: Sendable {
    public let departure: Departure
    public let stationID: String
    public let stationName: String
    /// The row's direction as the board drew it (R163, Change 179): the trip opened from the row shows the same.
    public let direction: DirectionLabel?
    /// Where the station is, when the board knows it (a QA pin's place); nil: the host's station says.
    public let lat: Double?, lon: Double?
    public init(departure: Departure, stationID: String, stationName: String, direction: DirectionLabel? = nil,
                lat: Double? = nil, lon: Double? = nil) {
        self.departure = departure
        self.stationID = stationID
        self.stationName = stationName
        self.direction = direction
        self.lat = lat; self.lon = lon
    }
}

/// DEBUG QA: `-qaBoardId LBG -qaBoardName "London Bridge"` (and `-qaBoardLat`/`-qaBoardLon`) pins the board to that station
/// for one run. The saved station is not changed, the board follows no other station, and the rider's Watch is not fed.
public struct BoardPin: Sendable, Equatable {
    public let id: String, name: String
    public let lat: Double?, lon: Double?
    public init(id: String, name: String, lat: Double?, lon: Double?) { self.id = id; self.name = name; self.lat = lat; self.lon = lon }

    /// The run's pin, from its launch arguments; nil when there is none.
    public static func qa(_ launch: DebugLaunch) -> BoardPin? {
        guard let id = launch.string(.qaBoardId) else { return nil }
        // A place only with both halves.
        let lat = launch.double(.qaBoardLat), lon = launch.double(.qaBoardLon)
        let both = lat != nil && lon != nil
        return BoardPin(id: id, name: launch.string(.qaBoardName) ?? id, lat: both ? lat : nil, lon: both ? lon : nil)
    }
}

/// The Station Board journey's store (S3.2): it subscribes to the shared
/// feed for the station and tab, keeps the selection (tab, filter, open
/// row), builds the `BoardModel`, and is the only place a board intent acts
/// (ADR-006). No `try?`: provider failures arrive as `LoadState` (F2).
@MainActor
@Observable
public final class BoardStore {
    public private(set) var model: BoardModel
    /// The platform view, when one is open (Platforms tab → a platform).
    public private(set) var platformModel: PlatformViewModel?

    /// Every live departures board (for the Watch relay, AR7; an arrivals
    /// board is never sent as departures).
    @ObservationIgnored public var onLiveBoard: ((BoardData, String) -> Void)?
    /// The header was tapped: choose another station.
    @ObservationIgnored public var onSearch: (() -> Void)?
    /// A departure row was opened (`.openService` / `.openRoute`): start a trip, or open the tracker. Never called for a
    /// row that is not on the current departures board.
    @ObservationIgnored public var onOpenDeparture: ((BoardOpenRequest) -> Void)?

    /// Whether the app is locked. While it is, only scrolling and the lock respond: the store acts on no intent (a row
    /// tap, "Stops", a tab, a filter, search).
    @ObservationIgnored public var isLocked: () -> Bool = { false }

    @ObservationIgnored private let hub: BoardFeedHub
    /// The station list shipped in the app, for names the broker sends as ids (Device loads it).
    @ObservationIgnored private let gazetteer: StationGazetteer?
    @ObservationIgnored private let provider: any TransitProvider
    @ObservationIgnored private var stationID: String
    @ObservationIgnored private var stationName: String
    @ObservationIgnored private var modes: String?
    /// M0-FIX1: the modes the broker says the station serves (nil when it said nothing, or for a saved station); with the id's own
    /// prefix they say which of Settings' switched-off modes this stop is in. The host sets it with the station.
    @ObservationIgnored public var stationModes: [String]?
    @ObservationIgnored private var tab: BoardTab = .departures
    @ObservationIgnored private var filter: BoardFilter = .all
    @ObservationIgnored private var expanded: String?
    @ObservationIgnored private var openPlatform: String?
    /// Times the 250 ms in which station changes collapse into the last one.
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    @ObservationIgnored private var pendingStation: Task<Void, Never>?
    @ObservationIgnored private var capabilities: BrokerStatus = .baseline
    @ObservationIgnored private var rawState: LoadState<BoardData> = .loading
    /// What the board shows: the answer, narrowed to the saved route when Settings > Boards says "Your commuter route only".
    private var state: LoadState<BoardData> { rawState.map(routeScoped) }
    /// M0-P1-settings-1: the saved route and what Settings > Boards does with it. nil (no saved route) shows every row, unmarked. Set by the host,
    /// which calls `routeScopeChanged()` when the saved route changes.
    @ObservationIgnored public var routeScope: BoardRouteScope? {
        didSet { routeScopeChanged() }
    }
    @ObservationIgnored private(set) var subscription: Task<Void, Never>?
    @ObservationIgnored private var feed: BoardFeed?
    /// S3 acceptance 10: ends the cold-start interval begun when this store was made (once, at the first live board).
    @ObservationIgnored private var firstBoard: (@Sendable (_ rows: Int) -> Void)?
    /// R150: the last departures boards shown (oldest first), each as its rows by id, so a tap on a row of an earlier answer
    /// can find its row in the current one.
    @ObservationIgnored private var recentBoards: [[(id: String, row: BoardRowWire)]] = []
    /// R150: the last tap was on a departure the current board no longer has; said until the rider's next move (any intent) or
    /// a change of station or of the tab's kind, never just because the next poll arrived (N1).
    @ObservationIgnored private var departureChanged = false
    /// A tap on a row of an earlier answer matches a row of the current one within this many seconds of its time.
    static let sameDepartureWithin: TimeInterval = 90
    /// Change 227: the line statuses behind the board's service notices.
    @ObservationIgnored let notices: ServiceNoticeFeed
    /// A QA run's pinned station (`BoardPin`); nil in every rider's run.
    @ObservationIgnored private let pin: BoardPin?

    /// `pin`: a QA run's pinned station, shown instead of `stationID`/`stationName`.
    public init(hub: BoardFeedHub, provider: any TransitProvider, stationID: String, stationName: String, modes: String?,
                pin: BoardPin? = nil, notices: ServiceNoticeFeed? = nil, gazetteer: StationGazetteer?,
                milestones: any BoardMilestones = NoBoardMilestones(), deadlines: any DeadlineScheduler, now: @escaping () -> Date) {
        let id = pin?.id ?? stationID, name = pin?.name ?? stationName
        self.pin = pin
        self.gazetteer = gazetteer
        self.hub = hub
        self.provider = provider
        self.deadlines = deadlines
        self.firstBoard = milestones.firstBoardBegan()
        self.notices = notices ?? ServiceNoticeFeed(provider: provider, now: now)
        self.stationID = id
        // A raw id is never a name (KL5): the station list names a place the caller named by its id.
        let shownName = StationDisplayName.shown(name: name, id: id, gazetteer: gazetteer)
        self.stationName = shownName
        self.modes = modes
        self.model = BoardModel.make(
            stationName: shownName, isNationalRail: BoardRequest(stationID: id).isNationalRail,
            state: .loading, capabilities: .baseline, tab: .departures, filter: .all, expandedRowID: nil,
            stationGlyph: Self.glyph(forStationID: id), modesOff: ModeSelection.isNone(param: modes))
    }

    /// What the station's id says it is (a bus stop, a Tube station), for the header while the rows say nothing; nil when the id
    /// says nothing. Only the id: `modes` is the rider's filter for the request, not what the station serves (N9, K23).
    static func glyph(forStationID id: String, modes: [String]? = nil) -> StationGlyph? {
        let glyph = StationGlyph.lead(for: Station(id: id, name: "", modes: modes))
        return glyph == .neutral ? nil : glyph
    }

    public var request: BoardRequest {
        BoardRequest(stationID: stationID, kind: tab == .arrivals ? .arrivals : .departures, modes: modes)
    }

    /// Start (or keep) the subscription. Capabilities are read once.
    public func start() {
        guard subscription == nil else { return }
        Task {
            capabilities = await provider.capabilities()
            rebuild()
        }
        subscribe()
    }

    /// The setting or the saved route changed: redraw from the last answer, no new request.
    public func routeScopeChanged() { rebuild() }

    /// Departures boards only (an arrivals board is not about where the rider is going). The legacy boards' own rule
    /// (`RouteFilter`, B9): rows on the route; else the saved line's rows with a note; else (destination text only) every row
    /// with a note.
    private func routeScoped(_ data: BoardData) -> BoardData {
        guard let result = routeResult(data) else { return data }
        return result.rows.count == data.board.rows.count ? data : data.replacing(rows: result.rows)
    }

    private func routeResult(_ data: BoardData) -> (rows: [BoardRowWire], note: String?)? {
        guard let scope = routeScope, scope.show == .routeOnly, !data.board.isArrivals else { return nil }
        return RouteFilter.apply(data.board.rows, isOnRoute: { scope.isOnRoute($0.departure) }, hasSavedLine: scope.hasSavedLine,
                                 isOnLine: { scope.isOnLine($0.departure) })
    }

    /// What "Bold your route" and "Gray everything else" ask of each row of the departures board; empty when nothing is marked.
    private func routeMarks(_ data: BoardData) -> [RouteMark?] {
        guard let scope = routeScope, case .all(let bold, let gray) = scope.show, !data.board.isArrivals else { return [] }
        return RouteFilter.marks(data.board.rows, isOnRoute: { scope.isOnRoute($0.departure) }, bold: bold, gray: gray)
    }

    public func stop() {
        subscription?.cancel()
        subscription = nil
        feed = nil
    }

    /// Another station (or modes): the selection resets, the feed changes.
    /// Changes within 250 ms of each other collapse into the last one: at
    /// launch the app sets the saved station and then the commute's at
    /// once, and only the second should cost a request.
    /// The host's station changed: the board follows it (and what it serves), unless a QA run pinned it.
    public func follow(_ station: Station, modes: String?) {
        guard pin == nil else { return }
        stationModes = station.modes
        setStation(id: station.id, name: station.name, modes: modes)
    }

    public func setStation(id: String, name: String, modes: String?) {
        guard pin == nil else { return }
        pendingStation?.cancel()
        pendingStation = Task { [weak self, deadlines] in
            do {
                try await deadlines.pause(for: .milliseconds(250))
            } catch {
                return // superseded
            }
            self?.applyStation(id: id, name: name, modes: modes)
        }
    }

    func applyStation(id: String, name rawName: String, modes: String?) {
        guard pin == nil else { return }
        let name = StationDisplayName.shown(name: rawName, id: id, gazetteer: gazetteer)
        guard id != stationID || modes != self.modes || name != stationName else { return }
        let newBoard = id != stationID || modes != self.modes
        stationID = id
        stationName = name
        self.modes = modes
        if newBoard {
            tab = .departures
            filter = .all
            expanded = nil
            openPlatform = nil
            recentBoards = []
            departureChanged = false
            rawState = .loading
            // Only a running board resubscribes (a stopped store stays stopped).
            if subscription != nil { resubscribe() }
        }
        rebuild()
    }

    public func send(_ intent: Intent) {
        guard !isLocked() else { return }
        departureChanged = false
        switch intent {
        case .selectTab(let t):
            // Only a tab the model offers (Arrivals needs the capability).
            guard model.tabs.contains(t) else { break }
            let kindChanges = (t == .arrivals) != (tab == .arrivals)
            tab = t
            filter = .all
            if kindChanges {
                recentBoards = []
                departureChanged = false
                rawState = .loading
                resubscribe()
            }
        case .setFilter(let f):
            filter = f
        case .selectRow(let id):
            expanded = expanded == id ? nil : id
        case .refresh, .retry:
            Task { await refresh() }
        case .search:
            onSearch?()
        case .openPlatform(let p):
            openPlatform = p
        case .closePlatform:
            openPlatform = nil
        case .openRow(let id):
            openRow(id: id)
        case .openService(let serviceId):
            openDeparture { BoardRowIdentity.serviceID($0) == serviceId }
        case .openRoute(let line, let vehicleId):
            if let vehicleId {
                openDeparture { BoardRowIdentity.vehicleID($0) == vehicleId && BoardRowIdentity.displayLine($0) == line }
            }
        case .toggleFavourite, .toggleLock, .setQuery, .openBoard, .dismiss, .trip, .commute:
            break // not board-store intents (find a board has its own store)
        }
        rebuild()
    }

    /// A tap on a row (R89): opens that exact row's departure, found by the row's own id (`BoardRowIdentity.keyed`, "#n"
    /// included), never by a service or vehicle that merely matches. A row that has left the board opens nothing and says "That
    /// departure has changed" (a row with a service or vehicle id is gone with that id; only a row whose id is made of its
    /// own time is followed to its moved time, see `rowForTap`). Where a
    /// departure cannot be opened (the arrivals tab, no handler, nothing loaded) the tap expands the row, as `selectRow`.
    private func openRow(id: String) {
        guard let onOpenDeparture, tab == .departures, let data = state.value, !data.board.isArrivals else {
            expanded = expanded == id ? nil : id
            return
        }
        guard let row = rowForTap(id: id, in: data) else { return }
        onOpenDeparture(request(row))
    }

    /// The raw row a tap on `id` means. The current board's own row with that id; else (R150: a row with NO service and NO
    /// vehicle id carries its time in its id, so a refresh that moved the time changed the id under the rider's finger) the
    /// nearest such time-keyed row of the same line and destination, within 90 s of the time the tapped row had in an
    /// earlier answer. A row WITH a service or vehicle id has a stable id: if it is gone the vehicle is gone, and a
    /// neighbouring train of the same line and destination is a different vehicle, never opened as if it were the tapped
    /// one (B1). With no match, or an id no remembered answer had (N2), the board says "That departure has changed".
    private func rowForTap(id: String, in data: BoardData) -> BoardRowWire? {
        let current = BoardRowIdentity.keyed(data.board.rows)
        if let hit = current.first(where: { $0.id == id }) { return hit.row }
        var found: (id: String, row: BoardRowWire)?
        for board in recentBoards.reversed() {
            found = board.first(where: { $0.id == id })
            if found != nil { break }
        }
        guard let earlier = found else { departureChanged = true; return nil }
        guard Self.isTimeKeyed(earlier.row) else { departureChanged = true; return nil }
        let line = BoardRowIdentity.displayLine(earlier.row), destination = earlier.row.shownDestination
        let wanted = Self.time(of: earlier.row)
        let near = current.compactMap { pick -> (row: BoardRowWire, gap: TimeInterval)? in
            guard Self.isTimeKeyed(pick.row), BoardRowIdentity.displayLine(pick.row) == line, pick.row.shownDestination == destination,
                  let wanted, let at = Self.time(of: pick.row) else { return nil }
            let gap = abs(at.timeIntervalSince(wanted))
            return gap <= Self.sameDepartureWithin ? (pick.row, gap) : nil
        }
        if let best = near.min(by: { $0.gap < $1.gap }) { return best.row }
        departureChanged = true
        return nil
    }

    /// A row whose id is made of what it says, including its time (no service id, no vehicle id).
    private static func isTimeKeyed(_ row: BoardRowWire) -> Bool {
        BoardRowIdentity.serviceID(row) == nil && BoardRowIdentity.vehicleID(row) == nil
    }

    private static func time(of row: BoardRowWire) -> Date? {
        DepartureFormatting.date(fromISO8601: row.scheduledAt.isEmpty ? row.expectedAt : row.scheduledAt)
    }

    /// Opens the raw row the board lists now that `matches` (exact ids only): never a loading, failed, empty or arrivals
    /// board, never a row that has left the board, never a guess. Of several matches the one the rider has open wins,
    /// else the first.
    private func openDeparture(where matches: (BoardRowWire) -> Bool) {
        guard let onOpenDeparture, tab == .departures, let data = state.value, !data.board.isArrivals else { return }
        let candidates = BoardRowIdentity.keyed(data.board.rows).filter { matches($0.row) }
        guard let pick = candidates.first(where: { $0.id == expanded }) ?? candidates.first else { return }
        onOpenDeparture(request(pick.row))
    }

    /// The row as the trip opens it: its departure, and its direction as the board drew it (R163).
    private func request(_ row: BoardRowWire) -> BoardOpenRequest {
        BoardOpenRequest(departure: row.departure, stationID: stationID, stationName: stationName,
                         direction: row.shownDirection(destination: row.shownDestination), lat: pin?.lat, lon: pin?.lon)
    }

    public func refresh() async {
        await feed?.refresh()
    }

    // MARK: Service notices (Change 227)

    /// The lines on the board, boarded here, onward along each line.
    private var noticeRides: [ServiceNotices.Ride] {
        ServiceNotices.boardRides(state.value?.board.rows ?? [], stopID: stationID)
    }

    /// Asks for the status of the board's lines (the feed asks again only after two minutes), then redraws.
    @ObservationIgnored private(set) var noticesLoad: Task<Void, Never>?
    private func loadNotices() {
        let ids = noticeRides.map(\.lineID)
        guard !ids.isEmpty else { return }
        let station = stationID
        noticesLoad = Task { [weak self, notices] in
            guard await notices.load(ids), let self, self.stationID == station else { return }
            self.rebuild()
        }
    }

    // MARK: Plumbing

    private func resubscribe() {
        stop()
        subscribe()
    }

    private func subscribe() {
        let req = request
        subscription = Task { [weak self, hub] in
            let feed = await hub.feed(for: req)
            guard let self, !Task.isCancelled else { return }
            self.feed = feed
            for await s in await feed.updates() {
                guard !Task.isCancelled else { break }
                self.receive(s, for: req)
            }
        }
    }

    private func receive(_ s: LoadState<BoardData>, for req: BoardRequest) {
        guard req == request else { return } // a late update from the previous board
        if let old = state.value, !old.board.isArrivals {
            // Only a board whose rows differ from the last one kept: three identical polls must not push the answer the
            // rider was looking at out of the memory.
            let rows = BoardRowIdentity.keyed(old.board.rows)
            if recentBoards.last?.map({ $0.id }) != rows.map({ $0.id }) { recentBoards.append(rows) }
            if recentBoards.count > 4 { recentBoards.removeFirst() }
        }
        rawState = s
        rebuild()
        loadNotices()
        if case .loaded(let d) = s {
            firstBoard?(d.board.rows.count)
            firstBoard = nil
            // A QA run pinned to another station must not change the rider's Watch.
            if req.kind == .departures, pin == nil { onLiveBoard?(d, stationName) }
        }
    }

    private func rebuild() {
        let isNR = BoardRequest(stationID: stationID).isNationalRail
        if tab == .arrivals && !(isNR && capabilities.has(.arrivalsBoard)) { tab = .departures }
        model = BoardModel.make(
            stationName: stationName, isNationalRail: isNR, state: state, capabilities: capabilities,
            tab: tab, filter: filter, expandedRowID: expanded, stationGlyph: Self.glyph(forStationID: stationID, modes: stationModes),
            modesOff: ModeSelection.isNone(param: modes),
            hiddenModes: ModeSelection.hiddenModes(stationID: stationID, stationModes: stationModes, param: modes),
            routeMarks: state.value.map(routeMarks) ?? [])
        model.notices = notices.notices(noticeRides)
        if let data = rawState.value, let note = routeResult(data)?.note {
            model.notices.insert(ShownNotice(kind: .routeFallback, id: "board-route-fallback", lineID: "", lineName: "", status: "",
                                             headline: note, detail: nil, display: .collapsed), at: 0)
        }
        if departureChanged {
            model.notices.insert(ShownNotice(kind: .departureChanged, id: "board-departure-changed", lineID: "", lineName: "", status: "",
                                             headline: "", detail: nil, display: .collapsed), at: 0)
        }
        filter = model.selectedFilter
        expanded = model.expandedRowID
        platformModel = openPlatform.flatMap { model.platformView($0) }
        if platformModel == nil { openPlatform = nil }
    }
}
