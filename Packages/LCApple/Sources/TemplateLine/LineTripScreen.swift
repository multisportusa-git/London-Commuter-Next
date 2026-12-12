import Presentation
import Application
import SwiftUI
import Domain

// Line's trip screen (brief 4.1): a header (glyph, where to, direction, "Leg n of m"), what to do now, how to
// recognise the vehicle, then the strip: the stops on a time rail with the rider's dot, "Next: {stop} · {n} stops",
// the arrival, and the footer that says whether the data is live. Before boarding, the instruction itself is the top
// node of the strip (and the vehicle hangs off it). It reads `TripScreenModel` only; every control is a
// `TripActionButton` (lock-gated); the direction is the Chassis label (sign alone, else italic bound + arrow).
// Rows are keyed by position + id (`LineTripPlan`). The host owns scrolling, refresh, ticking and the accessible
// layout above the theme's largest text size.

struct LineTripView: View {
    let model: TripScreenModel
    let ctx: SlotContext
    /// R338: the Chassis's map tile (nil with no feed or on a trip that is not live). B-3 tile 1: it sits directly under the
    /// route header, above what to do now (I'm on right under it); the caption lines close the page, under the footer.
    /// With no model the band takes no room, so the screen is laid out as without a map.
    var map: AnyView? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if model.isNoTrip {
                LineEmptyTrip(model: model, ctx: ctx)
            } else {
                if model.slots.contains(.tripHeader) || map != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.slots.contains(.tripHeader) { LineTripHeader(model: model, ctx: ctx) }
                        if let map {
                            TripMapBand(map: map, tokens: ctx.tokens)
                            TripMapBelow(tokens: ctx.tokens)
                        }
                    }
                }
                // Change 266 (K18): before boarding the instruction stays the top node, with the route's stops below it.
                if model.isActive && (model.progress.isEmpty || model.isBeforeBoarding) {
                    LineBeforeBoarding(model: model, ctx: ctx)
                } else {
                    VStack(alignment: .leading, spacing: Space.m) {
                        LineTripNow(model: model, ctx: ctx)
                        if model.slots.contains(.tripVehicle) { LineVehicle(model: model, ctx: ctx, showsDeparture: true) }
                    }
                    if model.isActive { LineStrip(model: model, ctx: ctx) }
                }
                if model.slots.contains(.tripFooter) || map != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.slots.contains(.tripFooter) { LineTripFooter(model: model, ctx: ctx) }
                        if map != nil { TripMapCaptions(tokens: ctx.tokens) }
                    }
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: No trip

struct LineEmptyTrip: View {
    let model: TripScreenModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        let words = model.now.emptyState
        let text = words?.text() ?? Phrase(.tripFallback).text()
        LineRailRow(node: .here, above: .none, below: .none, palette: palette, time: {
            Text(Phrase(.lineNow).text()).role(palette.tokens.type.caption).foregroundStyle(palette.accentText)
        }, content: {
            Text(text)
                .role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                .accessibilityLabel(words?.text(.spoken) ?? Phrase(.tripFallback).text(.spoken))
                .accessibilityAddTraits(.isHeader)
                .lineField(.instruction, ctx)
        })
        .reportsSlot(.tripNow)
    }
}

// MARK: Header

struct LineTripHeader: View {
    let model: TripScreenModel
    let ctx: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        if let h = model.header {
            let palette = LinePalette(ctx)
            let to = LineTripPlan.clean(h.to?.value), towards = LineTripPlan.clean(h.towards?.value)
            let from = LineTripPlan.clean(h.from.value)
            let line = LineTripPlan.clean(h.line?.value)
            LineHeaderLayout {
                LineModeChip(symbol: h.lineSymbol, key: ChassisGlyphKey(h), palette: palette)
            } text: {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if let dest = to ?? towards {
                        WholeWordText(dest) { $0.lineDisplay(palette).foregroundStyle(palette.ink) }.lineWraps()
                            .accessibilityAddTraits(.isHeader)
                            .lineField(to != nil ? .to : .towards, ctx)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Text(Phrase(h.mode.nounKey).text()).lineField(.mode, ctx)
                        if let line { Text(line).fontWeight(.bold).lineField(.line, ctx) }
                    }
                    .role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                    // Where it starts, on its own line (as the Chassis layout does): the direction label has the only arrow.
                    if let from {
                        WholeWordText(from) { $0.role(palette.tokens.type.body).foregroundStyle(palette.quiet) }.lineWraps().lineField(.from, ctx)
                    }
                    LineAdaptiveStack(spacing: Space.s) {
                        if let d = h.direction { LineDirection(direction: d, ctx: ctx) }
                        if let legs = LineTripPlan.clean(h.legPosition?.text()) {
                            Text(legs).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineField(.legs, ctx)
                        }
                    }
                    .role(palette.tokens.type.body).foregroundStyle(palette.ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripHeader, now: clock.now()))
            .reportsSlot(.tripHeader)
        }
    }
}

/// The direction label, always the Chassis one (CLAUDE.md "direction label"): the sign word alone in regular type, or,
/// with no sign, the italic bound abbreviation and one compass arrow. VoiceOver reads which.
struct LineDirection: View {
    let direction: TripDirectionModel
    let ctx: SlotContext

    var body: some View {
        TripDirectionText(direction).modifier(DirectionFields(direction: direction, ctx: ctx))
    }
}

private struct DirectionFields: ViewModifier {
    let direction: TripDirectionModel
    let ctx: SlotContext

    func body(content: Content) -> some View {
        // The model keeps the sign alone when there is one, so the two are never both drawn.
        if direction.sign != nil { content.lineField(.sign, ctx) } else { content.lineField(.heading, ctx) }
    }
}

// MARK: tripNow

struct LineTripNow: View {
    let model: TripScreenModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: Space.s) {
            LineNowText(model: model, ctx: ctx)
            if !model.now.actions.isEmpty { LineActions(actions: model.now.actions, ctx: ctx) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(palette.ink)
        .reportsSlot(.tripNow)
    }
}

/// The sentence, the next step, the proposal and the question: no controls.
struct LineNowText: View {
    let model: TripScreenModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        let now = model.now
        let tone: Color = switch now.emphasis {
        case .calm: palette.ink
        case .now: palette.accentText
        case .alert: palette.danger
        }
        VStack(alignment: .leading, spacing: Space.xs) {
            if let empty = now.emptyState {
                Text(empty.text()).role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                    .accessibilityLabel(empty.text(.spoken)).lineField(.instruction, ctx)
            } else {
                TripSentence(now.instruction).role(palette.tokens.type.title).foregroundStyle(tone).lineWraps()
                    .accessibilityAddTraits(.isHeader).lineField(.instruction, ctx)
                if let then = now.then {
                    TripSentence(then).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.nextStep, ctx)
                }
                if let proposal = now.proposal {
                    TripSentence(proposal).role(palette.tokens.type.body).foregroundStyle(palette.ink).lineWraps()
                        .padding(Space.s)
                        .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
                        .lineField(.proposal, ctx)
                }
                if let question = LineTripPlan.clean(now.question?.text()) {
                    Text(question).role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                        .accessibilityLabel(now.question?.text(.spoken) ?? question).lineField(.prompt, ctx)
                }
            }
        }
    }
}

/// The trip's controls, each a `TripActionButton` (disabled and inert while the app is locked).
struct LineActions: View {
    let actions: [TripAction]
    let ctx: SlotContext

    /// The filled button. The first action, except in the "End this trip?" question: there "Keep tracking" is the filled
    /// answer and "End trip" is outlined (design COMMON.md), so a second tap in the spot the rider just pressed never lands
    /// on the filled "End trip" (KJ, TP06/TP07).
    static func isPrimary(_ action: TripAction, at index: Int) -> Bool {
        switch action {
        case .confirmEnd: false
        case .keep: true
        default: index == 0
        }
    }

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(spacing: Space.s) {
            ForEach(Array(actions.enumerated()), id: \.offset) { i, action in
                let primary = Self.isPrimary(action, at: i)
                TripActionButton(action, send: ctx.send) {
                    Text(action.title.text()).role(TripActionLayout.label(palette.tokens.type.body)).lineWraps()
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, Space.s)
                        .foregroundStyle(primary ? palette.tokens.colors.textOnAccent : palette.ink)
                        .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(primary ? palette.accent : palette.card))
                        .overlay(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM)
                            .stroke(primary ? palette.accent : palette.separator, lineWidth: palette.tokens.shape.stroke))
                }
                .buttonStyle(.plain)
                .padding(.top, TripActionLayout.gap(at: i, in: actions))
            }
        }
        .lineField(.actions, ctx)
    }
}

// MARK: tripVehicle

/// The vehicle card's first row: the line or operator ("Southeastern", "486") and the front display ("London Cannon Street").
/// Side by side only when each one's widest word fits whole beside the other (the line takes the width it needs first);
/// otherwise the front display goes under the line, so a long operator name is never given half a row and split inside its
/// word ("South-/eastern", KJ, P1-F-1).
struct LineVehicleHead: View {
    let line: String?
    let front: String?
    let ctx: SlotContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xxs) { lineText; frontText }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) { lineText.layoutPriority(1); frontText }
                VStack(alignment: .leading, spacing: Space.xxs) { lineText; frontText }
            }
        }
    }

    @ViewBuilder private var lineText: some View {
        let palette = LinePalette(ctx)
        if let l = line { WholeWordText(l) { $0.role(palette.tokens.type.title) }.lineWraps().lineField(.line, ctx) }
    }

    @ViewBuilder private var frontText: some View {
        let palette = LinePalette(ctx)
        if let f = front {
            WholeWordText(f) { $0.role(TripVehicleEmphasis.destinationRole(palette.tokens), reporting: .frontDisplay) }.lineWraps()
                .lineField(.frontDisplay, ctx)
        }
    }
}

struct LineVehicle: View {
    let model: TripScreenModel
    let ctx: SlotContext
    /// The departure time is on the rail before boarding; on board it is drawn here.
    let showsDeparture: Bool
    @Environment(\.chassisClock) private var clock

    var body: some View {
        if let v = model.vehicle {
            let palette = LinePalette(ctx)
            let place = LineTripPlan.clean(v.place?.text()) ?? LineTripPlan.clean(v.point?.value)
            VStack(alignment: .leading, spacing: Space.xxs) {
                LineVehicleHead(line: LineTripPlan.clean(v.line.value), front: LineTripPlan.clean(v.frontDisplay?.value), ctx: ctx)
                // Change 266 (JB's K18 sign-off): the rider matches the line, the destination and the stop letter, so "Stop M" is
                // drawn in the destination's own role, never as small secondary text.
                if let place {
                    Text(place).role(TripVehicleEmphasis.destinationRole(palette.tokens), reporting: .place).lineWraps().lineField(.place, ctx)
                }
                if let side = LineTripPlan.clean(v.side?.text()) { Text(side).foregroundStyle(palette.quiet).lineField(.sideOfRoad, ctx) }
                if let change = v.platformChange {
                    TripSentence(change).fontWeight(.bold).foregroundStyle(palette.warningText).lineWraps().lineField(.platform, ctx)
                }
                if let d = v.direction, d != model.header?.direction { LineDirection(direction: d, ctx: ctx) }
                if let which = LineTripPlan.clean(v.whichOne?.text()) { Text(which).fontWeight(.bold).lineField(.whichOne, ctx) }
                if let either = LineTripPlan.clean(v.eitherWorks?.text()) { Text(either).lineWraps().lineField(.eitherWorks, ctx) }
                if showsDeparture, let departs = v.departs {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        // J6: on board. palette.quiet fails R94 in the vehicle slot (on-board/offline); ink passes.
                        Text(Phrase(.lineLeft).text()).role(palette.tokens.type.caption).foregroundStyle(palette.ink)
                        Text(BoardFormat.clock(departs.value)).monospacedDigit().fontWeight(.semibold)
                    }
                    .lineField(.departs, ctx)
                }
                if let honesty = LineTripPlan.clean(v.departsHonesty?.text()) {
                    Text(honesty).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineField(.honesty, ctx)
                }
            }
            .role(palette.tokens.type.body)
            .foregroundStyle(palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripVehicle, now: clock.now()))
            .reportsSlot(.tripVehicle, if: !model.spoken(.tripVehicle, now: clock.now()).isEmpty)
        }
    }
}

// MARK: Before boarding: the instruction is the top node

struct LineBeforeBoarding: View {
    let model: TripScreenModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        let departs = model.vehicle?.departs?.value
        let plan = LineTripPlan.make(model)
        // Change 266 (K18): the route's stops hang below the top node (the strip draws the arrival on its alighting row).
        let hasStops = !model.progress.isEmpty
        let hasEnd = hasStops || model.eta != nil || plan.nextIsStandalone
        VStack(alignment: .leading, spacing: 0) {
            LineRailRow(node: .here, above: .none, below: hasEnd ? .ahead : .none, palette: palette, time: {
                LineRailTime(text: departs.map(BoardFormat.clock) ?? Phrase(.lineNow).text(),
                             label: departs == nil ? nil : Phrase(.lineLeave).text(), palette: palette,
                             color: palette.accentText, field: departs == nil ? .time : .departs, ctx: ctx)
            }, content: {
                VStack(alignment: .leading, spacing: Space.s) {
                    LineNowText(model: model, ctx: ctx)
                    if model.slots.contains(.tripVehicle) { LineVehicle(model: model, ctx: ctx, showsDeparture: false) }
                    if !model.now.actions.isEmpty { LineActions(actions: model.now.actions, ctx: ctx) }
                }
                .reportsSlot(.tripNow)
            })
            if hasStops {
                LineStrip(model: model, ctx: ctx, continuesFromAbove: true)
            } else {
                if plan.nextIsStandalone, let line = plan.nextLine {
                    LineStandaloneNext(text: line, model: model, ctx: ctx)
                }
                if let eta = model.eta, LineTripPlan.hasWords(eta) { LineArrivalNode(eta: eta, ctx: ctx) }
            }
        }
        .foregroundStyle(palette.ink)
    }
}

// MARK: The strip

struct LineStrip: View {
    let model: TripScreenModel
    let ctx: SlotContext
    /// Change 266: the strip hangs below the before-boarding top node, so its first row's rail continues from above.
    var continuesFromAbove = false

    /// The rail leading into an item from above: travelled once the rider has reached it (the dot, a passed stop, the
    /// stop the rider is at), ahead otherwise. One rule, so the two halves of a connector always agree.
    static func into(_ item: LineTripPlan.Item) -> LineSegment {
        switch item {
        case .dot: .travelled
        case .stop(let s): (s.kind == .passed || s.kind == .current) ? .travelled : .ahead
        }
    }

    var body: some View {
        let plan = LineTripPlan.make(model)
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: 0) {
            if plan.nextIsStandalone, let line = plan.nextLine {
                LineStandaloneNext(text: line, model: model, ctx: ctx)
            }
            ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                let above: LineSegment = index == 0 && !continuesFromAbove ? .none : Self.into(item)
                let below: LineSegment = index + 1 < plan.items.count
                    ? Self.into(plan.items[index + 1]) : (plan.arrivalIsStandalone ? .ahead : .none)
                switch item {
                case .dot:
                    LineDotRow(ctx: ctx, above: above, below: below)
                case .stop(let stop):
                    LineStopRow(stop: stop, plan: plan, model: model, ctx: ctx, above: above, below: below)
                }
            }
            if plan.arrivalIsStandalone, let eta = model.eta {
                LineArrivalNode(eta: eta, ctx: ctx, hasAbove: !plan.items.isEmpty)
            }
        }
        .foregroundStyle(palette.ink)
        .reportsSlot(.tripProgress)
    }
}

struct LineStandaloneNext: View {
    let text: String
    let model: TripScreenModel
    let ctx: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let palette = LinePalette(ctx)
        Text(text).role(palette.tokens.type.title).foregroundStyle(palette.accentText).lineWraps()
            .padding(.bottom, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(model.spoken(.tripNextStop, now: clock.now()))
            .modifier(NextLineFields(model: model, ctx: ctx))
    }
}

/// "Next: Greenwich · 4 stops" is one line made of two fields: the next stop and the stops left.
struct NextLineFields: ViewModifier {
    let model: TripScreenModel
    let ctx: SlotContext

    func body(content: Content) -> some View {
        // Reported where it is drawn: this text is the next-stop slot.
        if model.eta?.stopsLeft != nil {
            content.lineField(.nextStop, ctx).reportsField(.stopsLeft).reportsSlot(.tripNextStop)
        } else {
            content.lineField(.nextStop, ctx).reportsSlot(.tripNextStop)
        }
    }
}

/// The rider's dot between two stops.
struct LineDotRow: View {
    let ctx: SlotContext
    let above: LineSegment
    let below: LineSegment

    var body: some View {
        let palette = LinePalette(ctx)
        LineRailRow(node: .here, above: above, below: below, palette: palette, time: {
            Color.clear.frame(height: 1)
        }, content: {
            Text(Phrase(.lineYouAreHere).text()).role(palette.tokens.type.body).fontWeight(.bold).foregroundStyle(palette.accentText)
                .accessibilityLabel(Phrase(.lineYouAreHere).text(.spoken))
                .lineField(.position, ctx)
        })
        .accessibilityElement(children: .combine)
    }
}

struct LineStopRow: View {
    let stop: LineTripPlan.Stop
    let plan: LineTripPlan
    let model: TripScreenModel
    let ctx: SlotContext
    let above: LineSegment
    let below: LineSegment
    @Environment(\.chassisClock) private var clock
    @Environment(\.stopExpansion) private var expansion

    private var isOpen: Bool { expansion?.isOpen(position: stop.position, stopID: stop.row.id) ?? false }

    private var node: LineNodeKind {
        switch stop.kind {
        case .passed: .passed
        case .current: .here
        case .next: stop.isArrival ? .terminus : .next
        case .upcoming: stop.isArrival ? .terminus : .upcoming
        case .skipped: .skipped
        case .unknown: stop.isArrival ? .terminus : .unknown
        }
    }

    var body: some View {
        let palette = LinePalette(ctx)
        let tone: Color = switch stop.kind {
        case .next, .current: palette.accentText
        case .passed, .skipped, .unknown: palette.quiet
        case .upcoming: palette.ink
        }
        LineRailRow(node: node, above: above, below: below, palette: palette, time: {
            LineRailTime(text: stop.timeText, label: stop.isArrival ? Phrase(.lineArrive).text() : nil, palette: palette,
                         color: stop.hasTime ? tone : palette.quiet, field: stop.isArrival && model.eta?.at != nil ? .eta : .time, ctx: ctx)
                .reportsSlot(.tripETA, if: stop.isArrival && model.eta?.at != nil)
        }, content: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                if stop.showsNextLine, let line = plan.nextLine {
                    Text(line).role(palette.tokens.type.title).foregroundStyle(palette.accentText).lineWraps()
                        .modifier(NextLineFields(model: model, ctx: ctx))
                } else if let title = stop.title {
                    Text(title).role(palette.tokens.type.title).foregroundStyle(tone).lineWraps()
                        .strikethrough(stop.kind == .skipped)
                        .fontWeight(stop.kind == .current || stop.isArrival ? .bold : nil)
                        .lineField(.station, ctx)
                }
                if let word = stop.statusWord ?? (palette.isSolid && stop.kind == .passed ? stop.shortWord : nil) {
                    Text(word).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineField(.state, ctx)
                }
                if stop.kind == .current {
                    Text(Phrase(.lineYouAreHere).text()).role(palette.tokens.type.body).fontWeight(.bold).foregroundStyle(palette.accentText)
                        .lineField(.position, ctx)
                }
                ForEach(Array(stop.row.markers.enumerated()), id: \.offset) { _, m in
                    Text(m.text()).role(palette.tokens.type.caption).foregroundStyle(palette.quiet)
                        .lineField(m.key == .tripMarkerBoard ? .boarding : .alighting, ctx)
                }
                if let honesty = LineTripPlan.clean(stop.row.honesty?.text()) {
                    Text(honesty).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineField(.honesty, ctx)
                }
                if stop.isArrival, let eta = model.eta { LineArrivalNotes(eta: eta, rowHasTime: stop.hasTime, hasNextLine: plan.nextLine != nil, ctx: ctx) }
                // Change 231: the open stop's panel, inside the row so the rail stays unbroken.
                if isOpen { StopDetailPanel(detail: stop.row.detail, primary: palette.ink, secondary: palette.quiet).padding(.leading, 0) }
            }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .expandsStop(stop.row, position: stop.position, keys: model.stopKeys, chevronColor: palette.quiet)
    }

    private var spoken: String {
        var parts = [stop.row.spoken(now: clock.now())]
        if stop.showsNextLine, let n = model.nextStop { parts.append(n.label.text(.spoken)) }
        if isOpen { parts.append(stop.row.detail.spoken()) }
        return parts.joined(separator: LineGlue.spoken)
    }
}

/// The arrival's own words: "Arrive 09:17" only when the stop row has no time of its own, and why the time isn't live.
struct LineArrivalNotes: View {
    let eta: TripETAModel
    let rowHasTime: Bool
    let hasNextLine: Bool
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: Space.xxs) {
            if !rowHasTime, let label = LineTripPlan.clean(eta.label?.text()) {
                Text(label).role(palette.tokens.type.body).fontWeight(.semibold).lineField(.eta, ctx).reportsSlot(.tripETA)
            }
            if let u = LineTripPlan.clean(eta.uncertainty?.text()) {
                Text(u).role(palette.tokens.type.caption).foregroundStyle(palette.warningText).lineField(.uncertainty, ctx).reportsSlot(.tripETA)
            }
            // The stops left ride on the "Next:" line; with no next stop they are said here.
            if !hasNextLine, let left = LineTripPlan.clean(eta.stopsLeft?.text()) {
                Text(left).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineField(.stopsLeft, ctx).reportsSlot(.tripETA)
            }
        }
    }
}

/// An arrival node of its own (no stop row is the alighting stop, or before boarding): time on the rail, "Arrive …".
struct LineArrivalNode: View {
    let eta: TripETAModel
    let ctx: SlotContext
    var hasAbove = true

    var body: some View {
        let palette = LinePalette(ctx)
        LineRailRow(node: .terminus, above: hasAbove ? .ahead : .none, below: .none, palette: palette, time: {
            LineRailTime(text: eta.at.map { BoardFormat.clock($0.value) } ?? Phrase(.lineNoTime).text(), label: Phrase(.lineArrive).text(),
                         palette: palette, color: eta.at == nil ? palette.quiet : palette.ink, ctx: ctx)
        }, content: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let label = LineTripPlan.clean(eta.label?.text()) {
                    Text(label).role(palette.tokens.type.title).fontWeight(.bold).lineWraps().lineField(.eta, ctx)
                }
                if let u = LineTripPlan.clean(eta.uncertainty?.text()) {
                    Text(u).role(palette.tokens.type.caption).foregroundStyle(palette.warningText).lineField(.uncertainty, ctx)
                }
                if let left = LineTripPlan.clean(eta.stopsLeft?.text()) {
                    Text(left).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineField(.stopsLeft, ctx)
                }
            }
        })
        // Only drawn when the arrival has words (`LineTripPlan.hasWords`), so this node is the ETA slot.
        .reportsSlot(.tripETA)
    }
}

// MARK: Footer

struct LineTripFooter: View {
    let model: TripScreenModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        ChassisTick { date in
            let footer = LineFooter.trip(model, now: date)
            let isLive = model.footerLine(now: date)?.key == .tripFreshLive
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let state = footer.state {
                    LineNote(icon: isLive ? "circle.fill" : "exclamationmark.triangle", text: state,
                             spoken: nil, color: isLive ? palette.liveText : palette.warningText, palette: palette)
                        .lineField(.state, ctx)
                }
                if let updated = footer.updated {
                    Text(updated).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineField(.updated, ctx)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.s)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripFooter, now: date))
            .a11yID(A11yID.tripFooterLive)
            .reportsSlot(.tripFooter, if: footer.state != nil || footer.updated != nil)
        }
    }
}

// MARK: The mode's SF Symbol

extension TripHeaderModel {
    /// The own-drawn glyph for the leg's mode (`WireMode.glyphSymbolName`: one mode is one glyph across the app).
    var lineSymbol: String { mode.glyphSymbolName }
}
