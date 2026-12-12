import Domain
import Foundation

// PR-A3 (plan A1 run identity; data spike "Run key per mode"; ledger R10, R15): finding the planned run among a
// station's arrivals, poll after poll.
//
// - Bus: line + registration (+ direction when both know it). The registration carries on into the bus's next trip,
//   so a row with the same key far from the run's time is that next trip, never this run.
// - Tube: line + train number; one train listed under two lines at one platform (403 under H&C and Metropolitan) is
//   one run: the other line is learnt into `RunKey.alsoLines`.
// - Overground, Elizabeth line, National Rail: the Darwin RID (`serviceId`, or TfL's `vehicleId`, which is the RID).
// - DLR (and any row with no vehicle id, or a placeholder such as "000": R127): `.held` on the boarding stop, matched
//   by time.
// Repeated keys in one answer never merge: one row is chosen (the one nearest the run's time), the others are left.

enum RunMatcher {
    /// A keyed row this far from the run's time is another trip of the same vehicle (the bus's next trip, ≥ 30 min
    /// on), not this run running late or early.
    static let keyedBefore: TimeInterval = 10 * 60
    static let keyedAfter: TimeInterval = 25 * 60
    /// A held (DLR) train is the row within this of its last time.
    static let heldWindow: TimeInterval = 150

    /// R254 (Change 204): what is known about National Rail trains when one is matched to a leg. `callsByRID`: the
    /// stops each train calls at after the leg's boarding station (`identityCalls`), from the engine's own Darwin calls
    /// by RID; a train not here has unknown calls. `termini`: places whose coordinates are known, by `TripPlan.placeKey`.
    /// `servingByRID`: the same calls with cancelled ones left out (`servingCalls`), for "is this a train the rider can
    /// take instead" (alternatives, the missed-connection offer), where a call cancelled at the stop is no train at all.
    struct RailEvidence: Sendable {
        var callsByRID: [String: [String]] = [:]
        var termini: [String: Coordinate] = [:]
        var servingByRID: [String: [String]] = [:]
        init(callsByRID: [String: [String]] = [:], termini: [String: Coordinate] = [:],
             servingByRID: [String: [String]] = [:]) {
            self.callsByRID = callsByRID
            self.termini = termini
            self.servingByRID = servingByRID
        }
    }

    /// R254 review 1 (S1): the stops a train still calls at after the leg's boarding station (cancelled calls left out).
    static func servingCalls(_ calls: [RailCall], leg: TripPlanLeg) -> [String]? {
        TripPlan.callsAfter(calls, boarding: leg.board.name, crs: TripPlan.crs(leg.board.id))
    }

    /// R254: the stops a train calls at after the leg's boarding station (`TripPlan.callsAfter`), for identity. A call
    /// cancelled at the rider's stop still names the planned train (the rider is warned it no longer calls there, never
    /// handed another train). nil when the boarding station is not among the calls: unknown, never a match.
    static func identityCalls(_ calls: [RailCall], leg: TripPlanLeg) -> [String]? {
        let all = calls.map { c -> RailCall in var c = c; c.cancelled = nil; return c }
        return TripPlan.callsAfter(all, boarding: leg.board.name, crs: TripPlan.crs(leg.board.id))
    }

    /// The row's Darwin RID (`serviceId`, else TfL's `vehicleId`).
    static func rid(_ r: Departure) -> String? {
        Placeholder.clean(r.serviceId) ?? Placeholder.vehicleID(r.vehicleId)
    }

    /// R254: a National Rail leg's rows are matched by the rail rule (`isLegsTrain`), never by a destination name. Bus,
    /// tram, tube, DLR, Overground and Elizabeth line legs are untouched.
    static func isRail(_ leg: TripPlanLeg) -> Bool { leg.mode == .nationalRail }

    /// Rows on the leg's lines with a readable time; no name check (a National Rail row's name says nothing about the way
    /// it runs: the loop train via Woolwich is "London Cannon Street" or "Dartford" on Charlton's board).
    static func onLine(_ rows: [Departure], leg: TripPlanLeg, run: RunKey?) -> [Departure] {
        let lines = lines(leg, run)
        return rows.filter { r in time(r) != nil && (lines.isEmpty || lines.contains(norm(r.line))) }
    }

    /// R254: what the train's known calls say. true: they include the leg's alighting stop (by place key or station code,
    /// never a name inside another: New Eltham is not Eltham). false: they do not. nil: unknown (no RID, calls not
    /// fetched, the boarding station missing from them, or no alighting stop to look for).
    /// `serving`: the cancel-aware calls (a train the rider could take instead), not the identity ones.
    static func callsVerdict(_ r: Departure, leg: TripPlanLeg, rail: RailEvidence, serving: Bool = false) -> Bool? {
        guard let alight = leg.alight, let rid = rid(r),
              let calls = serving ? rail.servingByRID[rid] : rail.callsByRID[rid] else { return nil }
        let code = TripPlan.crs(alight.id)
        guard !TripPlan.placeKey(alight.name).isEmpty || code != nil else { return nil }
        return TripPlan.calls(calls, at: alight.name, crs: code)
    }

    /// R254: whether the row's terminus, placed, lies the leg's way from the boarding stop. nil: can't tell (the end is not
    /// placed, or the leg's own stops have no coordinates): never taken as "the right way".
    static func headsTheLegsWay(_ r: Departure, leg: TripPlanLeg, rail: RailEvidence) -> Bool? {
        guard let dest = Placeholder.destination(r.destination), let end = rail.termini[TripPlan.placeKey(dest)],
              let aLat = leg.board.latitude, let aLon = leg.board.longitude,
              let bLat = leg.alight?.latitude, let bLon = leg.alight?.longitude,
              [aLat, aLon, bLat, bLon, end.latitude, end.longitude].allSatisfy(\.isFinite) else { return nil }
        let k = cos(aLat * .pi / 180)
        let legNorth = bLat - aLat, legEast = (bLon - aLon) * k
        guard legNorth != 0 || legEast != 0 else { return nil }
        let endNorth = end.latitude - aLat, endEast = (end.longitude - aLon) * k
        return legNorth * endNorth + legEast * endEast > 0
    }

    /// R254 (Change 204; the rule from #259's author, C, decided under JB's B→C authorisation): a National Rail row is the
    /// leg's train only if (1) its calls are known and include the leg's alighting stop, at any time (a stale plan: the
    /// next train that calls there is still the rider's); else (2) its timetabled time is within `TripPlan.railMatchWindow`
    /// of the leg's planned departure AND its terminus is placed and does not head away; else it is refused. Known calls
    /// decide on their own (a train that does not call there is refused even at the planned minute).
    static func isLegsTrain(_ r: Departure, leg: TripPlanLeg, rail: RailEvidence) -> Bool {
        if let byCalls = callsVerdict(r, leg: leg, rail: rail) { return byCalls }
        guard let planned = leg.plannedDeparture, let t = TripPlan.boardTime(r) ?? time(r), t.isFiniteInstant,
              abs(t.timeIntervalSince(planned)) <= TripPlan.railMatchWindow else { return false }
        return headsTheLegsWay(r, leg: leg, rail: rail) == true
    }

    /// R254 review 1 (B2, S1): a National Rail train the rider can take instead of the run (a ghost, a missed or cancelled
    /// train, switched to with no tap): only with positive evidence: its calls (cancelled ones left out) include the
    /// alighting stop. Never by its name, and (review of #403, finding 1) never by its direction alone: a fast train or
    /// another branch heads the same way, and the switched-to run is keyed by its RID, its calls never checked again. With
    /// none, the run is forgotten and found again by its calls (`find`); the engine asks the calls of the trains after a
    /// keyed run while the rider waits (`TripEngine.railCandidateAsks`).
    static func isRailAlternative(_ r: Departure, leg: TripPlanLeg, rail: RailEvidence) -> Bool {
        callsVerdict(r, leg: leg, rail: rail, serving: true) == true
    }

    /// Line names and ids compared on letters and digits only ("Hammersmith & City" = "hammersmith-city").
    static func norm(_ s: String?) -> String {
        (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func time(_ row: Departure) -> Date? {
        DepartureFormatting.date(fromISO8601: row.expectedAt).flatMap { $0.isFiniteInstant ? $0 : nil }
            ?? DepartureFormatting.date(fromISO8601: row.scheduledAt).flatMap { $0.isFiniteInstant ? $0 : nil }
    }

    /// Lines the leg can be on: the plan's line (id and name) and, for a tube train, the lines it is also listed under.
    static func lines(_ leg: TripPlanLeg, _ run: RunKey?) -> Set<String> {
        var s = Set([norm(leg.line?.id), norm(leg.line?.name), norm(run?.line)])
        for l in run?.alsoLines ?? [] { s.insert(norm(l)) }
        s.remove("")
        return s
    }

    /// Rows on the leg's line, going the leg's way (destination or sign word), not ending here, with a readable time.
    static func candidates(_ rows: [Departure], leg: TripPlanLeg, run: RunKey?) -> [Departure] {
        let lines = lines(leg, run)
        return rows.filter { r in
            guard time(r) != nil else { return false }
            if !lines.isEmpty, !lines.contains(norm(r.line)) { return false }
            return goesTheLegsWay(r, leg: leg)
        }
    }

    /// The row's destination or sign word agrees with the leg's, when both are known. A row with neither is not
    /// refused (a tube row without a destinationName).
    static func goesTheLegsWay(_ r: Departure, leg: TripPlanLeg) -> Bool {
        // R253: a Northern line train via the other branch from the one the leg alights on is not the leg's run.
        if TripPlan.ridesOtherBranch(line: r.line, via: r.via, path: [leg.alight?.name ?? ""]) { return false }
        let dest = TripPlan.placeKey(Placeholder.destination(r.destination) ?? "")
        if let towards = leg.towards.map(TripPlan.placeKey), !towards.isEmpty, !dest.isEmpty {
            // Containment on `containmentKey`s, as the Leave-by match (R20): London Bridge is not inside Kew Bridge.
            let destIn = TripPlan.containmentKey(Placeholder.destination(r.destination) ?? "")
            let towardsIn = TripPlan.containmentKey(leg.towards ?? "")
            if TripPlan.destinationAgrees(row: destIn, planned: towardsIn) { return true }
            // A different destination on the same platform word still goes the same way (a short-working).
            if let sign = leg.direction?.sign, !r.direction.isEmpty { return norm(sign) == norm(r.direction) }
            return leg.alight.map { TripPlan.placeKey($0.name) == dest } ?? false
        }
        if let sign = leg.direction?.sign, !r.direction.isEmpty { return norm(sign) == norm(r.direction) }
        return true
    }

    /// Whole-word containment ("blackheath village or north greenwich" contains "north greenwich"; "tonbridge" does
    /// not contain "bridge": ledger R20). One rule with the Leave-by match (`TripPlan.placeWords`, Change 186); callers
    /// pass `TripPlan.containmentKey`s.
    static func words(_ a: String, contain b: String) -> Bool {
        TripPlan.placeWords(a, contain: b)
    }

    /// The key a row gives the leg's run.
    static func key(for r: Departure, leg: TripPlanLeg, rows: [Departure]) -> RunKey {
        // The plan's line id when the row is on the plan's line; the row's own line otherwise (a tube train listed
        // under another line keeps that line, so identity can tell them apart).
        let onPlannedLine = leg.line.map { [norm($0.id), norm($0.name)].contains(norm(r.line)) } ?? true
        let line = onPlannedLine ? (leg.line?.id ?? r.line) : r.line
        if let rid = Placeholder.clean(r.serviceId) { return .rail(rid: rid, mode: leg.mode, line: line) }
        // R127 (Change 162): a "000" train number is none: the leg is held on the boarding stop, as the DLR is.
        let vehicle = Placeholder.vehicleID(r.vehicleId)
        switch leg.mode {
        case .bus, .replacementBus:
            if let v = vehicle { return .bus(line: line, registration: v, direction: nil, terminus: nil) }
        case .tube:
            if let v = vehicle { return .tube(line: line, train: v, alsoLines: alsoLines(for: r, in: rows)) }
        case .overground, .elizabethLine, .nationalRail:
            if let v = vehicle { return .rail(rid: v, mode: leg.mode, line: line) }
        case .tram:
            // R90 (Change 151): the fleet number is the tram's identity (as `TripBridge.runKey` keys it). Without this a
            // tram run was never found on the board again (a `.held` key is no `.tramFleetNumber`).
            if let v = vehicle { return .tram(fleet: v, terminus: nil) }
        default:
            break
        }
        return .held(mode: leg.mode, line: line, boardingStopID: leg.board.id)
    }

    /// Tube: other lines the same train number is listed under at the same platform within 90 s (one train, two
    /// listings).
    static func alsoLines(for r: Departure, in rows: [Departure]) -> [String] {
        guard let v = Placeholder.vehicleID(r.vehicleId), let t = time(r) else { return [] }
        var out: [String] = []
        for o in rows where norm(o.line) != norm(r.line) && Placeholder.vehicleID(o.vehicleId) == v
            && norm(o.platform) == norm(r.platform) {
            if let u = time(o), abs(u.timeIntervalSince(t)) <= 90, !out.contains(o.line) { out.append(o.line) }
        }
        return out
    }

    /// Whether a row is the run (identity only; the time window is applied by `find`).
    static func isRun(_ r: Departure, run: RunKey, leg: TripPlanLeg, rows: [Departure]) -> Bool {
        switch run.kind {
        case .held, .unknown:
            return false
        case .darwinRID:
            guard let rid = run.vehicle else { return false }
            return [Placeholder.clean(r.serviceId), Placeholder.vehicleID(r.vehicleId)].compactMap { $0 }.contains(rid)
        default:
            return key(for: r, leg: leg, rows: rows).isSameRun(run)
        }
    }

    /// The row for the run. `near`: the run's last known time (the plan's departure before the first match).
    /// Keyed runs: rows with the key, inside the window around `near`, nearest first. Held runs (DLR): the row on
    /// the line going the leg's way nearest `near` within `heldWindow`. No key yet: the first candidate leaving at or
    /// after `notBefore`. R254 (Change 204): on a National Rail leg "going the leg's way" is `isLegsTrain` (where it calls,
    /// else its time and placed end, from `rail`), never the destination name; keyed (RID) runs are unchanged.
    static func find(_ rows: [Departure], leg: TripPlanLeg, run: RunKey?, near: Date?, notBefore: Date,
                     rail: RailEvidence = RailEvidence()) -> Departure? {
        // R254: a National Rail leg's pool is every row on its line, then the rail rule; never the destination name.
        let rail = isRail(leg) ? rail : nil
        let pool = rail != nil ? onLine(rows, leg: leg, run: run) : candidates(rows, leg: leg, run: run)
        if let run, !run.isHeld {
            // Same key AND one of the run's lines (a train number on another line is another train), except a RID,
            // which is unique on its own.
            let lines = lines(leg, run)
            let keyed = rows.filter { r in
                time(r) != nil && isRun(r, run: run, leg: leg, rows: rows)
                    && (run.kind == .darwinRID || lines.isEmpty || lines.contains(norm(r.line)))
                    // The same train listed going the other way (to reverse at the end of the line) is not yet the run.
                    && (run.kind == .darwinRID || goesTheLegsWay(r, leg: leg))
            }
            guard let near else { return keyed.min { (time($0) ?? .distantFuture) < (time($1) ?? .distantFuture) } }
            return keyed.filter { r in
                guard let t = time(r) else { return false }
                return t >= near.addingTimeInterval(-keyedBefore) && t <= near.addingTimeInterval(keyedAfter)
            }.min { abs((time($0) ?? .distantFuture).timeIntervalSince(near)) < abs((time($1) ?? .distantFuture).timeIntervalSince(near)) }
        }
        if run?.isHeld == true, let near {
            // A held National Rail run (rows with no RID) is the row near its last time that its calls or its placed end
            // still say goes the leg's way (the time is checked here, against the run, not the plan).
            return pool.filter { r in
                (time(r).map { abs($0.timeIntervalSince(near)) <= heldWindow } ?? false)
                    && (rail.map { callsVerdict(r, leg: leg, rail: $0) ?? (headsTheLegsWay(r, leg: leg, rail: $0) == true) } ?? true)
            }
            .min { abs((time($0) ?? .distantFuture).timeIntervalSince(near)) < abs((time($1) ?? .distantFuture).timeIntervalSince(near)) }
        }
        return pool.filter { r in
            (time(r) ?? .distantPast) >= notBefore && (rail.map { isLegsTrain(r, leg: leg, rail: $0) } ?? true)
        }.min { (time($0) ?? .distantFuture) < (time($1) ?? .distantFuture) }
    }

    /// Later departures on the same line and way, after `after`, not cancelled, excluding the run itself: the "next"
    /// of ghost, cancelled and curtailed.
    static func alternatives(_ rows: [Departure], leg: TripPlanLeg, run: RunKey?, after: Date,
                             rail: RailEvidence = RailEvidence()) -> [Departure] {
        // R254 review 1 (B2): a National Rail leg's alternatives are the trains on its line with positive evidence, never
        // the ones named like the planner's "towards".
        (isRail(leg) ? onLine(rows, leg: leg, run: run) : candidates(rows, leg: leg, run: run))
            .filter { r in
                guard let t = time(r), t > after.addingTimeInterval(30), !r.statusIsCancelled else { return false }
                if let run, !run.isHeld, isRun(r, run: run, leg: leg, rows: rows) { return false }
                if isRail(leg), !isRailAlternative(r, leg: leg, rail: rail) { return false }
                return true
            }
            .sorted { (time($0) ?? .distantFuture) < (time($1) ?? .distantFuture) }
    }
}
