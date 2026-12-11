import Presentation
import Application
import SwiftUI
import Domain

// Line's Station Board (brief 4.1; Change 265, K19): the station heads a list of departures, each with its time in a column
// (struck through when cancelled), destination and direction, status, operator, coaches and the delay or cancellation
// reason, and the platform or stop as a chip at the row's end. The rows are different services, so no rail joins them and
// no node marks them: a thin divider tells one from the next (JB's option B). Only the open row's calling points, one
// vehicle's own stops, keep a short rail of ticks. Tabs, filters, a state line, station messages and the footer keep the
// Chassis's visibility rules: a slot the Chassis did not build is not drawn. Controls send through the context's lock-gated `send`.

struct LineBoardView: View {
    let model: BoardModel
    let ctx: SlotContext
    /// The host's `board` slot: the departures list in the board style the rider chose.
    let styled: AnyView
    @Environment(\.chassisClock) private var clock
    @Environment(\.chassisAppearanceChoice) private var choice

    var body: some View {
        let plan = LineBoardPlan.make(model, now: clock.now())
        // The visibility rules every arrangement shares, from the model alone: a theme with no skin for an optional slot
        // (messages, calling points, filters) does not make Line drop it.
        let built = Set(BoardScreen.visibleSlots(model, now: clock.now()))
        VStack(alignment: .leading, spacing: Space.m) {
            LineBoardHeader(model: model, ctx: ctx)
            if built.contains(.boardTabs) { LineBoardTabs(model: model, ctx: ctx) }
            if built.contains(.boardFilters) { LineBoardFilters(model: model, ctx: ctx) }
            if built.contains(.states) { LineBoardState(model: model, ctx: ctx) }
            // A style draws departures; the Platforms tab is the template's in every style.
            if choice.boardStyle == .theme || model.selectedTab == .platforms {
                LineBoardStrip(model: model, plan: plan, ctx: ctx, showsCalls: built.contains(.callingPoints))
            } else {
                styled
            }
            if built.contains(.boardMessages) { LineBoardMessages(model: model, ctx: ctx) }
            LineBoardFooter(model: model, ctx: ctx)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: boardHeader

struct LineBoardHeader: View {
    let model: BoardModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        Button { ctx.send(.search) } label: {
            LineHeaderLayout {
                // The header's glyph (Change 133): by the modes the board holds, not one train for every station.
                LineModeChip(symbol: model.headerGlyph.symbolName, key: ChassisGlyphKey(model.headerGlyph), palette: palette)
            } text: {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(model.station.value).lineDisplay(palette).foregroundStyle(palette.ink).lineWraps()
                        .accessibilityAddTraits(.isHeader).lineField(.station, ctx)
                    // The data's age, ticking (R43): never the clock of the fetch.
                    ChassisTick { date in
                        if let source = model.sourceLine(now: date) {
                            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                                Image(systemName: "circle.fill").imageScale(.small).foregroundStyle(palette.live).accessibilityHidden(true)
                                Text(source.text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps()
                                    .accessibilityLabel(source.text(.spoken)).lineField(.source, ctx)
                            }
                        }
                    }
                }
            } accessory: {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.quiet).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Phrase(.boardSearchPrompt).text(.spoken))
        .reportsSlot(.boardHeader)
        .a11yID(A11yID.boardSearch)
    }
}

// MARK: boardTabs, boardFilters

struct LineBoardTabs: View {
    let model: BoardModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        // The tabs wrap onto a second line, never scroll sideways: at JB's text size "Platforms" ran off the edge of a
        // scrolling row with nothing to say it was there (KL, P1-C-3). A label is never held to one line either.
        LineFlow(spacing: Space.xs) {
            ForEach(model.tabs, id: \.self) { tab in
                let on = tab == model.selectedTab
                Button { ctx.send(.selectTab(tab)) } label: {
                    Text(model.tabPhrase(tab).text()).role(palette.tokens.type.body).fontWeight(.semibold)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Space.m).padding(.vertical, Space.xs + 2)
                        .frame(minHeight: 44)
                        .foregroundStyle(on ? palette.tokens.colors.textOnAccent : palette.ink)
                        .background(Capsule().fill(on ? palette.accent : palette.card))
                        .overlay(Capsule().stroke(on ? palette.accent : palette.separator, lineWidth: palette.tokens.shape.stroke))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.tabPhrase(tab).text(.spoken))
                .accessibilityAddTraits(on ? .isSelected : [])
                .a11yID(A11yID.boardTab(tab.rawValue))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineField(.tabs, ctx)
        .reportsSlot(.boardTabs)
    }
}

struct LineBoardFilters: View {
    let model: BoardModel
    let ctx: SlotContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = LinePalette(ctx)
        LineChips {
            ForEach(model.filters, id: \.self) { f in
                let on = f == model.selectedFilter
                Button { ctx.send(.setFilter(f)) } label: {
                    Text(model.filterText(f)).role(palette.tokens.type.body)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .padding(.horizontal, Space.m).padding(.vertical, Space.xs)
                        .frame(minHeight: 44)
                        .foregroundStyle(on ? palette.ground : palette.ink)
                        .background(Capsule().fill(on ? palette.ink : palette.card))
                        .overlay(Capsule().stroke(palette.separator, lineWidth: palette.tokens.shape.stroke))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.filterText(f, .spoken))
                .accessibilityAddTraits(on ? .isSelected : [])
                .a11yID(A11yID.boardFilter(f.a11yKey))
            }
        }
        .lineField(.filters, ctx)
        .reportsSlot(.boardFilters)
    }
}

// MARK: states

struct LineBoardState: View {
    let model: BoardModel
    let ctx: SlotContext

    private var icon: String {
        switch (model.content, model.freshness) {
        case (.loading, _): "hourglass"
        case (_, .offline): "wifi.slash"
        case (.failed, _): "exclamationmark.triangle"
        case (.empty, _): "moon.zzz"
        default: "clock.arrow.circlepath"
        }
    }

    var body: some View {
        let palette = LinePalette(ctx)
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: icon).foregroundStyle(palette.accent).accessibilityHidden(true)
            TickingText({ model.stateLine(now: $0)?.text() ?? "" }, spoken: { model.stateLine(now: $0)?.text(.spoken) ?? "" })
                .role(palette.tokens.type.body).fontWeight(.semibold).foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if case .failed = model.content {
                Button { ctx.send(.retry) } label: {
                    Image(systemName: "arrow.clockwise").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.accent)
                .accessibilityLabel(Phrase(.actionRetry).text(.spoken))
                .a11yID(A11yID.boardRetry)
            }
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
        .lineField(.state, ctx)
        .reportsSlot(.states)
    }
}

// MARK: board: the strip

/// One thing on the board's rail, in order: the station, a departure, one of the open departure's calling points, or
/// (Platforms tab) one platform.
enum LineBoardPiece: Identifiable {
    case station
    case departure(LineBoardPlan.Row)
    case call(rowKey: String, index: Int, point: CallingPointModel)
    case platform(PlatformGroupModel, index: Int)

    /// What a refresh holds the rider's place by (Change 263): the row's own stable key, never its position or the moving time in
    /// its id. Calling points have none (the row above them is the place); nil draws no anchor.
    var anchorID: String? {
        switch self {
        case .station: "station"
        case .departure(let r): "row-\(r.row.anchorID)"
        case .call: nil
        case .platform(let g, _): "platform-\(g.id)"
        }
    }

    var isCall: Bool {
        if case .call = self { true } else { false }
    }

    var id: String {
        switch self {
        case .station: "station"
        case .departure(let r): "row-\(r.id)"
        case .call(let key, let j, let p): "call-\(key)-\(j)-\(p.id)"
        case .platform(let g, let i): "platform-\(i)-\(g.id)"
        }
    }
}

struct LineBoardStrip: View {
    let model: BoardModel
    let plan: LineBoardPlan
    let ctx: SlotContext
    let showsCalls: Bool

    /// Everything on the rail, in order (testable: ids are unique, and a repeated row id opens one row only).
    static func pieces(model: BoardModel, plan: LineBoardPlan, showsCalls: Bool) -> [LineBoardPiece] {
        var out: [LineBoardPiece] = [.station]
        if model.selectedTab == .platforms {
            out += model.platformGroups.enumerated().map { LineBoardPiece.platform($1, index: $0) }
        } else {
            // One departure opens, even when its id is repeated (position + id keys the rows; the id says which).
            var opened = false
            for r in plan.rows {
                out.append(.departure(r))
                if showsCalls, !opened, r.row.id == model.expandedRowID {
                    opened = true
                    out += r.row.callingPoints.enumerated().map { LineBoardPiece.call(rowKey: r.id, index: $0, point: $1) }
                }
            }
        }
        return out
    }

    var body: some View {
        let palette = LinePalette(ctx)
        let pieces = Self.pieces(model: model, plan: plan, showsCalls: showsCalls)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(pieces.enumerated()), id: \.element.id) { index, piece in
                // A calling point hangs off the departure above it and joins the ticks around it (one vehicle's route); every
                // other piece stands alone, divided from the next by a thin rule.
                let previousIsCall = index > 0 && pieces[index - 1].isCall
                let nextIsCall = index < pieces.count - 1 && pieces[index + 1].isCall
                let isLast = index == pieces.count - 1
                let divider = !isLast && !nextIsCall
                Group {
                    switch piece {
                    case .station:
                        LineStationNode(model: model, ctx: ctx, divider: divider)
                    case .departure(let r):
                        LineDepartureRow(model: model, row: r, ctx: ctx.marked(r.row.routeMark), divider: divider)
                    case .call(_, _, let p):
                        LineCallingTick(point: p, ctx: ctx, above: previousIsCall ? .ahead : .none, below: nextIsCall ? .ahead : .none,
                                        divider: divider)
                    case .platform(let g, _):
                        LinePlatformGroupRow(group: g, ctx: ctx, divider: divider)
                    }
                }
                // Change 263: a refresh keeps the rider's place on the list (the piece's id is stable across polls).
                .chassisScrollAnchor(piece.anchorID)
            }
        }
        .foregroundStyle(palette.ink)
        .reportsSlot(.board)
    }
}

/// The station at the head of the board: its name and where the board comes from. No "now" node (Change 265).
struct LineStationNode: View {
    let model: BoardModel
    let ctx: SlotContext
    let divider: Bool

    var body: some View {
        let palette = LinePalette(ctx)
        LineListRow(palette: palette, divider: divider) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(model.station.value).role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                Text(model.provider.text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                    .lineField(.source, ctx)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.station.value)
    }
}

struct LineDepartureRow: View {
    let model: BoardModel
    let row: LineBoardPlan.Row
    let ctx: SlotContext
    let divider: Bool
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let palette = LinePalette(ctx)
        let r = row.row
        let timeColor: Color = r.isCancelled ? palette.quiet : (row.isFirstLive ? palette.accentText : palette.ink)
        VStack(alignment: .leading, spacing: 0) {
            Button { ctx.send(r.tapIntent) } label: {
                LineListRow(palette: palette, divider: false, time: {
                    LineRailTime(text: row.timeText, label: nil, palette: palette, color: timeColor, struck: r.isCancelled,
                                 field: .scheduled, ctx: ctx)
                }, content: {
                    LineDepartureBody(model: model, row: r, isFirst: row.isFirstLive, ctx: ctx)
                })
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(r.spokenLabel(now: clock.now(), source: model.sourceLine(now: clock.now()) ?? model.provider, expanded: model.expandedRowID == r.id))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(model.hint?.text(.spoken) ?? "")
            .accessibilityAction { ctx.send(r.tapIntent) }
            .a11yID(A11yID.boardRow(r.id))
            // "Stops": the calling points, inline (R89). A sibling of the row's button, not inside it; `LineDepartureBody`
            // leaves the room for it.
            .overlay(alignment: .bottomTrailing) {
                StopsControl(row: r, expanded: model.expandedRowID == r.id, font: palette.tokens.type.caption.font,
                             color: palette.accentText, send: ctx.send)
            }
            if divider { LineDivider(palette: palette) }
        }
    }
}

/// A departure's content: destination and direction, the platform chip, the status, then the quieter details.
struct LineDepartureBody: View {
    let model: BoardModel
    let row: BoardRowModel
    let isFirst: Bool
    let ctx: SlotContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = LinePalette(ctx)
        let r = row
        VStack(alignment: .leading, spacing: Space.xxs) {
            let destination = VStack(alignment: .leading, spacing: Space.xxs) {
                WholeWordText(r.destination.value) { $0.role(palette.tokens.type.title).foregroundStyle(r.isCancelled ? palette.quiet : palette.ink) }
                    .lineWraps().lineField(.destination, ctx)
                if let d = r.direction { LineDirection(direction: d, ctx: ctx).role(palette.tokens.type.body).foregroundStyle(palette.quiet) }
            }
            if typeSize.isAccessibilitySize {
                // Accessibility sizes: the platform or stop wraps below the destination instead of taking a column beside it.
                VStack(alignment: .leading, spacing: Space.xs) {
                    destination
                    LinePointChip(row: r, ctx: ctx)
                }
            } else {
                HStack(alignment: .top, spacing: Space.s) {
                    destination
                    Spacer(minLength: Space.xs)
                    LinePointChip(row: r, ctx: ctx)
                }
            }
            LineStatus(row: r, isFirst: isFirst, ctx: ctx)
            VStack(alignment: .leading, spacing: Space.xxs) {
                LineOperatorLine(operatorName: r.line.value, coaches: LineTripPlan.clean(r.coaches?.text()), ctx: ctx, badge: r.lineBadgeKey)
                    .lineWraps()
                if let c = LineTripPlan.clean(r.platformChange?.text()) { Text(c).foregroundStyle(palette.accentText).fontWeight(.semibold).lineField(.platform, ctx) }
                if let v = LineTripPlan.clean(r.vias.first?.value) { Text(v).lineField(.via, ctx) }
                if let o = LineTripPlan.clean(r.origin?.text()) { Text(o).lineField(.origin, ctx) }
                if let t = LineTripPlan.clean(r.terminus?.text()) { Text(t).lineField(.terminus, ctx) }
                if let b = LineTripPlan.clean(r.replacementBus?.text()) { Text(b).lineField(.replacementBus, ctx) }
                if let u = LineTripPlan.clean(r.uncertainty?.text()) { Text(u).foregroundStyle(palette.warningText).lineField(.uncertainty, ctx) }
                if let reason = LineTripPlan.clean(r.reason?.value) {
                    Text(reason).foregroundStyle(r.isCancelled ? palette.danger : palette.warningText).lineField(.reason, ctx)
                }
                if let l = LineTripPlan.clean(r.currentLocation?.value) { Text(l).lineField(.position, ctx) }
            }
            .role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps()
            // Room for the row's "Stops" control, drawn over it by `LineDepartureRow` (same size, invisible here).
            StopsControl(row: r, expanded: false, font: palette.tokens.type.caption.font, color: palette.accentText, send: { _ in })
                .hidden().accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The operator and the coaches note of a departure (K22). On one line when both fit as they are, "Southeastern · 8 coaches";
/// otherwise the coaches note goes under the operator (no separator: it would hang at a line's start), and the operator is
/// drawn whole (it shrinks as a whole before a word breaks, Change 261), never "Southeast-/ern".
struct LineOperatorLine: View {
    let operatorName: String
    let coaches: String?
    let ctx: SlotContext
    /// The row's line or route (nil for an operator): named on a plate in its official colour (P1-C-8). The Chassis decides which.
    var badge: ChassisGlyphKey? = nil
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    /// The plate style: official colour as a fill, or a white plate framed in it, or none (an operator, the Theme setting, High Contrast).
    private func plate(_ palette: LinePalette) -> OfficialBadgeStyle {
        guard let badge, !palette.isSolid else { return .plain }
        let official = ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, key: badge)
        return OfficialBadgeStyle.resolve(official: official, ground: palette.ground, solid: palette.isSolid, words: true)
    }

    private func ink(_ style: OfficialBadgeStyle, _ palette: LinePalette) -> Color {
        switch style {
        case .plain: palette.quiet
        case let .filled(_, ink): ink
        case .framed: Color.black
        }
    }

    @ViewBuilder private func plated<V: View>(_ name: V, _ style: OfficialBadgeStyle, _ palette: LinePalette) -> some View {
        let radius = palette.tokens.shape.radiusS
        switch style {
        case .plain:
            name
        case let .filled(fill, _):
            name.padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                .background(RoundedRectangle(cornerRadius: radius).fill(fill))
        case let .framed(line):
            name.padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                .background(RoundedRectangle(cornerRadius: radius).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(line, lineWidth: 2))
        }
    }

    var body: some View {
        let palette = LinePalette(ctx)
        let style = plate(palette)
        let nameInk = ink(style, palette)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                plated(Text(operatorName).lineLimit(1).fixedSize().foregroundStyle(nameInk), style, palette).lineField(.line, ctx)
                if let coaches { Text(Phrase(.lineSeparator).text() + coaches).lineLimit(1).fixedSize().lineField(.coaches, ctx) }
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                plated(WholeWordText(operatorName) { $0.role(palette.tokens.type.body).foregroundStyle(nameInk) }, style, palette).lineField(.line, ctx)
                if let coaches { Text(coaches).lineWraps().lineField(.coaches, ctx) }
            }
        }
        .role(palette.tokens.type.body).foregroundStyle(palette.quiet)
    }
}

/// On time, Exp 08:58, Delayed, Cancelled; or a bus's countdown (TfL gives no status).
struct LineStatus: View {
    let row: BoardRowModel
    let isFirst: Bool
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        let tone: Color = row.isCancelled ? palette.danger
            : (row.isDelayed ? palette.warningText : (row.status?.key == .boardOnTime ? palette.liveText : (isFirst ? palette.accentText : palette.ink)))
        Group {
            if row.isCancelled {
                Text(Phrase(.boardCancelled).text())
            } else if let s = row.status {
                Text(s.text())
            } else {
                TickingText({ row.countdown(now: $0).text() })
            }
        }
        .role(palette.tokens.type.body).fontWeight(.semibold).foregroundStyle(tone).lineWraps()
        .lineField(.status, ctx)
    }
}

/// The platform or stop at the end of the row: an outlined square; filled when it changed.
struct LinePointChip: View {
    let row: BoardRowModel
    let ctx: SlotContext
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 32
    private var side: CGFloat { LineMetrics.chip(scaledSide) }

    var body: some View {
        let palette = LinePalette(ctx)
        let changed = row.platformChange != nil
        Text(row.platform?.value ?? row.platformPhrase.text(.short))
            .role(palette.tokens.type.numerals).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(changed ? palette.tokens.colors.textOnAccent : palette.ink)
            .frame(minWidth: side, minHeight: side)
            .padding(.horizontal, Space.xxs)
            .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusS).fill(changed ? palette.accent : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusS)
                .stroke(changed ? palette.accent : palette.rail, lineWidth: palette.tokens.shape.stroke * 1.5))
            .accessibilityHidden(true)
            .lineField(.platform, ctx)
    }
}

/// One of the open departure's calling points, a tick on the rail.
struct LineCallingTick: View {
    let point: CallingPointModel
    let ctx: SlotContext
    let above: LineSegment
    let below: LineSegment
    let divider: Bool

    var body: some View {
        let palette = LinePalette(ctx)
        let at = (point.expected ?? point.scheduled)?.value
        VStack(alignment: .leading, spacing: 0) {
            LineRailRow(node: .tick, above: above, below: below, palette: palette, time: {
                LineRailTime(text: at.map(BoardFormat.clock) ?? Phrase(.lineNoTime).text(), label: nil, palette: palette, color: palette.quiet,
                             struck: point.cancelled, field: .time, ctx: ctx)
            }, content: {
                Text(point.name.value).role(palette.tokens.type.body).foregroundStyle(palette.quiet).strikethrough(point.cancelled).lineWraps()
                    .lineField(.callingPoint, ctx)
            })
            .reportsSlot(.callingPoints)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(point.name.value + (at.map { LineGlue.spoken + BoardFormat.clock($0) } ?? ""))
            // The last tick has no rail below it (so no row padding): the rule under it gets its own room.
            .padding(.bottom, divider ? Space.s : 0)
            if divider { LineDivider(palette: palette) }
        }
    }
}

/// The Platforms tab: one platform or stop per node; tapping opens its indicator.
struct LinePlatformGroupRow: View {
    let group: PlatformGroupModel
    let ctx: SlotContext
    let divider: Bool

    var body: some View {
        let palette = LinePalette(ctx)
        Button { ctx.send(.openPlatform(group.platform.value)) } label: {
            LineListRow(palette: palette, divider: divider, time: {
                Text(group.platform.value).role(palette.tokens.type.numerals).monospacedDigit().foregroundStyle(palette.ink)
                    .lineLimit(1).minimumScaleFactor(0.6).lineField(.platformNumber, ctx)
            }, content: {
                HStack(alignment: .top, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(group.heading.text()).role(palette.tokens.type.body).fontWeight(.semibold).foregroundStyle(palette.ink)
                            .lineWraps().multilineTextAlignment(.leading).lineField(.nextTrains, ctx)
                        if let d = group.direction {
                            LineDirection(direction: d, ctx: ctx).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                        }
                    }
                    Spacer(minLength: Space.xs)
                    Image(systemName: "chevron.right").foregroundStyle(palette.quiet).accessibilityHidden(true)
                }
            })
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.spoken())
        .accessibilityAddTraits(.isButton)
        .a11yID(A11yID.boardPlatform(group.platform.value))
    }
}

// MARK: boardMessages, boardFooter

struct LineBoardMessages: View {
    let model: BoardModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(Array(model.messages.enumerated()), id: \.offset) { _, message in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.accent).accessibilityHidden(true)
                    Text(message.value).role(palette.tokens.type.body).foregroundStyle(palette.ink).lineWraps()
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
        .lineField(.messages, ctx)
        .reportsSlot(.boardMessages)
    }
}

struct LineBoardFooter: View {
    let model: BoardModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        LineFooterLayout {
            if let hint = model.hint {
                Text(hint.text()).accessibilityLabel(hint.text(.spoken)).lineWraps().lineField(.hint, ctx)
            }
        } refresh: {
            Button { ctx.send(.refresh) } label: {
                HStack(spacing: Space.xxs) {
                    Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                    TickingText({ model.updated(now: $0)?.text(.short) ?? "" }, spoken: { model.updated(now: $0)?.text(.spoken) ?? "" })
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Phrase(.actionRefresh).text(.spoken))
            .lineField(.updated, ctx)
            .a11yID(A11yID.boardRefresh)
        }
        .role(palette.tokens.type.caption)
        .foregroundStyle(palette.quiet)
        .reportsSlot(.boardFooter)
    }
}
