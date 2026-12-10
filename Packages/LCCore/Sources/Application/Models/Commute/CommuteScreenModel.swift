import Domain
import Foundation

// Change 237: the Commute tab's screen model (Labs `newCommute`). Built only from the application layer's answer
// (`CommuteScreen`, Change 169) and the words of CommuterCopy, so every template and theme draws the same trip, the same
// rows and the same honesty lines (ADR-023: a theme never needs a change to the layers below). Times that tick
// (countdowns, ages) are kept as instants and worded against the Chassis clock when drawn.

public struct CommuteScreenModel: Sendable {
    /// The header: which trip and why, and the flip or end control.
    public struct Header: Sendable, Equatable {
        /// "TO WORK", "HOME", "ONE-OFF TRIP".
        public let chip: String
        /// "Charlton to Liverpool Street".
        public let title: String
        /// "You're near home", "Morning", "Your pick", "One-off trip".
        public let reason: String
        /// The flip or end button's words, and what it sends.
        public let endLabel: String
        public let endSpoken: String
        public let endIntent: CommuteIntent
    }

    /// The Leave-by hero.
    public enum Hero: Sendable {
        /// Nothing to say yet (the plan or the board is still coming).
        case none
        /// A departure to aim for.
        case leave(Leave)
        /// Nothing catchable: what is true instead (the plan's own departure as it is, the timetable, or nothing).
        case note(Note)
        /// The trip can't be planned now (refused, or offline with nothing held): never "nothing to catch".
        case cannotPlan(title: String, detail: String, spoken: String)
    }

    public struct Leave: Sendable {
        public let rowID: String
        /// "Leave by", "Leave now", "Board now", "Wait at the stop", "Departs".
        public let label: Phrase
        /// The big time: when to leave, or when it departs (nil for "Leave now" and "Board now").
        public let time: Date?
        public let line: String
        public let mode: WireMode
        public let destination: String
        public let direction: TripDirectionModel?
        /// "Leave Charlton Park Road".
        public let leaveWords: String
        /// "Arrive Wyndcliff Road 09:42"; nil when the plan can't time it.
        public let arriveWords: String?
        /// From a live board (and, for the arrival, a live plan too). false: from the last good answer, shown with its age.
        public let isLive: Bool
    }

    public struct Note: Sendable {
        public let label: String
        public let big: String
        public let detail: String
        /// The big words are a time to act on (drawn in the act-on colour) only when this is true.
        public let actionable: Bool
        public let spoken: String
    }

    /// One departure for the followed route.
    public struct Row: Sendable, Identifiable {
        public let id: String
        public let line: String
        public let mode: WireMode
        public let lineID: String?
        public let destination: String
        public let direction: TripDirectionModel?
        /// "Platform 4" / "Stop M"; nil when not shown.
        public let point: Phrase?
        /// The time it goes (the estimate, else the timetable); nil when there is none to show.
        public let time: Date?
        public let timing: DepartureTiming
        /// "Leave by 08:12", "Leave now", "Too tight", "Board now"; nil when nothing can be said (no walk).
        public let reach: Phrase?
        public let isCatchable: Bool
        public let isHero: Bool
        /// Track it (start the trip with every leg of the route): only while the Commute screen offers it.
        public let canTrack: Bool
        /// The planner route this row belongs to (for the leg chips).
        public let rides: Int

        func whileRiding() -> Row {
            Row(id: id, line: line, mode: mode, lineID: lineID, destination: destination, direction: direction, point: point, time: time,
                timing: timing, reach: nil, isCatchable: isCatchable, isHero: false, canTrack: false, rides: rides)
        }
    }

    /// The route followed, as a card.
    public struct Card: Sendable {
        /// "Your morning route", "TfL's fastest", "TfL's fastest · your pick can't be planned now".
        public let source: String
        public let legs: [Leg]
        /// "17 min · 1 change".
        public let summary: String
        /// "£4.60" when the fare came with the plan (and fares are shown).
        public let fare: String?
        public let fareDetail: String?

        public struct Leg: Sendable, Identifiable {
            public let id: Int
            public let label: String
            public let mode: WireMode
            public let lineID: String?
            public let isWalk: Bool
        }
    }

    public enum Phase: Sendable, Equatable {
        /// No Home or Work: nothing to show but the way to set them (never saved from here).
        case setup(missingHome: Bool, missingWork: Bool)
        case trip
    }

    public let phase: Phase
    public let isLocked: Bool
    public let header: Header?
    /// The board's honesty line: nil while live; "Loading", "Updated 2 min ago", "Offline · last updated 08:15",
    /// "Couldn't reach TfL". Worded against the clock when drawn (`stateLine(now:)`).
    public let freshness: TripFreshness
    /// The plan's honesty line (the route, card and arrival come from it): nil while live or loading.
    public let planFreshness: TripFreshness
    public let hero: Hero
    public let card: Card?
    public let departures: [Row]
    /// No departure could be tied to the plan: the rows are the whole board, as information only.
    public let unmatchedBoard: Bool
    /// R100 line notes and the alerts the model holds, as lines of words.
    public let notes: [String]
    /// Service notices lifted from disruptions alerts, shown via ServiceNoticeSlot (BKA task 1).
    public let notices: [ShownNotice]
    /// "Going somewhere else today?"; nil when the action isn't offered.
    public let elsewhere: String?
    public let actions: Set<CommuteScreen.Action>

    // MARK: Words that tick

    /// The board's state line against `now`: nil while live.
    public func stateLine(now: Date) -> Phrase? {
        guard phase == .trip else { return nil }
        return Self.stateLine(freshness, now: now)
    }

    /// The plan's age, only when it is not live (and has answered at all): "Route planned 20 min ago".
    public func planLine(now: Date) -> Phrase? {
        guard phase == .trip, planFreshness.kind != .live, planFreshness.kind != .loading, planFreshness.kind != .refused else { return nil }
        guard let age = planFreshness.age(now: now) else { return nil }
        return Phrase(.commutePlanAge, ["age": .phrase(BoardFormat.age(age))])
    }

    static func stateLine(_ freshness: TripFreshness, now: Date) -> Phrase? {
        let provider = Phrase(freshness.isNationalRail ? .providerNationalRail : .providerTfL)
        switch freshness.kind {
        case .live: return nil
        case .loading: return Phrase(.stateLoading)
        case .refused where freshness.isUnreachable:
            return Phrase(.stateFailed, ["provider": .phrase(provider)])
        case .refused:
            return Phrase(.commuteBoardRefused)
        case .offline:
            return freshness.asOf.map { Phrase(.stateOffline, text: ["time": BoardFormat.clock($0)]) } ?? Phrase(.stateOfflineNoData)
        default:
            return freshness.age(now: now).map { Phrase(.stateStale, ["age": .phrase(BoardFormat.age($0))]) } ?? Phrase(.stateLoading)
        }
    }

    /// A row's countdown against `now`: "Due", "4 min", "40 s" (a bus), "Left", "Delayed", "Cancelled".
    public static func countdown(_ row: Row, now: Date) -> Phrase {
        switch row.timing {
        case .due(let target):
            switch ArrivalPrecision.of(mode: row.mode.rawValue).countdown(seconds: Int(safe: target.timeIntervalSince(now))) {
            case .due: return Phrase(.boardDue)
            case .seconds(let n): return Phrase(n == 1 ? .boardSecondOne : .boardSeconds, text: ["sec": String(n)])
            case .minutes(let n): return Phrase(n == 1 ? .boardMinuteOne : .boardMinutes, text: ["min": String(n)])
            }
        case .left: return Phrase(.boardLeft)
        case .delayed: return Phrase(.boardDelayed)
        case .cancelled: return Phrase(.boardCancelled)
        case .unknown: return Phrase(.boardPlatformNotShown)
        }
    }

    /// One row for VoiceOver: line, destination, direction, countdown, reach.
    public static func spoken(_ row: Row, now: Date) -> String {
        var parts = [row.line, CopyKey.boardTowards.text(.spoken, ["place": row.destination])]
        if let d = row.direction, !d.isEmpty { parts.append(d.text(.spoken)) }
        parts.append(countdown(row, now: now).text(.spoken))
        if let p = row.point { parts.append(p.text(.spoken)) }
        if let r = row.reach { parts.append(r.text(.spoken)) }
        return parts.joined(separator: ", ")
    }

    // MARK: Building

    /// The screen model for the application's answer. `fare`: the route's fare after the rider's Show fares setting, applied by CommuterFeatures (Change 228).
    public static func make(_ screen: CommuteScreen, fare: JourneyFare? = nil, cautions: [LegCaution] = [], now: Date,
                            riding: Bool = false) -> CommuteScreenModel {
        if case .setup(let home, let work) = screen.phase {
            return CommuteScreenModel(phase: .setup(missingHome: home, missingWork: work), isLocked: screen.isLocked, header: nil,
                                      freshness: screen.freshness, planFreshness: screen.planFreshness, hero: .none, card: nil,
                                      departures: [], unmatchedBoard: false, notes: [], notices: [], elsewhere: nil, actions: screen.actions)
        }
        let header = screen.context.map { context -> Header in
            let h = context.header
            let intent: CommuteIntent = { if case .flip = h.endAction { return .flip }; return .endTrip }()
            return Header(chip: h.chip(), title: context.trackerTitle(), reason: h.reason(), endLabel: h.endLabel(.full),
                          endSpoken: h.endLabel(.spoken), endIntent: intent)
        }
        let heroID: String? = { if case .leave(let l) = screen.hero { return l.row.id }; return nil }()
        let canTrack = screen.actions.contains(.openRow)
        var rows = screen.departures.map { row(for: $0, isHero: $0.id == heroID, canTrack: canTrack) }
        // K82A: on the vehicle there is no stop to reach and no train to catch: no walk verdict, no catch hero, no second trip.
        if riding { rows = rows.map { $0.whileRiding() } }
        let notes = cautions.compactMap { c -> String? in
            guard case .couldNotCheck = c else { return nil }
            return c.text()
        } + screen.alerts.notes
        let notices: [ShownNotice] = cautions.compactMap { caution in
            guard case .line(let name, let status, let reason) = caution else { return nil }
            let headline = "\(name): \(status)"
            let id = ServiceNotices.noticeID(lineID: "", severity: nil, text: headline)
            return ShownNotice(kind: .line, id: id, lineID: "", lineName: name,
                               status: status, headline: headline, detail: reason, display: .collapsed)
        }
        return CommuteScreenModel(
            phase: .trip, isLocked: screen.isLocked, header: header, freshness: screen.freshness,
            planFreshness: screen.planFreshness, hero: riding ? ridingHero(screen, now: now) : hero(screen, now: now), card: card(screen, fare: fare),
            departures: rows, unmatchedBoard: screen.unmatchedBoard, notes: notes, notices: notices,
            elsewhere: screen.actions.contains(.goElsewhere) ? screen.elsewherePrompt() : nil, actions: screen.actions)
    }

    /// While riding, a catch hero (leave by / board now / "too tight" / the board's fallbacks) is no answer: none. Setup and
    /// cannot-plan states still say what they say.
    static func ridingHero(_ screen: CommuteScreen, now: Date) -> Hero {
        switch screen.hero {
        case .leave, .fallback, .none: return .none
        case .cannotPlan: return hero(screen, now: now)
        }
    }

    static func row(for r: LeaveBy.Row, isHero: Bool, canTrack: Bool) -> Row {
        let d = r.departure
        let mode = d.wireMode
        let point = Placeholder.clean(d.platform).map { mode.boardingPointKind.phrase($0) }
        return Row(id: r.id, line: Placeholder.clean(d.operatorName) ?? d.line, mode: mode, lineID: lineID(d),
                   destination: StationSearchCleanup.displayName(d.destination), direction: direction(r),
                   point: point, time: r.expected, timing: r.timing, reach: reach(r), isCatchable: r.isCatchable,
                   isHero: isHero, canTrack: canTrack && !r.isCancelled && !r.timing.hasLeft,
                   rides: r.route?.legs.filter { !$0.isWalking }.count ?? 0)
    }

    /// The line id the official colours are keyed by: a bus route is its number; others by name.
    static func lineID(_ d: Departure) -> String? {
        let name = d.line.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return name.lowercased().replacingOccurrences(of: " & ", with: "-").replacingOccurrences(of: " ", with: "-")
    }

    /// The row's direction: the sign word as signed (never TfL's "inbound"/"outbound", which are not signage), else the
    /// heading worked out from the plan's ride (boarding stop to where it takes the rider). nil: nothing true to say.
    static func direction(_ r: LeaveBy.Row) -> TripDirectionModel? {
        let worked = LeaveBy.fallbackCopy(r, hasTrip: true, walkMinutes: nil).direction
        // Only an official sign word (the Board's allow-list): never "inbound"/"outbound" or an unsigned platform word.
        let sign = SignWord.clean(r.departure.direction)
        let label = DirectionLabel(sign: sign, heading: worked?.heading, basis: worked?.basis ?? .unknown)
        return label.isEmpty ? nil : TripDirectionModel(label)
    }

    static func reach(_ r: LeaveBy.Row) -> Phrase? {
        if r.isCancelled || r.timing.hasLeft { return nil }
        switch r.reach {
        case .leave(let at): return Phrase(.commuteRowLeaveBy, text: ["time": BoardFormat.clock(at)])
        case .leaveNow: return Phrase(.commuteRowLeaveNow)
        case .tooTight: return Phrase(.commuteRowTooTight)
        case .beforeArrival: return Phrase(.commuteRowBeforeArrival)
        case .boardNow: return Phrase(.commuteHeroBoardNow)
        case .wait: return Phrase(.commuteHeroWait)
        case .unknown: return nil
        }
    }

    static func hero(_ screen: CommuteScreen, now: Date) -> Hero {
        // M0-P1-settings-2: the board is empty because Settings switched its modes off: say so, not "By the timetable" / "nothing".
        if screen.boardModesHidden, case .fallback = screen.hero {
            let p = Phrase(.stateModesOff)
            return .note(Note(label: p.text(), big: "", detail: "", actionable: false, spoken: p.text(.spoken)))
        }
        switch screen.hero {
        case .none:
            return .none
        case .leave(let l):
            let label: Phrase
            let time: Date?
            switch l.when {
            case .leaveAt(let at): (label, time) = (Phrase(.commuteHeroLeaveBy), at)
            case .leaveNow: (label, time) = (Phrase(.commuteHeroLeaveNow), nil)
            case .boardNow: (label, time) = (Phrase(.commuteHeroBoardNow), nil)
            case .wait(let until): (label, time) = (Phrase(.commuteHeroWait), until)
            case .walkUnknown: (label, time) = (Phrase(.commuteHeroDeparts), l.row.timing.countdownTarget ?? l.row.expected)
            }
            let d = l.row.departure
            return .leave(Leave(rowID: l.row.id, label: label, time: time, line: Placeholder.clean(d.operatorName) ?? d.line,
                                mode: d.wireMode, destination: StationSearchCleanup.displayName(d.destination),
                                direction: direction(l.row), leaveWords: l.leaveWords(), arriveWords: l.arriveWords(),
                                isLive: l.isLive))
        case .fallback(let f):
            switch f {
            case .onBoard(let row):
                let c = LeaveBy.fallbackCopy(row, hasTrip: true, walkMinutes: nil)
                return .note(Note(label: c.label, big: c.big, detail: c.detail, actionable: c.actionable,
                                  spoken: c.spoken(direction: direction(row)?.text(.spoken))))
            case .planned(let line, let at?):
                let p = Phrase(.commuteHeroPlanned, text: ["line": line, "time": BoardFormat.clock(at)])
                return .note(Note(label: Phrase(.commuteHeroPlannedLabel).text(), big: BoardFormat.clock(at), detail: p.text(),
                                  actionable: false, spoken: p.text(.spoken)))
            case .planned(let line, nil):
                let p = Phrase(.commuteHeroPlannedPassed, text: ["line": line])
                return .note(Note(label: Phrase(.commuteHeroPlannedLabel).text(), big: "", detail: p.text(), actionable: false,
                                  spoken: p.text(.spoken)))
            case .unjudged(let line, let at?):
                let p = Phrase(.commuteHeroSignUnjudged, text: ["line": line, "time": BoardFormat.clock(at)])
                return .note(Note(label: Phrase(.commuteHeroPlannedLabel).text(), big: BoardFormat.clock(at), detail: p.text(),
                                  actionable: false, spoken: p.text(.spoken)))
            case .unjudged(let line, nil):
                let p = Phrase(.commuteHeroSignUnjudgedPassed, text: ["line": line])
                return .note(Note(label: Phrase(.commuteHeroPlannedLabel).text(), big: "", detail: p.text(), actionable: false,
                                  spoken: p.text(.spoken)))
            case .nothing:
                let p = screen.boardModesHidden ? Phrase(.stateModesOff) : Phrase(.commuteHeroNothing)
                return .note(Note(label: p.text(), big: "", detail: "", actionable: false, spoken: p.text(.spoken)))
            case .cantPlan(let last):
                return cannotPlan(lastPlanAt: last, boardIsLive: screen.freshness.kind == .live)
            }
        case .cannotPlan(let why):
            if why.code == "no_journey" {
                let p = Phrase(.commuteNoJourney)
                return .cannotPlan(title: p.text(), detail: why.detail ?? "", spoken: p.text(.spoken))
            }
            if why.code == "modes_off" {
                let p = Phrase(.stateModesOff)
                return .cannotPlan(title: p.text(), detail: "", spoken: p.text(.spoken))
            }
            return cannotPlan(lastPlanAt: nil, boardIsLive: screen.freshness.kind == .live)
        }
    }

    static func cannotPlan(lastPlanAt: Date?, boardIsLive: Bool) -> Hero {
        let c = LeaveBy.cantPlanCopy(lastPlanAt: lastPlanAt, boardIsLive: boardIsLive, clock: BoardFormat.clock)
        return .cannotPlan(title: c.title, detail: c.detail, spoken: c.spoken)
    }

    static func card(_ screen: CommuteScreen, fare: JourneyFare?) -> Card? {
        guard let route = screen.route, let source = screen.cardLabel() else { return nil }
        let legs = route.legs.enumerated().map { i, leg in
            Card.Leg(id: i, label: leg.isWalking ? Phrase(.commuteLegWalk).text() : (leg.lineName.flatMap { $0.isEmpty ? nil : $0 } ?? leg.label),
                     mode: leg.wireMode ?? .unknown, lineID: leg.lineId, isWalk: leg.isWalking)
        }
        let summary = Phrase(.commuteRouteSummary, text: ["minutes": String(max(0, route.durationMinutes)), "changes": route.transferNote]).text()
        let detail = fare.map(\.detailText).flatMap { $0.isEmpty ? nil : $0 }
        return Card(source: source, legs: legs, summary: summary, fare: fare?.shortText, fareDetail: detail)
    }
}
