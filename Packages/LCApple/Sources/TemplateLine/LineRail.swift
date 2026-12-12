import Presentation
import Application
import SwiftUI

// The Line's visual vocabulary (ADR-030): a time rail on the left, a vertical line with nodes, content hanging off the
// nodes on the right. Everything is drawn from the theme's tokens (no colour, font or word of its own): the line is
// `info`, the rider and the next stop are `accent`, what has passed is `textSecondary`. Under High Contrast the tokens
// are the solid pair, so what has passed is told apart by a dashed rail and its word, not by tint.
// The rail is for ONE vehicle's own stops (a trip, an open departure's calling points). A board or a list of stations is
// not a route and uses `LineListRow` (Change 265, K19): no rail, no node, a thin divider.

/// Sizes that must not grow with the text without limit.
enum LineMetrics {
    /// The node's size (before the 1.45 halo factor) stops growing here: at the accessibility sizes the rail stays a narrow
    /// column beside the words instead of taking a quarter of the screen.
    static let nodeCap: CGFloat = 26
    /// The mode glyph's square stops growing here.
    static let chipCap: CGFloat = 56

    static func node(_ scaled: CGFloat) -> CGFloat { min(scaled, nodeCap) }
    static func chip(_ scaled: CGFloat) -> CGFloat { min(scaled, chipCap) }
}

/// What a node looks like.
enum LineNodeKind: Equatable {
    /// A stop already gone by.
    case passed
    /// A stop still to come.
    case upcoming
    /// The next stop: a larger ring in the accent.
    case next
    /// The rider is here, or the screen is about this place (station, platform): a filled dot with a halo.
    case here
    /// The end of the line: a larger ring in the line colour.
    case terminus
    /// A stop the vehicle does not call at: a short dash.
    case skipped
    /// A stop in a state this build doesn't know: a dotted ring.
    case unknown
    /// A calling point on a board row: a small tick.
    case tick
}

/// The part of the rail on one side of a node.
enum LineSegment: Equatable {
    case none
    /// Already travelled: dimmed (dashed under High Contrast).
    case travelled
    /// Still ahead: the line colour.
    case ahead
}

/// The tokens as the Line uses them.
struct LinePalette {
    let tokens: ThemeTokens

    init(_ ctx: SlotContext) { tokens = ctx.tokens }

    /// The line itself: neutral ink. A line's colour is the operator's (spec 11.1 rules 7-8) and no source of it exists
    /// in the package (ADR-027 is not built), so the template never invents one: accent is for state only (the next
    /// stop, the rider's dot, "now"), everything else is ink and quiet.
    var rail: Color { tokens.colors.textPrimary }
    var accent: Color { tokens.colors.accent }
    var ink: Color { tokens.colors.textPrimary }
    var quiet: Color { tokens.colors.textSecondary }
    var live: Color { tokens.colors.live }
    var warning: Color { tokens.colors.warning }
    var danger: Color { tokens.colors.danger }
    /// Words in the accent, live and warning roles (Change 157, R94): the tokens' text-safe variants, 4.5:1 or better on
    /// the ground. The plain `accent`, `live` and `warning` are for fills, nodes, the rider's dot, status dots and icons.
    var accentText: Color { tokens.colors.accentText }
    var liveText: Color { tokens.colors.liveText }
    var warningText: Color { tokens.colors.warningText }
    var card: Color { tokens.colors.surface }
    var ground: Color { tokens.colors.background }
    var separator: Color { tokens.colors.separator }
    /// Solid material (High Contrast, Wireframe): no tints, so state is told by shape and word.
    var isSolid: Bool { tokens.material == .solid }
    /// How much what has passed fades: the rail and its nodes only. Words of a passed stop are drawn in `quiet`, which
    /// already reads (Change 157, R94: faded, they were 2.3:1).
    var passedOpacity: Double { tokens.dim(0.55) }
}

/// One node of the rail.
struct LineNode: View {
    let kind: LineNodeKind
    let palette: LinePalette
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 18
    private var size: CGFloat { LineMetrics.node(scaledSize) }

    var body: some View {
        let stroke = max(2, palette.tokens.shape.stroke * 3)
        ZStack {
            switch kind {
            case .passed:
                Circle().fill(palette.quiet).frame(width: size * 0.6, height: size * 0.6)
            case .upcoming:
                Circle().fill(palette.ground).overlay(Circle().stroke(palette.rail, lineWidth: stroke)).frame(width: size, height: size)
            case .next:
                Circle().fill(palette.ground).overlay(Circle().stroke(palette.accent, lineWidth: stroke * 1.25))
                    .frame(width: size * 1.1, height: size * 1.1)
            case .here:
                Circle().stroke(palette.accent.opacity(palette.tokens.dim(0.4)), lineWidth: stroke)
                    .frame(width: size * 1.45, height: size * 1.45)
                Circle().fill(palette.accent).frame(width: size * 0.85, height: size * 0.85)
            case .terminus:
                Circle().fill(palette.ground).overlay(Circle().stroke(palette.rail, lineWidth: stroke * 1.4))
                    .frame(width: size * 1.15, height: size * 1.15)
            case .skipped:
                Capsule().fill(palette.quiet).frame(width: size * 0.7, height: max(2, size * 0.14))
            case .unknown:
                Circle().stroke(palette.quiet, style: StrokeStyle(lineWidth: stroke * 0.8, dash: [2, 2])).frame(width: size, height: size)
            case .tick:
                Capsule().fill(palette.rail).frame(width: size * 0.7, height: max(2, size * 0.16))
            }
        }
        .frame(width: size * 1.45, height: size * 1.45)
        .accessibilityHidden(true)
    }
}

/// The rail through one row: the segment above the node, the node, the segment below.
struct LineColumn: View {
    let node: LineNodeKind
    let above: LineSegment
    let below: LineSegment
    let palette: LinePalette
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 18
    /// One line of body text, scaled: the node sits at the middle of the row's first line, so when the node stops growing
    /// (accessibility sizes) it is still level with the first line's middle.
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22
    private var size: CGFloat { LineMetrics.node(scaledSize) }
    private var nodeTop: CGFloat { max(1, (lineHeight - size * 1.45) / 2) }

    /// The rail's width (the row reserves it beside the time).
    static func width(_ size: CGFloat) -> CGFloat { size * 1.45 }

    private var centre: CGFloat { nodeTop + size * 1.45 / 2 }

    /// Drawn as the background of its row, so it is exactly as tall as the row (content and the gap under it).
    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                segment(above).frame(height: centre)
                segment(below).frame(maxHeight: .infinity)
            }
            LineNode(kind: node, palette: palette).padding(.top, nodeTop)
        }
        .frame(width: Self.width(size))
        .frame(maxHeight: .infinity)
        .compositingGroup()
        .opacity(node == .passed ? palette.passedOpacity : 1)
    }

    @ViewBuilder private func segment(_ s: LineSegment) -> some View {
        switch s {
        case .none:
            Color.clear.frame(width: 3)
        case .ahead:
            Rectangle().fill(palette.rail).frame(width: 3)
        case .travelled:
            if palette.isSolid {
                DashedRule().stroke(palette.quiet, style: StrokeStyle(lineWidth: 3, dash: [4, 3])).frame(width: 3)
            } else {
                Rectangle().fill(palette.quiet).frame(width: 3)
            }
        }
    }
}

struct DashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

/// What the rows below a view drew (tests, Change 265): a row on a rail reports its node; a board row reports a divider.
/// A station or stop board and the lists of stations are never a route (JB, K19: option B), so they draw no rail and no
/// node; only one vehicle's own stops do.
/// (Test-visible instrumentation, like the slot presence preference: nothing reads it in the app.)
struct LineRowMarks: Equatable {
    var rails: [LineNodeKind] = []
    var dividers = 0
}

struct LineRowMarksKey: PreferenceKey {
    static let defaultValue = LineRowMarks()
    static func reduce(value: inout LineRowMarks, nextValue: () -> LineRowMarks) {
        let next = nextValue()
        value.rails += next.rails
        value.dividers += next.dividers
    }
}

/// One row of the strip: the time (and a small label under it) on the rail, the node, the content.
struct LineRailRow<Time: View, Content: View>: View {
    let node: LineNodeKind
    let above: LineSegment
    let below: LineSegment
    let palette: LinePalette
    let time: Time
    let content: Content
    /// Wide enough for "08:08" in the numerals role up to the accessibility sizes (it scales with the text). From there
    /// the time stacks above the place instead (below).
    @ScaledMetric(relativeTo: .body) private var timeWidth: CGFloat = 62
    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 18
    @Environment(\.dynamicTypeSize) private var typeSize
    private var size: CGFloat { LineMetrics.node(scaledSize) }

    init(node: LineNodeKind, above: LineSegment, below: LineSegment, palette: LinePalette,
         @ViewBuilder time: () -> Time, @ViewBuilder content: () -> Content) {
        self.node = node
        self.above = above
        self.below = below
        self.palette = palette
        self.time = time()
        self.content = content()
    }

    var body: some View {
        arrangement.preference(key: LineRowMarksKey.self, value: LineRowMarks(rails: [node]))
    }

    @ViewBuilder private var arrangement: some View {
        if typeSize.isAccessibilitySize {
            // Accessibility sizes (P1b): a time column beside the place would crush the place to a few letters a line. The
            // rail keeps a narrow column of its own and the time sits above the place, so every word has the full width
            // and nothing is cut. Same rail, same order, same fields.
            VStack(alignment: .leading, spacing: Space.xxs) {
                time.frame(maxWidth: .infinity, alignment: .leading)
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, LineColumn.width(size) + Space.s)
            .padding(.bottom, below == .none ? 0 : Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) {
                LineColumn(node: node, above: above, below: below, palette: palette)
            }
        } else {
            HStack(alignment: .top, spacing: Space.s) {
                time.frame(width: timeWidth, alignment: .trailing)
                // The rail's room; the rail itself is the row's background (below), so it spans the whole row.
                Color.clear.frame(width: LineColumn.width(size), height: 1)
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, below == .none ? 0 : Space.m)
            }
            .background(alignment: .topLeading) {
                LineColumn(node: node, above: above, below: below, palette: palette)
                    .padding(.leading, timeWidth + Space.s)
            }
        }
    }
}

/// A thin rule between two rows, in the theme's separator role (never a rail: a board's rows are different services).
struct LineDivider: View {
    let palette: LinePalette

    var body: some View {
        Rectangle().fill(palette.separator).frame(height: max(1, palette.tokens.shape.stroke))
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .preference(key: LineRowMarksKey.self, value: LineRowMarks(dividers: 1))
    }
}

/// One row of a station or stop board, a platform's board or a list of stations (Change 265, K19, JB's option B): no rail
/// and no node, because the rows are different services, not the stops of one route. The time (when the row has one) sits
/// in its own column and the content starts straight after it, where the rail's column used to be, so long names fit
/// better. A thin divider under the row (`divider`) tells it from the next. At accessibility sizes the time goes above
/// the content, as it does on the rail.
struct LineListRow<Time: View, Content: View>: View {
    let palette: LinePalette
    let divider: Bool
    let time: Time?
    let content: Content
    @ScaledMetric(relativeTo: .body) private var timeWidth: CGFloat = 62
    @Environment(\.dynamicTypeSize) private var typeSize

    init(palette: LinePalette, divider: Bool, @ViewBuilder time: () -> Time, @ViewBuilder content: () -> Content) {
        self.palette = palette
        self.divider = divider
        self.time = time()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
                .padding(.vertical, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
            if divider { LineDivider(palette: palette) }
        }
    }

    @ViewBuilder private var row: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let time { time.frame(maxWidth: .infinity, alignment: .leading) }
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(alignment: .top, spacing: Space.s) {
                if let time { time.frame(width: timeWidth, alignment: .trailing) }
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension LineListRow where Time == EmptyView {
    /// A row with no time column: the content has the whole width.
    init(palette: LinePalette, divider: Bool, @ViewBuilder content: () -> Content) {
        self.palette = palette
        self.divider = divider
        self.time = nil
        self.content = content()
    }
}

/// Lays its children side by side, or (accessibility sizes) one under the other, so two things that fit in a row at
/// normal sizes never crush each other at large ones. No spacer inside it.
struct LineAdaptiveStack<Content: View>: View {
    let spacing: CGFloat
    var baseline: VerticalAlignment = .firstTextBaseline
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xxs) { content }
        } else {
            HStack(alignment: baseline, spacing: spacing) { content }
        }
    }
}

/// The heading role of a screen (station, destination, platform, "Find a board"). At accessibility sizes the display tier
/// (the largest title) is 60 pt: a place name then breaks in the middle of a word, so the next tier down is used.
struct LineDisplayRole: ViewModifier {
    let tokens: ThemeTokens
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let role = typeSize.isAccessibilitySize ? tokens.type.title : tokens.type.display
        // KG4: a theme that plates its headings on the bare ground (Grid Day) has them plated here: Line draws no panel.
        content.role(role).glowPlate(role)
    }
}

extension View {
    func lineDisplay(_ palette: LinePalette) -> some View { modifier(LineDisplayRole(tokens: palette.tokens)) }
}

/// A header: a glyph beside its text (and an optional accessory at the end); at accessibility sizes the text goes under the
/// glyph, so it has the whole width instead of what is left beside a glyph and an icon.
struct LineHeaderLayout<Glyph: View, Words: View, Accessory: View>: View {
    let glyph: Glyph
    let words: Words
    let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var typeSize

    init(@ViewBuilder glyph: () -> Glyph, @ViewBuilder text: () -> Words, @ViewBuilder accessory: () -> Accessory) {
        self.glyph = glyph()
        self.words = text()
        self.accessory = accessory()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .center, spacing: Space.m) {
                    glyph
                    Spacer(minLength: 0)
                    accessory
                }
                words.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(alignment: .top, spacing: Space.m) {
                glyph
                words
                Spacer(minLength: 0)
                accessory
            }
        }
    }
}

extension LineHeaderLayout where Accessory == EmptyView {
    init(@ViewBuilder glyph: () -> Glyph, @ViewBuilder text: () -> Words) {
        self.init(glyph: glyph, text: text, accessory: { EmptyView() })
    }
}

/// The board's footer: the hint and the refresh control side by side, or (accessibility sizes) one above the other.
struct LineFooterLayout<Hint: View, Refresh: View>: View {
    let hint: Hint
    let refresh: Refresh
    @Environment(\.dynamicTypeSize) private var typeSize

    init(@ViewBuilder hint: () -> Hint, @ViewBuilder refresh: () -> Refresh) {
        self.hint = hint()
        self.refresh = refresh()
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                hint
                refresh
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                hint
                Spacer(minLength: Space.xs)
                refresh
            }
        }
    }
}

/// Chips laid out left to right and wrapped onto the next line when the line is full (several to a line when they fit).
/// No scrolling of its own, so the screen's scroll container pans from a chip even while the controls are disabled.
struct LineFlow: Layout {
    var spacing: CGFloat

    private struct Arrangement {
        var origins: [CGPoint] = []
        var sizes: [CGSize] = []
        var size: CGSize = .zero
    }

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> Arrangement {
        var out = Arrangement()
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            size.width = min(size.width, maxWidth)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            out.origins.append(CGPoint(x: x, y: y))
            out.sizes.append(size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        out.size = CGSize(width: widest, height: subviews.isEmpty ? 0 : y + rowHeight)
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(bounds.width, subviews)
        for (i, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + a.origins[i].x, y: bounds.minY + a.origins[i].y), anchor: .topLeading,
                          proposal: ProposedViewSize(a.sizes[i]))
        }
    }
}

/// A row of chips (tabs, filters): a row that scrolls sideways at normal sizes; at accessibility sizes it wraps onto as
/// many lines as it needs (several chips to a line), so none is hidden off the edge or cut.
struct LineChips<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            LineFlow(spacing: Space.xs) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ChassisHorizontalScroll { HStack(spacing: Space.xs) { content } }
        }
    }
}

/// A time on the rail with an optional small label under it ("arrive", "leave", "now").
struct LineRailTime: View {
    let text: String
    let label: String?
    let palette: LinePalette
    var color: Color
    var struck = false
    var field: SlotField = .time
    let ctx: SlotContext
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Right-aligned on the rail beside the place; left-aligned above it at accessibility sizes (LineRailRow).
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
            Text(text).role(palette.tokens.type.numerals).monospacedDigit().strikethrough(struck)
                .foregroundStyle(color).lineLimit(1).fixedSize()
                .glowPlate(palette.tokens.type.numerals)
                .lineField(field, ctx)
            if let label {
                Text(label).role(palette.tokens.type.caption).foregroundStyle(palette.quiet).lineLimit(1)
            }
        }
    }
}

// MARK: Field names (Line x Wireframe)

/// Reports the field it wraps (slot presence) and, when the theme asks (`printsFieldNames`, Wireframe), prints the
/// field's `SlotField` name above it, so Line in Wireframe is a QA skin and a missing field shows (F4).
struct LineFieldModifier: ViewModifier {
    let field: SlotField
    let ctx: SlotContext

    func body(content: Content) -> some View {
        if ctx.tokens.printsFieldNames {
            VStack(alignment: .leading, spacing: 0) {
                Text(field.rawValue).role(ctx.tokens.type.caption).foregroundStyle(ctx.tokens.colors.textSecondary)
                    .lineLimit(1).accessibilityHidden(true)
                content
            }
            .reportsField(field)
        } else {
            content.reportsField(field)
        }
    }
}

extension View {
    /// This view is `field` (reported, and named when the theme prints names).
    func lineField(_ field: SlotField, _ ctx: SlotContext) -> some View { modifier(LineFieldModifier(field: field, ctx: ctx)) }
}

// MARK: Shared small views

/// The two lines of a chip or label that must wrap, never cut.
extension View {
    func lineWraps() -> some View { fixedSize(horizontal: false, vertical: true) }
}

/// Words with an icon, in a quiet or coloured line: states ("Updated 30 s ago"), hints.
struct LineNote: View {
    let icon: String?
    let text: String
    let spoken: String?
    let color: Color
    let palette: LinePalette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(text).lineWraps()
        }
        .role(palette.tokens.type.body)
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken ?? text)
    }
}

/// The mode's glyph in a rounded square (own-drawn from SF Symbols; no operator logos). In the theme's own colours (neutral ink on
/// its card, like Wayfinder's plate glyph) unless the rider's setting is Standard (Change 262): then the official colour, drawn as
/// Classic does: filled where it reads against the ground, else a white plate framed in the colour with a black glyph. `compact` is
/// the find row's small glyph: bare and quiet in the theme's colours, a small badge in the official ones.
struct LineModeChip: View {
    let symbol: String
    let key: ChassisGlyphKey
    let palette: LinePalette
    var compact = false
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 34
    @ScaledMetric(relativeTo: .body) private var scaledCompact: CGFloat = 28
    private var side: CGFloat { LineMetrics.chip(compact ? scaledCompact : scaledSide) }

    var body: some View {
        let radius = palette.tokens.shape.radiusS
        let official = palette.isSolid ? nil : ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, key: key)
        switch OfficialBadgeStyle.resolve(official: official, ground: palette.ground, solid: palette.isSolid) {
        case .plain:
            if compact {
                Image(systemName: symbol).foregroundStyle(palette.quiet).accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(palette.ink)
                    .frame(width: side, height: side)
                    .background(RoundedRectangle(cornerRadius: radius).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: radius).stroke(palette.separator, lineWidth: palette.tokens.shape.stroke))
                    .accessibilityHidden(true)
            }
        case let .filled(fill, ink):
            Image(systemName: symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(ink)
                .frame(width: side, height: side)
                .background(RoundedRectangle(cornerRadius: radius).fill(fill))
                .accessibilityHidden(true)
        case let .framed(line):
            Image(systemName: symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color.black)
                .frame(width: side, height: side)
                .background(RoundedRectangle(cornerRadius: radius).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(line, lineWidth: 2))
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Reports `slot` only when this view really draws something (slot presence is what was drawn, never what the
    /// model has).
    @ViewBuilder func reportsSlot(_ slot: SlotID, if drawn: Bool) -> some View {
        if drawn { reportsSlot(slot) } else { self }
    }
}

/// The glue between the parts of a spoken label: Copy's separator, never a literal.
enum LineGlue {
    static var spoken: String { Phrase(.lineSeparator).text(.spoken) }
}
