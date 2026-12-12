import Application
import Presentation
import SwiftUI
import Domain

// The board styles (Settings › Boards › Board style; v4's Split-flap, Minimal and Widget boards): other drawings of the
// DEPARTURES list alone, for both templates. Each is a row's drawing inside the shared `SkinRows` / `SkinRowShell` /
// `SkinRowDetail`, so every row keeps its tap, spoken label, "Stops" control and calling points, and reads the theme's
// tokens only: v4's layouts, no v4 colour.

/// The `board` slot's departures: the theme's own panel, or the style the rider chose.
struct SkinDepartures: View {
    let m: BoardModel
    let c: SlotContext
    let variants: SkinVariants
    @Environment(\.chassisAppearanceChoice) private var choice

    var body: some View {
        switch choice.boardStyle {
        case .theme:
            SkinBoardPanel(m: m, c: c, variants: variants)
        case .splitFlap:
            SkinBoardPanel(m: m, c: c.lettered(flaps: choice.font == nil), variants: variants.withFlaps(choice.font == nil))
        case _ where m.rows.isEmpty:
            // The state line above says why; one clear point, so the slot still draws.
            Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
        case .minimal:
            SkinMinimalRows(rows: m.rows, m: m, c: c.onPaper(ground: c.tokens.colors.background), timeStyle: .title)
        case .widget:
            SkinWidgetBoard(m: m, c: c)
        }
    }
}

// MARK: Split-flap: the departures sign, its times and platforms on flaps

extension SkinVariants {
    /// The sign with a rule between rows; on flaps while the theme's own font is drawn.
    fileprivate func withFlaps(_ on: Bool) -> SkinVariants {
        var v = self
        v.flaps = on
        v.ruled = true
        return v
    }
}

extension SlotContext {
    /// The sign's lettering: a size up, in capitals; a flap holds one letter, so the theme's own font is drawn monospaced, and a
    /// font the rider chose stays theirs (no flaps).
    fileprivate func lettered(flaps: Bool) -> SlotContext {
        var t = tokens
        if flaps { t.type.board = TypeRole(.monospaced, .bold, .subheadline) }
        t.type.board.style = .subheadline
        t.type.board.uppercase = true
        return SlotContext(tokens: t, send: send)
    }
}

/// Short words one flap to a letter, its seam behind the letter. A letter that changes turns over (never under Reduce Motion).
struct SkinFlaps: View {
    /// A clock's worth of flaps (the face is monospaced, so every time is this wide): what the TIME heading keeps room for.
    static let clock = "00:00"
    let text: String
    let c: SlotContext
    let ink: Color

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, letter in
                if letter == ":" {
                    Text(":")
                } else {
                    ZStack { Text(String(letter)).id(letter).transition(.asymmetric(insertion: .modifier(active: SkinFlapTurn(angle: -90), identity: SkinFlapTurn(angle: 0)), removal: .identity)) }
                        .padding(.horizontal, 2).padding(.vertical, 3)
                        .background { flap }
                }
            }
        }
        .lineLimit(1).fixedSize()
        .foregroundStyle(ink)
        .chassisAnimation(.easeOut(duration: c.tokens.motion.normal), value: text)
    }

    /// An edge and a seam, never a fill: the letter stays on the board's own ground, where every ink of the board reads.
    private var flap: some View {
        let edge = c.tokens.colors.boardText.opacity(c.tokens.dim(0.35))
        return ZStack {
            if !c.isSolid { Rectangle().fill(edge).frame(height: 0.5) }
            RoundedRectangle(cornerRadius: 2).strokeBorder(edge, lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

struct SkinFlapTurn: ViewModifier {
    let angle: Double
    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
    }
}

/// The heavy and the light rule under the sign's headings.
struct SkinFlapRule: View {
    let c: SlotContext
    var body: some View {
        VStack(spacing: 2) {
            Rectangle().frame(height: 2)
            Rectangle().frame(height: 1)
        }
        .foregroundStyle(c.boardSecondary(dim: 0.65))
        .accessibilityHidden(true)
    }
}

// MARK: Minimal: big times on the ground, hairlines, nothing else

extension SlotContext {
    /// The board's roles on a light or dark `ground` of the theme's (its page or a card): words, hairlines and alerts take the
    /// page's own colours, so the rows' shared parts read there.
    fileprivate func onPaper(ground: Color) -> SlotContext {
        var t = tokens
        let colors = t.colors
        t.colors.boardBackground = ground
        t.colors.boardText = colors.textPrimary
        t.colors.boardAlert = colors.danger
        t.colors.extra[.boardSecondary] = ExtraColor(colors.textSecondary, solidRole: .ink)
        t.colors.extra[.boardAccent] = ExtraColor(colors.accentText, solidRole: .ink)
        t.colors.extra[.boardStatus] = ExtraColor(colors.warningText, solidRole: .ink)
        t.colors.extra[.boardRule] = ExtraColor(colors.separator, solidRole: .fill)
        return SlotContext(tokens: t, send: send)
    }
}

struct SkinMinimalRows: View {
    let rows: [BoardRowModel]
    let m: BoardModel
    let c: SlotContext
    let timeStyle: Font.TextStyle

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            SkinRows(rows: rows, c: c, rule: c.boardRule) { r, c in
                SkinMinimalRow(r: r, m: m, c: c, timeStyle: timeStyle)
            }
        }
    }
}

struct SkinMinimalRow: View {
    let r: BoardRowModel
    let m: BoardModel
    let c: SlotContext
    let timeStyle: Font.TextStyle
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SkinRowShell(r: r, m: m, c: c) {
            VStack(alignment: .leading, spacing: Space.xs) {
                switch SkinBoardRowArrangement.at(typeSize) {
                case .columns:
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        time
                        destination.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: Space.xxs) { status; platform }.multilineTextAlignment(.trailing)
                    }
                case .destinationBelow:
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        time
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: Space.xxs) { status; platform }.multilineTextAlignment(.trailing)
                    }
                    destination
                case .stacked:
                    time
                    destination
                    platform
                    status
                }
                SkinRowDetail(r: r, c: c, inAlert: true, namesOperator: true, under: c.placeRole)
            }
            .padding(.top, Space.s)
            .padding(.bottom, StopsControl.isShown(for: r) ? 0 : Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var time: some View { SkinBigTime(r: r, c: c, style: timeStyle) }
    private var destination: some View { SkinPlace(r: r, c: c) }
    private var platform: some View { SkinPoint(r: r, c: c) }

    private var status: some View {
        SkinRowStatus(r: r).role(c.tokens.type.body).fontWeight(.semibold).foregroundStyle(c.statusInk(r))
            .fixedSize(horizontal: false, vertical: true).reportsField(.status)
    }
}

/// The time, large, in the theme's numerals.
private struct SkinBigTime: View {
    let r: BoardRowModel
    let c: SlotContext
    let style: Font.TextStyle

    var body: some View {
        var role = c.tokens.type.numerals
        role.style = style
        return Text(BoardFormat.clock(r.scheduled.value)).role(role).monospacedDigit().strikethrough(r.isCancelled)
            .foregroundStyle(r.isCancelled ? c.boardSecondary(dim: 0.75) : c.tokens.colors.boardText)
            .lineLimit(1).fixedSize().reportsField(.scheduled)
    }
}

extension SlotContext {
    /// The role Minimal and Widget draw a destination in; the line's plate under it is lettered smaller (`SkinLinePlate.under`).
    fileprivate var placeRole: TypeRole { tokens.type.title }
}

/// The destination and its direction.
private struct SkinPlace: View {
    let r: BoardRowModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            WholeWordText(r.destination.value) { $0.role(c.placeRole, reporting: .destination).foregroundStyle(r.isCancelled ? c.boardSecondary(dim: 0.75) : c.tokens.colors.boardText) }
                .fixedSize(horizontal: false, vertical: true)
            if let d = r.direction {
                SkinDirection(d: d, c: c).role(c.tokens.type.body).foregroundStyle(c.boardSecondary(dim: 0.75))
            }
        }
        .reportsField(.destination)
    }
}

/// "Platform 4", "Stop K"; a platform that just changed in the board's accent.
private struct SkinPoint: View {
    let r: BoardRowModel
    let c: SlotContext

    var body: some View {
        Text(r.platformPhrase.text(.short)).role(c.tokens.type.caption)
            .foregroundStyle(r.platformChange == nil ? c.boardSecondary(dim: 0.75) : c.boardAccent)
            .fixedSize(horizontal: false, vertical: true).reportsField(.platform)
    }
}

// MARK: Widget: the next departure on one card, the few after it under it

struct SkinWidgetBoard: View {
    let m: BoardModel
    let c: SlotContext
    @State private var showsAll = false

    /// v4's widget: the next departure and the three after it.
    static let few = 4

    var body: some View {
        // The row the rider has open stays, whatever is folded away.
        let rest = m.rows.enumerated().filter { i, r in i > 0 && (showsAll || i < Self.few || r.id == m.expandedRowID) }.map(\.element)
        let card = c.onPaper(ground: c.tokens.colors.surface)
        VStack(alignment: .leading, spacing: Space.m) {
            SkinRows(rows: Array(m.rows.prefix(1)), c: c, rule: nil) { r, c in
                SkinWidgetNext(r: r, m: m, c: c)
                    .padding(Space.l)
                    .skinPlate(c.tokens, size: .l, fill: c.tokens.colors.boardBackground, hairline: c.isSolid)
                    .skinBoardEdge(c, size: .l)
            }
            if !rest.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    SkinMinimalRows(rows: rest, m: m, c: card, timeStyle: card.tokens.type.numerals.style)
                    if m.rows.count > Self.few {
                        Button { showsAll.toggle() } label: {
                            Text(showsAll ? Phrase(.boardShowFewer).text() : Phrase(.boardShowAll, text: ["n": String(m.rows.count)]).text())
                                .role(c.tokens.type.body).fontWeight(.semibold).foregroundStyle(card.boardAccent)
                                .frame(maxWidth: .infinity, minHeight: StopsControl.minimumTapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .a11yID(A11yID.boardShowAll)
                    }
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                .skinPlate(c.tokens, size: .l, fill: c.tokens.colors.surface, hairline: true)
            }
        }
    }
}

/// The next departure, at a glance: which service, the time, how it runs, where to.
struct SkinWidgetNext: View {
    let r: BoardRowModel
    let m: BoardModel
    let c: SlotContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SkinRowShell(r: r, m: m, c: c) {
            VStack(alignment: .leading, spacing: Space.s) {
                if typeSize >= .xxLarge {
                    time
                    status
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        time
                        Spacer(minLength: 0)
                        status.multilineTextAlignment(.trailing)
                    }
                }
                SkinPlace(r: r, c: c)
                SkinPoint(r: r, c: c)
                SkinRowDetail(r: r, c: c, inAlert: true, namesOperator: true, under: c.placeRole)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var time: some View { SkinBigTime(r: r, c: c, style: .largeTitle) }

    private var status: some View {
        SkinRowStatus(r: r).role(c.tokens.type.title)
            .foregroundStyle(r.isCancelled || r.isDelayed || r.status?.key == .boardExpected || r.routeMark == .gray ? c.statusInk(r) : c.boardAccent)
            .fixedSize(horizontal: false, vertical: true).reportsField(.status)
    }
}
