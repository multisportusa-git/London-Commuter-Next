import Domain
import Foundation
import Observation

// Commute-first model (build 10).
//
// Before this file the app had ONE stored route and a "Morning/Evening"
// label that only swapped a time-window chip - going home showed the same
// origin and destination as going to work. Here the person's commute is
// two places (Home, Work); the direction of travel is resolved from where
// they are and what time it is, and can be flipped with one tap.


/// Settings S0 (2026-10-07): the hub's six destinations. Raw values are
/// read by the `-qaSettings <route>` DEBUG launch argument, matching the
/// existing `-qaTab`/`qaTab` pattern below.
public enum SettingsRoute: String, Hashable, CaseIterable, Identifiable, Sendable {
    case commute, boards, appearance, look, maps, modes, landing, tabBar, about
    public var id: String { rawValue }
}

/// The rider's commute: Home and Work, the saved routes, the direction picked by hand, a one-off trip, a journey picked
/// for this trip; which trip that makes now; and where the app stands (the selected tab, Settings' pages).
@Observable
@MainActor
public final class CommuteStore {
    public var selectedTab: AppTab = .commute
    /// Q5: the Commute button's "To Custom Leg(s)" asks for the leg editor; the back arrow with nowhere left to go asks for the landing page.
    public var wantsCustomLegs = false
    public var reopenLanding = false
    /// Q1: the Planner tab asked for the Choose journey page; the Commute screen consumes it (opens the page, clears this).
    public var plannerPending = false
    /// Settings hub navigation stack (Settings S0). Empty = showing the hub itself.
    public var settingsPath: [SettingsRoute] = []
    /// Where the Commute tab boards right now (the planner's stop, or the
    /// station it moved to), and for which trip: the Board tab shows this
    /// stop's board, not the trip's origin (Change 96). Not saved.
    private var boarding: (stop: Station, tripKey: String)?
    public var boardingStopID: String? { boarding?.stop.id }

    public func setBoardingStop(_ stop: Station?, for trip: Trip) {
        boarding = stop.map { ($0, Self.tripKey(trip)) }
    }

    /// Only for the trip it was set for: after the trip flips, the morning
    /// stop must not stay on the Board tab (review, Change 96).
    public func boardingStop(for trip: Trip) -> Station? {
        guard let boarding, boarding.tripKey == Self.tripKey(trip) else { return nil }
        return boarding.stop
    }
    /// Home and Work always have the position the app knows for them (`placed`): the direction is worked out from the
    /// distance to each, and one without a position left it to the clock, so a rider at work was told "To work".
    public var home: Station? { get { placedHome } set { placedHome = newValue.map(places.placed) } }
    public var work: Station? { get { placedWork } set { placedWork = newValue.map(places.placed) } }
    private var placedHome: Station? { didSet { save(placedHome, "commute.home") } }
    private var placedWork: Station? { didSet { save(placedWork, "commute.work") } }
    private var manualDirection: CommuteDirection?
    private var manualSetAt: Date?
    private var detour: StoredDetour? { didSet { save(detour, "commute.detour") } }
    /// Saved routes, leg by leg: the way in (morning) and the way home
    /// (evening). The evening one may simply be the morning reversed.
    public var morningRoute: CommuteRoute? { didSet { save(morningRoute, "commute.morningRoute") } }
    public var eveningRoute: CommuteRoute? { didSet { save(eveningRoute, "commute.eveningRoute") } }
    public var eveningReversesMorning: Bool { didSet { defaults.set(eveningReversesMorning, forKey: "commute.eveningReverses") } }
    /// A journey picked from the options for just this trip.
    private var pinned: PinnedJourney? { didSet { save(pinned, "commute.pinned") } }

    @ObservationIgnored private let defaults: any KeyValueStore
    @ObservationIgnored private let launch: DebugLaunch
    /// The app's own station list (empty when unreadable): where a place is when the picked row did not say.
    @ObservationIgnored private let places: StationGazetteer
    /// The app clock (follows `-now` / `-qaHour`): the direction alone reads it. Ages of what was set read `wallClock`.
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private let wallClock: Clock
    /// The rider's position: the direction reads its fix (`directionFix`) on the wall clock.
    @ObservationIgnored private let location: RiderLocation

    /// A manual flip sticks for this long, then the app goes back to
    /// working the direction out itself.
    static let manualHold: TimeInterval = 4 * 3600
    /// A detour is tonight's plan, not a new commute.
    static let detourHold: TimeInterval = 8 * 3600

    /// `defaults`: the store the composition root chose (R277: a QA run works on Device's scratch copy of the commute
    /// keys; `-qaResume` keeps the run's scratch).
    public init(defaults: any KeyValueStore, launch: DebugLaunch, gazetteer: StationGazetteer?, location: RiderLocation,
                clock: Clock, wallClock: Clock) {
        self.defaults = defaults
        self.location = location
        self.launch = launch
        places = gazetteer ?? StationGazetteer(entries: [])
        self.clock = clock
        self.wallClock = wallClock
        // Into the storage itself (`_placedHome`): its didSet, which saves, does not run here, so what was loaded is never
        // written straight back - which would make a QA launch argument (-qa.commute.work) permanent.
        _placedHome = Self.load(Station.self, "commute.home", defaults, launch).map(places.placed)
        _placedWork = Self.load(Station.self, "commute.work", defaults, launch).map(places.placed)
        _detour = Self.load(StoredDetour.self, "commute.detour", defaults, launch)
        _morningRoute = Self.load(CommuteRoute.self, "commute.morningRoute", defaults, launch)
        _eveningRoute = Self.load(CommuteRoute.self, "commute.eveningRoute", defaults, launch)
        _eveningReversesMorning = defaults.object(forKey: "commute.eveningReverses") == nil ? true : defaults.bool(forKey: "commute.eveningReverses")
        // Change 158: a pin saved before its intent was recorded is dropped, never guessed (the commute comes back on
        // its saved route).
        _pinned = Self.load(PinnedJourney.self, "commute.pinned", defaults, launch).flatMap {
            ThisTripOverride.keepsLoadedPin(.init(oneOff: $0.oneOff, madeOnDetour: $0.madeOnDetour)) ? $0 : nil
        }
        if let raw = defaults.string(forKey: "commute.manualDirection"),
           let at = defaults.object(forKey: "commute.manualSetAt") as? Date {
            _manualDirection = CommuteDirection(rawValue: raw)
            _manualSetAt = at
        }
        adoptBuild9Route()
        #if DEBUG
        if let tab = launch.string(.qaTab), let t = AppTab(rawValue: tab) { selectedTab = t }
        if let route = launch.string(.qaSettings), let r = SettingsRoute(rawValue: route) {
            selectedTab = .settings
            settingsPath = [r]
        }
        #endif
    }

    /// First launch of build 10 on a phone that already had a saved
    /// route: the old origin was where the morning started (home) and
    /// the old destination was work. Once only, and only when no Home or
    /// Work was ever stored: an unreadable one is kept, never rebuilt
    /// from the last station (robustness ledger R18). Asked first, on every
    /// phone, so the once-only flag is set even where Home and Work exist.
    private func adoptBuild9Route() {
        let firstBuild10Launch = SavedPrefs.shouldRunBuild10Migration(in: defaults)
        if firstBuild10Launch, home == nil, work == nil,
           let id = defaults.string(forKey: "lastStation.id"),
           let name = defaults.string(forKey: "lastStation.name"),
           let destId = defaults.string(forKey: "route.destination.id"), !destId.isEmpty,
           let destName = defaults.string(forKey: "route.destination.name") {
            home = Station(id: id, name: name,
                           lat: defaults.object(forKey: "lastStation.lat") as? Double,
                           lon: defaults.object(forKey: "lastStation.lon") as? Double)
            work = Station(id: destId, name: destName,
                           lat: defaults.object(forKey: "route.destination.lat") as? Double,
                           lon: defaults.object(forKey: "route.destination.lon") as? Double)
        }
    }

    public var isConfigured: Bool { home != nil && work != nil }

    // MARK: Direction

    /// Location first, then time of day (`CommuteResolver`), at the app clock's time: DEBUG builds accept `-qaHour 18`
    /// (or `-now`), so both directions can be verified at any time of day.
    private func autoDirection(_ location: LocationFix?) -> (CommuteDirection, String) {
        CommuteResolver.autoDirection(now: clock.now(), location: location, home: home, work: work)
    }

    private func activeManual(now: Date) -> CommuteDirection? {
        guard let manualDirection, let manualSetAt,
              now.timeIntervalSince(manualSetAt) < Self.manualHold else { return nil }
        return manualDirection
    }

    /// The trip the Commute tab answers (and names, on every screen it opens): the commute or detour, or, while a
    /// route picked "for this trip only" runs between other places, that route's own two places (Change 158, R99).
    /// A one-off is keyed by its own places, so the commute's direction flipping (location, clock) never drops it.
    /// Change 166: made from the one journey context, so every screen names the same trip.
    public func trip() -> Trip? { trip(at: fix) }

    /// The fix that may decide the direction now (permission, precise, recent: `CommuteResolver.directionFix`), else nil.
    private var fix: LocationFix? { location.directionFix(now: wallClock.now()) }

    private func trip(at location: LocationFix?) -> Trip? {
        context(at: location).map(Trip.init)
    }

    /// Change 166: which trip the Commute tab answers and which route it follows (CommuterCore's one rule). Its
    /// `following` is `.planning` until the view applies the planner's answer.
    public func context() -> JourneyContext? { context(at: fix) }

    private func context(at location: LocationFix?) -> JourneyContext? {
        let base = baseContext(location: location)
        let saved: JourneyContext.ChosenRoute? = {
            guard case .commute(let direction, _, _, _) = base else { return nil }
            return savedRoute(for: direction).map {
                JourneyContext.ChosenRoute(source: $0.source, origin: $0.route.origin, destination: $0.route.destination,
                                           isComplete: $0.route.isComplete, key: $0.route.key)
            }
        }()
        return JourneyContext.make(base: base, pin: pinned?.corePin, saved: saved, now: wallClock.now(), pinRouteKey: pinned?.savedRoute.pinKey)
    }

    /// Change 158: a one-off ends when the rider flips, sets or ends a detour, or taps its X.
    private func endPin(_ event: ThisTripOverride.Event) {
        if pinned != nil, ThisTripOverride.pin(after: event, pinned?.corePin) == nil { pinned = nil }
    }

    /// The commute (or detour) before any "this trip only" route.
    private func baseContext(location: LocationFix?) -> JourneyContext.Base? {
        let realNow = wallClock.now()
        if let detour, realNow.timeIntervalSince(detour.setAt) < Self.detourHold {
            return .detour(origin: detour.origin, destination: detour.destination)
        }
        guard let home, let work else { return nil }
        let direction: CommuteDirection
        let reason: String
        if let manual = activeManual(now: realNow) {
            direction = manual
            reason = "Your pick"
        } else {
            (direction, reason) = autoDirection(location)
        }
        return .commute(direction, reason: reason, home: home, work: work)
    }

    /// The saved route for a direction and where it came from: the morning route; the evening route, else the
    /// morning reversed when that is on.
    private func savedRoute(for direction: CommuteDirection) -> (source: JourneyContext.RouteSource, route: CommuteRoute)? {
        if direction == .toWork { return morningRoute.map { (.savedMorning, $0) } }
        if let eveningRoute { return (.savedEvening, eveningRoute) }
        guard eveningReversesMorning, let morningRoute else { return nil }
        return (.morningReversed, morningRoute.reversed)
    }

    /// One tap: go the other way. Clears any detour.
    public func flip() {
        let location = fix
        let current = trip(at: location)?.direction
        endPin(.flipped)
        detour = nil
        let next = (current ?? autoDirection(location).0).flipped
        // Flipping back to what the app would have chosen anyway is not an
        // override: let it go on choosing.
        let auto = autoDirection(location).0
        if next == auto {
            manualDirection = nil
            manualSetAt = nil
            defaults.removeObject(forKey: "commute.manualDirection")
            defaults.removeObject(forKey: "commute.manualSetAt")
            return
        }
        manualDirection = next
        manualSetAt = wallClock.now()
        defaults.set(next.rawValue, forKey: "commute.manualDirection")
        defaults.set(manualSetAt, forKey: "commute.manualSetAt")
    }

    // MARK: Chosen routes

    private static func tripKey(_ trip: Trip) -> String {
        ThisTripOverride.key(trip.origin, trip.destination)
    }

    private func activePin(for trip: Trip) -> PinnedJourney? {
        guard let pinned, ThisTripOverride.applies(pinned.corePin, toTripKey: Self.tripKey(trip), now: wallClock.now()) else { return nil }
        return pinned
    }

    /// The route the Commute tab follows for this trip: the one its journey context chose (a journey picked or built
    /// for it today, else the saved morning/evening route when it really runs between the trip's two ends). nil for
    /// TfL's fastest, or a trip not made from the Commute tab's context.
    public func commuteRoute(for trip: Trip) -> CommuteRoute? {
        guard let context = trip.context else { return nil }
        switch context.chosen {
        case .pickedForTrip, .builtForTrip: return activePin(for: trip)?.route
        case .savedMorning, .savedEvening, .morningReversed:
            guard let direction = context.direction, let saved = savedRoute(for: direction), saved.source == context.chosen else { return nil }
            return saved.route
        case .tflFastest, .unknown: return nil
        }
    }

    /// Which saved route (if any) a trip has chosen, for the Choose journey sheet's label (nil: nothing chosen).
    public func routeSource(for trip: Trip) -> String? {
        guard let chosen = trip.context?.chosen, chosen.isRidersChoice else { return nil }
        return JourneyContext.Card.following(chosen).label()
    }

    /// `oneOff`: the leg editor's "This trip only" between other places than the trip (Change 158). A journey picked in
    /// Choose journey is never one, unless the trip it was picked for already is.
    /// `startAt` (KO / P1-B-2): the time the journey picked in Choose journey leaves; the plan follows its legs from then.
    public func pin(_ route: CommuteRoute, for trip: Trip, oneOff: Bool = false, startAt: Date? = nil) {
        let isOneOff = (oneOff || trip.isThisTripOnly) && route.origin != nil && route.destination != nil
        let key = isOneOff ? ThisTripOverride.key(route.origin!, route.destination!) : Self.tripKey(trip)
        pinned = PinnedJourney(tripKey: key, route: route, setAt: wallClock.now(), oneOff: isOneOff,
                               madeOnDetour: trip.isThisTripOnly ? trip.thisTripOverDetour : (isOneOff && hasDetour), startAt: startAt)
    }

    public func clearPinned() { endPin(.oneOffEnded) }

    /// Saves the morning commute, or refuses and returns why (nothing changed). A saved Home or Work is never
    /// replaced, and legs the wrong way round are never saved: they used to swap Home and Work (Change 159, R104).
    /// Only an empty Home/Work is filled from the route's ends (first setup).
    /// `builtByHand`: from the Route legs editor, whose ends must be the saved places (a planner journey may start
    /// at a bus stop near home, which is fine).
    @discardableResult
    public func saveMorning(_ route: CommuteRoute, eveningReverses: Bool, builtByHand: Bool = false) -> String? {
        let outcome = CommuteSaveGuard.check(slot: .morning, origin: route.origin, destination: route.destination,
                                             home: home, work: work, builtByHand: builtByHand)
        guard case .save(let newHome, let newWork) = outcome else { return outcome.refusal }
        morningRoute = route
        eveningReversesMorning = eveningReverses
        if eveningReverses { eveningRoute = nil }
        if let newHome { home = newHome }
        if let newWork { work = newWork }
        pinned = nil
        return nil
    }

    /// The evening twin of `saveMorning`: the same guard, Work to Home.
    @discardableResult
    public func saveEvening(_ route: CommuteRoute, builtByHand: Bool = false) -> String? {
        let outcome = CommuteSaveGuard.check(slot: .evening, origin: route.origin, destination: route.destination,
                                             home: home, work: work, builtByHand: builtByHand)
        guard case .save(let newHome, let newWork) = outcome else { return outcome.refusal }
        eveningRoute = route
        eveningReversesMorning = false
        if let newWork { work = newWork }
        if let newHome { home = newHome }
        pinned = nil
        return nil
    }

    public func setDetour(origin: Station, destination: Station) {
        endPin(.detourSet)
        detour = StoredDetour(origin: origin, destination: destination, setAt: wallClock.now())
    }

    public func clearDetour() {
        endPin(.detourEnded)
        detour = nil
    }

    public var hasDetour: Bool {
        guard let detour else { return false }
        return wallClock.now().timeIntervalSince(detour.setAt) < Self.detourHold
    }

    // MARK: The Commute model's inputs (Change 169)

    /// What this store has saved, as CommuterCore's Commute model reads it (`CommuteModel.screen`). Read only: the
    /// model never writes Home, Work or anything else back. The Commute tab reads this.
    public var commuteSaved: CommuteSaved {
        CommuteSaved(home: home, work: work, morningRoute: morningRoute?.savedRoute, eveningRoute: eveningRoute?.savedRoute,
                     eveningReversesMorning: eveningReversesMorning,
                     manual: manualDirection.flatMap { d in manualSetAt.map { CommuteSaved.Manual(direction: d, setAt: $0) } },
                     detour: detour.map { CommuteSaved.Detour(origin: $0.origin, destination: $0.destination, setAt: $0.setAt) },
                     pin: pinned?.corePin, pinnedRoute: pinned?.savedRoute)
    }

    // MARK: Persistence (JSON strings, so a value can also be supplied
    // as a launch argument for QA).

    /// nil clears the value; one that won't encode leaves what was saved
    /// (it used to delete it: robustness ledger R18).
    /// A value supplied by a QA launch argument (`-qa.commute.home`) is
    /// never written over the rider's saved one, even when the session later
    /// fills in its coordinates or saves a route.
    private func save<T: Encodable>(_ value: T?, _ key: String) {
        #if DEBUG
        let launchOverride = launch.storeOverride(key) != nil
        #else
        let launchOverride = false
        #endif
        SavedPrefs.write(value, key: key, in: defaults, launchOverride: launchOverride)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: any KeyValueStore, _ launch: DebugLaunch) -> T? {
        #if DEBUG
        // QA: `-qa.commute.home <base64 JSON>` (a raw JSON launch argument
        // would be parsed by UserDefaults as a property list, not a string).
        if let data = launch.storeOverride(key),
           let value = try? JSONDecoder().decode(type, from: data) {
            return value
        }
        #endif
        switch SavedPrefs.read(type, key: key, in: defaults) {
        case .value(let value): return value
        case .absent: return nil
        case .unreadable(let raw):
            // Kept as it is (and copied aside), so nothing rebuilds or
            // overwrites it until the rider saves a new one.
            SavedPrefs.keepUnreadable(raw, key: key, in: defaults)
            return nil
        }
    }
}

private struct StoredDetour: Codable {
    var origin: Station
    var destination: Station
    var setAt: Date
}

private struct PinnedJourney: Codable {
    var tripKey: String
    var route: CommuteRoute
    var setAt: Date
    /// Change 158: optional so a pin saved by an earlier build still decodes (as a chooser pin, never a one-off).
    var oneOff: Bool? = nil
    var madeOnDetour: Bool? = nil
    /// KO / P1-B-2: optional so a pin saved by an earlier build still decodes (no picked time: planned from now).
    var startAt: Date? = nil

    /// The pinned route as CommuterCore reads it: its legs and the time the picked journey left.
    var savedRoute: CommuteSavedRoute {
        var saved = route.savedRoute
        saved.startAt = startAt
        return saved
    }

    var corePin: ThisTripOverride.Pin {
        ThisTripOverride.Pin(tripKey: tripKey, origin: route.origin, destination: route.destination, setAt: setAt,
                             oneOff: oneOff ?? false, madeOnDetour: madeOnDetour ?? false)
    }
}

extension CommuteStore {
    /// Q5: To Work is the commute from Home to Work and To Home the way back, per the saved places: any one-off trip or
    /// detour is ended first (it made the Commute screen read "ONE-OFF TRIP"), then the direction is set.
    public func choose(_ want: CommuteDirection) {
        if hasDetour { clearDetour() }
        if CommuteChoice.flipNeeded(current: trip()?.direction, want: want) { flip() }
        selectedTab = want == .toWork ? .toWork : .toHome
    }

    /// R303: the one-off ("Going somewhere else today?") was planned from the commute's origin (Charlton) even with the
    /// rider standing at Aldgate. The origin is the station nearest the rider's usable fix; with no fix, or no station
    /// within `DetourOrigin.maxMetres`, or the lookup failing, the commute's own origin as before.
    public func startDetour(to station: Station, nearest: NearestStation) async {
        let fix = fix
        var from = trip(at: fix)?.origin ?? home
        if let fix, let here = await nearest.at(fix, within: DetourOrigin.maxMetres) { from = here }
        if let from { setDetour(origin: from, destination: station) }
    }

    /// Where a Near Me card may send the rider: Home or Work, from a station that is not that place.
    public func detours(from station: Station) -> [NearMeCard.Detour] {
        guard let home, let work else { return [] }
        let heading = trip()?.direction ?? .toHome
        let preferred = heading == .toWork ? work : home
        let target = preferred.id == station.id ? (heading == .toWork ? home : work) : preferred
        guard target.id != station.id else { return [] }
        return [target.id == home.id ? .home : .work]
    }

    public func setDetour(_ detour: NearMeCard.Detour, from station: Station) {
        guard let target = detour == .home ? home : work else { return }
        setDetour(origin: station, destination: target)
        selectedTab = .commute
    }

    /// Q5: "To Custom Leg(s)": the Commute screen in the current direction with the leg editor open on it.
    public func openCustomLegs() {
        if hasDetour { clearDetour() }
        let current = trip()?.direction ?? .toWork
        selectedTab = current == .toWork ? .toWork : .toHome
        wantsCustomLegs = true
    }
}
