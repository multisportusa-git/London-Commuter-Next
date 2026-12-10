import Domain
import Foundation

// Cycle 1 trip contract: the only place a trip's words are made. `NowModel` carries `TripLine`s (a kind and its
// data); this file turns them into the copy catalogue's sentences in any variant. The Watch (Core + Copy) and every
// theme (through Chassis) use the same function, so the words are the same everywhere (CLAUDE.md: "fixed in every
// theme: the words").

/// How a run of a trip sentence is drawn. Themes map it to type (the sign word regular, the computed heading
/// italic: CLAUDE.md direction label rule); they never build or reorder the words.
public enum TripTextStyle: String, Sendable, Equatable, CaseIterable {
    case plain
    /// A word printed on the stop or station sign ("Eastbound"): regular type, first.
    case sign
    /// A direction the app worked out ("heading N"): italic.
    case computed
}

/// One styled piece of a sentence. A sentence's runs, joined, are exactly its `text`.
public struct TripTextRun: Sendable, Equatable {
    public let text: String
    public let style: TripTextStyle
    /// The compass point a `.computed` run was worked out as (Change 132): a theme draws the needle turned to it right
    /// after the run. nil for every other run, and for a run built without one.
    public let point: CompassPoint8?

    public init(_ text: String, _ style: TripTextStyle, point: CompassPoint8? = nil) {
        self.text = text
        self.style = style
        self.point = point
    }
}

/// A placeholder value: data, or another copy key (rendered in the same variant), or several joined.
public indirect enum CopyArgument: Sendable, Equatable {
    case text(String)
    case key(CopyKey, [String: CopyArgument])
    /// Joined with " · " (full, short) or ", " (spoken): the direction label's sign word and heading.
    case joined([CopyArgument])
    /// The same words, drawn in a style (sign word, computed heading).
    case styled(TripTextStyle, CopyArgument)
    /// The same words, worked out as this compass point: every run inside carries it (Change 132, the needle).
    case heading(CompassPoint8, CopyArgument)

    static func separator(_ variant: CopyVariant) -> String { variant == .spoken ? ", " : " · " }

    public func text(_ variant: CopyVariant) -> String {
        switch self {
        case .text(let s): s
        case .key(let k, let values): k.text(variant, values.mapValues { $0.text(variant) })
        case .joined(let parts): parts.map { $0.text(variant) }.joined(separator: Self.separator(variant))
        case .styled(_, let inner): inner.text(variant)
        case .heading(_, let inner): inner.text(variant)
        }
    }

    /// The words as styled runs (adjacent runs of one style and point merged). Joined, they equal `text(variant)`.
    public func runs(_ variant: CopyVariant, style: TripTextStyle = .plain) -> [TripTextRun] {
        runs(variant, style: style, point: nil)
    }

    func runs(_ variant: CopyVariant, style: TripTextStyle, point: CompassPoint8?) -> [TripTextRun] {
        switch self {
        case .text(let s): return [TripTextRun(s, style, point: point)]
        case .key(let k, let values):
            return Self.runs(template: k.text(variant), values: values, variant: variant, style: style, point: point)
        case .joined(let parts):
            var out: [TripTextRun] = []
            for (i, p) in parts.enumerated() {
                if i > 0 { out.append(TripTextRun(Self.separator(variant), style, point: point)) }
                out += p.runs(variant, style: style, point: point)
            }
            return out
        case .styled(let s, let inner): return inner.runs(variant, style: s, point: point)
        case .heading(let p, let inner): return inner.runs(variant, style: style, point: p)
        }
    }

    /// Splits a copy template at its `{placeholders}`; literal text takes `style` (and `point`), each value its own runs.
    static func runs(template: String, values: [String: CopyArgument], variant: CopyVariant, style: TripTextStyle,
                     point: CompassPoint8? = nil) -> [TripTextRun] {
        var out: [TripTextRun] = []
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            if open > rest.startIndex { out.append(TripTextRun(String(rest[..<open]), style, point: point)) }
            let name = String(rest[rest.index(after: open)..<close])
            if let v = values[name] {
                out += v.runs(variant, style: style, point: point)
            } else {
                out.append(TripTextRun("{\(name)}", style, point: point))
            }
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { out.append(TripTextRun(String(rest), style, point: point)) }
        return merge(out)
    }

    /// Joins neighbours of one style and one point; two headings never merge into one (one needle each).
    static func merge(_ runs: [TripTextRun]) -> [TripTextRun] {
        var out: [TripTextRun] = []
        for r in runs where !r.text.isEmpty {
            if let last = out.last, last.style == r.style, last.point == r.point {
                out[out.count - 1] = TripTextRun(last.text + r.text, r.style, point: r.point)
            } else {
                out.append(r)
            }
        }
        return out
    }
}

extension TripLineKind {
    /// The sentence for this kind. Exhaustive: a new kind does not compile until it has its words.
    public var copyKey: CopyKey {
        switch self {
        case .leaveBy: .tripLeaveBy
        case .walkTo: .tripWalkTo
        case .walkMakeIt: .tripWalkMakeIt
        case .waitAt: .tripWaitAt
        case .boardNow: .tripBoardNow
        case .rideTo: .tripRideTo
        case .rideTowards: .tripRideTowards
        case .getOffNext: .tripGetOffNext
        case .changeTo: .tripChangeTo
        case .arrived: .tripArrived
        case .ended: .tripEnded
        case .abandoned: .tripAbandoned
        case .starting: .tripStarting
        case .delayed: .tripDelayed
        case .delayedNoEstimate: .tripDelayedNoEstimate
        case .earlierHurry: .tripEarlierHurry
        case .later: .tripLater
        case .ghost: .tripGhost
        case .ghostNoNext: .tripGhostNoNext
        case .cancelledNoNext: .tripCancelledNoNext
        case .curtailedNoNext: .tripCurtailedNoNext
        case .didYouBoard: .tripDidYouBoard
        case .curtailed: .tripCurtailed
        case .skipsYourStop: .tripSkipsYourStop
        case .cancelled: .tripCancelled
        case .missedConnection: .tripMissedConnection
        case .wrongVehicle: .tripWrongVehicle
        case .notOnRun: .tripNotOnRun
        case .platformChange: .tripPlatformChange
        case .noGPSUnderground: .tripNoGPSUnderground
        case .firstTrainFull: .tripFirstTrainFull
        case .thenLeg: .tripThenLeg
        case .thenArrive: .tripThenArrive
        case .pillOnBoard: .tripPillOnBoard
        case .pillOnBoardTowards: .tripPillOnBoardTowards
        case .pillNextLeg: .tripPillNextLeg
        case .fallback, .unknown: .tripFallback
        }
    }
}

extension CompassPoint8 {
    public var copyKey: CopyKey? {
        switch self {
        case .n: .compassN
        case .ne: .compassNe
        case .e: .compassE
        case .se: .compassSe
        case .s: .compassS
        case .sw: .compassSw
        case .w: .compassW
        case .nw: .compassNw
        case .unknown: nil
        }
    }

    /// The computed heading as a bound abbreviation, "NB" ... "NWB" (spoken "north" ... "north-west"); nil for
    /// `.unknown` (JB, 14 Oct: the app's worked-out direction reads *NB*, then the arrow).
    public var boundKey: CopyKey? {
        switch self {
        case .n: .boundN
        case .ne: .boundNe
        case .e: .boundE
        case .se: .boundSe
        case .s: .boundS
        case .sw: .boundSw
        case .w: .boundW
        case .nw: .boundNw
        case .unknown: nil
        }
    }
}

extension WireMode {
    /// "{vehicle}": bus, train, tram, boat, cabin, or service.
    public var nounKey: CopyKey {
        switch self {
        case .bus, .replacementBus: .tripNounBus
        case .tube, .dlr, .overground, .elizabethLine, .nationalRail: .tripNounTrain
        case .tram: .tripNounTram
        case .riverBus: .tripNounBoat
        case .cableCar: .tripNounCabin
        case .walking, .unknown: .tripNounService
        }
    }
}

extension BoardingPointKind {
    /// "{place}": "Stop M", "Platform 3", "Stand B"; nil when the kind is unknown (the raw value is used).
    public var copyKey: CopyKey? {
        switch self {
        case .stopLetter: .tripPointStopLetter
        case .platform: .tripPointPlatform
        case .stand: .tripPointStand
        case .pier: .tripPointPier
        case .unknown: nil
        }
    }
}

extension BoardingPointKind {
    /// "Stop M", "Platform 3", a pier's own name: the words for a point outside the Phrase plumbing (the legacy
    /// screens' safety patch, JB 14 Oct: a bus row there said "Platform M"). A kind with no word of its own reads as a
    /// platform, as those screens always did.
    public func label(_ point: String, _ variant: CopyVariant = .full) -> String {
        (copyKey ?? .tripPointPlatform).text(variant, ["point": point])
    }
}

extension Departure {
    /// The legacy row's point in words by its own mode: "Stop M" for a bus or tram, "Platform 3" for a train.
    public func pointLabel(_ point: String, _ variant: CopyVariant = .full) -> String {
        // Darwin's "BUS" on a rail replacement bus is not a stop letter: the dash those screens use for "not shown".
        if wireMode == .replacementBus, point.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("BUS") == .orderedSame {
            return "\u{2014}"
        }
        return wireMode.boardingPointKind.label(point, variant)
    }
}

/// The legacy hero's two text lines (K2, Change 249). The official sign ("Eastbound") is said once, in full, on the
/// detail line; the destination carries no abbreviation of it, because "· EB" beside the name reads as the app's own
/// worked-out bound and doubles the sign (CLAUDE.md: signage alone).
public struct HeroDepartureText: Equatable, Sendable {
    /// "20:30 to West Ham".
    public let title: String
    /// "Jubilee · Eastbound · Platform 4".
    public let detail: String
    /// "Eastbound, as signed"; nil with no sign.
    public let spokenDirection: String?
    /// The detail line as VoiceOver reads it: "Jubilee, Eastbound, as signed, Platform 4".
    public let spokenDetail: String
}

extension Departure {
    public func heroText(clock: String, platform: String) -> HeroDepartureText {
        let sign = direction.trimmingCharacters(in: .whitespaces)
        let detail = [line, sign, platform.isEmpty ? "" : pointLabel(platform)].filter { !$0.isEmpty }.joined(separator: " · ")
        let spoken = sign.isEmpty ? nil : DirectionLabel(sign: sign).signArgument?.text(.spoken)
        let spokenDetail = [line, spoken ?? sign, platform.isEmpty ? "" : pointLabel(platform, .spoken)].filter { !$0.isEmpty }.joined(separator: ", ")
        return HeroDepartureText(title: "\(clock) to \(StationSearchCleanup.displayName(destination))", detail: detail, spokenDirection: spoken,
                                 spokenDetail: spokenDetail)
    }
}

/// The legacy boards' point column heading (Change 131, safety patch): what the rows' own modes board at.
public struct PointColumnHeading: Equatable, Sendable {
    /// "PLAT", "STOP" or, on a hub with both, "PL/ST".
    public let text: String
    /// "Platform", "Stop", "Platform or stop".
    public let spoken: String

    public init(text: String, spoken: String) {
        self.text = text
        self.spoken = spoken
    }
}

extension Sequence where Element == Departure {
    /// "PLAT" at a station, "STOP" at a bus or tram stop or a pier (a bus boarding point is never a platform), "PL/ST"
    /// on a hub that has both. Rows of no known kind don't count; none at all reads "PLAT", as the column always has.
    public var pointColumnHeading: PointColumnHeading {
        let kinds = map(\.wireMode.boardingPointKind).filter { $0 != .unknown }
        let stops = kinds.filter { $0 == .stopLetter || $0 == .stand || $0 == .pier }.count
        let key: CopyKey = stops == 0 ? .boardColumnPlatform : (stops == kinds.count ? .boardColumnStop : .boardColumnPlatformOrStop)
        let variant: CopyVariant = key == .boardColumnPlatformOrStop ? .short : .full
        return PointColumnHeading(text: key.text(variant).uppercased(), spoken: key.text(.spoken))
    }
}

extension StopRef {
    /// "Stop M" / "Platform 3"; nil when no point is known.
    public var placeArgument: CopyArgument? {
        guard let point else { return nil }
        guard let key = pointKind.copyKey else { return .text(point) }
        return .key(key, ["point": .text(point)])
    }
}

extension DirectionLabel {
    /// The sign word (regular) then the computed heading (italic in a theme), as one argument; nil when empty.
    /// A theme that styles them apart reads `signArgument` and `headingArgument` instead.
    public var argument: CopyArgument? {
        let parts = [signArgument, headingArgument].compactMap { $0 }
        return parts.isEmpty ? nil : (parts.count == 1 ? parts[0] : .joined(parts))
    }

    /// "Eastbound" (spoken "Eastbound, as signed"); with no sign word, a bus stop flag: "towards Charlton" (spoken
    /// "towards Charlton, as signed"; R163).
    public var signArgument: CopyArgument? {
        if let sign { return .styled(.sign, .key(.tripDirectionSign, ["sign": .text(sign)])) }
        return flag.map { .styled(.sign, .key(.tripDirectionSign, ["sign": .key(.boardTowards, ["place": .text($0)])])) }
    }

    /// "NB" (spoken "heading north, worked out by the app"); nil unless `showsComputedHeading`. Its runs carry the
    /// point, so a theme draws the needle turned to it after the words (Change 132).
    public var headingArgument: CopyArgument? {
        guard showsComputedHeading, let point = heading, let key = point.boundKey else { return nil }
        return .heading(point, .styled(.computed, .key(.tripHeading, ["dir": .key(key, [:])])))
    }

    /// R165 (Change 180): what VoiceOver says for a legacy worked-out bound ("[EB]", "NEB", any case): "heading east,
    /// worked out by the app", never the letters. nil for anything that is not one of the eight bounds (a sign word is
    /// signage, never "worked out"; an unknown bound is not guessed).
    public static func spokenWorkedOut(bound raw: String) -> String? {
        var b = raw.trimmingCharacters(in: .whitespaces)
        if b.hasPrefix("["), b.hasSuffix("]"), b.count > 2 { b = String(b.dropFirst().dropLast()) }
        guard let point = CompassPoint8.allCases.first(where: { p in
            p.boundKey.map { $0.text(.full).caseInsensitiveCompare(b) == .orderedSame } ?? false
        }) else { return nil }
        return DirectionLabel(heading: point, basis: .endpoints).headingArgument?.text(.spoken)
    }
}

/// London HH:mm, total (no formatter state shared across threads).
public enum TripClockText {
    public static func hhmm(_ date: Date) -> String {
        let c = Clock.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

extension TripLine {
    /// The sentence's key. The On board pill has a form that carries the leg's direction (R265), used only when the direction
    /// says something (an empty label would leave a raw `{direction}`).
    public var copyKey: CopyKey {
        if let d = args.direction, !d.isEmpty, d.argument != nil {
            switch kind {
            case .pillOnBoard: return .tripPillOnBoardDirection
            case .pillOnBoardTowards: return .tripPillOnBoardTowardsDirection
            default: break
            }
        }
        // KJ3 (P2-T-2): under a minute away the wait says "Due", as the Commute list does, never "in 0 min".
        if kind == .waitAt, args.minutes == 0 { return .tripWaitAtDue }
        return kind.copyKey
    }

    /// Every placeholder value this line's data can fill (a sentence uses some of them).
    public func arguments() -> [String: CopyArgument] {
        var out: [String: CopyArgument] = [:]
        let a = args
        if let t = a.time { out["time"] = .text(TripClockText.hhmm(t)) }
        if let t = a.was { out["was"] = .text(TripClockText.hhmm(t)) }
        if let t = a.next { out["next"] = .text(TripClockText.hhmm(t)) }
        if let t = a.arrive { out["arrive"] = .text(TripClockText.hhmm(t)) }
        if let n = a.minutes { out["minutes"] = .text(String(n)) }
        if let n = a.count { out["count"] = .text(String(n)) }
        // R48: stop and destination names as the board draws them ("West Ham", never "West Ham Underground Station").
        if let s = a.stop { out["stop"] = .text(StationSearchCleanup.shownName(s)) }
        if let p = a.point {
            out["point"] = .text(p)
            let kind = a.pointKind ?? .unknown
            out["place"] = kind.copyKey.map { .key($0, ["point": .text(p)]) } ?? .text(p)
        }
        if let s = a.wasPoint { out["wasPoint"] = .text(s) }
        if let s = a.line { out["line"] = .text(s) }
        if let s = a.plannedLine { out["plannedLine"] = .text(s) }
        if let s = a.towards { out["towards"] = .text(StationSearchCleanup.shownName(s)) }
        if let m = a.mode { out["vehicle"] = .key(m.nounKey, [:]) }
        if let d = a.direction?.argument { out["direction"] = d }
        return out
    }

    /// Every placeholder of every variant has a value. An incomplete line renders as the fallback sentence, so a
    /// rider never sees a raw "{time}".
    public var isComplete: Bool {
        let have = Set(arguments().keys)
        return CopyVariant.allCases.allSatisfy { Set(copyKey.placeholders($0)).isSubset(of: have) }
    }

    /// Plain words (VoiceOver, the Watch, notifications).
    public func text(_ variant: CopyVariant = .full) -> String {
        guard isComplete else { return CopyKey.tripFallback.text(variant) }
        return copyKey.text(variant, arguments().mapValues { $0.text(variant) })
    }

    /// The same words as styled runs, for themes: the sign word `.sign` (regular, first), the computed heading
    /// `.computed` (italic). Joined, the runs are exactly `text(variant)`.
    public func runs(_ variant: CopyVariant = .full) -> [TripTextRun] {
        guard isComplete else { return [TripTextRun(CopyKey.tripFallback.text(variant), .plain)] }
        return CopyArgument.runs(template: copyKey.text(variant), values: arguments(), variant: variant, style: .plain)
    }
}

extension StopStatus {
    /// The progress list's word for a stop in this state ("Charlton, passed"), `{stop}` filled by the caller; nil
    /// for `.unknown` (draw the name alone). PR-A3 adds the keys; PR-B wires them.
    public var copyKey: CopyKey? {
        switch self {
        case .passed: .tripStopPassed
        case .current: .tripStopCurrent
        case .next: .tripStopNext
        case .upcoming: .tripStopUpcoming
        case .skipped: .tripStopSkipped
        case .unknown: nil
        }
    }
}
