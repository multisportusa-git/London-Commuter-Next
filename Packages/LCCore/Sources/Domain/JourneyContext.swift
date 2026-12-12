import Foundation

// Change 166 (Phase B item 1; ledger R99, R103, R104). One value says which trip the rider is making and which route
// the app follows for it, and where that route came from: a saved commute route, a route picked or built for this
// trip only, or TfL's fastest (labelled as such). The header, the journey card, the Leave-by hero, the opened tracker
// and the trip (PlannedTrip, so TripSession and the TripSnapshot) all read it, so they cannot name different trips
// (R99: header on the commute, card on the one-off) or call TfL's fastest the rider's pick (R103). Core holds meanings
// only (which place, which source, which action); the words come from CommuterCopy (JourneyContextCopy.swift), so every
// theme shows the same words.
// `disagreements` is the check that fails if any of them drift. It never reads or writes Home or Work: a saved place
// changes only through CommuteSaveGuard (R104), and `saveSlot` names the only slot a commute's legs may be saved into.

/// The trip the rider is making and the route followed for it.
public struct JourneyContext: Codable, Sendable, Hashable {
    /// What kind of trip it is.
    public enum Purpose: String, TolerantWireEnum, CaseIterable {
        /// Home to Work or Work to Home (`direction` says which).
        case commute
        /// A one-off trip set on the Commute tab ("Going somewhere else"), between its own two places.
        case detour
        /// A route built "for this trip only" in the Route legs editor between other places than the trip (R99).
        case thisTripOnly
        case unknown
    }

    /// Where the followed route came from.
    public enum RouteSource: String, TolerantWireEnum, CaseIterable {
        /// The saved morning route.
        case savedMorning
        /// The saved evening route.
        case savedEvening
        /// The morning route run backwards (no evening route saved, "evening reverses morning" on).
        case morningReversed
        /// A journey picked in Choose journey for this trip.
        case pickedForTrip
        /// A route built in the Route legs editor for this trip only.
        case builtForTrip
        /// Nothing chosen: TfL's own fastest journey between the two places.
        case tflFastest
        case unknown

        /// A route the rider chose (saved or picked), as opposed to the planner's.
        public var isRidersChoice: Bool { self != .tflFastest && self != .unknown }
    }

    /// Whether the chosen route is what is being followed. The route is planned after the context is made (an async
    /// call), so a context starts `.planning` and the caller applies the answer with `following(_:)`.
    public enum Following: String, TolerantWireEnum, CaseIterable {
        /// The chosen route has not been planned yet.
        case planning
        /// The chosen route (or, with nothing chosen, TfL's fastest) is the one followed.
        case asChosen
        /// The chosen route could not be planned (planner error, offline, no options): TfL's fastest is followed
        /// instead, and the card says so (R103).
        case tflFastestInstead
        case unknown
    }

    public var purpose: Purpose
    /// The commute's direction; nil for a detour or a this-trip-only route.
    public var direction: CommuteDirection?
    public var origin: Station
    public var destination: Station
    /// Why this direction, as the commute's resolver gave it ("You're near work", "Your pick"). Empty for a detour or a
    /// this-trip-only route: their reason is their purpose (CommuterCopy names it).
    public var reason: String
    /// The route the rider chose for this trip (`.tflFastest` when nothing was chosen).
    public var chosen: RouteSource
    public var following: Following
    /// A this-trip-only route made while a detour was the trip: ending it goes back to the detour.
    public var madeOnDetour: Bool
    /// The chosen route's own identity (its legs), so an edited route is a new plan (review of #220). nil for TfL's
    /// fastest or when the caller doesn't know it.
    public var chosenRouteKey: String?

    public init(purpose: Purpose, direction: CommuteDirection?, origin: Station, destination: Station, reason: String,
                chosen: RouteSource, following: Following = .planning, madeOnDetour: Bool = false, chosenRouteKey: String? = nil) {
        self.purpose = purpose
        self.direction = purpose == .commute ? direction : nil
        self.origin = origin
        self.destination = destination
        self.reason = reason
        self.chosen = chosen
        // Nothing to plan for TfL's fastest: it is what it says.
        self.following = chosen.isRidersChoice ? following : .asChosen
        self.madeOnDetour = purpose == .thisTripOnly && madeOnDetour
        self.chosenRouteKey = chosen.isRidersChoice ? chosenRouteKey : nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(purpose: c.tolerant(Purpose.self, .purpose) ?? .unknown,
                  direction: c.tolerant(CommuteDirection.self, .direction),
                  origin: try c.decode(Station.self, forKey: .origin), destination: try c.decode(Station.self, forKey: .destination),
                  reason: c.tolerant(String.self, .reason) ?? "", chosen: c.tolerant(RouteSource.self, .chosen) ?? .unknown,
                  following: c.tolerant(Following.self, .following) ?? .unknown,
                  madeOnDetour: c.tolerant(Bool.self, .madeOnDetour) ?? false,
                  chosenRouteKey: c.tolerant(String.self, .chosenRouteKey))
    }

    // MARK: What is followed

    /// The same context with the planner's answer for the chosen route applied: `planned` true when the chosen route
    /// was planned and is followed, false when TfL's fastest is followed instead.
    public func following(planned: Bool) -> JourneyContext {
        var c = self
        c.following = chosen.isRidersChoice ? (planned ? .asChosen : .tflFastestInstead) : .asChosen
        return c
    }

    /// The planner's answer for one context's chosen route.
    public struct PlanAnswer: Equatable, Sendable {
        public let planKey: String
        public let planned: Bool
    }

    /// The context's identity before the planner answers (its purpose, places, chosen route and that route's legs).
    public var planKey: String {
        [purpose.rawValue, direction?.rawValue ?? "-", placesKey, chosen.rawValue, chosenRouteKey ?? "-"].joined(separator: "|")
    }

    /// Record the planner's answer for this context.
    public func answer(planned: Bool) -> PlanAnswer { PlanAnswer(planKey: planKey, planned: planned) }

    /// The context with the planner's last answer applied, only when that answer was for this trip and route.
    public func applying(_ answer: PlanAnswer?) -> JourneyContext {
        guard let answer, answer.planKey == planKey else { return self }
        return following(planned: answer.planned)
    }

    /// The route actually followed: the chosen one, or TfL's fastest when it couldn't be planned. While planning
    /// it is still the chosen one (nothing else is shown as followed).
    public var followed: RouteSource {
        guard chosen.isRidersChoice, following != .tflFastestInstead, following != .unknown else { return .tflFastest }
        return chosen
    }

    /// The identity every consumer stamps on what it shows: the trip's two places, its purpose and direction, and the
    /// route followed. Two consumers showing different keys are showing different trips.
    public var key: String {
        [planKey, followed.rawValue].joined(separator: "|")
    }

    /// The trip's identity by its two places only (the key `ThisTripOverride` pins under).
    public var placesKey: String { ThisTripOverride.key(origin, destination) }

    // MARK: Consumers (what each one shows; CommuterCopy turns these into words)

    /// The header's chip: which way the commute goes, or a one-off.
    public enum HeaderKind: String, Sendable { case toWork, home, oneOff }

    /// What the header's X or flip button does.
    public enum EndAction: Equatable, Sendable {
        /// The commute: switch to the other way.
        case flip(to: CommuteDirection)
        /// End the detour, back to the commute.
        case endDetour
        /// End the this-trip-only route, back to the commute (or to the detour it was made on).
        case endThisTripOnly(backToDetour: Bool)
    }

    /// The Commute tab's header ("HOME · You're near work · Nadine Street -> Charlton").
    public struct Header: Equatable, Sendable {
        public let kind: HeaderKind
        public let purpose: Purpose
        /// The commute's reason as resolved; empty for a detour or a this-trip-only route.
        public let commuteReason: String
        public let origin: Station
        public let destination: Station
        public let endAction: EndAction
        public let contextKey: String
    }

    public var header: Header {
        let kind: HeaderKind, end: EndAction
        switch (purpose, direction) {
        case (.commute, .some(let d)):
            (kind, end) = (d == .toWork ? .toWork : .home, .flip(to: d.flipped))
        case (.thisTripOnly, _):
            (kind, end) = (.oneOff, .endThisTripOnly(backToDetour: madeOnDetour))
        default:
            // A detour, or a purpose this build doesn't know: never shown as the commute.
            (kind, end) = (.oneOff, .endDetour)
        }
        return Header(kind: kind, purpose: purpose, commuteReason: purpose == .commute ? reason : "", origin: origin,
                      destination: destination, endAction: end, contextKey: key)
    }

    /// The journey card's source label.
    public enum Card: Equatable, Sendable {
        /// This source is what is followed (`.tflFastest` when nothing was chosen).
        case following(RouteSource)
        /// The rider's choice couldn't be planned: TfL's fastest is followed instead (R103).
        case tflFastestInstead(of: RouteSource)
        /// The rider's choice is being planned: nothing is followed yet, so nothing is claimed (review of #220).
        case planning(RouteSource)
    }

    /// What the card says about the route: the chosen route while it is followed, TfL's fastest named as such whenever
    /// that is what is followed (R103).
    public var card: Card {
        if chosen.isRidersChoice, following == .planning { return .planning(chosen) }
        if chosen.isRidersChoice, followed == .tflFastest { return .tflFastestInstead(of: chosen) }
        return .following(followed)
    }

    /// The two places a title names, origin first.
    public struct Places: Equatable, Sendable {
        public let origin: Station
        public let destination: Station
    }

    /// The Leave-by hero's "Leave" place: the planner's boarding stop, else the board's station (a change station on
    /// a later stage), else the trip's origin.
    public func heroLeavePlace(boarding: Station?, board: Station?) -> Station {
        LeaveByHeroWords.leavePlace(boarding: boarding, board: board, tripOrigin: origin)
    }

    /// The Leave-by hero's "Arrive" place: always the trip's destination (R99).
    public var heroArrivePlace: Station { destination }

    /// The opened tracker's (journey screen's) title places.
    public var trackerPlaces: Places { Places(origin: origin, destination: destination) }

    /// Where a trip started from this context came from (PlannedTrip.origin).
    public var tripOrigin: TripOrigin {
        switch followed {
        case .savedMorning, .savedEvening, .morningReversed: .savedCommute
        case .pickedForTrip: .planner
        case .builtForTrip: .manualEntry
        case .tflFastest, .unknown: .planner
        }
    }

    /// A trip started from this context: the plan carries the context (into TripSession and the snapshot). An origin
    /// the starter already set (a legacy board row's "Track" stays `.legacyTrack`) is kept; an unset one says where
    /// the route came from.
    public func stamp(_ plan: PlannedTrip) -> PlannedTrip {
        var p = plan
        p.context = self
        if p.origin == .unknown { p.origin = tripOrigin }
        return p
    }

    /// R104: the only saved slot this trip's legs may be saved into (the commute's own direction; nil for a detour
    /// or a this-trip-only route, which are never saved as a commute from here). CommuteSaveGuard still decides.
    public var saveSlot: CommuteSaveGuard.Slot? {
        guard purpose == .commute, let direction else { return nil }
        return direction == .toWork ? .morning : .evening
    }
}

// MARK: Making the context

extension JourneyContext {
    /// The trip before any this-trip-only route: the commute (resolved direction and why) or a detour.
    public enum Base: Sendable, Equatable {
        case commute(CommuteDirection, reason: String, home: Station, work: Station)
        case detour(origin: Station, destination: Station)
    }

    /// A route the rider has chosen, as far as the context needs it: where it came from and its two ends.
    public struct ChosenRoute: Sendable, Equatable {
        public var source: RouteSource
        public var origin: Station?
        public var destination: Station?
        /// Every leg has a start, a finish and a mode.
        public var isComplete: Bool
        /// The route's own identity (its legs): an edited route is another plan.
        public var key: String

        public init(source: RouteSource, origin: Station?, destination: Station?, isComplete: Bool = true, key: String = "") {
            self.source = source
            self.origin = origin
            self.destination = destination
            self.isComplete = isComplete
            self.key = key
        }

        /// Runs between these two places (the same stations, or a stop within a short walk; CommuteSaveGuard.same).
        public func connects(_ a: Station, _ b: Station) -> Bool {
            guard let origin, let destination else { return false }
            return CommuteSaveGuard.same(origin, a) && CommuteSaveGuard.same(destination, b)
        }
    }

    /// The one rule for which trip the Commute tab answers and which route it follows (Change 158's rules, in one
    /// place). An active this-trip-only pin names its own two places; otherwise the base trip, followed on the pinned
    /// journey, else the saved route for its direction when it really runs between the trip's ends, else TfL's
    /// fastest. `saved` is the saved route for the base commute's direction (morning, evening or morning reversed).
    /// `pinRouteKey`: the pinned route's own identity (an edited pin is another plan).
    public static func make(base: Base?, pin: ThisTripOverride.Pin?, saved: ChosenRoute?, now: Date,
                            pinRouteKey: String? = nil) -> JourneyContext? {
        if let one = ThisTripOverride.override(pin: pin, now: now) {
            return JourneyContext(purpose: .thisTripOnly, direction: nil, origin: one.origin, destination: one.destination,
                                  reason: "", chosen: .builtForTrip, madeOnDetour: one.madeOnDetour, chosenRouteKey: pinRouteKey)
        }
        guard let base else { return nil }
        var context: JourneyContext
        switch base {
        case .commute(let d, let reason, let home, let work):
            let (from, to) = d == .toWork ? (home, work) : (work, home)
            context = JourneyContext(purpose: .commute, direction: d, origin: from, destination: to, reason: reason, chosen: .tflFastest)
        case .detour(let origin, let destination):
            context = JourneyContext(purpose: .detour, direction: nil, origin: origin, destination: destination,
                                     reason: "", chosen: .tflFastest)
        }
        if ThisTripOverride.applies(pin, toTripKey: context.placesKey, now: now) {
            context = JourneyContext(purpose: context.purpose, direction: context.direction, origin: context.origin,
                                     destination: context.destination, reason: context.reason, chosen: .pickedForTrip,
                                     chosenRouteKey: pinRouteKey)
        } else if context.purpose == .commute, let saved, saved.source.isRidersChoice, saved.isComplete,
                  saved.connects(context.origin, context.destination) {
            context = JourneyContext(purpose: .commute, direction: context.direction, origin: context.origin,
                                     destination: context.destination, reason: context.reason, chosen: saved.source,
                                     chosenRouteKey: saved.key)
        }
        return context
    }
}

// MARK: The agreement check

extension JourneyContext {
    /// A consumer that names a different trip or route than the context.
    public enum Disagreement: Equatable, Sendable, CustomStringConvertible {
        case header(String)
        case card(String)
        case hero(String)
        case tracker(String)
        case trip(String)

        public var description: String {
            switch self {
            case .header(let s): "header: \(s)"
            case .card(let s): "card: \(s)"
            case .hero(let s): "hero: \(s)"
            case .tracker(let s): "tracker: \(s)"
            case .trip(let s): "trip: \(s)"
            }
        }
    }

    /// What each consumer is showing, checked against this context. Pass what the screen actually shows (nil for a
    /// consumer not on screen). Empty when they all agree.
    public func disagreements(header shown: Header? = nil, card shownCard: Card? = nil, heroArrivePlace arrive: Station? = nil,
                              trackerPlaces shownPlaces: Places? = nil, trip: PlannedTrip? = nil) -> [Disagreement] {
        var out: [Disagreement] = []
        if let shown {
            if shown.contextKey != key { out.append(.header("shows \(shown.contextKey), trip is \(key)")) }
            if !ThisTripOverride.samePlace(shown.origin, origin) || !ThisTripOverride.samePlace(shown.destination, destination) {
                out.append(.header("names \(shown.origin.name) to \(shown.destination.name), trip is \(origin.name) to \(destination.name)"))
            }
            if shown != header { out.append(.header("differs from the trip's header")) }
        }
        if let shownCard, shownCard != card {
            out.append(.card("says \(shownCard), followed route is \(card)"))
        }
        if let arrive, !ThisTripOverride.samePlace(arrive, destination) {
            out.append(.hero("arrives at \(arrive.name), trip ends at \(destination.name)"))
        }
        if let shownPlaces, !ThisTripOverride.samePlace(shownPlaces.origin, origin) || !ThisTripOverride.samePlace(shownPlaces.destination, destination) {
            out.append(.tracker("titled \(shownPlaces.origin.name) to \(shownPlaces.destination.name), trip is \(origin.name) to \(destination.name)"))
        }
        if let trip {
            if let c = trip.context {
                if c.key != key { out.append(.trip("runs \(c.key), trip is \(key)")) }
            } else {
                out.append(.trip("carries no journey context"))
            }
        }
        return out
    }
}
