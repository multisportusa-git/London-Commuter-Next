import Application
import Domain
import SwiftUI

// Change 237: the Commute tab in the active template and theme (Labs `newCommute`). The Chassis builds each part from
// the screen model in the theme's tokens (colours, type roles, shapes) and arranges them in order, or hands them to the
// template's commute renderer (`Template.commute`), which arranges them. No theme draws its own Commute skins yet, so
// every built template x theme draws this screen with no per-theme code (ADR-023, ADR-032). Like every host: the accessible
// layout above the effective text-size limit, the lock gate (only scrolling and the lock respond), ticking from the Chassis
// clock, and the solid pair under High Contrast / Reduce Transparency.

/// The Commute screen's parts as the Chassis built them. A template renderer places them; nil parts are hidden.
public struct CommuteSlotViews {
    /// Which trip and why, with the flip or end control (nil in setup).
    public let header: AnyView?
    /// The board's and the plan's honesty lines (nil while both are live).
    public let states: AnyView?
    /// The Leave-by hero (or the setup prompt).
    public let hero: AnyView
    /// The route followed (nil while none is shown).
    public let card: AnyView?
    /// The next departures (nil when there are none to list).
    public let departures: AnyView?
    /// Line notes and "Going somewhere else?".
    public let footer: AnyView?

    /// The parts present, in the default order (Theme Lab, tests).
    public var parts: [String] {
        var p: [String] = []
        if header != nil { p.append("header") }
        if states != nil { p.append("states") }
        p.append("hero")
        if card != nil { p.append("card") }
        if departures != nil { p.append("departures") }
        if footer != nil { p.append("footer") }
        return p
    }
}

public struct CommuteScreenView: View {
    let model: CommuteScreenModel
    let send: (Intent) -> Void
    let refresh: @Sendable () async -> Void
    @Environment(\.theme) private var theme
    @Environment(\.template) private var template
    @Environment(\.solidContrast) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisAppearanceChoice) private var appearance
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.chassisLineColour) private var lineColour
    @Environment(\.chassisGlyphColours) private var glyphColours
    @Environment(\.appLock) private var lock

    public init(model: CommuteScreenModel, send: @escaping (Intent) -> Void, refresh: @escaping @Sendable () async -> Void) {
        self.model = model
        self.send = send
        self.refresh = refresh
    }

    public var body: some View {
        // A chosen theme always draws in its own tokens (Change 248); above the text-size limit only the arrangement
        // changes (the template's renderer gives way to the one-column order). No theme: the Chassis tokens.
        let arranged = theme.flatMap { t in template.map { typeSize <= $0.textLimit($0.commute, theme: t) } } ?? false
        let tokens = theme?.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, typeSize: typeSize, appearance: appearance)
            ?? ChassisDefaults.tokens.resolved(solid, reduceMotion: reduceMotion)
        let ctx = ChassisLockGate.context(tokens: tokens, send: send, lock: lock)
        let parts = CommuteParts(model: model, ctx: ctx, solid: solid != nil, lineColour: lineColour, glyphColours: glyphColours)
        let slots = parts.slotViews()
        VStack(spacing: 0) {
            // G4 7B (JB 21 Oct 00:1x: "LOCK IS ON PLATFORM AND COMMUTE SCREENS"): the lock control, pinned above whatever the
            // template arranges, as on the Board (every template and theme; the theme's control tint).
            ChassisLockBar(.commute, tint: tokens.controlTint, send: ctx.send)
            ChassisScroll(isStatic: staticLayout) {
                Group {
                    if arranged, let screen = template?.commute.screen {
                        screen(model, ctx, slots)
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            if let v = slots.header { v }
                            if let v = slots.states { v }
                            slots.hero
                            if let v = slots.card { v }
                            if let v = slots.departures { v }
                            if let v = slots.footer { v }
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.vertical, Space.s)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .chassisLockGated(lock)
            }
            .refreshable { await ChassisLockGate.refresh(refresh, lock: lock)() }
        }
        .foregroundStyle(tokens.colors.textPrimary)
        .background(ChassisGround(ground: arranged ? template?.commute.ground : nil, ctx: ctx, solid: solid).ignoresSafeArea())
        .chassisA11yOverride()
    }
}

/// The parts, built from the model in the tokens. Words come from the model (CommuterCopy); nothing here writes any.
@MainActor
struct CommuteParts {
    let model: CommuteScreenModel
    let ctx: SlotContext
    let solid: Bool
    let lineColour: ChassisLineColour?
    var glyphColours: GlyphColourMode = .standard

    private var colors: ThemeColors { ctx.tokens.colors }
    private var type: ThemeTypography { ctx.tokens.type }
    private var shape: ThemeShape { ctx.tokens.shape }

    func slotViews() -> CommuteSlotViews {
        if case .setup = model.phase {
            return CommuteSlotViews(header: nil, states: nil, hero: AnyView(setup), card: nil, departures: nil, footer: nil)
        }
        return CommuteSlotViews(
            header: model.header.map { AnyView(header($0)) },
            states: AnyView(states),
            hero: AnyView(hero),
            card: model.card.map { AnyView(card($0)) },
            departures: model.departures.isEmpty ? nil : AnyView(departures),
            footer: (model.notices.isEmpty && model.notes.isEmpty && model.elsewhere == nil) ? nil : AnyView(footer))
    }

    // MARK: Pieces

    private func styled(_ text: String, _ role: TypeRole) -> some View {
        Text(text).font(role.font).textCase(role.uppercase ? .uppercase : nil)
            .fixedSize(horizontal: false, vertical: true).minimumScaleFactor(role.minimumScale ?? 0.8)
    }

    private func plate<V: View>(_ content: V) -> some View {
        content
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: shape.radiusM).fill(colors.surface))
            .overlay(RoundedRectangle(cornerRadius: shape.radiusM).stroke(colors.separator, lineWidth: max(shape.stroke, 1)))
    }

    private func button(_ label: String, spoken: String? = nil, id: String, _ intent: CommuteIntent) -> some View {
        let send = ctx.send
        return Button { send(.commute(intent)) } label: {
            Text(label).font(type.body.font.bold()).foregroundStyle(colors.accentText)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken ?? label)
        .a11yID(id)
    }

    /// A line badge: a white plate framed in the line's official colour with black words (JB, 17 Oct: official colours
    /// in every theme, readable on any ground); the theme's own ink and rule with no official colour, or under High Contrast.
    /// The words of a badge with no official colour: they sit on `surfaceRaised`, which is a dark plate in some themes (Wayfinder's
    /// Night Plate) under light-ground `textPrimary`, so take whichever of the theme's two word colours reads better on it.
    static func plainBadgeInk(_ colors: ThemeColors) -> Color {
        // The theme's own two word roles first (they keep the look); under a Palette accent both can fail on the plate (Monochrome:
        // black on Night Plate), so white and black are the last resort and one of them always reaches 4.5:1.
        let plate = colors.surfaceRaised
        func best(_ c: [Color]) -> Color { c.max { WCAGContrast.ratio($0, plate) < WCAGContrast.ratio($1, plate) }! }
        let own = best([colors.textPrimary, colors.textOnAccent])
        return WCAGContrast.ratio(own, plate) >= 4.5 ? own : best([.white, .black])
    }

    private func badge(_ text: String, mode: WireMode, lineID: String?) -> some View {
        let official = solid ? nil : ChassisOfficial.colour(env: lineColour, glyphs: glyphColours, mode: mode, lineID: lineID, lineName: text)
        return Text(text).font(type.caption.font.bold()).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(official == nil ? Self.plainBadgeInk(colors) : Color.black)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
            .background(RoundedRectangle(cornerRadius: shape.radiusS).fill(official == nil ? colors.surfaceRaised : Color.white))
            .overlay(RoundedRectangle(cornerRadius: shape.radiusS).stroke(official ?? colors.separator, lineWidth: 2))
    }

    // MARK: Setup

    private var setup: some View {
        plate(VStack(alignment: .leading, spacing: Space.s) {
            styled(Phrase(.stateEmptyPlaces).text(), type.title).accessibilityAddTraits(.isHeader)
            if model.actions.contains(.editPlaces) {
                button(Phrase(.commuteEditPlaces).text(), spoken: Phrase(.commuteEditPlaces).text(.spoken), id: A11yID.commuteEditPlaces, .editPlaces)
            }
        })
    }

    // MARK: Header

    private func header(_ h: CommuteScreenModel.Header) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                styled(h.chip, type.caption).foregroundStyle(colors.accentText)
                Spacer(minLength: Space.s)
                if model.actions.contains(h.endIntent == .flip ? .flip : .endTrip) {
                    button(h.endLabel, spoken: h.endSpoken, id: h.endIntent == .flip ? A11yID.commuteFlip : A11yID.commuteEndTrip, h.endIntent)
                }
            }
            styled(h.title, type.title).accessibilityAddTraits(.isHeader)
            styled(h.reason, type.caption).foregroundStyle(colors.textSecondary)
        }
    }

    // MARK: States

    private var states: some View {
        let model = model
        let secondary = colors.textSecondary
        let warning = colors.warningText
        let caption = type.caption
        return ChassisTick { now in
            let board = model.stateLine(now: now)
            let plan = model.planLine(now: now)
            if board != nil || plan != nil {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    if let board { Text(board.text()).font(caption.font).foregroundStyle(warning).accessibilityLabel(board.text(.spoken)) }
                    if let plan { Text(plan.text()).font(caption.font).foregroundStyle(secondary).accessibilityLabel(plan.text(.spoken)) }
                }
            }
        }
    }

    // MARK: Hero

    @ViewBuilder private var hero: some View {
        switch model.hero {
        case .none:
            EmptyView()
        case .leave(let l):
            leave(l)
        case .note(let n):
            plate(VStack(alignment: .leading, spacing: Space.xs) {
                styled(n.label, type.caption).foregroundStyle(colors.textSecondary)
                if !n.big.isEmpty {
                    styled(n.big, type.display).foregroundStyle(n.actionable ? colors.accentText : colors.textSecondary)
                }
                if !n.detail.isEmpty { styled(n.detail, type.body) }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(n.spoken))
        case .cannotPlan(let title, let detail, let spoken):
            plate(VStack(alignment: .leading, spacing: Space.xs) {
                styled(title, type.title).foregroundStyle(colors.warningText)
                if !detail.isEmpty { styled(detail, type.body).foregroundStyle(colors.textSecondary) }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(spoken))
        }
    }

    private func leave(_ l: CommuteScreenModel.Leave) -> some View {
        let canTrack = model.departures.first { $0.id == l.rowID }?.canTrack ?? false
        return plate(VStack(alignment: .leading, spacing: Space.xs) {
            styled(l.label.text(), type.caption).foregroundStyle(colors.textSecondary)
            if let time = l.time {
                styled(BoardFormat.clock(time), type.display)
                    .foregroundStyle(l.isLive ? colors.accentText : colors.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                badge(l.line, mode: l.mode, lineID: nil)
                styled(l.destination, type.body)
            }
            if let d = l.direction, !d.isEmpty { TripDirectionText(d).font(type.caption.font) }
            styled(l.leaveWords, type.body)
            if let arrive = l.arriveWords { styled(arrive, type.body).foregroundStyle(colors.textSecondary) }
            if canTrack {
                button(Phrase(.commuteTrack).text(), spoken: Phrase(.commuteTrack).text(.spoken), id: A11yID.commuteTrack, .track(rowID: l.rowID))
            }
        })
    }

    // MARK: Card

    private func card(_ c: CommuteScreenModel.Card) -> some View {
        plate(VStack(alignment: .leading, spacing: Space.s) {
            styled(c.source, type.caption).foregroundStyle(colors.textSecondary)
            ChassisFlowRow(spacing: Space.xs) {
                ForEach(c.legs) { leg in
                    if leg.isWalk {
                        Image(systemName: "figure.walk")
                            .font(type.caption.font)
                            .foregroundStyle(colors.textSecondary)
                            .accessibilityLabel(leg.label)
                    } else {
                        badge(leg.label, mode: leg.mode, lineID: leg.lineID)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                styled(c.summary, type.body)
                Spacer(minLength: Space.s)
                if let fare = c.fare { Text(fare).font(type.body.font.bold()) }
            }
            if let detail = c.fareDetail { styled(detail, type.caption).foregroundStyle(colors.textSecondary) }
            if model.actions.contains(.chooseJourney) {
                button(Phrase(.commuteChooseJourney).text(), spoken: Phrase(.commuteChooseJourney).text(.spoken), id: A11yID.commuteChooseJourney, .chooseJourney)
            }
        })
    }

    // MARK: Departures

    private var departures: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            styled(Phrase(.commuteDeparturesTitle).text(), type.caption).foregroundStyle(colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if model.unmatchedBoard {
                styled(Phrase(.commuteDeparturesAll).text(), type.caption).foregroundStyle(colors.textSecondary)
                    .accessibilityLabel(Phrase(.commuteDeparturesAll).text(.spoken))
            }
            ForEach(model.departures) { row in
                departure(row)
                Rectangle().fill(colors.separator).frame(height: 1).accessibilityHidden(true)
            }
        }
    }

    private func departure(_ row: CommuteScreenModel.Row) -> some View {
        let send = ctx.send
        let label = Self.rowContent(row, parts: self)
        return Group {
            if row.canTrack {
                Button { send(.commute(.track(rowID: row.id))) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityHint(Phrase(.commuteTrack).text(.spoken))
                    .a11yID(A11yID.commuteDeparture(row.id))
            } else {
                label
            }
        }
    }

    private static func rowContent(_ row: CommuteScreenModel.Row, parts: CommuteParts) -> some View {
        let colors = parts.colors, type = parts.type
        return ChassisTick { now in
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                parts.badge(row.line, mode: row.mode, lineID: row.lineID)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    WholeWordText(row.destination) { $0.font(type.body.font) }.fixedSize(horizontal: false, vertical: true)
                    if let d = row.direction, !d.isEmpty { TripDirectionText(d).font(type.caption.font).foregroundStyle(colors.textSecondary) }
                    HStack(spacing: Space.s) {
                        if let p = row.point { Text(p.text()).font(type.caption.font).foregroundStyle(colors.textSecondary) }
                        if let r = row.reach {
                            Text(r.text()).font(type.caption.font.bold())
                                .foregroundStyle(row.isCatchable ? colors.liveText : colors.textSecondary)
                        }
                    }
                }
                Spacer(minLength: Space.s)
                Text(CommuteScreenModel.countdown(row, now: now).text()).font(type.numerals.font)
                    .foregroundStyle(row.isHero ? colors.accentText : colors.textPrimary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CommuteScreenModel.spoken(row, now: now))
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !model.notices.isEmpty {
                ServiceNoticeSlot(model.notices, tokens: ctx.tokens)
            }
            ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                styled(note, type.caption).foregroundStyle(colors.warningText)
            }
            if let elsewhere = model.elsewhere {
                button(elsewhere, id: A11yID.commuteGoElsewhere, .goElsewhere)
            }
        }
    }
}

/// Lays its children in rows, wrapping at the width (leg chips).
struct ChassisFlowRow: Layout {
    var spacing: CGFloat

    // W3: sizing and placing share one wrapping rule (FlowLayoutMath), so a row sized as one line is never drawn as two.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        FlowLayoutMath.arrange(sizes: subviews.map { $0.sizeThatFits(.unspecified) }, spacing: spacing, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let arranged = FlowLayoutMath.arrange(sizes: sizes, spacing: spacing, width: bounds.width)
        for (view, (origin, size)) in zip(subviews, zip(arranged.origins, sizes)) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
        }
    }
}
