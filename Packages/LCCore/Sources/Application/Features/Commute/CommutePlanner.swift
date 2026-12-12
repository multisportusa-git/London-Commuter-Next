import Domain
import Foundation

// Change 237: the Commute tab's plan, from the new data layer (`TransitProvider.journey`). It answers the Commute
// model's `PlanRequest`: TfL's fastest between the trip's ends, or the chosen route leg by leg (each leg planned from
// where the last one gets in, on its own mode first, keeping the option that rides the typed line; R100 notes when it
// can't). The same rules as the legacy `CommuteRouteResolver`, with one difference made on purpose: a planner that
// could not be reached is a failure (the store keeps the last good plan with its age), never "your pick can't be
// planned" (that is only for a planner that answered with nothing for a leg).

/// One plan attempt.
public enum CommutePlanOutcome: Sendable {
    case answer(CommutePlanAnswer)
    /// Nothing usable this time: `offline` when the phone has no network. `reason` says why (a `Reason` code from the
    /// provider: "no_journey", "upstream", "timedOut", ...).
    case failed(Reason, offline: Bool)
}

public struct CommutePlanner: Sendable {
    let provider: any TransitProvider

    public init(provider: any TransitProvider) {
        self.provider = provider
    }

    /// Change 349: overrides TfL's implicit station-access time so imminent trains are not excluded when at the stop.
    static let atOriginBuffer: TimeInterval = 120

    /// `modes` is Settings > Transit Modes as the broker's param (nil = every mode on): a plan never rides a mode switched off.
    public func plan(_ request: CommuteScreen.PlanRequest, departing: Date, modes: String? = nil, walk: WalkEstimate? = nil,
                     includeWalk: Bool = true) async -> CommutePlanOutcome {
        // The broker reads modes=none as no filter (parseModes), so "every mode off" is never sent: said here instead.
        if ModeSelection.isNone(param: modes) { return .failed(Reason("modes_off"), offline: false) }
        // Walk-time toggle OFF asks from the same early window as at the stop, so trains the rider could not walk to in time are listed.
        let tflStart: Date? = (walk?.atStop == true || !includeWalk) ? departing.addingTimeInterval(-Self.atOriginBuffer) : nil
        switch request.kind {
        case .fastest:
            return await fastest(origin: request.origin, destination: request.destination, departing: tflStart, modes: modes)
        case .chosen(let route):
            switch await chosen(route, departing: tflStart ?? departing, modes: modes) {
            case .planned(let journey, let notes):
                return .answer(CommutePlanAnswer(routes: [journey], followsChosen: true, lineNotes: notes))
            case .noOption:
                // The planner answered, and no option rides this route now: TfL's fastest, said so (R103). A fastest that
                // can't be reached is a failure (the last good plan is kept), never "no journey".
                switch await fastest(origin: request.origin, destination: request.destination, departing: tflStart, modes: modes) {
                case .answer(let fast):
                    return .answer(CommutePlanAnswer(routes: fast.routes, followsChosen: false))
                case .failed(let why, let offline) where offline || Self.isUnreachable(why):
                    return .failed(why, offline: offline)
                case .failed(let why, _):
                    return .failed(why, offline: false)
                }
            case .failed(let why, let offline):
                return .failed(why, offline: offline)
            }
        }
    }

    // MARK: TfL's fastest

    func fastest(origin: Station, destination: Station, departing: Date? = nil, modes: String? = nil) async -> CommutePlanOutcome {
        let request = JourneyRequest(from: Self.placeID(origin), to: Self.placeID(destination), modes: modes, departing: departing)
        switch await provider.journey(request) {
        case .fresh(let routes, _): return .answer(CommutePlanAnswer(routes: routes))
        case .stale(_, _, let why): return .failed(why, offline: false)
        case .refused(let why): return .failed(why, offline: false)
        case .offline: return .failed(Reason("offline"), offline: true)
        }
    }

    // MARK: The chosen route, leg by leg

    enum Chosen: Sendable {
        case planned(JourneyRoute, notes: [String])
        /// The planner answered, with no option for a leg.
        case noOption
        case failed(Reason, offline: Bool)
    }

    /// One leg's options, best first: on the leg's mode, else any mode; the typed line first.
    enum Options: Sendable {
        case found([JourneyRoute])
        case failed(Reason, offline: Bool)
    }

    func options(for leg: CommuteSavedRoute.Leg, at time: Date, modes enabled: String? = nil) async -> Options {
        guard let from = leg.from, let to = leg.to else { return .found([]) }
        var found: [JourneyRoute] = []
        // M0-P1-settings-2: the leg's own mode first, but only while Settings leaves it on; then every mode Settings leaves on.
        let own = Self.appMode(leg.mode).flatMap { ModeSelection.keeps(departureMode: $0, param: enabled) ? $0 : nil }
        // A nil `own` must not stand in for "every mode" while Settings has a list: it is skipped then (review of #472).
        let tries: [String?] = enabled == nil ? [own, nil] : (own.map { [$0, enabled] } ?? [enabled])
        for modes in tries {
            let request = JourneyRequest(from: Self.placeID(from), to: Self.placeID(to), modes: modes, departing: time)
            switch await provider.journey(request) {
            case .fresh(let routes, _):
                found = routes
            case .refused(let why) where !Self.isUnreachable(why):
                // The planner said no (no journey on this mode, a stop it can't place): try any mode.
                found = []
            case .refused(let why), .stale(_, _, let why):
                return .failed(why, offline: false)
            case .offline:
                return .failed(Reason("offline"), offline: true)
            }
            if !found.isEmpty { break }
        }
        guard !leg.line.isEmpty else { return .found(found) }
        let want = TripPlan.lineKey(leg.line)
        func rides(_ route: JourneyRoute) -> Bool {
            route.legs.contains { !$0.isWalking && TripPlan.lineKey(Self.lineName($0)) == want }
        }
        return .found(found.filter(rides) + found.filter { !rides($0) })
    }

    func chosen(_ route: CommuteSavedRoute, departing: Date, modes: String? = nil) async -> Chosen {
        var notes: [String] = []
        var legs: [JourneyLeg] = []
        // KO / P1-B-2: a journey the rider picked is followed from the time it left, while that is still ahead (and within a
        // day: a corrupted time is never trusted); once it has passed, from now.
        let planFrom = Self.firstLegTime(pickedStart: route.startAt, departing: departing)
        var cursor = planFrom
        var start: String?
        var end: String?
        for leg in route.legs {
            let pick: JourneyRoute
            switch await options(for: leg, at: cursor, modes: modes) {
            case .failed(let why, let offline): return .failed(why, offline: offline)
            case .found(let options):
                guard let first = options.first else { return .noOption }
                pick = first
            }
            let ridden = pick.legs.filter { !$0.isWalking }.map(Self.lineName)
            if let note = LineChoice.substitutionNote(wanted: leg.line, ridden: ridden) { notes.append(note) }
            legs += pick.legs
            start = start ?? pick.departureTime
            end = pick.arrivalTime
            // The next leg is planned from when this one gets in (the provider has checked the times are in order).
            let arrives = DepartureFormatting.date(fromISO8601: pick.arrivalTime, near: cursor)
            cursor = arrives ?? cursor.addingTimeInterval(Double(max(0, pick.durationMinutes)) * 60)
        }
        guard let start, let end, let a = DepartureFormatting.date(fromISO8601: start, near: planFrom),
              let b = DepartureFormatting.date(fromISO8601: end, near: cursor), b >= a else { return .noOption }
        let rides = legs.filter { !$0.isWalking }.count
        let note = rides <= 1 ? "no changes" : (rides == 2 ? "1 change" : "\(rides - 1) changes")
        // The fare of a route stitched leg by leg needs `/v1/fare` (pay as you go charges origin to destination): not
        // asked here, so no price is shown rather than a sum of legs.
        return .planned(JourneyRoute(durationMinutes: max(1, Int(b.timeIntervalSince(a) / 60)), departureTime: start,
                                     arrivalTime: end, legs: legs, transferNote: note), notes: notes)
    }

    // MARK: Helpers (the legacy resolver's rules)

    static let pickedStartHorizon: TimeInterval = 24 * 3600

    /// Where the first leg is planned from: the picked journey's start when it is ahead of `departing` (and within a day), else `departing`.
    static func firstLegTime(pickedStart: Date?, departing: Date) -> Date {
        guard let pickedStart, pickedStart.timeIntervalSince1970.isFinite, pickedStart > departing,
              pickedStart.timeIntervalSince(departing) < pickedStartHorizon else { return departing }
        return pickedStart
    }

    /// The planner's place for a station: its id, else its coordinates, else its name.
    static func placeID(_ station: Station) -> String {
        if !station.id.isEmpty { return station.id }
        if let c = station.coordinate, c.isUsablePlace { return "\(c.latitude),\(c.longitude)" }
        return station.name
    }

    /// The saved leg's mode as the planner's `modes` names it.
    static func appMode(_ mode: String) -> String? {
        let m = mode.trimmingCharacters(in: .whitespaces)
        if m.isEmpty { return nil }
        return m == "national-rail" ? "rail" : m
    }

    static func lineName(_ leg: JourneyLeg) -> String {
        if let name = leg.lineName, !name.isEmpty { return name }
        return leg.label
    }

    /// A reason that says the provider couldn't be reached or read (worth keeping the last good plan for), as opposed
    /// to one where it answered "no".
    static func isUnreachable(_ why: Reason) -> Bool {
        TripFreshness.unreachableReasons.contains(why.code) || why.code == "decoding" || why.code == "offline"
    }
}
