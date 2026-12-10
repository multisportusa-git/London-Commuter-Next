import Presentation
import Application
import SwiftUI

// The Commuter template's trip screen slot renderers (P4's Wayfinder skins, made token-driven in the P5 refactor, Change
// 218; round 2/3 "On board" and "Route tracker": docs/design/London_Commuter_Commuter-Wayfinder.pdf and its Convoy and
// Grid siblings). The trip's identity and its arrival sit on plates in the theme's numerals (the board's station plate
// and LED panel, on the trip); the instruction, the vehicle and the stops are cards; the stop where the rider is sits on
// a plate in the list. Skins read `TripScreenModel` and send intents; they hold no logic and write no words: every word is
// a model field, a `Phrase` or a `TripLine`'s runs (sign word regular, worked-out heading italic with its needle), and
// VoiceOver reads the model's own `spoken(_:now:)`. Nothing here names a theme: fills, corners and outline come from the
// shape and colour tokens (`commuterPlate`), words' colours from `plateText` / `plateSecondary` and the board colours, faces
// from the type roles. The Chassis lays the slots out in the model's order and gates the controls on the lock. High Contrast
// reaches the skins as solid tokens, so every plate becomes the solid ground with an outline.

// MARK: The words each slot draws

/// What each skin draws, as data: the views draw exactly these, and the tests read them (F4 field presence).
enum CommuterTripParts {
    static func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    static func phrase(_ p: Phrase?) -> String? { clean(p?.text()) }
    static func clock(_ d: Date?) -> String? { d.map { BoardFormat.clock($0) } }

    /// The Chassis separator ("·"), from copy, never a literal.
    static var separator: String { Phrase(.lineSeparator).text() }

    // tripHeader

    struct Header {
        let from: String?
        /// The alighting stop, or the vehicle's destination when it is unknown.
        let to: String?
        /// "bus · 486": the mode's word and the line. Never a "towards …" of its own: the only one on the screen is a stop
        /// flag's, as the direction's sign (Change 124); the front display is the vehicle card's (review 1 MUST 1).
        let details: [String]
        let legs: String?
        /// "from → to": the arrow only between two names, never on its own beside a blank one.
        var showsArrow: Bool { from != nil && to != nil }
    }

    static func header(_ h: TripHeaderModel) -> Header {
        // Like the Chassis layout: the alighting stop, else the front display.
        Header(from: clean(h.from.value), to: clean(h.to?.value) ?? clean(h.towards?.value),
               details: [phrase(Phrase(h.mode.nounKey)), clean(h.line?.value)].compactMap { $0 }, legs: phrase(h.legPosition))
    }

    static func direction(_ d: TripDirectionModel?) -> [String] {
        [phrase(d?.sign), phrase(d?.heading)].compactMap { $0 }
    }

    // tripVehicle

    struct Vehicle {
        let line, mode, frontDisplay, place, side, platformChange, whichOne, eitherWorks, departs, honesty: String?
    }

    static func vehicle(_ v: TripVehicleModel) -> Vehicle {
        Vehicle(line: clean(v.line.value), mode: phrase(Phrase(v.mode.nounKey)), frontDisplay: clean(v.frontDisplay?.value),
                place: phrase(v.place) ?? clean(v.point?.value), side: phrase(v.side), platformChange: clean(v.platformChange?.text()),
                whichOne: phrase(v.whichOne), eitherWorks: phrase(v.eitherWorks), departs: clock(v.departs?.value), honesty: phrase(v.departsHonesty))
    }

    // tripProgress

    /// One stop as drawn. Keyed by position + id, so a loop route's repeated stop is drawn every time.
    struct Row: Identifiable {
        let id: String
        let index: Int
        let row: TripProgressRowModel
        /// Where the rider is: on a plate.
        let isFocus: Bool
        /// The stop with its state in words ("Charlton, passed"); the name alone when the state is unknown; nil for a
        /// blank name (a placeholder never stands for a stop).
        let station: String?
        let time: String?
        /// "You board here" / "You get off here", and why a time is not live.
        let notes: [String]
    }

    /// The `current` stop, else the first `next` one; nil without either (never a guessed position).
    static func focusIndex(_ rows: [TripProgressRowModel]) -> Int? {
        rows.firstIndex { $0.status == .current } ?? rows.firstIndex { $0.status == .next }
    }

    static func rows(_ m: TripScreenModel) -> [Row] {
        let focus = focusIndex(m.progress)
        return m.progress.enumerated().map { i, r in
            Row(id: "\(i)#\(r.id)", index: i, row: r, isFocus: i == focus, station: phrase(r.statusLine) ?? clean(r.name.value),
                time: clock(r.time?.value), notes: r.markers.compactMap(phrase) + [phrase(r.honesty)].compactMap { $0 })
        }
    }

    // tripNow

    /// How loudly `tripNow` speaks: the bar beside the instruction.
    enum Bar: Equatable { case none, now, alert }

    static func bar(_ e: TripEmphasis) -> Bar {
        switch e {
        case .calm: .none
        case .now: .now
        case .alert: .alert
        }
    }

    /// The rider's step (I'm on, I made it, take it, keep tracking). Ending, declining and undoing never are.
    static func isPrimary(_ a: TripAction) -> Bool {
        switch a {
        case .imOn, .madeIt, .accept, .keep: true
        case .undo, .decline, .end, .confirmEnd: false
        }
    }

    /// The one filled button: the rider's step when the model offers exactly one. When two compete (a missed
    /// connection's "I made it" and "Take it") none is filled: the theme never picks the answer (review 1).
    static func filled(_ actions: [TripAction]) -> TripAction? {
        let steps = actions.filter(isPrimary)
        return steps.count == 1 ? steps.first : nil
    }

    /// Every word one slot draws, in drawing order.
    static func words(_ slot: SlotID, _ m: TripScreenModel, now: Date) -> [String] {
        switch slot {
        case .tripHeader:
            guard let h = m.header else { return [] }
            let p = header(h)
            return [p.from, p.to].compactMap { $0 } + p.details + direction(h.direction) + [p.legs].compactMap { $0 }
        case .tripNow:
            if let empty = m.now.emptyState { return [phrase(empty)].compactMap { $0 } }
            return [clean(m.now.instruction.text()), clean(m.now.then?.text()), clean(m.now.proposal?.text()), phrase(m.now.question)]
                .compactMap { $0 } + m.now.actions.map { $0.title.text() }
        case .tripVehicle:
            guard let v = m.vehicle else { return [] }
            let p = vehicle(v)
            return [p.line, p.mode, p.frontDisplay, p.place, p.side, p.platformChange].compactMap { $0 } + direction(v.direction)
                + [p.whichOne, p.eitherWorks, p.departs, p.honesty].compactMap { $0 }
        case .tripProgress:
            return rows(m).flatMap { [$0.station, $0.time].compactMap { $0 } + $0.notes }
        case .tripNextStop:
            guard let n = m.nextStop else { return [] }
            return [phrase(n.label), clock(n.at?.value)].compactMap { $0 }
        case .tripETA:
            guard let e = m.eta else { return [] }
            return [phrase(e.label), phrase(e.uncertainty), phrase(e.stopsLeft)].compactMap { $0 }
        case .tripFooter:
            return [phrase(m.footerLine(now: now)), phrase(m.updated(now: now))].compactMap { $0 }
        default:
            return []
        }
    }
}

// MARK: Cards and plates

/// A card (the surface) or a plate (the raised surface). Under High Contrast both are the solid ground with an outline.
public struct CommuterTripCard<Content: View>: View {
    let c: SlotContext
    var plate = false
    @ViewBuilder let content: Content

    public init(c: SlotContext, plate: Bool = false, @ViewBuilder content: () -> Content) {
        self.c = c
        self.plate = plate
        self.content = content()
    }

    public var body: some View {
        content
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .commuterPlate(c.tokens, size: .l, fill: plate ? c.plateFill : c.tokens.colors.surface,
                           hairline: !plate || c.isSolid)
    }
}

/// Words that wrap at their own words and never cut: a long name grows the card.
extension View {
    fileprivate func wraps() -> some View { fixedSize(horizontal: false, vertical: true) }
}

// MARK: tripHeader: the plate

struct CommuterTripHeader: View {
    let m: TripScreenModel
    let c: SlotContext
    @Environment(\.chassisClock) private var clock
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    var body: some View {
        if let h = m.header {
            let p = CommuterTripParts.header(h)
            CommuterTripCard(c: c, plate: true) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        modeGlyph(h)
                        // "Charlton → London Bridge": on one line when it fits, else the destination under the origin.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: Space.xs) { from(p); arrow(p); to(p) }
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                from(p, whole: true).wraps()
                                HStack(alignment: .firstTextBaseline, spacing: Space.xs) { arrow(p); to(p, whole: true).wraps() }
                            }
                        }
                        .role(c.tokens.type.title)
                        .foregroundStyle(c.plateText)
                    }
                    if !p.details.isEmpty {
                        Text(p.details.joined(separator: CommuterTripParts.separator)).role(c.tokens.type.body)
                            .foregroundStyle(c.plateSecondary).wraps()
                    }
                    if let d = h.direction {
                        CommuterDirection(d: d, c: c).role(c.tokens.type.body).foregroundStyle(c.plateText)
                    }
                    if let legs = p.legs { Text(legs).role(c.tokens.type.caption).foregroundStyle(c.plateAccent) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.spoken(.tripHeader, now: clock.now()))
            .accessibilityAddTraits(.isHeader)
        }
    }

    /// The leg's mode glyph: on its official colour (framed when that is too close to the plate), else the plate accent bare.
    @ViewBuilder private func modeGlyph(_ h: TripHeaderModel) -> some View {
        let official = ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, mode: h.mode, lineID: h.lineID, lineName: h.line?.value)
        if CommuterBadgeStyle.resolve(official: official, ground: c.plateFill, solid: c.isSolid) != .plain {
            CommuterModeBadge(symbol: h.mode.glyphSymbolName, official: official, ground: c.plateFill, c: c, size: 30,
                              plainInk: c.plateAccent, plainFill: .clear)
        } else {
            Image(systemName: h.mode.glyphSymbolName).foregroundStyle(c.plateAccent).accessibilityHidden(true)
        }
    }

    /// `whole`: the name shrinks as a whole until its longest word fits (K10). Not in the one-line arrangement, whose
    /// fit test must see the full line, not the widest word.
    @ViewBuilder private func from(_ p: CommuterTripParts.Header, whole: Bool = false) -> some View {
        if let from = p.from { if whole { WholeWordText(from) } else { Text(from).lineLimit(1) } }
    }

    @ViewBuilder private func to(_ p: CommuterTripParts.Header, whole: Bool = false) -> some View {
        if let to = p.to { if whole { WholeWordText(to) } else { Text(to).lineLimit(1) } }
    }

    @ViewBuilder private func arrow(_ p: CommuterTripParts.Header) -> some View {
        if p.showsArrow { Image(systemName: "arrow.right").foregroundStyle(c.plateAccent).accessibilityHidden(true) }
    }
}

// MARK: tripNow: the instruction, its bar and the controls

struct CommuterTripNow: View {
    let m: TripScreenModel
    let c: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let bar = CommuterTripParts.bar(m.now.emphasis)
        CommuterTripCard(c: c) {
            VStack(alignment: .leading, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    if let empty = CommuterTripParts.phrase(m.now.emptyState) {
                        Text(empty).role(c.tokens.type.title).foregroundStyle(c.tokens.colors.textPrimary).wraps()
                    } else {
                        sentence(c.tokens.type.title) { TripSentence(m.now.instruction, textStyle: $0, weight: $1) }.foregroundStyle(c.tokens.colors.textPrimary)
                        if let then = m.now.then { sentence(c.tokens.type.body) { TripSentence(then, textStyle: $0, weight: $1) }.foregroundStyle(c.tokens.colors.textSecondary) }
                        if let proposal = m.now.proposal {
                            sentence(c.tokens.type.body) { TripSentence(proposal, textStyle: $0, weight: $1) }.fontWeight(.semibold).foregroundStyle(c.tokens.colors.textPrimary)
                        }
                        if let question = CommuterTripParts.phrase(m.now.question) {
                            Text(question).role(c.tokens.type.title).foregroundStyle(c.tokens.colors.textPrimary).wraps()
                        }
                    }
                }
                .padding(.leading, bar == .none ? 0 : Space.m)
                .overlay(alignment: .leading) {
                    if bar != .none {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(bar == .alert ? c.tokens.colors.danger : c.tokens.colors.accent)
                            .frame(width: 4)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(m.spoken(.tripNow, now: clock.now()))
                CommuterTripActions(actions: m.now.actions, c: c)
            }
        }
    }

    /// A trip sentence in `role` (its worked-out heading's needle sized to match).
    private func sentence(_ role: TypeRole, _ make: (Font.TextStyle, Font.Weight) -> TripSentence) -> some View {
        make(role.style, role.weight).role(role).wraps()
    }
}

/// The proposal's choices and the trip's controls: each sends one trip intent through `TripActionButton`, which is
/// disabled while the app is locked (VoiceOver: dimmed, with the inert hint). Locked, the controls also look inert:
/// faded, with a dashed edge (the edge stays under High Contrast, where nothing fades).
struct CommuterTripActions: View {
    let actions: [TripAction]
    let c: SlotContext

    var body: some View {
        if !actions.isEmpty {
            TripLockReader { locked in
                let filled = CommuterTripParts.filled(actions)
                VStack(spacing: Space.s) {
                    ForEach(Array(actions.enumerated()), id: \.element) { i, action in
                        let primary = action == filled && !c.isSolid
                        TripActionButton(action, send: c.send) {
                            Text(action.title.text())
                                .role(TripActionLayout.label(c.tokens.type.body))
                                .multilineTextAlignment(.center)
                                .wraps()
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, Space.m)
                                // White on Signal Orange (2.9:1) by JB's order (KP, 2026-10-21), overriding Change 157/230.
                                .foregroundStyle(primary ? c.actionText : c.tokens.colors.textPrimary)
                                .background(RoundedRectangle(cornerRadius: c.tokens.shape.radiusM)
                                    .fill(primary ? c.actionFill : c.tokens.colors.surface))
                                .background {
                                    // A sticker theme's offset shadow sits under the primary action only, and goes while locked.
                                    if primary, !locked, let shadow = c.tokens.shape.offsetShadow {
                                        RoundedRectangle(cornerRadius: c.tokens.shape.radiusM).fill(shadow.color).offset(x: shadow.x, y: shadow.y)
                                    }
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: c.tokens.shape.radiusM)
                                        .stroke(c.edgeColor(c.tokens.colors.textPrimary).opacity(primary && !locked && !c.primaryHasEdge ? 0 : 1),
                                                style: StrokeStyle(lineWidth: c.edgeWidth(max(1, c.tokens.shape.stroke * 1.5)), dash: locked ? [5, 4] : []))
                                }
                                .contentShape(RoundedRectangle(cornerRadius: c.tokens.shape.radiusM))
                        }
                        .buttonStyle(.plain)
                        .opacity(locked ? c.tokens.dim(0.5) : 1)
                        .padding(.top, TripActionLayout.gap(at: i, in: actions))
                    }
                }
            }
        }
    }
}

// MARK: tripVehicle: how to recognise it

/// The vehicle card's first row: the line on its plate beside the front display and mode.
struct CommuterVehicleHead<Plate: View, Words: View>: View {
    let plate: Plate
    let words: Words

    init(@ViewBuilder plate: () -> Plate, @ViewBuilder words: () -> Words) {
        self.plate = plate()
        self.words = words()
    }

    /// Side by side while the plate's widest word and the front display's widest word fit beside each other; otherwise the front
    /// display goes under the plate (at any text size). Side by side, the plate takes its whole name on one line when the front
    /// display still keeps its widest word, else it wraps between its words: neither is ever squeezed below its widest word. Where
    /// both fit on one line each (a short route plate, "486") the row is drawn exactly as before.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            CommuterVehicleHeadRow(spacing: Space.m) { ZStack(alignment: .leading) { plate }; words }
            VStack(alignment: .leading, spacing: Space.xxs) { plate; words }
        }
    }
}

/// Two subviews, the plate then the front display. Ideal width: each at its widest word (what `ViewThatFits` tests). Given a width,
/// the plate gets its whole name when the front display keeps its widest word beside it, else what is left, never under its own
/// widest word; the front display gets the rest. (An HStack with a layout priority gave the plate its whole name first and left
/// the front display under its widest word.)
struct CommuterVehicleHeadRow: Layout {
    var spacing: CGFloat

    private func solve(_ subviews: Subviews, width: CGFloat?) -> (plate: CGSize, words: CGSize, gap: CGFloat) {
        guard subviews.count == 2 else { return (.zero, .zero, 0) }
        let plate = subviews[0], words = subviews[1]
        let plateIdeal = plate.sizeThatFits(.unspecified)
        let gap = plateIdeal.width > 0 ? spacing : 0
        guard let width else {
            return (plateIdeal, words.sizeThatFits(.unspecified), gap)
        }
        if !width.isFinite {
            return (plate.sizeThatFits(.infinity), words.sizeThatFits(.infinity), gap)
        }
        let wordsIdeal = words.sizeThatFits(.unspecified).width
        let plateFull = plate.sizeThatFits(.infinity).width
        let plateWidth = max(plateIdeal.width, min(plateFull, width - gap - wordsIdeal))
        let plateSize = plate.sizeThatFits(ProposedViewSize(width: plateWidth, height: nil))
        let wordsSize = words.sizeThatFits(ProposedViewSize(width: max(0, width - gap - plateSize.width), height: nil))
        return (plateSize, wordsSize, gap)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = solve(subviews, width: proposal.width)
        return CGSize(width: r.plate.width + r.gap + r.words.width, height: max(r.plate.height, r.words.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let r = solve(subviews, width: bounds.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: r.plate.width, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.minX + r.plate.width + r.gap, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: r.words.width, height: nil))
    }
}

struct CommuterTripVehicle: View {
    let m: TripScreenModel
    let c: SlotContext
    @Environment(\.chassisClock) private var clock
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    var body: some View {
        if let v = m.vehicle {
            let p = CommuterTripParts.vehicle(v)
            CommuterTripCard(c: c) {
                VStack(alignment: .leading, spacing: Space.s) {
                    CommuterVehicleHead(plate: {
                        // The line on a small plate, the way the stop's own flag shows it.
                        if let line = p.line {
                            CommuterLinePlate(label: line, official: ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, mode: v.mode, lineID: v.lineID, lineName: v.line.value),
                                              ground: c.tokens.colors.surface, c: c)
                        }
                    }, words: {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            if let front = p.frontDisplay {
                                WholeWordText(front) {
                                    $0.role(TripVehicleEmphasis.destinationRole(c.tokens), reporting: .frontDisplay).foregroundStyle(c.tokens.colors.textPrimary)
                                }.wraps()
                            }
                            if let mode = p.mode { Text(mode).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary) }
                        }
                    })
                    if p.place != nil || p.side != nil {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            // Change 266 (JB's K18 sign-off): "Stop M" in the destination's own role, as loud as the line and destination.
                            if let place = p.place { Text(place).role(TripVehicleEmphasis.destinationRole(c.tokens), reporting: .place) }
                            if let side = p.side { Text(side).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textSecondary) }
                        }
                        .foregroundStyle(c.tokens.colors.textPrimary).wraps()
                    }
                    if let change = v.platformChange {
                        TripSentence(change, textStyle: c.tokens.type.body.style, weight: .bold).role(c.tokens.type.body).fontWeight(.bold)
                            .foregroundStyle(c.tokens.colors.danger).wraps()
                    }
                    if let d = v.direction { CommuterDirection(d: d, c: c).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary) }
                    if let which = p.whichOne { Text(which).role(c.tokens.type.body).fontWeight(.bold).foregroundStyle(c.tokens.colors.accentText).wraps() }
                    if let either = p.eitherWorks { Text(either).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary).wraps() }
                    if p.departs != nil || p.honesty != nil {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            if let departs = p.departs { Text(departs).role(c.tokens.type.numerals).monospacedDigit().foregroundStyle(c.tokens.colors.textPrimary) }
                            if let honesty = p.honesty { Text(honesty).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.warningText).wraps() }
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.spoken(.tripVehicle, now: clock.now()))
        }
    }
}

// MARK: tripProgress: the stops, the rider's on a plate

struct CommuterTripProgress: View {
    let m: TripScreenModel
    let c: SlotContext
    var focusTimePlain = false
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let rows = CommuterTripParts.rows(m)
        if !rows.isEmpty {
            let now = clock.now()
            CommuterTripCard(c: c) {
                VStack(alignment: .leading, spacing: 0) {
                    let keys = m.stopKeys
                    ForEach(rows) { r in
                        // Change 231: a tap opens the stop in place (the Chassis's shared row and panel).
                        ExpandableStopRow(row: r.row, position: r.index, keys: keys, primary: c.tokens.colors.textPrimary,
                                          secondary: c.tokens.colors.textSecondary) { _ in
                            CommuterStopRow(r: r, c: c, focusTimePlain: focusTimePlain)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(r.row.spoken(now: now))
                        }
                    }
                }
            }
        }
    }
}

struct CommuterStopRow: View {
    let r: CommuterTripParts.Row
    let c: SlotContext
    var focusTimePlain = false

    private var passed: Bool { r.row.status == .passed }
    private var ink: Color { r.isFocus ? c.plateText : passed ? c.tokens.colors.textSecondary : c.tokens.colors.textPrimary }
    private var mark: Color { r.isFocus ? c.plateAccent : ink }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: r.row.status.symbolName).foregroundStyle(mark).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let station = r.station {
                    Text(station).role(c.tokens.type.body)
                        .fontWeight(r.isFocus || r.row.isAlighting ? .bold : .regular)
                        .strikethrough(r.row.status == .skipped)
                        .foregroundStyle(ink).wraps()
                }
                ForEach(Array(r.notes.enumerated()), id: \.offset) { _, note in
                    Text(note).role(c.tokens.type.caption).foregroundStyle(r.isFocus ? c.plateAccent : c.tokens.colors.textSecondary).wraps()
                }
            }
            Spacer(minLength: Space.s)
            if let time = r.time {
                Text(time).role(c.tokens.type.body).monospacedDigit()
                    .fontWeight(r.isFocus || r.row.isAlighting ? .bold : .regular)
                    .foregroundStyle(r.isFocus && !focusTimePlain ? c.plateAccent : ink)
            }
        }
        .padding(.vertical, Space.s)
        .padding(.horizontal, Space.s)
        .background {
            if r.isFocus { RoundedRectangle(cornerRadius: c.tokens.shape.radiusM).fill(c.plateFill) }
        }
        .overlay {
            if r.isFocus && c.isSolid {
                RoundedRectangle(cornerRadius: c.tokens.shape.radiusM).stroke(c.tokens.colors.separator, lineWidth: c.tokens.shape.stroke * 2)
            }
        }
    }
}

// MARK: tripNextStop, tripETA

struct CommuterTripNextStop: View {
    let m: TripScreenModel
    let c: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        if let n = m.nextStop {
            CommuterTripCard(c: c) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Circle().fill(c.markFill).frame(width: 10, height: 10)
                        .overlay { if let o = c.tokens.shape.outline { Circle().stroke(o.color, lineWidth: min(o.width, 2)) } }
                        .accessibilityHidden(true)
                    if let label = CommuterTripParts.phrase(n.label) {
                        Text(label).role(c.tokens.type.title).foregroundStyle(c.tokens.colors.textPrimary).wraps()
                    }
                    Spacer(minLength: Space.s)
                    if let at = CommuterTripParts.clock(n.at?.value) {
                        Text(at).role(c.tokens.type.numerals).monospacedDigit().foregroundStyle(c.tokens.colors.textPrimary)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.spoken(.tripNextStop, now: clock.now()))
        }
    }
}

/// The arrival on a plate in the board's numerals ("Arrive 09:11"), how sure it is and the stops left under it.
struct CommuterTripETA: View {
    let m: TripScreenModel
    let c: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        if let e = m.eta {
            CommuterTripCard(c: c, plate: true) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let label = CommuterTripParts.phrase(e.label) {
                        Text(label).role(c.tokens.type.display).monospacedDigit().foregroundStyle(c.plateAccent)
                            .minimumScaleFactor(0.6).wraps()
                    }
                    if let u = CommuterTripParts.phrase(e.uncertainty) {
                        Text(u).role(c.tokens.type.body).foregroundStyle(c.plateText).wraps()
                    }
                    if let left = CommuterTripParts.phrase(e.stopsLeft) {
                        Text(left).role(c.tokens.type.body).foregroundStyle(c.plateSecondary)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.spoken(.tripETA, now: clock.now()))
        }
    }
}

// MARK: tripFooter: live, or why not (ticks: the age counts up)

struct CommuterTripFooter: View {
    let m: TripScreenModel
    let c: SlotContext

    var body: some View {
        ChassisTick { date in
            let live = m.stateLine(now: date) == nil
            // Live: green; a finished trip: quiet; anything else (stale, offline, refused): the warning colour.
            let ink = live ? c.tokens.colors.liveText : m.isActive ? c.tokens.colors.warningText : c.tokens.colors.textSecondary
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                // The dot in the words' own colour (the warning fill is under 4.5:1 on a light ground; its text variant reads).
                Circle().fill(live ? c.tokens.colors.live : ink)
                    .frame(width: 8, height: 8).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if let line = CommuterTripParts.phrase(m.footerLine(now: date)) {
                        Text(line).role(c.tokens.type.body).fontWeight(.semibold).foregroundStyle(ink).wraps()
                    }
                    if let updated = CommuterTripParts.phrase(m.updated(now: date)) {
                        Text(updated).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                    }
                }
            }
            .padding(.horizontal, Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(m.spoken(.tripFooter, now: date))
        }
    }
}

// MARK: The skins

extension CommuterRenderers {
    /// The Commuter template's trip skins, drawn from the theme's tokens.
    @MainActor public static var trip: TripSkins { trip(variants: CommuterVariants()) }

    /// The same skins with the layout variants a theme names (`CommuterVariants`; none named: Wayfinder's).
    @MainActor public static func trip(variants v: CommuterVariants) -> TripSkins {
        TripSkins(
            tripHeader: { m, c in AnyView(CommuterTripHeader(m: m, c: c)) },
            tripNow: { m, c in AnyView(CommuterTripNow(m: m, c: c)) },
            tripVehicle: { m, c in AnyView(CommuterTripVehicle(m: m, c: c)) },
            tripProgress: { m, c in AnyView(CommuterTripProgress(m: m, c: c, focusTimePlain: v.focusTimePlain)) },
            tripNextStop: { m, c in AnyView(CommuterTripNextStop(m: m, c: c)) },
            tripETA: { m, c in AnyView(CommuterTripETA(m: m, c: c)) },
            tripFooter: { m, c in AnyView(CommuterTripFooter(m: m, c: c)) })
    }
}
