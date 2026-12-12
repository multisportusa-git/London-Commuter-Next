import Foundation

// Change 169 (Phase B item 3): the Commute tab as one pure function, so the legacy CommuteView can be replaced rather
// than patched. CommuteView today works the trip out in CommuteStore, follows a saved route through
// CommuteRouteResolver, and asks LeaveByModel for the board, each with its own copy of "which trip" and "how fresh".
// Here one evaluation reads the saved places and routes, the clock, the lock and the live answers, and returns the
// whole screen: which way (and why), the journey context (Change 166), the route followed and its label, the next
// departures for it, the Leave-by hero, the alerts slot, and which state it is in (setup, loading, live, stale,
// offline, refused; locked on top of any of them). What to fetch next is in `needs`; the app fetches and calls again.

/// The Commute screen's state. Built only by `CommuteModel.screen(_:)`.
public struct CommuteScreen: Sendable {
    public enum Phase: Sendable, Equatable {
        /// No Home or Work saved (and no one-off trip): the first-run screen. Nothing is ever saved from here.
        case setup(missingHome: Bool, missingWork: Bool)
        /// The board for this trip has not answered yet (cold launch, after the app was killed, after a flip).
        case loading
        /// The board answered within `CommuteModel.liveFor`.
        case live
        /// The last good board, from `asOf` (the provider failed this time, or polling stopped and it aged).
        case stale(asOf: Date)
        /// No network. The last good board, if one is held, is from `lastGoodAt`.
        case offline(lastGoodAt: Date?)
        /// The provider refused the board and nothing older is held.
        case refused(Reason)
    }

    /// What decided the trip.
    public enum Basis: Sendable, Equatable {
        /// Nearer Home or Work (a recent fix).
        case location
        /// The London time of day (no usable fix).
        case clock
        /// The rider flipped it.
        case manual
        /// A one-off trip set with "Going somewhere else".
        case detour
        /// A route built for this trip only, between its own places.
        case thisTripOnly
    }

    /// The controls that respond. Empty while locked (only scrolling and the lock respond, JB 14 Oct).
    public enum Action: String, Sendable, CaseIterable {
        /// Switch to the other way (the commute only).
        case flip
        /// End the detour or the this-trip-only route.
        case endTrip
        /// Open Choose journey for this trip.
        case chooseJourney
        /// Edit Home, Work and the saved routes (Settings).
        case editPlaces
        /// "Going somewhere else today?"
        case goElsewhere
        /// Pull to refresh.
        case refresh
        /// Open a departure's journey.
        case openRow
    }

    /// What the app should plan: the chosen route leg by leg, or TfL's fastest between the trip's ends.
    public struct PlanRequest: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case chosen(CommuteSavedRoute)
            case fastest
        }
        public let origin: Station
        public let destination: Station
        public let kind: Kind
        /// The answer must carry this key (`CommuteAnswer.key`) to be shown.
        public let key: String

        public init(origin: Station, destination: Station, kind: Kind, key: String) {
            self.origin = origin; self.destination = destination; self.kind = kind; self.key = key
        }
    }

    /// What the app should fetch for this screen.
    public struct Needs: Sendable, Equatable {
        public var plan: PlanRequest?
        /// The board to fetch: the planner's boarding stop, else the route's or trip's origin.
        public var board: Station?
        /// Lines of the followed route, for line status.
        public var statusLines: [String]
    }

    /// The Leave-by hero when there is a train or bus to aim for.
    public struct LeaveHero: Sendable {
        public enum When: Sendable, Equatable {
            /// Leave at this time.
            case leaveAt(Date)
            case leaveNow
            /// At the stop: it is due, board it.
            case boardNow
            /// At the stop: wait for it.
            case wait(until: Date?)
            /// No walk time known: the departure's time, but no leave time.
            case walkUnknown
        }
        /// The arrival the hero names (CommuterCopy: "Arrive Wyndcliff Road 09:42").
        public struct Arrival: Sendable, Equatable {
            public let place: Station
            public let time: Date
            public let approximate: Bool
            /// The plan's arrival shifted by the board's estimate (`TripPlan.arrival`): live only while both the plan
            /// and the board are (re-review of #227: never stale as live).
            public let isLive: Bool
            /// When it was true: the older of the plan's and the board's times (nil when neither is known).
            public let asOf: Date?
        }
        public let row: LeaveBy.Row
        public let when: When
        /// Where the rider leaves from (CommuterCopy: "Leave Charlton Park Road").
        public let leavePlace: Station
        /// nil when the plan can't time it.
        public let arrive: Arrival?
        /// From a live board. false: from the last good board (show its age; never as live).
        public let isLive: Bool
        public let asOf: Date?
    }

    public enum Hero: Sendable {
        /// Nothing to say yet (setup, or the plan or board still loading).
        case none
        case leave(LeaveHero)
        /// Nothing catchable: the plan's own departure as it is, or the plan's next ride by the timetable.
        case fallback(LeaveBy.Fallback)
        /// No plan for this trip: refused (no journey, bad stop) or offline with none held.
        case cannotPlan(Reason)
    }

    public enum AlertsState: Sendable {
        /// Line status not fetched yet.
        case notChecked
        /// Checked: nothing reported, as of then.
        case clear(asOf: Date)
        case disruptions([Disruption], asOf: Date)
        /// Could not check (refused or offline with nothing held): never shown as "no disruptions".
        case couldNotCheck(Reason)
    }

    public struct Alerts: Sendable {
        public var state: AlertsState
        /// R100: a line the rider chose that the planner didn't offer, and what is shown instead.
        public var notes: [String]
    }

    public let phase: Phase
    public let isLocked: Bool
    public let actions: Set<Action>
    /// The trip and the route followed (Change 166). nil only in `.setup`.
    public let context: JourneyContext?
    public let basis: Basis?
    public let needs: Needs
    /// The board's honesty line (live, stale with its time, offline, refused, loading).
    public let freshness: TripFreshness
    /// The plan's honesty line: the route, the card and the hero's arrival come from the plan, which can be old while
    /// the board is live (review of #227). `.loading` until the plan answers.
    public let planFreshness: TripFreshness

    /// Board and plan both live: only then is the whole screen live.
    public var isFullyLive: Bool { phase == .live && planFreshness.kind == .live }
    /// The route followed (the planner's first answer), for the journey card.
    public let route: JourneyRoute?
    /// The journey card's source label (CommuterCopy: "Your morning route", "TfL's fastest", or the R103 fallback);
    /// nil while no route is shown.
    public let card: JourneyContext.Card?
    /// The next departures for the followed route (capped at `CommuteModel.departureLimit` from the first catchable).
    public let departures: [LeaveBy.Row]
    /// No departure could be tied to the plan, so `departures` lists the whole board (as information only).
    public let unmatchedBoard: Bool
    public let hero: Hero
    public let alerts: Alerts
    /// "Going somewhere else today?" / "... tonight?" (R101; CommuterCopy has the words).
    public let elsewhereTonight: Bool
    /// The board is empty because Settings > Transit Modes switched its rows off (the hero says so).
    public internal(set) var boardModesHidden = false

    public var direction: CommuteDirection? { context?.direction }
    public var header: JourneyContext.Header? { context?.header }
    /// Seconds since the shown board was true; nil with no board.
    public func dataAge(now: Date) -> TimeInterval? { freshness.age(now: now) }
}

/// The Commute tab's model: pure, `Sendable`, no I/O. The same inputs always give the same screen.
public struct CommuteModel: Sendable {
    /// A board older than this is not live (the tab polls every 8 s, so this is several missed polls).
    public var liveFor: TimeInterval
    /// A location fix older than this does not decide the direction (the clock does).
    public var fixMaxAge: TimeInterval
    /// A flip sticks this long (CommuteStore.manualHold).
    public var manualHold: TimeInterval
    /// A detour lasts this long (CommuteStore.detourHold).
    public var detourHold: TimeInterval
    public var departureLimit: Int
    /// A plan older than this is not live (plans are fetched once per trip and route, not every poll).
    public var planLiveFor: TimeInterval

    public init(liveFor: TimeInterval = 60, fixMaxAge: TimeInterval = CommuteResolver.fixMaxAge, manualHold: TimeInterval = 4 * 3600,
                detourHold: TimeInterval = 8 * 3600, departureLimit: Int = 6, planLiveFor: TimeInterval = 15 * 60) {
        self.planLiveFor = planLiveFor
        self.liveFor = liveFor
        self.fixMaxAge = fixMaxAge
        self.manualHold = manualHold
        self.detourHold = detourHold
        self.departureLimit = departureLimit
    }

    // MARK: The screen

    public func screen(_ inputs: CommuteInputs) -> CommuteScreen {
        let saved = inputs.saved, live = inputs.live, now = inputs.now
        let (trip, tripBasis) = resolveTrip(saved, location: live.location, now: now)
        let savedRoute = trip.flatMap { savedRoute(for: $0, saved) }
        guard var context = CommuteJourneyAdapter.context(trip: trip, pin: saved.pin, pinnedRoute: saved.pinnedRoute,
                                                          saved: savedRoute, now: now) else {
            return setupScreen(saved, inputs)
        }
        let basis: CommuteScreen.Basis? = context.purpose == .thisTripOnly ? .thisTripOnly : tripBasis

        // What to plan: the chosen route's legs, or TfL's fastest. A chosen route whose legs are not held (a pin
        // without its route) can't be planned: TfL's fastest, labelled as the fallback (R103).
        let chosenLegs = legs(for: context.chosen, saved: saved, savedRoute: savedRoute)
        let mustFallBack = context.chosen.isRidersChoice && chosenLegs == nil
        let request = planRequest(context, legs: chosenLegs)

        // The planner's answer, only if it answers this request (never the morning's plan under the evening header).
        let planFeed = live.plan?.key == request.key ? live.plan?.feed : nil
        let answer = planFeed?.value
        if let answer, let answerKey = live.plan?.key, context.chosen.isRidersChoice {
            context = CommuteJourneyAdapter.applying(context, answerKey: answerKey, planned: answer.followsChosen && !mustFallBack)
        }
        let plan = answer.map { ans -> TripPlan in
            let chosenLine = ans.routes.first?.legs.first(where: { !$0.isWalking }).flatMap { leg -> String? in
                if let n = leg.lineName, !n.isEmpty { return n }
                return leg.label.isEmpty ? nil : leg.label
            }
            return TripPlan(routes: ans.routes, scopedToLine: chosenLine, rail: live.rail)
        }
        let followed = answer?.routes.first

        // The board: the planner's boarding stop (a bus stop on the right side of the road), else the route's or
        // the trip's origin. An answer for another stop is not this trip's board.
        let boardAt = boardStation(context, routes: answer?.routes ?? [], chosenLegs: chosenLegs)
        // A stop with no id is nobody's board: an answer keyed "" is never taken as this trip's (review of #227).
        let board = !boardAt.id.isEmpty && live.board?.key == boardAt.id ? live.board?.feed : nil
        let (phase, freshness, listedAt) = boardState(board, now: now)
        let departuresIn = board?.value ?? []

        let (allRows, unmatched) = LeaveBy.rows(departures: departuresIn, plan: plan ?? .empty, hasDestination: true,
                                                walk: live.walk, earliest: nil, showAll: false, now: now,
                                                memory: live.memory, listedAt: listedAt)
        let rows = LeaveBy.capped(allRows, limit: departureLimit)

        // The plan's own age: the route, the card and the hero's arrival come from it (review of #227).
        let planFreshness = planState(planFeed, now: now)
        let hero = hero(context: context, planFeed: planFeed, answer: answer, plan: plan, rows: rows,
                        boardHasAnswered: board != nil, boardAt: boardAt, freshness: freshness,
                        planFreshness: planFreshness, now: now)

        let alerts = CommuteScreen.Alerts(state: alertsState(live.disruptions, now: now), notes: answer?.lineNotes ?? [])
        // A stop with no id can't be fetched: nothing to ask for (re-review of #227).
        let needs = CommuteScreen.Needs(plan: request, board: boardAt.id.isEmpty ? nil : boardAt, statusLines: Self.lines(of: followed))

        var actions: Set<CommuteScreen.Action> = [.editPlaces, .goElsewhere, .refresh]
        switch context.header.endAction {
        case .flip: actions.insert(.flip)
        case .endDetour, .endThisTripOnly: actions.insert(.endTrip)
        }
        if followed != nil { actions.insert(.chooseJourney) }
        if !rows.isEmpty { actions.insert(.openRow) }

        var screen = CommuteScreen(phase: phase, isLocked: inputs.isLocked, actions: inputs.isLocked ? [] : actions,
                             context: context, basis: basis, needs: needs, freshness: freshness, planFreshness: planFreshness,
                             route: followed,
                             card: followed == nil ? nil : context.card,
                             departures: rows, unmatchedBoard: (unmatched || plan == nil) && !rows.isEmpty, hero: hero, alerts: alerts,
                             elsewhereTonight: ElsewherePrompt.isTonight(now: now))
        screen.boardModesHidden = live.boardModesHidden && rows.isEmpty
        return screen
    }

    // MARK: Which trip

    /// A fix this far in the future is still now (clock skew between the GPS and the phone).
    static let fixFutureSkew: TimeInterval = 60

    /// Within `hold` of `since`, either way: a clock set back before the moment does not keep it alive for days.
    static func within(_ hold: TimeInterval, since: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(since)
        return age.isFinite && age < hold && age > -hold
    }

    /// The commute (direction and why) or the detour, before any pin. nil without Home and Work (and no detour).
    func resolveTrip(_ saved: CommuteSaved, location: CommuteFix?, now: Date) -> (CommuteJourneyAdapter.Trip?, CommuteScreen.Basis?) {
        if let detour = saved.detour, Self.within(detourHold, since: detour.setAt, now: now) {
            return (.detour(origin: detour.origin, destination: detour.destination), .detour)
        }
        guard let home = saved.home, let work = saved.work else { return (nil, nil) }
        if let manual = saved.manual, Self.within(manualHold, since: manual.setAt, now: now) {
            return (.commute(manual.direction, reason: "Your pick", home: home, work: work), .manual)
        }
        let fix = usableFix(location, now: now)
        // Change 214 review 1: the basis is what the resolver used, so a (0,0) or refused fix reads "clock".
        let resolved = CommuteResolver.resolve(now: now, location: fix, home: home, work: work)
        return (.commute(resolved.direction, reason: resolved.reason, home: home, work: work), resolved.byLocation ? .location : .clock)
    }

    /// A fix decides the direction only while recent and finite: yesterday's fix at work is not "near work" now, and a
    /// fix more than a minute in the future (a clock that moved) is not now either (review of #227).
    func usableFix(_ fix: CommuteFix?, now: Date) -> LocationFix? {
        guard let fix, fix.latitude.isFinite, fix.longitude.isFinite, abs(fix.latitude) <= 90, abs(fix.longitude) <= 180
        else { return nil }
        let age = now.timeIntervalSince(fix.at)
        guard age.isFinite, age >= -Self.fixFutureSkew, age < fixMaxAge else { return nil }
        return LocationFix(latitude: fix.latitude, longitude: fix.longitude)
    }

    /// The saved route for the commute's direction: morning to work; evening home, else the morning reversed.
    func savedRoute(for trip: CommuteJourneyAdapter.Trip, _ saved: CommuteSaved) -> CommuteJourneyAdapter.Saved? {
        guard case .commute(let direction, _, _, _) = trip else { return nil }
        if direction == .toWork { return saved.morningRoute.map { .init(source: .savedMorning, route: $0) } }
        if let evening = saved.eveningRoute { return .init(source: .savedEvening, route: evening) }
        if saved.eveningReversesMorning, let morning = saved.morningRoute { return .init(source: .morningReversed, route: morning.reversed) }
        return nil
    }

    /// The legs of the chosen route, if held and complete.
    func legs(for source: JourneyContext.RouteSource, saved: CommuteSaved, savedRoute: CommuteJourneyAdapter.Saved?) -> CommuteSavedRoute? {
        let route: CommuteSavedRoute?
        switch source {
        case .pickedForTrip, .builtForTrip: route = saved.pinnedRoute
        case .savedMorning, .savedEvening, .morningReversed: route = savedRoute?.route
        case .tflFastest, .unknown: route = nil
        }
        guard let route, route.isComplete else { return nil }
        return route
    }

    func planRequest(_ context: JourneyContext, legs: CommuteSavedRoute?) -> CommuteScreen.PlanRequest {
        let kind: CommuteScreen.PlanRequest.Kind = legs.map { .chosen($0) } ?? .fastest
        // The context's own plan key (purpose, direction, places, chosen route and its legs' key), so `applying(_:)`
        // takes exactly the answer to this request. The route's key also decides the kind (its legs held and complete,
        // or not), so one key never names two requests.
        let key = context.planKey
        return .init(origin: context.origin, destination: context.destination, kind: kind, key: key)
    }

    /// Board where the planner says the first ride starts when that is a bus stop (Change 96: the saved origin came
    /// from search and could be either side of the road); a rail leg's TfL id is not the Darwin board's key.
    func boardStation(_ context: JourneyContext, routes: [JourneyRoute], chosenLegs: CommuteSavedRoute?) -> Station {
        if let ride = routes.first?.legs.first(where: { !$0.isWalking }), let id = ride.fromId, id.hasPrefix("490") {
            return Station(id: id, name: ride.from ?? context.origin.name, lat: ride.fromLat, lon: ride.fromLon)
        }
        if let origin = chosenLegs?.origin, !origin.id.isEmpty { return origin }
        return context.origin
    }

    // MARK: How fresh

    /// The phase, the honesty line, and the time the shown board was listed (for "has it left").
    func boardState(_ feed: CommuteFeed<[Departure]>?, now: Date) -> (CommuteScreen.Phase, TripFreshness, Date?) {
        let rail = feed?.value?.contains { $0.operatorName != nil } ?? false
        switch feed {
        case nil:
            return (.loading, TripFreshness(kind: .loading), nil)
        case .fresh(_, let asOf)?:
            let age = now.timeIntervalSince(asOf)
            // Aged past `liveFor` (polling stopped: the phone was in a pocket, the app was suspended) or from a clock
            // that has since moved back: the last good answer, never live.
            if !age.isFinite || age > liveFor || age < -liveFor {
                return (.stale(asOf: asOf), TripFreshness(kind: .stale, asOf: asOf, reasonCode: "aged", isNationalRail: rail), asOf)
            }
            return (.live, TripFreshness(kind: .live, asOf: asOf, isNationalRail: rail), asOf)
        case .stale(_, let age, let why)?:
            let asOf = now.addingTimeInterval(-TimeInterval(age.components.seconds))
            return (.stale(asOf: asOf), TripFreshness(kind: .stale, asOf: asOf, reasonCode: why.code, isNationalRail: rail), asOf)
        case .offline(_, let since)?:
            return (.offline(lastGoodAt: since), TripFreshness(kind: .offline, asOf: since, isNationalRail: rail), since)
        case .refused(let why)?:
            return (.refused(why), TripFreshness(kind: .refused, reasonCode: why.code, isNationalRail: rail), nil)
        }
    }

    /// The plan's honesty line. A plan is fetched once per trip and route, so it stays live for `planLiveFor`; past
    /// that (or from a clock that has since moved back) it is the last good plan, never live.
    func planState(_ feed: CommuteFeed<CommutePlanAnswer>?, now: Date) -> TripFreshness {
        switch feed {
        case nil:
            return TripFreshness(kind: .loading)
        case .fresh(_, let asOf)?:
            let age = now.timeIntervalSince(asOf)
            if !age.isFinite || age > planLiveFor || age < -liveFor {
                return TripFreshness(kind: .stale, asOf: asOf, reasonCode: "aged")
            }
            return TripFreshness(kind: .live, asOf: asOf)
        case .stale(_, let age, let why)?:
            return TripFreshness(kind: .stale, asOf: now.addingTimeInterval(-TimeInterval(age.components.seconds)), reasonCode: why.code)
        case .offline(_, let since)?:
            return TripFreshness(kind: .offline, asOf: since)
        case .refused(let why)?:
            return TripFreshness(kind: .refused, reasonCode: why.code)
        }
    }

    // MARK: Leave-by

    func hero(context: JourneyContext, planFeed: CommuteFeed<CommutePlanAnswer>?, answer: CommutePlanAnswer?, plan: TripPlan?,
              rows: [LeaveBy.Row], boardHasAnswered: Bool, boardAt: Station, freshness: TripFreshness,
              planFreshness: TripFreshness, now: Date) -> CommuteScreen.Hero {
        guard let plan, let answer else {
            switch planFeed {
            case .refused(let why)?: return .cannotPlan(why)
            case .offline(nil, _)?: return .cannotPlan(Reason("offline"))
            default: return .none
            }
        }
        if answer.routes.isEmpty { return .cannotPlan(Reason("no_journey")) }
        // A board that has not answered says nothing yet; one that refused or is offline with nothing held falls to
        // the plan's own next ride by the timetable.
        guard boardHasAnswered else { return .none }
        if let row = LeaveBy.heroRow(in: rows, hasDestination: true, plan: plan) {
            let when: CommuteScreen.LeaveHero.When
            switch row.reach {
            case .leave(let at): when = .leaveAt(at)
            case .leaveNow: when = .leaveNow
            case .boardNow: when = .boardNow
            case .wait: when = .wait(until: row.expected)
            case .unknown, .tooTight, .beforeArrival: when = .walkUnknown
            }
            let arrive = row.route.flatMap { plan.arrival(for: row.departure, route: $0) }
                .map { CommuteScreen.LeaveHero.Arrival(place: context.heroArrivePlace, time: $0.date, approximate: $0.approximate,
                                                       isLive: planFreshness.kind == .live && freshness.kind == .live,
                                                       asOf: [planFreshness.asOf, freshness.asOf].compactMap { $0 }.min()) }
            return .leave(.init(row: row, when: when, leavePlace: context.heroLeavePlace(boarding: boardAt, board: nil),
                                arrive: arrive, isLive: freshness.kind == .live, asOf: freshness.asOf))
        }
        return .fallback(LeaveBy.fallback(rows: rows, plan: plan, hasDestination: true, now: now))
    }

    // MARK: Alerts

    func alertsState(_ feed: CommuteFeed<[Disruption]>?, now: Date) -> CommuteScreen.AlertsState {
        func state(_ list: [Disruption], _ asOf: Date) -> CommuteScreen.AlertsState {
            list.isEmpty ? .clear(asOf: asOf) : .disruptions(list, asOf: asOf)
        }
        switch feed {
        case nil: return .notChecked
        case .fresh(let list, let asOf)?: return state(list, asOf)
        case .stale(let list, let age, _)?: return state(list, now.addingTimeInterval(-TimeInterval(age.components.seconds)))
        case .offline(let list?, let since?)?: return state(list, since)
        case .offline?: return .couldNotCheck(Reason("offline"))
        case .refused(let why)?: return .couldNotCheck(why)
        }
    }

    static func lines(of route: JourneyRoute?) -> [String] {
        var seen = Set<String>()
        return (route?.legs ?? []).filter { !$0.isWalking }.compactMap { leg in
            let id: String
            if let lineId = leg.lineId, !lineId.isEmpty { id = lineId }
            else if let lineName = leg.lineName, !lineName.isEmpty { id = lineName }
            else { id = leg.label }
            return id.isEmpty || !seen.insert(id).inserted ? nil : id
        }
    }

    // MARK: Setup

    private func setupScreen(_ saved: CommuteSaved, _ inputs: CommuteInputs) -> CommuteScreen {
        CommuteScreen(phase: .setup(missingHome: saved.home == nil, missingWork: saved.work == nil), isLocked: inputs.isLocked,
                      actions: inputs.isLocked ? [] : [.editPlaces], context: nil, basis: nil,
                      needs: .init(plan: nil, board: nil, statusLines: []), freshness: TripFreshness(kind: .loading),
                      planFreshness: TripFreshness(kind: .loading),
                      route: nil, card: nil, departures: [], unmatchedBoard: false, hero: .none,
                      alerts: .init(state: .notChecked, notes: []), elsewhereTonight: ElsewherePrompt.isTonight(now: inputs.now))
    }
}
