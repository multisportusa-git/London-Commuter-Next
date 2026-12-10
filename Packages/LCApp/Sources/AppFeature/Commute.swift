import Presentation
import Application
import Domain
import Combine
import CoreLocation
import Foundation
import SwiftUI

// Commute-first model (build 10).
//
// Before this file the app had ONE stored route and a "Morning/Evening"
// label that only swapped a time-window chip - going home showed the same
// origin and destination as going to work. Here the person's commute is
// two places (Home, Work); the direction of travel is resolved from where
// they are and what time it is, and can be flipped with one tap.


/// What the Commute tab is currently answering: "how do I get from
/// `origin` to `destination` right now".
struct Trip: Equatable {
    let origin: Station
    let destination: Station
    /// nil for a one-off trip (the pub detour).
    let direction: CommuteDirection?
    /// Why this direction was picked ("Near home", "Evening", ...).
    let reason: String
    /// Change 158 (R99): a route built "for this trip only" between other places than the commute: the origin and
    /// destination above are then that route's own.
    var isThisTripOnly = false
    /// That one-off was made while a detour was the trip (its X goes back to the detour).
    var thisTripOverDetour = false
    /// Change 166: the Commute tab's journey context this trip was made from (nil for a trip built elsewhere, e.g. a
    /// rail line screen). The header, card, hero, tracker and a tracked trip all read their words from it.
    var context: JourneyContext? = nil

    var isDetour: Bool { direction == nil }

    init(origin: Station, destination: Station, direction: CommuteDirection?, reason: String,
         isThisTripOnly: Bool = false, thisTripOverDetour: Bool = false) {
        self.origin = origin
        self.destination = destination
        self.direction = direction
        self.reason = reason
        self.isThisTripOnly = isThisTripOnly
        self.thisTripOverDetour = thisTripOverDetour
    }

    /// The trip a journey context names: every field comes from it, so they cannot disagree.
    init(_ context: JourneyContext) {
        self.init(origin: context.origin, destination: context.destination,
                  direction: context.purpose == .commute ? context.direction : nil, reason: context.reason,
                  isThisTripOnly: context.purpose == .thisTripOnly, thisTripOverDetour: context.madeOnDetour)
        self.context = context
    }
}

private struct StoredDetour: Codable {
    var origin: Station
    var destination: Station
    var setAt: Date
}

/// Settings S0 (2026-10-07): the hub's six destinations. Raw values are
/// read by the `-qaSettings <route>` DEBUG launch argument, matching the
/// existing `-qaTab`/`qaTab` pattern below.
enum SettingsRoute: String, Hashable, CaseIterable, Identifiable {
    case commute, boards, appearance, look, maps, modes, landing, tabBar, about
    var id: String { rawValue }
}

public final class CommuteStore: ObservableObject {
    @Published var selectedTab: AppTab = .commute
    /// Q5: the Commute button's "To Custom Leg(s)" asks for the leg editor; the back arrow with nowhere left to go asks for the landing page.
    @Published var wantsCustomLegs = false
    @Published var reopenLanding = false
    /// Q1: the Planner tab asked for the Choose journey page; the Commute screen consumes it (opens the page, clears this).
    @Published var plannerPending = false
    /// Settings hub navigation stack (Settings S0). Empty = showing the hub itself.
    @Published var settingsPath: [SettingsRoute] = []
    /// Where the Commute tab boards right now (the planner's stop, or the
    /// station it moved to), and for which trip: the Board tab shows this
    /// stop's board, not the trip's origin (Change 96). Not saved.
    @Published private var boarding: (stop: Station, tripKey: String)?
    var boardingStopID: String? { boarding?.stop.id }

    func setBoardingStop(_ stop: Station?, for trip: Trip) {
        boarding = stop.map { ($0, Self.tripKey(trip)) }
    }

    /// Only for the trip it was set for: after the trip flips, the morning
    /// stop must not stay on the Board tab (review, Change 96).
    func boardingStop(for trip: Trip) -> Station? {
        guard let boarding, boarding.tripKey == Self.tripKey(trip) else { return nil }
        return boarding.stop
    }
    @Published var home: Station? { didSet { save(home, "commute.home") } }
    @Published var work: Station? { didSet { save(work, "commute.work") } }
    @Published private var manualDirection: CommuteDirection?
    @Published private var manualSetAt: Date?
    @Published private var detour: StoredDetour? { didSet { save(detour, "commute.detour") } }
    /// Saved routes, leg by leg: the way in (morning) and the way home
    /// (evening). The evening one may simply be the morning reversed.
    @Published var morningRoute: CommuteRoute? { didSet { save(morningRoute, "commute.morningRoute") } }
    @Published var eveningRoute: CommuteRoute? { didSet { save(eveningRoute, "commute.eveningRoute") } }
    @Published var eveningReversesMorning: Bool { didSet { defaults.set(eveningReversesMorning, forKey: "commute.eveningReverses") } }
    /// A journey picked from the options for just this trip.
    @Published private var pinned: PinnedJourney? { didSet { save(pinned, "commute.pinned") } }

    private let defaults: any KeyValueStore

    /// A manual flip sticks for this long, then the app goes back to
    /// working the direction out itself.
    static let manualHold: TimeInterval = 4 * 3600
    /// A detour is tonight's plan, not a new commute.
    static let detourHold: TimeInterval = 8 * 3600
    /// "At home" / "at work" radius.
    static let nearMetres: Double = CommuteResolver.nearMetres

    /// `defaults`: the store the composition root chose (R277: a QA run works on Device's scratch copy of the commute
    /// keys; `-qaResume` keeps the run's scratch).
public     init(defaults: any KeyValueStore) {
        self.defaults = defaults
        // Everything below reads and writes that store, never the parameter.
        let defaults = self.defaults
        // Through the wrappers' storage: these optionals already hold nil,
        // so a plain assignment here would run didSet and write the value
        // straight back - which made a QA launch argument (-qa.commute.work)
        // permanent.
        _home = Published(initialValue: Self.load(Station.self, "commute.home", defaults))
        _work = Published(initialValue: Self.load(Station.self, "commute.work", defaults))
        _detour = Published(initialValue: Self.load(StoredDetour.self, "commute.detour", defaults))
        _morningRoute = Published(initialValue: Self.load(CommuteRoute.self, "commute.morningRoute", defaults))
        _eveningRoute = Published(initialValue: Self.load(CommuteRoute.self, "commute.eveningRoute", defaults))
        eveningReversesMorning = defaults.object(forKey: "commute.eveningReverses") == nil ? true : defaults.bool(forKey: "commute.eveningReverses")
        // Change 158: a pin saved before its intent was recorded is dropped, never guessed (the commute comes back on
        // its saved route).
        _pinned = Published(initialValue: Self.load(PinnedJourney.self, "commute.pinned", defaults).flatMap {
            ThisTripOverride.keepsLoadedPin(.init(oneOff: $0.oneOff, madeOnDetour: $0.madeOnDetour)) ? $0 : nil
        })
        if let raw = defaults.string(forKey: "commute.manualDirection"),
           let at = defaults.object(forKey: "commute.manualSetAt") as? Date {
            manualDirection = CommuteDirection(rawValue: raw)
            manualSetAt = at
        }
        // First launch of build 10 on a phone that already had a saved
        // route: the old origin was where the morning started (home) and
        // the old destination was work. Once only, and only when no Home or
        // Work was ever stored: an unreadable one is kept, never rebuilt
        // from the last station (robustness ledger R18). Asked first, on every
        // phone, so the once-only flag is set even where Home and Work exist.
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
        #if DEBUG
        if let tab = AppAmbient.launch.string(.qaTab), let t = AppTab(rawValue: tab) { selectedTab = t }
        if let route = AppAmbient.launch.string(.qaSettings), let r = SettingsRoute(rawValue: route) {
            selectedTab = .settings
            settingsPath = [r]
        }
        #endif
    }

    var isConfigured: Bool { home != nil && work != nil }

    /// A station saved without coordinates (picked before search carried
    /// them) breaks direction-by-location and the walk time: look them up.
    /// R283 (Change 201): the lookup awaits the broker, and the rider may change Home or Work meanwhile; the result is
    /// applied only to the same station still saved without coordinates (never Home/Work replaced by an old pick).
    @MainActor
    func resolveCoordinates() async {
        let homeFixed = await Self.withCoordinates(home)
        if let next = SavedPrefs.applyingCoordinates(homeFixed, to: home) { home = next }
        let workFixed = await Self.withCoordinates(work)
        if let next = SavedPrefs.applyingCoordinates(workFixed, to: work) { work = next }
    }

    private static func withCoordinates(_ station: Station?) async -> Station? {
        guard let station, station.coordinate == nil else { return nil }
        let found = (try? await AppAmbient.broker.searchStations(query: lcDisplayName(station.name))) ?? []
        // Same station only: a same-named one elsewhere never moves Home (R18).
        return SavedPrefs.coordinateMatch(for: station, in: found)
    }

    // MARK: Direction

    /// The time used for direction resolving. DEBUG builds accept a
    /// `-qaHour 18` launch argument so both directions can be verified at
    /// any time of day (Clock, with `-now` for an exact instant).
    static func resolvingNow() -> Date {
        AppAmbient.clock.now()
    }

    /// Pure resolver - location first, then time of day (CommuterCore).
    static func autoDirection(now: Date, location: LocationFix?, home: Station?, work: Station?) -> (CommuteDirection, String) {
        CommuteResolver.autoDirection(now: now, location: location, home: home, work: work)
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
    func trip(location: LocationFix?) -> Trip? {
        context(location: location).map(Trip.init)
    }

    /// Change 166: which trip the Commute tab answers and which route it follows (CommuterCore's one rule). Its
    /// `following` is `.planning` until the view applies the planner's answer.
    func context(location: LocationFix?) -> JourneyContext? {
        let base = baseContext(location: location)
        let saved: JourneyContext.ChosenRoute? = {
            guard case .commute(let direction, _, _, _) = base else { return nil }
            return savedRoute(for: direction).map {
                JourneyContext.ChosenRoute(source: $0.source, origin: $0.route.origin, destination: $0.route.destination,
                                           isComplete: $0.route.isComplete, key: $0.route.key)
            }
        }()
        return JourneyContext.make(base: base, pin: pinned?.corePin, saved: saved, now: AppAmbient.now(), pinRouteKey: pinned?.savedRoute.pinKey)
    }

    /// Change 158: a one-off ends when the rider flips, sets or ends a detour, or taps its X.
    private func endPin(_ event: ThisTripOverride.Event) {
        if pinned != nil, ThisTripOverride.pin(after: event, pinned?.corePin) == nil { pinned = nil }
    }

    /// The commute (or detour) before any "this trip only" route.
    private func baseContext(location: LocationFix?) -> JourneyContext.Base? {
        let realNow = AppAmbient.now()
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
            (direction, reason) = Self.autoDirection(now: Self.resolvingNow(), location: location, home: home, work: work)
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
    func flip(location: LocationFix?) {
        let current = trip(location: location)?.direction
        endPin(.flipped)
        detour = nil
        let next = (current ?? Self.autoDirection(now: Self.resolvingNow(), location: location, home: home, work: work).0).flipped
        // Flipping back to what the app would have chosen anyway is not an
        // override: let it go on choosing.
        let auto = Self.autoDirection(now: Self.resolvingNow(), location: location, home: home, work: work).0
        if next == auto {
            manualDirection = nil
            manualSetAt = nil
            defaults.removeObject(forKey: "commute.manualDirection")
            defaults.removeObject(forKey: "commute.manualSetAt")
            return
        }
        manualDirection = next
        manualSetAt = AppAmbient.now()
        defaults.set(next.rawValue, forKey: "commute.manualDirection")
        defaults.set(manualSetAt, forKey: "commute.manualSetAt")
    }

    // MARK: Chosen routes

    static let pinnedHold: TimeInterval = ThisTripOverride.hold

    private static func tripKey(_ trip: Trip) -> String {
        ThisTripOverride.key(trip.origin, trip.destination)
    }

    private func activePin(for trip: Trip) -> PinnedJourney? {
        guard let pinned, ThisTripOverride.applies(pinned.corePin, toTripKey: Self.tripKey(trip), now: AppAmbient.now()) else { return nil }
        return pinned
    }

    /// The route the Commute tab follows for this trip: the one its journey context chose (a journey picked or built
    /// for it today, else the saved morning/evening route when it really runs between the trip's two ends). nil for
    /// TfL's fastest, or a trip not made from the Commute tab's context.
    func commuteRoute(for trip: Trip) -> CommuteRoute? {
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
    func routeSource(for trip: Trip) -> String? {
        guard let chosen = trip.context?.chosen, chosen.isRidersChoice else { return nil }
        return JourneyContext.Card.following(chosen).label()
    }

    /// `oneOff`: the leg editor's "This trip only" between other places than the trip (Change 158). A journey picked in
    /// Choose journey is never one, unless the trip it was picked for already is.
    /// `startAt` (KO / P1-B-2): the time the journey picked in Choose journey leaves; the plan follows its legs from then.
    func pin(_ route: CommuteRoute, for trip: Trip, oneOff: Bool = false, startAt: Date? = nil) {
        let isOneOff = (oneOff || trip.isThisTripOnly) && route.origin != nil && route.destination != nil
        let key = isOneOff ? ThisTripOverride.key(route.origin!, route.destination!) : Self.tripKey(trip)
        pinned = PinnedJourney(tripKey: key, route: route, setAt: AppAmbient.now(), oneOff: isOneOff,
                               madeOnDetour: trip.isThisTripOnly ? trip.thisTripOverDetour : (isOneOff && hasDetour), startAt: startAt)
    }

    func clearPinned() { endPin(.oneOffEnded) }

    /// Saves the morning commute, or refuses and returns why (nothing changed). A saved Home or Work is never
    /// replaced, and legs the wrong way round are never saved: they used to swap Home and Work (Change 159, R104).
    /// Only an empty Home/Work is filled from the route's ends (first setup).
    /// `builtByHand`: from the Route legs editor, whose ends must be the saved places (a planner journey may start
    /// at a bus stop near home, which is fine).
    @discardableResult
    func saveMorning(_ route: CommuteRoute, eveningReverses: Bool, builtByHand: Bool = false) -> String? {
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
    func saveEvening(_ route: CommuteRoute, builtByHand: Bool = false) -> String? {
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

    func setDetour(origin: Station, destination: Station) {
        endPin(.detourSet)
        detour = StoredDetour(origin: origin, destination: destination, setAt: AppAmbient.now())
    }

    func clearDetour() {
        endPin(.detourEnded)
        detour = nil
    }

    var hasDetour: Bool {
        guard let detour else { return false }
        return AppAmbient.now().timeIntervalSince(detour.setAt) < Self.detourHold
    }

    // MARK: The Commute model's inputs (Change 169)

    /// What this store has saved, as CommuterCore's Commute model reads it (`CommuteModel.screen`). Read only: the
    /// model never writes Home, Work or anything else back. The new Commute tab (Phase C) reads this instead of the
    /// legacy rules above.
    var commuteSaved: CommuteSaved {
        CommuteSaved(home: home, work: work, morningRoute: morningRoute?.savedRoute, eveningRoute: eveningRoute?.savedRoute,
                     eveningReversesMorning: eveningReversesMorning,
                     manual: manualDirection.flatMap { d in manualSetAt.map { CommuteSaved.Manual(direction: d, setAt: $0) } },
                     detour: detour.map { CommuteSaved.Detour(origin: $0.origin, destination: $0.destination, setAt: $0.setAt) },
                     pin: pinned?.corePin, pinnedRoute: pinned?.savedRoute)
    }

    #if DEBUG
    /// Change 169 field check: the Commute model, given this store's saved state and the same fix, must name the same
    /// trip and chosen route as the legacy tab (`context(location:)`). Logged, never shown; nil when they agree.
    func modelDisagreement(location: LocationFix?, now: Date = AppAmbient.now()) -> String? {
        let fix = location.map { CommuteFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, at: $0.timestamp) }
        let model = CommuteModel().screen(CommuteInputs(saved: commuteSaved, live: CommuteLive(location: fix), now: now)).context
        let legacy = context(location: location)
        guard model?.planKey != legacy?.planKey else { return nil }
        // Which part differs, never the values: the key holds Home/Work and stop ids (review of #227).
        let names = ["purpose", "direction", "places", "chosen route", "route legs"]
        let a = model?.planKey.components(separatedBy: "|") ?? [], b = legacy?.planKey.components(separatedBy: "|") ?? []
        guard !a.isEmpty, !b.isEmpty else { return model == nil ? "model has no trip" : "legacy has no trip" }
        // The route legs' key has "|" inside it: everything after the fourth part is the legs.
        func part(_ k: [String], _ i: Int) -> String { i < 4 ? (i < k.count ? k[i] : "") : k.dropFirst(4).joined(separator: "|") }
        let differs = names.indices.filter { part(a, $0) != part(b, $0) }.map { names[$0] }
        return "differs in " + (differs.isEmpty ? "key shape" : differs.joined(separator: ", "))
    }
    #endif

    // MARK: Persistence (JSON strings, so a value can also be supplied
    // as a launch argument for QA).

    /// nil clears the value; one that won't encode leaves what was saved
    /// (it used to delete it: robustness ledger R18).
    /// A value supplied by a QA launch argument (`-qa.commute.home`) is
    /// never written over the rider's saved one, even when the session later
    /// fills in its coordinates or saves a route.
    private func save<T: Encodable>(_ value: T?, _ key: String) {
        #if DEBUG
        let launchOverride = AppAmbient.launch.storeOverride(key) != nil
        #else
        let launchOverride = false
        #endif
        SavedPrefs.write(value, key: key, in: defaults, launchOverride: launchOverride)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: any KeyValueStore) -> T? {
        #if DEBUG
        // QA: `-qa.commute.home <base64 JSON>` (a raw JSON launch argument
        // would be parsed by UserDefaults as a property list, not a string).
        if let data = AppAmbient.launch.storeOverride(key),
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

// MARK: - Shared look for the build-10 screens

/// Theme-aware style handed to the commute-first screens, so they follow
/// Settings' Theme / Palette / Font / Text size like the App board does.
struct LCStyle {
    let tokens: ThemeTokens
    let isDark: Bool
    /// True when the resolved theme is High Contrast — glyph system
    /// (TransitGlyph.swift) and anything else that must drop to
    /// white-outline-on-black reads this rather than re-deriving it.
    let isHighContrast: Bool
    let font: AppFont
    let scale: CGFloat

    init(settings: AppSettings, scheme: ColorScheme) {
        // M0-K81: a non-Classic run draws in the live look (and the rider's Appearance); Classic keeps the legacy palette.
        let resolved = ThemeManager.resolved(settings: settings, scheme: scheme)
        tokens = resolved.tokens
        isDark = resolved.isDark
        isHighContrast = resolved.isHighContrast
        font = settings.font
        scale = CGFloat(settings.textScale / 100)
    }

    func f(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        font.font(size: size * scale, weight: weight)
    }

    /// X4: the face `f(size, weight)` draws, named for the worked-out bound's slant.
    func boundFace(_ size: CGFloat, _ weight: Font.Weight = .regular) -> LegacyBoundFace {
        font.boundFace(size: size * scale, weight: weight)
    }

    /// The leave-by hero is always a dark slab with light text, in every
    /// theme - it has to be the first thing the eye lands on.
    var heroBackground: Color { isDark ? Color(hex: "#0E0E10") : Color(hex: "#14171C") }
    var heroInk: Color { .white }
    var heroMuted: Color { Color(hex: "#C9CDD4") }
    var heroTime: Color { Color(hex: "#FF9A4D") }
    var good: Color { isDark ? Color(hex: "#8FC97A") : Color(hex: "#15803D") }
    var warn: Color { isDark ? Color(hex: "#FFB07A") : Color(hex: "#9A3412") }
    var bad: Color { isDark ? Color(hex: "#F08A9B") : Color(hex: "#B42338") }
    var highlightRow: Color { isDark ? Color(hex: "#3A2A1C") : Color(hex: "#FFF4EC") }
}

// MARK: - Multi-leg trips: one board per boarding station

/// One place you board on the way: stage 0 is where the trip starts,
/// each further stage is a change.
struct TripStage: Identifiable {
    let id: Int
    /// Index of this stage's leg in the route.
    let legIndex: Int
    let leg: JourneyLeg
    /// The rest of the journey from here, as its own route - what the
    /// stage's board matches departures against.
    let remainder: JourneyRoute
    /// Planned moment you reach this stage's station (end of the leg
    /// and any walk before it); nil for the first stage.
    let reachStation: Date?

    var boardName: String { lcDisplayName(leg.from ?? "") }
    var coordinate: Coordinate? {
        // Change 214 (R25): a (0,0), non-finite or out-of-range position is none (was `lat != 0` only).
        if let place = Coordinate.usablePlace(lat: leg.fromLat, lon: leg.fromLon) { return place }
        return leg.coordinates.first.flatMap { $0.isUsablePlace ? $0 : nil }
    }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/London")
        return f
    }()

    static func stages(for route: JourneyRoute) -> [TripStage] {
        var result: [TripStage] = []
        var cursor = DepartureFormatting.date(fromISO8601: route.departureTime)
        for (index, leg) in route.legs.enumerated() {
            let start = leg.departureTime.flatMap(DepartureFormatting.date(fromISO8601:)) ?? cursor
            let end = leg.arrivalTime.flatMap(DepartureFormatting.date(fromISO8601:))
                ?? start?.addingTimeInterval(Double(leg.durationMinutes ?? 0) * 60)
            let reached = cursor
            cursor = end
            guard !leg.isWalking, let start else { continue }
            let arrival = DepartureFormatting.date(fromISO8601: route.arrivalTime) ?? start
            let rest = Array(route.legs[index...])
            let changes = rest.filter { !$0.isWalking }.count - 1
            result.append(TripStage(
                id: result.count, legIndex: index, leg: leg,
                remainder: JourneyRoute(durationMinutes: max(0, Int(arrival.timeIntervalSince(start) / 60)),
                                        departureTime: stamp.string(from: start), arrivalTime: route.arrivalTime, legs: rest,
                                        transferNote: changes <= 0 ? "no changes" : (changes == 1 ? "1 change" : "\(changes) changes")),
                reachStation: result.isEmpty ? nil : reached))
        }
        return result
    }

    /// Planned time this stage's train or bus leaves.
    var plannedDeparture: Date? { DepartureFormatting.date(fromISO8601: remainder.departureTime) }
}


// MARK: - Commute routes, leg by leg (2026-10-07)

/// One leg of a saved commute: board at `from`, ride `line` (or anything
/// on `mode` when the line is blank), get off at `to`.
struct CommuteLeg: Codable, Hashable, Identifiable {
    var id = UUID()
    var from: Station?
    var to: Station?
    /// tube, elizabeth-line, overground, dlr, tram, national-rail, bus, river-bus
    var mode: String = "tube"
    var line: String = ""

    var reversed: CommuteLeg { CommuteLeg(from: to, to: from, mode: mode, line: line) }
    var isComplete: Bool { from != nil && to != nil }
    var lineLabel: String { line.isEmpty ? ModeBadge.forMode(mode).name : line }

    /// Change 06 (2026-10-09): a planned leg has no TfL platform feed to
    /// read an official direction from (that only exists on a live
    /// Departure), so this is always an estimate -- computed from the
    /// leg's own endpoints, never presented as official. nil when either
    /// end is missing a coordinate (e.g. a station picked before search,
    /// or the leg isn't complete yet).
    var inferredDirection: CardinalDirection? {
        guard let a = from?.coordinate, let b = to?.coordinate else { return nil }
        return CardinalDirection.between(a, b)
    }

    /// `inferredDirection`'s abbreviation in square brackets, e.g. "[EB]" --
    /// the marker that flags an estimated direction (as opposed to an
    /// official one read straight off a live board). Change 24
    /// (2026-10-10) replaced the earlier leading "~" with brackets.
    /// "" when there's nothing to infer.
    var directionAbbreviation: String {
        guard let inferredDirection else { return "" }
        return "[" + inferredDirection.abbreviation + "]"
    }
}

struct CommuteRoute: Codable, Hashable {
    var legs: [CommuteLeg]

    var origin: Station? { legs.first?.from }
    var destination: Station? { legs.last?.to }
    var reversed: CommuteRoute { CommuteRoute(legs: legs.reversed().map(\.reversed)) }
    /// Change 169: the same route as CommuterCore's Commute model reads it (same legs, same `key`).
    var savedRoute: CommuteSavedRoute {
        CommuteSavedRoute(legs: legs.map { CommuteSavedRoute.Leg(from: $0.from, to: $0.to, mode: $0.mode, line: $0.line) })
    }
    var isComplete: Bool { !legs.isEmpty && legs.allSatisfy(\.isComplete) }
    var summary: String { legs.map(\.lineLabel).joined(separator: " › ") }

    /// Runs between these two places - the same stations, or (a planner
    /// journey boarding at a bus stop by the station) within a short walk.
    func connects(_ a: Station, _ b: Station) -> Bool {
        guard let origin, let destination else { return false }
        return CommuteSaveGuard.same(origin, a) && CommuteSaveGuard.same(destination, b)
    }

    /// Changes whenever the route does, for restarting work that follows it.
    var key: String { legs.map { "\($0.from?.id ?? $0.from?.name ?? "")-\($0.mode)-\($0.line)-\($0.to?.id ?? $0.to?.name ?? "")" }.joined(separator: "|") }

    /// A planner journey turned into legs to keep: each ride's line, where
    /// it is boarded and where it is left.
    init(legs: [CommuteLeg]) { self.legs = legs }

    init(journey: JourneyRoute, trip: Trip) {
        let rides = journey.legs.filter { !$0.isWalking }
        legs = rides.enumerated().map { index, leg in
            let from: Station = index == 0 && TripPlan.placeKey(leg.from ?? "") == TripPlan.placeKey(trip.origin.name)
                ? trip.origin
                : Station(id: leg.fromId ?? "", name: leg.from ?? "Start", lat: leg.fromLat, lon: leg.fromLon)
            let to: Station = index == rides.count - 1 && TripPlan.placeKey(leg.to ?? "") == TripPlan.placeKey(trip.destination.name)
                ? trip.destination
                : Station(id: "", name: leg.to ?? "Change", lat: leg.toLat, lon: leg.toLon)
            let mode = leg.mode ?? "tube"
            return CommuteLeg(from: from, to: to, mode: mode, line: leg.lineName?.isEmpty == false ? leg.lineName! : leg.label)
        }
    }
}

/// Change 02 (2026-10-09): a named route the person has chosen to keep,
/// beyond the two fixed morning/evening commute slots above - anyone
/// with more than one regular journey (a weekend trip to a parent's,
/// the once-a-week office they only visit Tuesdays) can build up a list
/// the same way `savedStations` already lets them collect more than one
/// regular station. Independent of `morningRoute`/`eveningRoute`: saving
/// one here never changes what the Commute tab follows.
struct SavedRoute: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var route: CommuteRoute
    var createdAt: Date

    init(id: UUID = UUID(), name: String, route: CommuteRoute, createdAt: Date = AppAmbient.now()) {
        self.id = id
        self.name = name
        self.route = route
        self.createdAt = createdAt
    }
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

/// Turns a saved route into a timed journey the boards and tracker can
/// follow: each leg planned in turn from where the last one gets in,
/// keeping the option that rides the chosen line.
enum CommuteRouteResolver {
    private static func london(_ format: String, _ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = format
        return f.string(from: date)
    }

    static func placeID(_ station: Station) -> String {
        if !station.id.isEmpty { return station.id }
        if let c = station.coordinate { return "\(c.latitude),\(c.longitude)" }
        return station.name
    }

    static func appMode(_ mode: String) -> String { mode == "national-rail" ? "rail" : mode }

    /// One leg's options, best first: the chosen line, then anything.
    static func options(for leg: CommuteLeg, at time: Date) async -> [JourneyRoute] {
        guard let from = leg.from, let to = leg.to else { return [] }
        let hhmm = london("HHmm", time)
        let day = london("yyyyMMdd", time)
        var found = (try? await AppAmbient.broker.fetchJourneyRoutes(from: placeID(from), to: placeID(to),
                                                                      modes: appMode(leg.mode), time: hhmm, date: day)) ?? []
        if found.isEmpty {
            found = (try? await AppAmbient.broker.fetchJourneyRoutes(from: placeID(from), to: placeID(to), time: hhmm, date: day)) ?? []
        }
        guard !leg.line.isEmpty else { return found }
        let want = TripPlan.lineKey(leg.line)
        func rides(_ route: JourneyRoute) -> Bool {
            route.legs.contains { !$0.isWalking && TripPlan.lineKey($0.lineName?.isEmpty == false ? $0.lineName! : $0.label) == want }
        }
        return found.filter(rides) + found.filter { !rides($0) }
    }

    static func resolve(_ route: CommuteRoute, departing: Date = AppAmbient.now()) async -> JourneyRoute? {
        await resolveNoting(route, departing: departing)?.route
    }

    /// `resolve`, plus a note for each leg whose typed line the planner doesn't run there, so the card can say the
    /// line was replaced instead of quietly riding another (Change 158, R100).
    static func resolveNoting(_ route: CommuteRoute, departing: Date = AppAmbient.now()) async -> (route: JourneyRoute, lineNotes: [String])? {
        var notes: [String] = []
        var legs: [JourneyLeg] = []
        var cursor = departing
        var start: String?
        var end: String?
        for leg in route.legs {
            guard let pick = await options(for: leg, at: cursor).first else { return nil }
            let ridden = pick.legs.filter { !$0.isWalking }.map { $0.lineName?.isEmpty == false ? $0.lineName! : $0.label }
            if let note = LineChoice.substitutionNote(wanted: leg.line, ridden: ridden) { notes.append(note) }
            legs += pick.legs
            start = start ?? pick.departureTime
            end = pick.arrivalTime
            cursor = DepartureFormatting.date(fromISO8601: pick.arrivalTime) ?? cursor.addingTimeInterval(Double(pick.durationMinutes) * 60)
        }
        guard let start, let end, let a = DepartureFormatting.date(fromISO8601: start),
              let b = DepartureFormatting.date(fromISO8601: end) else { return nil }
        let rides = legs.filter { !$0.isWalking }.count
        let note = rides <= 1 ? "no changes" : (rides == 2 ? "1 change" : "\(rides - 1) changes")
        // Change 11: price the whole trip (not leg by leg: pay as you go
        // charges origin to destination), computed by the broker.
        var fare: JourneyFare?
        if let from = route.legs.first?.from, let to = route.legs.last?.to {
            let rideLegs = legs.filter { !$0.isWalking }
            let lines = rideLegs.map { ($0.lineName?.isEmpty == false ? $0.lineName! : $0.label) }
            // Each ride's mode, ends and boarding time, so the broker can
            // price the trip ride by ride when no single TfL journey
            // matches (rail trips as one fare, buses with the Hopper).
            let rides = zip(rideLegs, lines).compactMap { leg, line -> String? in
                guard let mode = leg.mode, let a = leg.fromLat, let b = leg.fromLon, let c = leg.toLat, let d = leg.toLon,
                      let when = leg.departureTime.flatMap(DepartureFormatting.date(fromISO8601:)) else { return nil }
                return "\(mode),\(a),\(b),\(c),\(d),\(london("yyyyMMddHHmm", when)),\(leg.fromId ?? ""),\(leg.toId ?? ""),\(line.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: ",", with: " "))"
            }
            fare = await AppAmbient.broker.fetchFare(from: placeID(from), to: placeID(to), lines: lines,
                                                       rides: rides.count == rideLegs.count ? rides.joined(separator: "|") : nil,
                                                       time: london("HHmm", departing), date: london("yyyyMMdd", departing))
        }
        return (JourneyRoute(durationMinutes: max(1, Int(b.timeIntervalSince(a) / 60)), departureTime: start,
                             arrivalTime: end, legs: legs, transferNote: note, fare: fare), notes)
    }
}


extension View {
    /// X4: the original screens set text in a bundled face with no italic; say which, and the direction label's worked-out
    /// bound is drawn in a slant of it.
    func legacyBoundFace(_ style: LCStyle, _ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        environment(\.legacyBoundFace, style.boundFace(size, weight))
    }

    /// The same for a screen that sets its text straight from the chosen face, at the text's own point size.
    func legacyBoundFace(_ font: AppFont, _ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        environment(\.legacyBoundFace, font.boundFace(size: size, weight: weight))
    }
}

extension CommuteStore {
    /// Q5: To Work is the commute from Home to Work and To Home the way back, per the saved places: any one-off trip or
    /// detour is ended first (it made the Commute screen read "ONE-OFF TRIP"), then the direction is set.
    func choose(_ want: CommuteDirection, location: LocationFix?) {
        if hasDetour { clearDetour() }
        if CommuteChoice.flipNeeded(current: trip(location: location)?.direction, want: want) { flip(location: location) }
        selectedTab = want == .toWork ? .toWork : .toHome
    }

    /// Q5: "To Custom Leg(s)": the Commute screen in the current direction with the leg editor open on it.
    func openCustomLegs(location: LocationFix?) {
        if hasDetour { clearDetour() }
        let current = trip(location: location)?.direction ?? .toWork
        selectedTab = current == .toWork ? .toWork : .toHome
        wantsCustomLegs = true
    }
}
