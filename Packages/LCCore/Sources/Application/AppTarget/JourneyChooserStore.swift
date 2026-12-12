import Domain
import Foundation
import Observation

/// Settings' routing choice, as the planner is asked: by the enabled modes ("Preferred mode"), or by a priority.
public struct PlannerPreference: Equatable, Sendable {
    /// Settings > Transit Modes as the broker's `modes` param (nil = every mode).
    public let enabledModes: String?
    /// The broker's `priority` param.
    public let priority: String
    /// "Preferred mode": the enabled modes restrict the plan, and no priority is sent.
    public let byPreferredMode: Bool

    public init(enabledModes: String?, priority: String, byPreferredMode: Bool) {
        self.enabledModes = enabledModes; self.priority = priority; self.byPreferredMode = byPreferredMode
    }
}

/// Choose journey: the journeys leaving now between a trip's two ends, and the route the trip follows when the planner
/// did not offer it.
@Observable
@MainActor
public final class JourneyChooserStore {
    public private(set) var options: [JourneyRoute] = []
    public private(set) var loading = true
    @ObservationIgnored private let broker: any BrokerAPI
    @ObservationIgnored private let defaults: any KeyValueStore
    @ObservationIgnored private let now: () -> Date
    /// DEBUG `-qaEditor`: the page opens on the leg editor (the root's launch decision, made by `ScreenStores`).
    public let opensEditor: Bool

    public init(broker: any BrokerAPI, defaults: any KeyValueStore, opensEditor: Bool = false, now: @escaping () -> Date) {
        self.broker = broker; self.defaults = defaults; self.opensEditor = opensEditor; self.now = now
    }

    /// "Save to My Routes": the journey under `name`, stamped now.
    public func saved(_ route: JourneyRoute, name: String, trip: Trip) -> SavedRoute {
        SavedRoute(name: name, route: CommuteRoute(journey: route, trip: trip), createdAt: now())
    }

    /// When a chosen journey starts: its departure, read against now (nil when the planner's time is unreadable).
    public func startAt(_ route: JourneyRoute) -> Date? {
        DepartureFormatting.date(fromISO8601: route.departureTime, near: now())
    }

    /// `preference`: the Planner's one-off search plans under the rider's routing preference and the mode pills'
    /// selection (`modes`, nil = every mode); the Commute tab's own chooser (nil) plans as it always did.
    /// `followed`: the route the trip follows, read once the planner has answered.
    public func load(_ trip: Trip, preference: PlannerPreference?, modes: String?, followed: () -> CommuteRoute?) async {
        loading = true
        let walkOff = !WalkTimeSetting.read(defaults)   // SR-84: walk-time OFF offers what leaves now, without the walk to the stop
        let modesOff = preference != nil && ModeSelection.isNone(param: modes)   // the broker reads modes=none as no filter: not sent
        let from = CommuteRouteResolver.placeID(trip.origin)
        let to = CommuteRouteResolver.placeID(trip.destination)
        let requestModes = preference.flatMap { modes ?? ($0.byPreferredMode ? $0.enabledModes : nil) }
        let priority = preference.flatMap { $0.byPreferredMode ? nil : $0.priority }
        let routes = modesOff ? [] : (try? await broker.fetchJourneyRoutes(
            from: from, to: to, modes: requestModes, priority: priority)) ?? []
        // Walk OFF: a second look from the longest walk earlier, so a vehicle the rider would catch by leaving now is there.
        var extra: [JourneyRoute] = []
        if walkOff, !modesOff, let earlier = WalkTimeSetting.earlierRequestTime(for: routes, now: now()) {
            extra = (try? await broker.fetchJourneyRoutes(
                from: from, to: to, modes: requestModes, priority: priority, time: earlier.time, date: earlier.date)) ?? []
        }
        // The saved route as an option too, when the planner didn't offer it.
        var all = routes + extra
        if let saved = followed(), let resolved = await CommuteRouteResolver(broker: broker).resolve(saved, departing: now()),
           !all.contains(where: { $0.legs.filter { !$0.isWalking }.map(\.label) == resolved.legs.filter { !$0.isWalking }.map(\.label) }) {
            all.insert(resolved, at: 0)
        }
        options = walkOff ? WalkTimeSetting.offOptions(all, now: now()) : all
        loading = false
    }
}

/// The planner's journeys from the board's station to the trip's destination, for the Watch's planned journeys.
@Observable
@MainActor
public final class BoardJourneys {
    public private(set) var routes: [JourneyRoute] = []
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private let broker: any BrokerAPI
    /// The poll's timer (its own threads: see `DeadlineScheduler`).
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    @ObservationIgnored private var poll: DeadlineHandle?
    /// The last silent refresh (for tests to await: the question is out before its answer is taken).
    @ObservationIgnored private(set) var refresh: Task<Void, Never>?
    /// Bumped whenever the poll starts or stops, so a tick for an earlier one does nothing.
    @ObservationIgnored private var polling = 0
    /// What to ask, read at each refresh; nil until the board has started (Change 39: never the placeholder station).
    @ObservationIgnored private var ask: (@MainActor () -> Ask)?
    /// The app is in front.
    @ObservationIgnored private var active = true
    /// The projection's refresh while the board is on screen and the app in front.
    public static let refreshEvery: Duration = .seconds(8)

    /// The board's station, the trip's destination and the planner preference, as the board has them now.
    public struct Ask {
        public let from: Station, to: Station?, preference: PlannerPreference
        public init(from: Station, to: Station?, preference: PlannerPreference) { self.from = from; self.to = to; self.preference = preference }
    }

    public init(broker: any BrokerAPI, deadlines: any DeadlineScheduler) { self.broker = broker; self.deadlines = deadlines }

    // MARK: Kept live

    /// The board has started: from now on the projection is kept live with what `ask` says.
    public func keepLive(_ ask: @escaping @MainActor () -> Ask) { self.ask = ask }

    /// The board came on screen (polls every `refreshEvery`) or left it (stops).
    public func boardShown(_ shown: Bool) {
        polling += 1
        poll?.cancel()
        poll = nil
        if shown { arm() }
    }

    /// The app came to the front (a refresh at once) or left it (the poll asks nothing meanwhile).
    public func setActive(_ active: Bool) {
        self.active = active
        if active { refreshSilently() }
    }

    private func arm() {
        let token = polling
        poll = deadlines.schedule(after: Self.refreshEvery) { [weak self] in
            Task { @MainActor in self?.pollDue(token) }
        }
    }

    func pollDue(_ token: Int) {
        guard token == polling else { return }
        arm()
        refreshSilently()
    }

    private func refreshSilently() {
        guard active, let ask else { return }
        let a = ask()
        refresh = Task { await load(from: a.from, to: a.to, preference: a.preference, silent: true) }
    }

    /// Best effort. `silent` (timer, foreground) keeps the current journeys and skips a refresh already under way; a full
    /// load (launch, station change) clears them first. No destination: none.
    public func load(from station: Station, to destination: Station?, preference: PlannerPreference, silent: Bool) async {
        if silent && isRefreshing { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if !silent { routes = [] }
        guard let destination else {
            routes = []
            return
        }
        // .preferredMode restricts to Settings' enabled modes, same as the board's own arrivals call.
        if let found = try? await broker.fetchJourneyRoutes(
            from: station.id, to: destination.id,
            modes: preference.byPreferredMode ? preference.enabledModes : nil,
            priority: preference.byPreferredMode ? nil : preference.priority
        ) {
            routes = found
        } else if !silent {
            routes = []
        }
    }
}
