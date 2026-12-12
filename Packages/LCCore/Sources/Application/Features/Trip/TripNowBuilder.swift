import Domain
import Foundation

// PR-A3: the one output. Everything a surface draws for this moment of the trip, as a `NowModel` (sentences as
// `TripLine`s: a kind and its data; CommuterCopy makes the words). Pure: the same engine state and time give the
// same model.

extension TripEngine {
    func model(now: Date, tripID: String? = nil) -> NowModel {
        let leg = leg
        let m = memory
        let phase = phase
        let issues = currentIssues(now: now)
        let instruction = issues.first?.message ?? phaseLine(now: now)
        let legArrival = legArrivalTime()
        // R62 (Change 138): the header reads the leg's direction: the same one the vehicle slot shows (the boarding row's
        // sign first, then the plan's, then the worked-out bound), never the sign in one and the bound in the other.
        var shownLeg = leg
        if let shown = displayDirection { shownLeg.direction = shown }
        var model = NowModel(
            tripID: tripID ?? plan.id, generatedAt: now, legIndex: legIndex, legCount: plan.legs.count, leg: shownLeg, phase: phase,
            issues: issues, instruction: instruction, then: phase.isFinished ? nil : thenLine(legArrival: legArrival),
            vehicle: vehicle(now: now), progress: shownStops(now: now).map { TripProgress(stops: $0) },
            legArrival: legArrival, tripArrival: tripArrival(legArrival: legArrival), nextLeg: nextLeg,
            freshness: freshness, proposal: proposal(issues: issues), pill: pill(), canUndo: canUndo,
            isConfirmingClose: confirmingClose && !phase.isFinished)
        if phase.isFinished { model.vehicle = nil }
        _ = m
        return model
    }

    // MARK: The stops (Change 266, K18)

    /// The stops the trip shows (the list, and the map's statuses: ADR-033, one answer). On board: the run's progress, as
    /// before. Before boarding (K18: the screen showed the boarding stop alone, against the standing rule that a bus or
    /// rail route is built from the data there is): the leg's route from the boarding stop on. Once the run is matched, its
    /// own calls (the tracker lays them on the line's sequence, so stops past TfL's 20-30 minute horizon are there without
    /// a time, never dropped); else the line's sequence from the boarding stop to the alighting stop (else the run's
    /// destination, else the end of the line its way), with no times. Before boarding nothing places the rider (or the
    /// vehicle) on it: every stop is `upcoming` (a skipped one stays `skipped`), so no template draws a rider's dot or a
    /// "Next". nil when the trip is over, on a walk, or with neither calls nor a line (National Rail before its train is
    /// matched).
    func shownStops(now: Date) -> [TripProgressStop]? {
        let phase = phase
        if phase.isRiding { return live.reading?.stops }
        guard phase.isPreBoard, leg.mode != .walking else { return nil }
        let stops: [TripProgressStop]
        if let r = live.reading, r.directionKnown, let b = r.stops.firstIndex(where: \.isBoarding) {
            // A list of the calls alone (no sequence) starts where the vehicle is, before the boarding stop: cut there.
            stops = Array(r.stops[b...])
        } else if let route = HeldRunTracker.route(context(now)), route.count > 1 {
            let alights = leg.alight != nil
            stops = route.enumerated().map { i, s in
                TripProgressStop(id: s.id, name: s.name, status: .upcoming, isBoarding: i == 0, isAlighting: alights && i == route.count - 1)
            }
        } else {
            return nil
        }
        guard stops.count > 1 else { return nil }
        return stops.map { s in
            var s = s
            if s.status != .skipped { s.status = .upcoming }
            return s
        }
    }

    // MARK: Words for the phase

    var lineName: String? { leg.line?.name ?? Placeholder.clean(live.row?.line) }

    /// `{point}`/`{place}` for the boarding point: the platform the data names, else the plan's; with neither, the
    /// stop's name (never a missing value).
    func placeArgs(_ leg: TripPlanLeg, platform: String?) -> (point: String, kind: BoardingPointKind?) {
        if let p = platform ?? leg.board.point {
            var kind = leg.board.pointKind
            // One rule with the board (`WireMode.boardingPointKind`): buses and trams stop at stops.
            if kind == .unknown { kind = leg.mode.boardingPointKind }
            return (p, kind == .unknown ? nil : kind)
        }
        return (leg.board.name, nil)
    }

    var departureTime: Date? { memory.departure ?? leg.plannedDeparture }

    func phaseLine(now: Date) -> TripLine {
        let leg = leg
        let place = placeArgs(leg, platform: memory.platform)
        let dep = departureTime
        switch phase {
        case .planned:
            guard let dep else { return TripLine(.starting) }
            if leg.walkSeconds == nil, let line = lineName {
                // The walk is unknown: what the board says, no "leave by" and no claim where the rider is.
                let minutes = max(0, Int(safe: dep.timeIntervalSince(now) / 60))
                return TripLine(.waitAt, TripLineArgs(minutes: minutes, point: place.point, pointKind: place.kind, line: line))
            }
            let leave = dep.addingTimeInterval(-(leg.walkSeconds ?? 0) - Self.leaveBuffer)
            return TripLine(.leaveBy, TripLineArgs(time: leave, stop: leg.board.name))
        case .walking:
            guard let dep else { return .fallback }
            return TripLine(.walkMakeIt, TripLineArgs(time: dep, point: place.point, pointKind: place.kind))
        case .interchange:
            guard let dep else { return .fallback }
            if let walk = leg.walkSeconds, let direction = displayDirection, !direction.isEmpty, let line = lineName {
                let minutes = max(1, Int(safe: (walk / 60).rounded(.up)))
                return TripLine(.changeTo, TripLineArgs(time: dep, minutes: minutes, point: place.point, pointKind: place.kind,
                                                        line: line, direction: direction))
            }
            return TripLine(.walkMakeIt, TripLineArgs(time: dep, point: place.point, pointKind: place.kind))
        case .atStop:
            guard let dep, let line = lineName else { return .fallback }
            let minutes = max(0, Int(safe: dep.timeIntervalSince(now) / 60))
            return TripLine(.waitAt, TripLineArgs(minutes: minutes, point: place.point, pointKind: place.kind, line: line))
        case .boarding:
            return TripLine(.boardNow, TripLineArgs(point: place.point, pointKind: place.kind))
        case .onBoard:
            if let alight = leg.alight {
                if let count = live.reading.map({ TripProgress(stops: $0.stops) }).flatMap({ $0.stops.isEmpty ? nil : $0.remainingToAlight }) {
                    return TripLine(.rideTo, TripLineArgs(count: count, stop: alight.name))
                }
                return towardsLine(towards: alight.name)
            }
            return towardsLine(towards: towards)
        case .approaching:
            return TripLine(.getOffNext, TripLineArgs(stop: leg.alight?.name ?? leg.board.name))
        case .arrived:
            if let alight = (hasLeg ? plan.legs[legIndex].alight : nil) { return TripLine(.arrived, TripLineArgs(stop: alight.name)) }
            return TripLine(.ended)
        case .ended:
            return TripLine(.ended)
        case .abandoned:
            return TripLine(.abandoned)
        case .unknown:
            return .fallback
        }
    }

    /// The front display's words: the plan's, else the row's destination, else the last stop the run calls at.
    var towards: String? {
        leg.towards ?? Placeholder.destination(live.row?.destination) ?? live.reading?.stops.last?.name
    }

    func towardsLine(towards: String?) -> TripLine {
        guard let line = lineName, let towards else { return .fallback }
        return TripLine(.rideTowards, TripLineArgs(line: line, towards: towards))
    }

    /// The sign word from the boarding station's own row (it changes along a tube line: stored per call), then the
    /// plan's direction; with neither saying anything (R62: a DLR row is unsigned), the bound worked out on the line.
    var displayDirection: DirectionLabel? {
        let planned = leg.direction
        if let sign = Placeholder.direction(live.row?.direction) {
            return DirectionLabel(sign: sign, heading: planned?.heading, basis: planned?.basis ?? .unknown, bearing: planned?.bearing)
        }
        if planned?.isEmpty ?? true, let worked = workedOutDirection { return worked }
        // R76: nothing says it now (offline after a relaunch, no line sequence yet): the one the rider last saw.
        if planned?.isEmpty ?? true, let carried = live.carriedDirection { return carried }
        return planned
    }

    func thenLine(legArrival: TripTime?) -> TripLine? {
        if let next = nextLeg, phase != .interchange {
            let line = TripLine(.thenLeg, TripLineArgs(time: next.plannedDeparture, stop: next.board.name, line: next.line?.name))
            return line.isComplete ? line : nil
        }
        if phase == .interchange, plan.legs.indices.contains(legIndex + 1) {
            let next = plan.legs[legIndex + 1]
            let line = TripLine(.thenLeg, TripLineArgs(time: next.plannedDeparture, stop: next.board.name, line: next.line?.name))
            return line.isComplete ? line : nil
        }
        guard leg.alight != nil, let arrive = legArrival?.best else { return nil }
        return TripLine(.thenArrive, TripLineArgs(arrive: arrive))
    }

    // MARK: Issues (plan section 5)

    func currentIssues(now: Date) -> [TripIssue] {
        guard !isFinished else { return [] }
        let leg = leg
        let m = memory
        let pre = m.phase.isPreBoard
        let mode = leg.mode
        var out: [TripIssue] = []
        func add(_ kind: TripIssueKind, _ severity: TripSeverity, _ line: TripLine) {
            out.append(TripIssue(kind: kind, severity: severity, message: line, since: live.since[kind] ?? now))
        }
        let nextAlt = live.alternatives.first.flatMap(RunMatcher.time)

        if let asked = live.asked, pre {
            add(.didYouBoard, .warning, TripLine(.didYouBoard, TripLineArgs(time: asked)))
        }
        if live.cancelled, pre {
            let time = live.row.flatMap { DepartureFormatting.date(fromISO8601: $0.scheduledAt) } ?? departureTime ?? now
            add(.cancelled, .alert, nextAlt.map { TripLine(.cancelled, TripLineArgs(time: time, next: $0)) }
                ?? TripLine(.cancelledNoNext, TripLineArgs(time: time)))
        }
        if leg.alight != nil, let end = live.curtailedAt {
            if pre, let alt = nextAlt, let line = lineName {
                let minutes = max(0, Int(safe: alt.timeIntervalSince(now) / 60))
                add(.curtailed, .alert, TripLine(.curtailed, TripLineArgs(minutes: minutes, stop: end.name, line: line, mode: mode)))
            } else {
                add(.curtailed, .alert, TripLine(.curtailedNoNext, TripLineArgs(stop: end.name, mode: mode)))
            }
        }
        if let alight = leg.alight, live.skips {
            add(.skipsYourStop, .alert, TripLine(.skipsYourStop, TripLineArgs(stop: alight.name, mode: mode)))
        }
        if m.phase.isRiding, let c = live.connection {
            let line = TripLine(.missedConnection, TripLineArgs(time: c.miss, next: c.next, arrive: c.arrive, stop: c.stop))
            if line.isComplete { add(.missedConnection, .alert, line) }
        }
        if pre, let was = m.wasPlatform, let current = m.platform {
            add(.platformChange, .alert, TripLine(.platformChange, TripLineArgs(point: current, wasPoint: was)))
        }
        if pre, case .delayed(let last)? = live.timing {
            add(.delayed, .warning, last.map { TripLine(.delayed, TripLineArgs(time: $0)) } ?? TripLine(.delayedNoEstimate))
        }
        if pre, let g = live.ghost, now.timeIntervalSince(g.at) < Self.ghostShown, now >= g.at.addingTimeInterval(-60) {
            add(.ghost, .warning, g.next.map { TripLine(.ghost, TripLineArgs(time: g.time, next: $0)) } ?? TripLine(.ghostNoNext, TripLineArgs(time: g.time)))
        }
        if [.planned, .walking, .atStop, .interchange].contains(m.phase), let shown = m.departure, let was = m.firstSeen,
           !live.cancelled, !(live.timing?.isDelayedWithoutEstimate ?? false) {
            if was.timeIntervalSince(shown) >= Self.moveThreshold {
                add(.earlier, .warning, TripLine(.earlierHurry, TripLineArgs(time: shown, was: was)))
            } else if shown.timeIntervalSince(was) >= Self.moveThreshold {
                add(.later, .info, TripLine(.later, TripLineArgs(time: shown, was: was)))
            }
        }
        // R171/R196 (L0): the rider's fixes contradict the run: a doubt, worded as one (what they are on instead is not known).
        if m.phase.isRiding, live.offRun, let line = lineName {
            add(.wrongVehicle, .warning, TripLine(.notOnRun, TripLineArgs(line: line, mode: mode)))
        }
        if m.phase == .onBoard, live.underground {
            add(.noGPSUnderground, .info, TripLine(.noGPSUnderground))
        }
        func rank(_ s: TripSeverity) -> Int {
            switch s {
            case .alert: 0
            case .warning: 1
            case .info: 2
            case .unknown: 3
            }
        }
        return out.enumerated().sorted { a, b in
            rank(a.element.severity) != rank(b.element.severity) ? rank(a.element.severity) < rank(b.element.severity) : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Vehicle, times, proposal, pill

    func vehicle(now: Date) -> VehicleIdentification? {
        let leg = leg
        guard leg.mode != .walking, hasLeg else { return nil }
        let m = memory
        var point = leg.board
        point.point = m.platform ?? leg.board.point
        // Side of the road needs a fresh, precise fix near the stop (decision 3); cycle 1 never claims it.
        point.side = .unknown
        let line = leg.line ?? LineRef(id: live.row?.line ?? "", name: live.row?.line ?? "")
        return VehicleIdentification(
            mode: leg.mode, line: line, frontDisplay: Placeholder.destination(live.row?.destination) ?? leg.towards,
            boardingPoint: point, wasPoint: m.phase.isPreBoard ? m.wasPlatform : nil, direction: displayDirection,
            departs: departs(now: now), run: m.run)
    }

    var precision: TimePrecision { leg.mode == .bus || leg.mode == .replacementBus ? .seconds : .wholeMinutes }

    func departs(now: Date) -> TripTime? {
        let m = memory
        let scheduled = live.row.flatMap { DepartureFormatting.date(fromISO8601: $0.scheduledAt) } ?? leg.plannedDeparture
        // R45/R48: on board, the boarding row's own time and basis: one source for the vehicle slot and the progress row
        // (they said 18:57 and 18:58; and "Timetable" under a live departure).
        if m.phase.isRiding, let b = live.reading?.stops.first(where: \.isBoarding)?.time, let t = b.best {
            return TripTime(scheduled: scheduled, expected: t, basis: b.basis, precision: precision, isCancelled: live.cancelled)
        }
        let delayed = live.timing?.isDelayedWithoutEstimate ?? false
        // R205 (Change 198): a bus TfL has lost before boarding keeps its last estimate, carried, not live.
        var basis: TripTimeBasis = live.lostSince == nil && (live.row != nil || live.reading?.boardingTime != nil) ? .live
            : (trackerKind == .held && m.phase.isRiding ? .estimated : (live.departureWasLive && (m.departure != nil || m.lastExpected != nil) ? .carried : .timetable))
        // R152: before boarding, a departure is live only under an answer that is live and no older than the board's own
        // stale rule (R160); under a stale or offline screen, or on an answer over two minutes old, it is the last good
        // estimate, carried, never "Live" (bus96: live departure, last answer 140 s old).
        if basis == .live, m.phase.isPreBoard, Self.answerIsOld(freshness, now: now) { basis = .carried }
        guard scheduled != nil || m.departure != nil else { return nil }
        return TripTime(scheduled: scheduled, expected: delayed ? nil : m.departure, lastExpected: m.lastExpected, basis: basis,
                        precision: precision, isDelayedNoEstimate: delayed, isCancelled: live.cancelled)
    }

    /// The answer behind `freshness` can no longer back a "live" claim: it is stale, offline or refused, or live but older
    /// than `BoardData.staleAtFetchAfter` at `now` (nothing has answered since).
    static func answerIsOld(_ f: TripFreshness, now: Date) -> Bool {
        switch f.kind {
        case .stale, .offline, .offlineFromGPS, .refused: return true
        case .live: return f.asOf.map { now.timeIntervalSince($0) > BoardData.staleAtFetchAfter } ?? false
        case .loading, .timetable, .unknown: return false
        }
    }

    /// `tripETA`: arrival at this leg's alighting stop. None when the alighting stop is unknown (rule 8). An estimate
    /// never reverts to the timetable: the last one is kept.
    func legArrivalTime() -> TripTime? {
        guard hasLeg, let alight = plan.legs[legIndex].alight else { return nil }
        _ = alight
        let r = live.reading
        let expected = r?.alightTime
        let riding = memory.phase.isRiding
        // R162 review 3: a partial answer's arrival is carried, even when only the last expected time is left.
        // R228 (L0): only the last expected time left (the stop dropped out of the calls): never live; what the stop's own
        // row says when that is not live (estimated), else carried.
        let rowBasis = r?.stops.first(where: \.isAlighting)?.time?.basis
        let keptBasis: TripTimeBasis = rowBasis.flatMap { $0 == .live || $0 == .unknown ? nil : $0 } ?? .carried
        var basis: TripTimeBasis = expected != nil ? (r?.basis ?? .live)
            : (live.lastAlightExpected != nil ? keptBasis : .timetable)
        if riding, basis == .live, freshness.kind != .live, freshness.kind != .loading { basis = freshness.kind == .offlineFromGPS ? .fromYourGPS : .carried }
        if memory.phase == .arrived, let at = memory.alightedAt {
            // A held (DLR) arrival worked out on time alone is an estimate, never drawn as live.
            let estimated = trackerKind == .held && r?.stops.last(where: \.isAlighting)?.time?.basis != .live
            return TripTime(scheduled: leg.plannedArrival, expected: at, basis: estimated ? .estimated : .live, precision: precision)
        }
        return TripTime(scheduled: leg.plannedArrival, expected: expected, lastExpected: live.lastAlightExpected, basis: basis,
                        precision: r?.precision ?? precision, isDelayedNoEstimate: r?.alightDelayedNoEstimate ?? false)
    }

    func tripArrival(legArrival: TripTime?) -> TripTime? {
        if nextLeg == nil { return legArrival }
        guard let last = plan.legs.last, let arrival = last.plannedArrival else { return nil }
        return TripTime(scheduled: arrival, basis: .timetable)
    }

    func proposal(issues: [TripIssue]) -> TripProposal? {
        guard !isFinished else { return nil }
        if memory.phase.isRiding, let c = live.connection {
            let line = TripLine(.missedConnection, TripLineArgs(time: c.miss, next: c.next, arrive: c.arrive, stop: c.stop))
            guard line.isComplete else { return nil }
            return TripProposal(kind: .missedConnection, message: line, replacement: c.replacement, arriveAt: c.arrive)
        }
        if live.asked != nil, memory.phase.isPreBoard, !live.askDeclined, let alt = live.alternatives.first,
           let t = RunMatcher.time(alt), let line = lineName {
            var replacement = leg
            replacement.plannedDeparture = t
            replacement.run = RunMatcher.key(for: alt, leg: leg, rows: [])
            return TripProposal(kind: .didYouBoard, message: TripLine(.thenLeg, TripLineArgs(time: t, stop: leg.board.name, line: line)),
                                replacement: replacement)
        }
        if live.cancelled, memory.phase.isPreBoard, !live.cancelledDeclined, let alt = live.alternatives.first,
           let t = RunMatcher.time(alt), let line = lineName {
            var replacement = leg
            replacement.plannedDeparture = t
            replacement.run = RunMatcher.key(for: alt, leg: leg, rows: [])
            return TripProposal(kind: .cancelled, message: TripLine(.thenLeg, TripLineArgs(time: t, stop: leg.board.name, line: line)),
                                replacement: replacement)
        }
        return nil
    }

    func pill() -> TripPill? {
        guard !isFinished, phase.showsPill else { return nil }
        let leg = leg
        let title: TripLine
        if phase == .interchange {
            title = TripLine(.pillNextLeg, TripLineArgs(stop: leg.board.name, line: lineName))
        } else if let alight = leg.alight {
            // R265: the direction the rider is going, the same one the trip header shows (sign alone, else the worked-out bound).
            title = TripLine(.pillOnBoard, TripLineArgs(stop: alight.name, line: lineName, direction: displayDirection))
        } else {
            title = TripLine(.pillOnBoardTowards, TripLineArgs(line: lineName, towards: towards, direction: displayDirection))
        }
        var handsOver: TripLine?
        if phase == .approaching, let next = nextLeg {
            let l = TripLine(.pillNextLeg, TripLineArgs(stop: next.board.name, line: next.line?.name))
            handsOver = l.isComplete ? l : nil
        }
        return TripPill(title: title.isComplete ? title : .fallback, legIndex: legIndex, legCount: plan.legs.count,
                        isConfirmingClose: confirmingClose, handsOverTo: handsOver)
    }
}
