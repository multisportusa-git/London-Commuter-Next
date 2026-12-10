import Domain
import Foundation

// Cycle 1, PR-C: the Labs `newTrip` bridge. The legacy "Track" (LeaveByBoardView) and "I'm on this"
// (LineTimelineView) actions hand their board row to this instead of the legacy tracker. It builds a one-leg
// `PlannedTrip` and starts the new trip session (docs/handover/briefs/CYCLE1_CONTRACT.md, PR-C). With Labs
// `newTrip` off, or no session wired, `isAvailable` is false and the legacy actions run exactly as today.

public enum TripBridgeOutcome: Sendable, Equatable {
    /// Bridge off (flag off, or no session wired): the caller runs its legacy code.
    case unavailable
    /// The new session started and the trip screen is opening: the caller must not also run the legacy tracker.
    case started
    /// A trip is already running: the rider is being asked "End this trip?" first. The caller must not run the
    /// legacy tracker (it is replaced either way).
    case awaitingReplacementConfirm
    /// The app is locked: nothing happens (the legacy action is a no-op while locked too). The caller must not run
    /// the legacy tracker either.
    case ignoredWhileLocked
    /// L2 (25 Oct): the request has nothing to track (no legs). Nothing opens and the rider is told so (`TripRoot.startFailed`);
    /// a tap is never silent. The caller must not run the legacy tracker (the rider has been answered).
    case couldNotStart

    /// The legacy tracker must not run (its polls, GPS and ride recording stay off: never double tracking).
    public var replacesLegacy: Bool { self != .unavailable }

    /// The legacy screen that asked should close (a trip started, or the question is up). Not when nothing happened.
    public var closesLegacyScreen: Bool { self == .started || self == .awaitingReplacementConfirm }
}

@MainActor
public final class TripBridge {
    weak var root: TripRoot?
    let now: @Sendable () -> Date
    let makeID: @Sendable () -> String

    public init(now: @escaping @Sendable () -> Date, makeID: @escaping @Sendable () -> String = { UUID().uuidString }) {
        self.now = now
        self.makeID = makeID
    }

    /// Labs `newTrip` is on and a session is wired.
    public var isAvailable: Bool { root?.isBridgeAvailable ?? false }

    /// "Track this bus" / "Track this train": starts a trip from the board row, not yet on board.
    /// `alight`: where the rider gets off, when the app knows it (Change 163, `AlightResolver`); nil: unknown.
    /// `context`: the Commute tab's journey context when the row is on its board (Change 166), so the trip names the
    /// same trip (any `TripRouteContext`; JourneyContext is one).
    /// Change 168: `route` is the planner route the row belongs to (the Leave-by board's `row.route`); with more than one
    /// ride it starts the whole multi-leg trip from this row.
    @discardableResult
    public func track(station: Station, departure: Departure, lineID: String? = nil, alight: StopRef? = nil,
                      route: JourneyRoute? = nil, context: (any TripRouteContext)? = nil) -> TripBridgeOutcome {
        start(station: station, departure: departure, lineID: lineID, alight: alight, origin: .legacyTrack, alreadyOnBoard: false,
              route: route, context: context)
    }

    /// A departure row opened on the new Board (R89): starts a trip from the row, not yet on board, origin `.newBoard`.
    /// No journey context: a row picked off a board is a one-off trip, never labelled as the saved commute (R99/R103).
    /// `direction`: the row's direction as the board drew it (`BoardOpenRequest.direction`, R163).
    @discardableResult
    public func trackFromBoard(station: Station, departure: Departure, lineID: String? = nil,
                               direction: DirectionLabel? = nil) -> TripBridgeOutcome {
        start(station: station, departure: departure, lineID: lineID, alight: nil, origin: .newBoard, alreadyOnBoard: false,
              context: nil, direction: direction)
    }

    /// "I'm on this": the rider says they are on it. The caller has already applied the F2 refusal
    /// (`OnBoardDetector.refusal`) or the rider's explicit "I'm on it anyway".
    @discardableResult
    public func imOnThis(station: Station, departure: Departure, lineID: String? = nil, alight: StopRef? = nil,
                         route: JourneyRoute? = nil, context: (any TripRouteContext)? = nil) -> TripBridgeOutcome {
        start(station: station, departure: departure, lineID: lineID, alight: alight, origin: .legacyImOnThis, alreadyOnBoard: true,
              route: route, context: context)
    }

    /// J1: "I'm on board" from a planned journey (no live board row). Builds the full multi-leg plan
    /// from the route; GPS tracks the rider but vehicle matching is unavailable without a live departure.
    @discardableResult
    public func imOnThisPlannedJourney(_ route: JourneyRoute, context: (any TripRouteContext)? = nil) -> TripBridgeOutcome {
        guard let root, root.isBridgeAvailable else { return .unavailable }
        let legs = TripLegBuilder.legs(from: route)
        guard !legs.isEmpty else { return .couldNotStart }
        let plan = PlannedTrip(id: makeID(), legs: legs, origin: .planner, createdAt: now())
        return root.start(TripStartRequest(plan: context?.stamp(plan) ?? plan, alreadyOnBoard: true))
    }

    private func start(station: Station, departure: Departure, lineID: String?, alight: StopRef?, origin: TripOrigin,
                       alreadyOnBoard: Bool, route: JourneyRoute? = nil, context: (any TripRouteContext)?,
                       direction: DirectionLabel? = nil) -> TripBridgeOutcome {
        guard let root, root.isBridgeAvailable else { return .unavailable }
        let plan = Self.plan(station: station, departure: departure, lineID: lineID, origin: origin, now: now(), id: makeID(),
                             alight: alight, route: route, context: context, direction: direction)
        return root.start(TripStartRequest(plan: plan, alreadyOnBoard: alreadyOnBoard))
    }

    /// Change 168: a board row on a planner route (the Leave-by board's `row.route`, the route the commute or one-off trip
    /// follows) starts the whole trip: the route's rides as legs (`TripLegBuilder`), the first one overlaid with what the
    /// row knows for certain (the station the board is for, the row's own run, its time and platform). The walk to it is
    /// not claimed (the rider pressed Track at the board, wherever they are), as before. The first leg gets off where the
    /// route says (its next ride needs it); an `alight` the caller resolved (Change 163) stands only for a one-leg route.
    /// A row whose line is not the route's first ride (another bus at the same stop), or a route with nothing to ride,
    /// gives the one-leg trip of old: legs are never invented for a vehicle the route doesn't use. `context` (lane 1's
    /// JourneyContext) stamps the plan.
    public static func plan(station: Station, departure: Departure, lineID: String?, origin: TripOrigin, now: Date, id: String,
                            alight: StopRef? = nil, route: JourneyRoute?, context: (any TripRouteContext)?,
                            direction: DirectionLabel? = nil) -> PlannedTrip {
        let single = plan(station: station, departure: departure, lineID: lineID, origin: origin, now: now, id: id, alight: alight,
                          direction: direction)
        guard let route, let rowLeg = single.legs.first else { return context?.stamp(single) ?? single }
        var legs = TripLegBuilder.legs(from: route)
        guard let first = legs.first,
              [first.line?.id, first.line?.name].compactMap({ $0 }).map(TripPlan.lineKey)
                .contains(where: { $0 == TripPlan.lineKey(departure.line) || $0 == TripPlan.lineKey(rowLeg.line?.id ?? "") })
        else { return context?.stamp(single) ?? single }
        var leg = first
        leg.board = rowLeg.board
        leg.run = rowLeg.run
        leg.plannedDeparture = rowLeg.plannedDeparture ?? first.plannedDeparture
        leg.towards = rowLeg.towards ?? first.towards
        // Only signage from the row (a sign word or a stop flag) replaces the route leg's own heading, which points at the
        // rider's stop; a heading-only row label points at the vehicle's terminus.
        if let d = rowLeg.direction, d.sign != nil || d.flag != nil { leg.direction = d }
        if legs.count == 1, let a = rowLeg.alight, first.alight?.id.isEmpty ?? true { leg.alight = a }
        leg.walkSeconds = nil
        legs[0] = leg
        let p = PlannedTrip(id: id, legs: legs, origin: origin, createdAt: now)
        return context?.stamp(p) ?? p
    }

    // MARK: The plan (pure)

    /// One leg from a board row: boards at `station`, run key from the row. The row doesn't say where the rider gets off;
    /// R108 (Change 163): `alight` is where they do when the app knows it (a trip leg, the one-off trip, the commute, the
    /// planned journey: `AlightResolver`), else nil (unknown). The trip checks it against the run's stops once the
    /// line is fetched and drops one the run doesn't call at (`TripEngine.reconcileAlight`).
    /// `direction`: the row's direction as the board drew it (R163, Change 179: a bus stop flag or the broker's worked-out
    /// heading), used when the departure has no sign word of its own; nil: the departure's sign word, as before.
    public static func plan(station: Station, departure: Departure, lineID: String?, origin: TripOrigin, now: Date, id: String,
                            alight: StopRef? = nil, direction: DirectionLabel? = nil) -> PlannedTrip {
        let mode = departure.wireMode
        let line = lineRef(departure: departure, lineID: lineID)
        let board = StopRef(id: station.id, name: station.name, point: departure.platform, pointKind: pointKind(mode),
                            latitude: station.lat, longitude: station.lon)
        let planned = DepartureFormatting.date(fromISO8601: departure.scheduledAt) ?? DepartureFormatting.date(fromISO8601: departure.expectedAt)
        // Never the boarding stop itself.
        let alight = alight.flatMap { a in
            (!a.id.isEmpty && a.id == station.id) || TripPlan.placeKey(a.name) == TripPlan.placeKey(station.name) || a.name.isEmpty ? nil : a
        }
        let leg = TripPlanLeg(id: "leg-1", mode: mode, line: line, board: board, alight: alight,
                              // The departure's own sign word first: the run matcher, the alighting reconcile and the
                              // line-direction guess read it (a DLR or Overground row has one the broker's label leaves
                              // unsigned). With none (a bus), the row's direction as the board drew it (R163).
                              direction: directionLabel(departure.direction) ?? direction.flatMap { $0.isEmpty ? nil : $0 },
                              towards: departure.destination,
                              plannedDeparture: planned, run: runKey(departure: departure, mode: mode, lineID: line.id, boardingStopID: station.id))
        return PlannedTrip(id: id, legs: [leg], origin: origin, createdAt: now)
    }

    /// Where the rider gets off, from what the app knows (Change 163), before the run's stops are fetched: a leg on this
    /// very line that boards here and names its stop by id (`AlightResolver.resolveUnchecked`). nil otherwise.
    public static func alight(_ candidates: [AlightCandidate], station: Station, departure: Departure) -> StopRef? {
        AlightResolver.resolveUnchecked(candidates, line: departure.line, boarding: station).map { stopRef($0, mode: departure.wireMode) }
    }

    /// A stop of the run (or a known place) as the plan's alighting stop.
    public static func stopRef(_ s: Station, mode: WireMode) -> StopRef {
        StopRef(id: s.id, name: s.name, pointKind: pointKind(mode), latitude: s.lat, longitude: s.lon)
    }

    static func lineRef(departure: Departure, lineID: String?) -> LineRef {
        let name = departure.line
        let slug = lineID.flatMap { Placeholder.clean($0) }
            ?? name.lowercased().replacingOccurrences(of: " & ", with: "-").replacingOccurrences(of: " ", with: "-")
        return LineRef(id: slug, name: name)
    }

    /// One rule with the Station Board (`WireMode.boardingPointKind`): a bus stops at a stop letter, never a platform.
    static func pointKind(_ mode: WireMode) -> BoardingPointKind { mode.boardingPointKind }

    /// The row's direction word is the sign word ("Northbound"): kept as printed; the 8-point heading is taken from
    /// it only when it names a compass point (then `basis == .signWord` and the heading isn't drawn again).
    static func directionLabel(_ raw: String) -> DirectionLabel? {
        guard let sign = Placeholder.direction(raw) else { return nil }
        let heading: CompassPoint8? = switch sign.lowercased() {
        case "northbound": .n
        case "southbound": .s
        case "eastbound": .e
        case "westbound": .w
        case "north-eastbound", "northeastbound": .ne
        case "north-westbound", "northwestbound": .nw
        case "south-eastbound", "southeastbound": .se
        case "south-westbound", "southwestbound": .sw
        default: nil
        }
        return DirectionLabel(sign: sign, heading: heading, basis: heading == nil ? .unknown : .signWord)
    }

    /// The key the row can offer (data spike "Run key per mode"): bus vehicleId + line (+ the trip direction when the
    /// row has "inbound"/"outbound", never the sign word; no terminus), tube line + train, Overground / Elizabeth /
    /// National Rail the Darwin RID, tram fleet, river trip, DLR held on the boarding stop. nil when the row has
    /// nothing to follow (A3 finds the run).
    static func runKey(departure: Departure, mode: WireMode, lineID: String, boardingStopID: String) -> RunKey? {
        // R127 (Change 162): TfL's "000" train number is no train: a tube row keys nothing, and A3 holds the run.
        let vehicle = Placeholder.vehicleID(departure.vehicleId)
        let rid = Placeholder.clean(departure.serviceId) ?? vehicle
        switch mode {
        case .dlr:
            return .held(boardingStopID: boardingStopID)
        case .bus:
            guard let vehicle else { return nil }
            let d = Placeholder.direction(departure.direction)?.lowercased()
            return .bus(line: lineID, registration: vehicle, direction: d == "inbound" || d == "outbound" ? d : nil, terminus: nil)
        case .tube:
            guard let vehicle else { return nil }
            return .tube(line: lineID, train: vehicle)
        case .overground, .elizabethLine, .nationalRail:
            guard let rid else { return nil }
            return .rail(rid: rid, mode: mode, line: lineID)
        case .tram:
            guard let vehicle else { return nil }
            return .tram(fleet: vehicle, terminus: nil)
        case .riverBus:
            guard let vehicle else { return nil }
            return .river(line: lineID, trip: vehicle)
        case .walking, .cableCar, .replacementBus, .unknown:
            return nil
        }
    }
}
