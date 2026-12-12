import Domain
import Presentation
import Application
import SwiftUI

// ThemeWireframe: every board slot as a labelled box (S3.3). Not for JB's
// commute: it is the reference every theme is checked against (F4).

extension ThemeID {
    /// Wireframe's id, declared here, not in the Chassis (ADR-025). The raw value is the stored and `-theme` value.
    public static let wireframe = ThemeID("wireframe")
}

public enum ThemeWireframe {
    @MainActor public static let theme = Theme(
        id: .wireframe, tokens: WireframeTokens.tokens, skins: skins, maxDynamicType: .accessibility2, trip: tripSkins)

    @MainActor static var skins: BoardSkins {
        BoardSkins(
            boardHeader: { m, c in AnyView(Box(.boardHeader, c) {
                Field(.station, m.station.value, c).accessibilityAddTraits(.isHeader)
                ChassisTick { date in Field(.source, m.sourceLine(now: date)?.text() ?? "", c) } // the data's age (R43)
            }) },
            boardTabs: { m, c in AnyView(Box(.boardTabs, c) {
                // One line while every label fits its share, else one per line: no tab is ever cut (KL, P1-C-3).
                ChassisTabRow(spacing: 8, equalWidths: false) {
                    ForEach(m.tabs, id: \.self) { t in
                        Button { c.send(.selectTab(t)) } label: {
                            ChassisTabLabel(selected: t == m.selectedTab, selectedWeight: .bold, alignment: .leading) { Text(m.tabPhrase(t).text()).fontWeight($0) }
                                .multilineTextAlignment(.leading)
                        }
                        .accessibilityAddTraits(t == m.selectedTab ? .isSelected : [])
                        .a11yID(A11yID.boardTab(t.rawValue))
                    }
                }
            }) },
            boardFilters: { m, c in AnyView(Box(.boardFilters, c) {
                ChassisHorizontalScroll {
                    HStack {
                        ForEach(m.filters, id: \.self) { f in
                            Button { c.send(.setFilter(f)) } label: {
                                Text(m.filterText(f)).fontWeight(f == m.selectedFilter ? .bold : .regular)
                            }
                            .a11yID(A11yID.boardFilter(f.a11yKey))
                        }
                    }
                }
            }) },
            board: { m, c in AnyView(Box(.board, c) {
                if m.selectedTab == .platforms {
                    ForEach(m.platformGroups) { g in
                        Button { c.send(.openPlatform(g.platform.value)) } label: {
                            VStack(alignment: .leading) {
                                Field(.platform, g.heading.text(), c)
                                DirectionFields(d: g.direction, c: c)
                            }
                        }
                        .accessibilityLabel(g.spoken())
                        .chassisScrollAnchor("platform-\(g.id)")
                        .a11yID(A11yID.boardPlatform(g.platform.value))
                    }
                } else {
                    ForEach(m.rows) { r in
                        Row(r: r, c: c, source: m.sourceLine(now: Date()) ?? m.provider, expanded: m.expandedRowID == r.id)
                            .chassisScrollAnchor(r.anchorID)
                    }
                }
            }) },
            callingPoints: { m, c in AnyView(Box(.callingPoints, c) {
                let row = m.rows.first { $0.id == m.expandedRowID }
                ForEach(row?.callingPoints ?? []) { p in
                    Field(.callingPoints, p.name.value + " " + ((p.expected ?? p.scheduled).map { BoardFormat.clock($0.value) } ?? ""), c)
                }
            }) },
            boardMessages: { m, c in AnyView(Box(.boardMessages, c) {
                ForEach(Array(m.messages.enumerated()), id: \.offset) { _, msg in Field(.messages, msg.value, c) }
            }) },
            boardFooter: { m, c in AnyView(Box(.boardFooter, c) {
                HStack {
                    Text(SlotField.updated.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                    TickingText({ m.updated(now: $0)?.text() ?? "" }, spoken: { m.updated(now: $0)?.text(.spoken) ?? "" })
                }
                Button { c.send(.refresh) } label: { Field(.hint, (m.hint ?? Phrase(.actionRefresh)).text(), c) }
                    .accessibilityHint(Phrase(.actionRefresh).text(.spoken))
                    .a11yID(A11yID.boardRefresh)
            }) },
            states: { m, c in AnyView(Box(.states, c) {
                HStack {
                    TickingText({ m.stateLine(now: $0)?.text() ?? "" }, spoken: { m.stateLine(now: $0)?.text(.spoken) ?? "" })
                    if case .failed = m.content {
                        Button { c.send(.retry) } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel(Phrase(.actionRetry).text(.spoken))
                            .a11yID(A11yID.boardRetry)
                    }
                }
            }) },
            platformHero: { m, c in AnyView(Box(.platformHero, c) {
                Button { c.send(.closePlatform) } label: { Field(.station, m.station.value, c) }
                    .accessibilityLabel(Phrase(.actionBack).text(.spoken))
                    .a11yID(A11yID.boardPlatformBack)
                Field(.platformNumber, m.title.text(), c).accessibilityAddTraits(.isHeader)
                DirectionFields(d: m.direction, c: c)
                Field(.coaches, m.coaches?.text() ?? "", c)
                ForEach(m.rows) { r in
                    Field(.nextTrains, BoardFormat.clock(r.scheduled.value) + " " + r.destination.value + " " + (r.status?.text() ?? ""), c)
                    // No shared direction for the stop: each row's own.
                    if m.direction == nil { DirectionFields(d: r.direction, c: c) }
                }
                ForEach(m.first?.callingPoints ?? []) { p in
                    Field(.callingPoints, p.name.value + " " + ((p.expected ?? p.scheduled).map { BoardFormat.clock($0.value) } ?? ""), c)
                }
            }) },
            screenTitle: { m, c in AnyView(Box(.screenTitle, c) {
                Field(.title, m.title.text(), c).accessibilityAddTraits(.isHeader)
                Field(.subtitle, m.subtitle.text(), c)
            }) },
            search: { m, c in AnyView(Box(.search, c) {
                SearchField(model: m, ctx: c)
                if let s = m.searchState { Field(.state, s.text(), c) }
            }) },
            stationList: { m, c in AnyView(Box(.stationList, c) {
                ForEach(m.sections, id: \.section) { s in
                    if let t = s.section.title { Text(t.text()).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary) }
                    ForEach(s.rows) { r in
                        Button { c.send(.openBoard(stationID: r.id, name: r.name.value)) } label: {
                            VStack(alignment: .leading) {
                                Field(.station, r.name.value, c)
                                if let stop = r.stop { Field(.stop, stop.text(), c) }
                                DirectionFields(d: r.direction, c: c)
                                if let l = r.lines { Field(.lines, l.value, c) }
                                if let w = r.walk { Field(.walk, w.text(), c) }
                            }
                        }
                        .accessibilityLabel(r.accessibilityLabel)
                        .a11yID(A11yID.findResult(r.id))
                    }
                }
            }) })
    }
}

/// A labelled box: the slot's name above, a black outline around.
struct Box<Content: View>: View {
    let slot: SlotID
    let c: SlotContext
    @ViewBuilder let content: Content

    init(_ slot: SlotID, _ c: SlotContext, @ViewBuilder content: () -> Content) {
        self.slot = slot
        self.c = c
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(slot.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                .accessibilityHidden(true)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.s)
        .overlay(Rectangle().stroke(c.tokens.colors.separator, lineWidth: c.tokens.shape.stroke))
        .foregroundStyle(c.tokens.colors.textPrimary)
    }
}

/// "field: value", the field name in grey.
struct Field: View {
    let name: SlotField
    let value: String
    let c: SlotContext
    let italic: Bool
    let arrow: HeadingArrow?

    init(_ name: SlotField, _ value: String, _ c: SlotContext, italic: Bool = false, arrow: HeadingArrow? = nil) {
        self.name = name
        self.value = value
        self.c = c
        self.italic = italic
        self.arrow = arrow
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(name.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
                Text(value).italic(italic)
                arrow
            }
            .role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary)
        }
    }
}

/// A direction as two named fields: "sign" (regular) and "heading" (italic, with its arrow).
struct DirectionFields: View {
    let d: TripDirectionModel?
    let c: SlotContext

    var body: some View {
        if let sign = d?.sign { Field(.sign, sign.text(), c) }
        if let heading = d?.heading { Field(.heading, heading.text(), c, italic: true, arrow: HeadingArrow(d?.headingPoint)) }
    }
}

/// One named field of a board row: its words, or the ticking countdown.
struct RowField: Identifiable {
    enum Value { case text(String), countdown }
    let name: SlotField
    let value: Value
    /// The app's worked-out heading: italic, with the arrow of its compass point after it.
    var italic = false
    var arrow: HeadingArrow?
    /// The field's name, numbered when it repeats (vias), so a field that
    /// appears or goes between polls does not shift the others' identity.
    var id = ""
}

extension RowField {
    /// Every field of a row, in drawing order. The row view draws exactly
    /// this list, and the field-presence test (F4) checks it against what
    /// the model carries, so a field cannot be dropped unnoticed.
    static func all(_ r: BoardRowModel) -> [RowField] {
        func text(_ name: SlotField, _ s: String?) -> RowField? { s.map { RowField(name: name, value: .text($0)) } }
        let fields: [RowField?] = [
            text(.scheduled, BoardFormat.clock(r.scheduled.value)),
            text(.expected, r.expected.map { BoardFormat.clock($0.value) }),
            RowField(name: .countdown, value: .countdown),
            text(.destination, r.destination.value),
        ] + r.vias.map { text(.via, $0.value) } + [
            text(.origin, r.origin?.text()),
            // The sign word as printed (regular), then the worked-out heading (italic) with its arrow.
            text(.sign, r.direction?.sign?.text()),
            r.direction?.heading.map { RowField(name: .heading, value: .text($0.text()), italic: true, arrow: HeadingArrow(r.direction?.headingPoint)) },
            text(.platform, (r.platformChange ?? r.platformPhrase).text()),
            text(.status, r.status?.text() ?? ""),
            text(.reason, r.reason?.value),
            text(.uncertainty, r.uncertainty?.text()),
            text(.coaches, r.coaches?.text()),
            text(.terminus, r.terminus?.text()),
            text(.replacementBus, r.replacementBus?.text()),
            text(.position, r.currentLocation?.value),
            text(.line, r.line.value),
            text(.lineShort, r.lineShort?.value),
        ]
        var seen: [SlotField: Int] = [:]
        return fields.compactMap { f in
            guard var f else { return nil }
            f.id = "\(f.name.rawValue)#\(seen[f.name, default: 0])"
            seen[f.name, default: 0] += 1
            return f
        }
    }
}

/// One board row with every field named.
struct Row: View {
    let r: BoardRowModel
    let c: SlotContext
    let source: Phrase
    let expanded: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            rowButton
            // "Stops": the calling points, inline; a tap on the row itself follows the vehicle (R89).
            StopsControl(row: r, expanded: expanded, font: c.tokens.type.caption.font,
                         color: c.tokens.colors.textSecondary, send: c.send)
        }
    }

    private var rowButton: some View {
        Button { c.send(r.tapIntent) } label: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(RowField.all(r)) { f in
                    switch f.value {
                    case .text(let s): Field(f.name, s, c, italic: f.italic, arrow: f.arrow)
                    case .countdown:
                        HStack(spacing: Space.xs) {
                            Text(f.name.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                            TickingText({ r.isCancelled ? "" : r.countdown(now: $0).text() })
                        }
                    }
                }
            }
            .padding(.vertical, Space.xs)
            // L2-A: the whole row takes the tap, not only its drawn text.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spokenLabel(now: Date(), source: source, expanded: expanded))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { c.send(r.tapIntent) }
        .a11yID(A11yID.boardRow(r.id))
    }
}

/// The search field; the query belongs to the store, sent up as typed.
struct SearchField: View {
    let model: FindBoardModel
    let ctx: SlotContext

    var body: some View {
        ChassisSearchField(model: model, send: ctx.send)
            .padding(Space.xs)
            .frame(minHeight: 44)
            .overlay(Rectangle().stroke(ctx.tokens.colors.separator, lineWidth: ctx.tokens.shape.stroke))
    }
}
