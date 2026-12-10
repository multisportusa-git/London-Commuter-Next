import Domain
import Foundation

// Cycle 1 trip contract: the Commuter template trip screen's model (design S5_S4_SCREEN_DESIGNS section 1 as
// amended by plan decision 4; slots tripHeader, tripNow, tripVehicle, tripProgress, tripNextStop, tripETA,
// tripFooter/states). Mirrors BoardModel: value types only; every field a theme draws is `Sourced`, a `Phrase`
// or a `TripLine` (words from CommuterCopy via `line.text(variant)`), never a bare string a theme could reword.
// Times stay instants; the Chassis tick turns them into countdowns and ages.

/// Sign word (regular type) and computed heading (italic), kept apart so a theme can style them; VoiceOver reads
/// the spoken variants, which say which is which.
public struct TripDirectionModel: Sendable, Equatable {
    /// What the stop or station sign says ("Eastbound", "towards Charlton"): regular type, first.
    public let sign: Phrase?
    /// What the app works out, as a bound abbreviation ("NB"): italic, after the sign word.
    public let heading: Phrase?
    /// The computed heading's compass point, for the arrow a theme draws after `heading` (`HeadingArrow`); nil
    /// whenever `heading` is nil, so a sign word alone never gets an arrow.
    public let headingPoint: CompassPoint8?

    public init(_ label: DirectionLabel) {
        let point = label.showsComputedHeading ? label.heading.flatMap { $0.boundKey == nil ? nil : $0 } : nil
        // A sign word, else a bus stop flag's "towards …" (R163): both official signage, drawn alone.
        let sign = label.sign.map { Phrase(.tripDirectionSign, text: ["sign": $0]) }
            ?? label.flag.map { Phrase(.tripDirectionSign, ["sign": .phrase(Phrase(.boardTowards, text: ["place": $0]))]) }
        self.init(sign: sign, headingPoint: point)
    }

    /// A sign phrase built by the caller (a bus stop's "towards" flag), or the computed heading of `headingPoint`. Any
    /// sign, a flag included, is official signage and takes precedence: with one, no heading and no arrow (JB, 14 Oct:
    /// "Flag only").
    init(sign: Phrase?, headingPoint: CompassPoint8?) {
        self.sign = sign
        let key = sign == nil ? headingPoint?.boundKey : nil
        self.heading = key.map { Phrase(.tripHeading, ["dir": .phrase(Phrase($0))]) }
        self.headingPoint = key == nil ? nil : headingPoint
    }

    public var isEmpty: Bool { sign == nil && heading == nil }

    /// Sign word then heading, as one line ("Eastbound · NB"; spoken "Eastbound, as signed, heading north, worked out
    /// by the app"). A theme that styles them apart draws `sign`, `heading` and the arrow itself.
    public func text(_ variant: CopyVariant = .full) -> String {
        if variant == .spoken { return spoken() }
        return [sign?.text(variant), heading?.text(variant)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// `tripHeader`: origin → destination, direction, mode glyph and line.
public struct TripHeaderModel: Sendable, Equatable {
    public let from: Sourced<String>
    /// nil when the alighting stop is unknown (legacy "Track" / "I'm on this"): draw `towards` instead.
    public let to: Sourced<String>?
    /// Front-display words ("North Greenwich").
    public let towards: Sourced<String>?
    public let mode: WireMode
    /// Line id for the official colour and glyph (own-drawn; no operator logos).
    public let lineID: String?
    public let line: Sourced<String>?
    public let direction: TripDirectionModel?
    public let legIndex: Int
    public let legCount: Int
}

/// How loudly `tripNow` speaks.
public enum TripEmphasis: Sendable, Equatable {
    case calm
    /// Act now (board, get off): the theme's "now" accent.
    case now
    /// A Murphy alert (skips your stop, platform change, cancelled, missed connection).
    case alert
}

/// A control a slot may offer; each sends one `Intent.trip`.
public enum TripAction: Sendable, Equatable, CaseIterable {
    case imOn, madeIt, undo, accept, decline, end
    /// R44: the answers to "End this trip?" on the trip screen (the pill's own words: End trip / Keep tracking).
    case confirmEnd, keep

    public var title: Phrase {
        switch self {
        case .imOn: Phrase(.tripActionImOn)
        case .madeIt: Phrase(.tripActionMadeIt)
        case .undo: Phrase(.tripActionUndo)
        case .accept: Phrase(.tripActionAccept)
        case .decline: Phrase(.tripActionDecline)
        case .end: Phrase(.tripActionEnd)
        case .confirmEnd: Phrase(.tripActionEnd)
        case .keep: Phrase(.tripActionKeep)
        }
    }

    public var intent: Intent {
        switch self {
        case .imOn: .trip(.confirmBoarded)
        case .madeIt: .trip(.madeIt)
        case .undo: .trip(.undo)
        case .accept: .trip(.acceptProposal)
        case .decline: .trip(.declineProposal)
        case .end: .trip(.requestClose)
        case .confirmEnd: .trip(.confirmClose)
        case .keep: .trip(.cancelClose)
        }
    }
}

/// `tripNow`: the one instruction line, the next step under it, and the proposal's choices. Themes draw
/// `instruction.runs(variant)` (styled: sign word regular, computed heading italic) and use `instruction.text(.spoken)`
/// for VoiceOver; they never build a sentence.
public struct TripNowSlotModel: Sendable, Equatable {
    public let instruction: TripLine
    public let then: TripLine?
    public let emphasis: TripEmphasis
    public let proposal: TripLine?
    public let actions: [TripAction]
    /// R44: "End this trip?" while the rider is being asked (the actions are then its two answers); nil otherwise.
    public let question: Phrase?
    /// "No trip in progress": set only when there is no trip at all (nil model). It replaces `instruction`, which is
    /// then the generic fallback; an ended or closed trip keeps its own instruction.
    public let emptyState: Phrase?
}

/// `tripVehicle`: how to recognise it.
public struct TripVehicleModel: Sendable, Equatable {
    public let mode: WireMode
    public let lineID: String
    public let line: Sourced<String>
    public let frontDisplay: Sourced<String>?
    /// The raw point ("M", "3"), always when known.
    public let point: Sourced<String>?
    /// "Stop M" / "Platform 3"; nil when the point's kind is unknown (draw `point`).
    public let place: Phrase?
    public let side: Phrase?
    /// "Now platform 2 (was 1)".
    public let platformChange: TripLine?
    public let direction: TripDirectionModel?
    /// "The 2nd train, not the next".
    public let whichOne: Phrase?
    /// "486 · 380 · either works".
    public let eitherWorks: Phrase?
    public let departs: Sourced<Date>?
    /// "Timetable" / "Estimated" / "Delayed · last expected 09:17" when the departure is not live; nil when it is.
    public let departsHonesty: Phrase?
}

/// One stop on `tripProgress`.
public struct TripProgressRowModel: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: Sourced<String>
    public let time: Sourced<Date>?
    public let status: StopStatus
    public let isBoarding: Bool
    public let isAlighting: Bool
    /// "Timetable" / "Estimated" when the time isn't live; "Delayed · no estimate yet"; nil when live.
    public let honesty: Phrase?
    /// What opens under the row when the rider taps it (Change 231).
    public var detail: TripStopDetailModel = .empty
}

/// `tripNextStop`.
public struct TripNextStopModel: Sendable, Equatable {
    public let name: Sourced<String>
    public let at: Sourced<Date>?
    public let label: Phrase
}

/// `tripETA`.
public struct TripETAModel: Sendable, Equatable {
    /// "Arrive 09:17".
    public let label: Phrase?
    public let at: Sourced<Date>?
    /// "Timetable" / "Delayed · last expected 09:17" when not live.
    public let uncertainty: Phrase?
    public let stopsLeft: Phrase?
}

/// The trip screen. `isActive` false: no trip (tripNow says so; the other slots are absent).
public struct TripScreenModel: Sendable, Equatable {
    public let isActive: Bool
    public let phase: LegPhase
    public let header: TripHeaderModel?
    public let now: TripNowSlotModel
    public let vehicle: TripVehicleModel?
    public let progress: [TripProgressRowModel]
    public let nextStop: TripNextStopModel?
    public let eta: TripETAModel?
    public let freshness: TripFreshness
    public let generatedAt: Date
    /// Change 227: the service notices for the trip's lines that affect it (the screen's wiring fills them; the
    /// Chassis draws them above every template's trip).
    public var notices: [ShownNotice] = []

    /// `tripFooter` / states: one state line saying why the data isn't live (nil when live). Counted against `now`
    /// (the Chassis ticks it), same language as the board's state line.
    public func stateLine(now: Date) -> Phrase? {
        // R55: the instruction already says "Trip ended"; the footer says what that means, in other words.
        if phase == .ended { return Phrase(.tripEndedState) }
        if phase == .abandoned { return Phrase(.tripAbandoned) }
        guard isActive else { return nil }
        let provider = Phrase(freshness.isNationalRail ? .providerNationalRail : .providerTfL)
        switch freshness.kind {
        case .live: return nil
        case .loading: return Phrase(.stateLoading)
        case .stale where freshness.reasonCode == TripFreshness.lostTrackReason && freshness.asOf != nil:
            // R49: the run went from fresh answers; the stops shown are the last known.
            let noun = Phrase.Value.phrase(Phrase((header?.mode ?? .unknown).nounKey))
            return Phrase(.tripFreshLostTrack, ["vehicle": noun, "time": .text(BoardFormat.clock(freshness.asOf ?? now))])
        case .stale where freshness.reasonCode == TripFreshness.cannotFollowReason,
             .refused where !freshness.isUnreachable:
            // R53: the provider was reached and the run's calls were refused: never "Couldn't reach TfL".
            return Phrase(.tripFreshCannotFollow, ["vehicle": .phrase(Phrase((header?.mode ?? .unknown).nounKey))])
        case .stale, .unknown:
            // No time to count from: say it is not known to be live rather than print nothing.
            return freshness.age(now: now).map { Phrase(.stateStale, ["age": .phrase(BoardFormat.age($0))]) } ?? Phrase(.tripFreshEstimated)
        case .refused: return Phrase(.stateFailed, ["provider": .phrase(provider)])
        case .offline:
            return freshness.asOf.map { Phrase(.stateOffline, text: ["time": BoardFormat.clock($0)]) } ?? Phrase(.stateOfflineNoData)
        case .offlineFromGPS: return Phrase(.tripFreshOfflineGPS)
        case .timetable: return Phrase(.tripFreshTimetable)
        }
    }

    /// True when there is no trip at all (the session has nothing): `tripNow` says so and nothing else is drawn.
    public var isNoTrip: Bool { header == nil }

    /// Change 266 (K18): the rider is not on the vehicle yet (planned, walking, at the stop, boarding, or walking to the
    /// next leg). The progress rows are then the leg's route ahead, every one `upcoming`: no rider's dot, no "Next".
    public var isBeforeBoarding: Bool { Self.isBeforeBoarding(phase) }

    static func isBeforeBoarding(_ phase: LegPhase) -> Bool {
        [.planned, .walking, .atStop, .boarding, .interchange].contains(phase)
    }

    /// "Updated 30 s", counted against `now`; only while the data is live (otherwise the state line carries the age of
    /// the data, and a second age would say two things); nil with no trip.
    public func updated(now: Date) -> Phrase? {
        guard header != nil, freshness.kind == .live else { return nil }
        return Phrase(.boardUpdated, ["age": .phrase(BoardFormat.age(finiteSeconds(now.timeIntervalSince(generatedAt))))])
    }

    /// `tripFooter`: why the data isn't live, or "Live" when it is; nil with no trip. Always says which, never blank
    /// while a trip exists.
    public func footerLine(now: Date) -> Phrase? {
        guard !isNoTrip else { return nil }
        return stateLine(now: now) ?? Phrase(.tripFreshLive)
    }

    /// The slots this model asks a theme to draw (Theme Lab completeness).
    public var slots: [SlotID] {
        // No trip at all: the sentence alone (an ended or closed trip keeps its footer: the state line says so).
        if isNoTrip { return [.tripNow] }
        guard isActive else { return [.tripNow, .tripFooter] }
        var s: [SlotID] = [.tripHeader, .tripNow]
        if vehicle != nil { s.append(.tripVehicle) }
        if !progress.isEmpty { s.append(.tripProgress) }
        if nextStop != nil { s.append(.tripNextStop) }
        if eta != nil { s.append(.tripETA) }
        s.append(.tripFooter)
        return s
    }
}

// MARK: Words the model carries (wiring PR: the copy keys PR-A3 added)

extension TripHeaderModel {
    /// "Leg 2 of 4" for a trip of more than one leg; nil for a one-leg trip (nothing to place it among) and for a
    /// position outside the trip (a bad index is never drawn as "Leg 0 of 4" or "Leg 5 of 4").
    public var legPosition: Phrase? {
        guard legCount > 1, legIndex >= 0, legIndex < legCount else { return nil }
        return Phrase(.tripLegOf, text: ["n": String(legIndex + 1), "m": String(legCount)])
    }
}

extension TripProgressRowModel {
    /// The stop with its state in words ("Charlton, passed", "Woolwich, not calling"); nil for an unknown state or a
    /// blank name (draw the name alone; a placeholder never stands for a stop).
    public var statusLine: Phrase? {
        guard let key = status.copyKey, !name.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Phrase(key, text: ["stop": name.value])
    }

    /// "You board here" / "You get off here".
    public var markers: [Phrase] {
        [isBoarding ? Phrase(.tripMarkerBoard) : nil, isAlighting ? Phrase(.tripMarkerAlight) : nil].compactMap { $0 }
    }
}

/// A measured interval, made safe for `Int` conversion (NaN and infinity become 0).
func finiteSeconds(_ s: TimeInterval) -> TimeInterval { s.isFinite ? max(0, s) : 0 }

extension TripScreenModel {
    /// The screen model for the session's output. Pure: same input, same model. nil: no trip.
    /// `showsActions` false (FLOW-3: the themed pre-board preview): no live-session controls are offered (no End,
    /// I'm on, Undo or proposal answers, and no "End this trip?" question), because nothing is tracking yet; the
    /// preview draws its own "I'm on this" and Back. The default (a running trip) is unchanged.
    public static func make(_ model: NowModel?, showsActions: Bool = true) -> TripScreenModel {
        guard let m = model else {
            return TripScreenModel(
                isActive: false, phase: .unknown, header: nil,
                now: TripNowSlotModel(instruction: TripLine(.fallback), then: nil, emphasis: .calm, proposal: nil, actions: [], question: nil,
                                      emptyState: Phrase(.tripNoTrip)),
                vehicle: nil, progress: [], nextStop: nil, eta: nil, freshness: TripFreshness(kind: .live), generatedAt: .distantPast)
        }
        let at = m.generatedAt
        let nr = m.freshness.isNationalRail || m.leg.mode == .nationalRail
        func src(_ s: String, _ basis: TripTimeBasis = .live) -> Sourced<String> { Sourced(s, source: source(basis, nr), asOf: at) }
        // R48: a stop or station name as the board draws it ("West Ham", not "West Ham Underground Station").
        func place(_ s: String) -> Sourced<String> { src(StationSearchCleanup.shownName(s)) }
        // J7: raw TIPLOC/CRS codes are replaced with "Next stop" only in upcoming non-alighting progress
        // rows and the nextStop slot; header/towards/vehicle front-display keep the cleaned name.
        let unknownStop = Phrase(.tripStopUnknown).text()
        func time(_ t: TripTime?) -> Sourced<Date>? { t?.best.map { Sourced($0, source: source(t?.basis ?? .unknown, nr), asOf: at) } }

        let header = TripHeaderModel(
            from: place(m.leg.board.name), to: m.leg.alight.map { place($0.name) }, towards: m.leg.towards.map { place($0) }, mode: m.leg.mode, lineID: m.leg.line?.id,
            line: m.leg.line.map { src($0.name) }, direction: m.leg.direction.map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 },
            legIndex: m.legIndex, legCount: m.legCount)

        let first = m.issues.first
        let emphasis: TripEmphasis = if first?.severity == .alert { .alert }
            else if m.phase == .boarding || m.phase == .approaching { .now } else { .calm }
        var actions: [TripAction] = []
        var asking = false
        if showsActions {
            if let p = m.proposal {
                // "I made it" answers a missed connection only; every proposal can be taken or declined.
                if p.kind == .missedConnection { actions.append(.madeIt) }
                actions += [.accept, .decline]
            }
            if m.phase == .atStop || m.phase == .boarding { actions.append(.imOn) }
            if m.canUndo { actions.append(.undo) }
            if !m.phase.isFinished { actions.append(.end) }
            // R44: End trip asks here, on the screen, with the pill's question and answers (it changed nothing visible).
            asking = m.isConfirmingClose && !m.phase.isFinished
            if asking { actions = [.confirmEnd, .keep] }
        }
        // FLOW-3: a preview still shows the proposal's words (a fact), but offers no control to act on it.
        let proposal = showsActions ? m.proposal?.message : nil
        let now = TripNowSlotModel(instruction: m.instruction, then: m.then, emphasis: emphasis, proposal: proposal, actions: actions,
                                   question: asking ? Phrase(.tripPillCloseConfirm) : nil, emptyState: nil)

        let vehicle = m.vehicle.map { v in
            TripVehicleModel(
                mode: v.mode, lineID: v.line.id, line: src(v.line.name), frontDisplay: v.frontDisplay.map { place($0) },
                point: v.boardingPoint.point.map { src($0) },
                place: v.boardingPoint.point.flatMap { p in v.boardingPoint.pointKind.copyKey.map { Phrase($0, text: ["point": p]) } },
                side: side(v.boardingPoint.side),
                platformChange: v.wasPoint.flatMap { was in v.boardingPoint.point.map { TripLine(.platformChange, TripLineArgs(point: $0, wasPoint: was)) } },
                direction: v.direction.map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 },
                whichOne: whichOne(v.whichOne, v.mode),
                eitherWorks: v.eitherWorks && !v.lookAlikes.isEmpty
                    ? Phrase(.tripVehicleEitherWorks, text: ["lines": ([v.line] + v.lookAlikes).map(\.name).joined(separator: " · ")]) : nil,
                departs: time(v.departs), departsHonesty: honesty(v.departs))
        }

        // Change 266 (K18): before boarding the rows are the route, not where the rider is: no "Next", and the stops left
        // are the ride's (the boarding stop is not one of them).
        let beforeBoarding = isBeforeBoarding(m.phase)
        let stops = m.progress?.stops ?? []
        let rows = stops.map { s in
            // J6: suppress the boarding marker once the rider is on board.
            // J7: mask raw codes only for upcoming/current non-alighting rows; passed and alighting stops keep their cleaned name.
            let rowName = (StationSearchCleanup.isRawCode(name: s.name, id: s.id) && s.status != .passed && !s.isAlighting) ? src(unknownStop) : place(s.name)
            return TripProgressRowModel(id: s.id, name: rowName, time: time(s.time), status: s.status, isBoarding: beforeBoarding && s.isBoarding,
                                        isAlighting: s.isAlighting, honesty: honesty(s.time), detail: TripStopDetailModel.make(s, in: m, nationalRail: nr))
        }
        let nextStop = beforeBoarding ? nil : m.progress?.next.map { s in
            let isRaw = StationSearchCleanup.isRawCode(name: s.name, id: s.id)
            let n = isRaw ? unknownStop : StationSearchCleanup.shownName(s.name)
            let label = isRaw ? Phrase(.tripStopUnknown) : Phrase(.tripNextStop, text: ["stop": n])
            return TripNextStopModel(name: src(n), at: time(s.time), label: label)
        }
        let eta: TripETAModel? = m.legArrival.map { t in
            TripETAModel(label: t.best.map { Phrase(.tripEta, text: ["time": BoardFormat.clock($0)]) }, at: time(t), uncertainty: honesty(t),
                         stopsLeft: m.progress.map { p in
                             Phrase(.tripStopsLeft, text: ["count": String(beforeBoarding ? Self.rideStops(p) : p.remainingToAlight)])
                         })
        }

        return TripScreenModel(isActive: !m.phase.isFinished || m.phase == .arrived, phase: m.phase, header: header, now: now,
                               vehicle: vehicle, progress: rows, nextStop: nextStop, eta: eta, freshness: m.freshness, generatedAt: at)
    }

    /// Change 266: before boarding, the stops the ride calls at after the boarding stop, up to and including the alighting
    /// stop (skipped ones are not counted). Rows before the boarding stop never count.
    static func rideStops(_ p: TripProgress) -> Int {
        guard let b = p.stops.firstIndex(where: \.isBoarding) else { return p.remainingToAlight }
        var n = 0
        for s in p.stops[(b + 1)...] {
            if s.status != .skipped { n += 1 }
            if s.isAlighting { break }
        }
        return n
    }

    static func source(_ basis: TripTimeBasis, _ nationalRail: Bool) -> Source {
        switch basis {
        case .live: nationalRail ? .liveNationalRail : .liveTfL
        case .timetable: .timetable
        case .fromYourGPS: .fromYourGPS
        case .estimated, .carried, .unknown: .estimated
        }
    }

    static func side(_ s: SideOfRoad) -> Phrase? {
        switch s {
        case .thisSide: Phrase(.tripSideThisSide)
        case .acrossTheRoad: Phrase(.tripSideAcross)
        case .unknown: nil
        }
    }

    static func whichOne(_ n: Int?, _ mode: WireMode) -> Phrase? {
        guard let n, n >= 2 else { return nil }
        let noun = Phrase.Value.phrase(Phrase(mode.nounKey))
        switch n {
        case 2: return Phrase(.tripVehicleSecond, ["vehicle": noun])
        case 3: return Phrase(.tripVehicleThird, ["vehicle": noun])
        default: return Phrase(.tripVehicleNth, ["vehicle": noun, "count": .text(String(n))])
        }
    }

    /// Words for a time that isn't live; nil when it is.
    static func honesty(_ t: TripTime?) -> Phrase? {
        guard let t else { return nil }
        if t.isDelayedNoEstimate {
            return t.lastExpected.map { Phrase(.tripDelayed, text: ["time": BoardFormat.clock($0)]) } ?? Phrase(.tripDelayedNoEstimate)
        }
        switch t.basis {
        case .live, .fromYourGPS: return nil
        case .timetable: return Phrase(.tripFreshTimetable)
        case .estimated, .carried, .unknown: return Phrase(.tripFreshEstimated)
        }
    }
}
