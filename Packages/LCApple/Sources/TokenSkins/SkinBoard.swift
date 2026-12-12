import Presentation
import Application
import SwiftUI
import Domain

// The shared skins' Station Board, Platform Board and Find a board slot renderers (P5 refactor, Change 218): what
// Wayfinder's skins were (r2 p.8, r3 s12: a night plate with the station, the LED mirror of the board, then tap through
// to the platform indicator), now reading the theme's TOKENS only, so any theme can feed them (the P5/P6 themes after
// Wayfinder are tokens + variants). Nothing here names a theme: plates and cards take their fill from the roles
// (`surfaceRaised` for the plate, `boardBackground`/`boardText`/`boardAlert` for the board), their words' colours from
// `SlotContext.plateText` / `plateSecondary`, their corners and outline from the shape tokens (`skinPlate`), their
// faces from the type roles. Presentation only: every word comes from the model's phrases (F2, F3).

extension TokenSkins {
    /// The shared board, platform and find skins, drawn from the theme's tokens.
    @MainActor public static var board: BoardSkins { board(variants: SkinVariants()) }

    /// The same skins with the layout variants a theme names (`SkinVariants`; none named: Wayfinder's).
    @MainActor public static func board(variants v: SkinVariants) -> BoardSkins {
        var skins = BoardSkins(
            boardHeader: { m, c in AnyView(SkinStationPlate(m: m, c: c, variant: v.stationHeader)) },
            boardTabs: { m, c in AnyView(SkinTabs(m: m, c: c, variant: v.tabs)) },
            boardFilters: { m, c in AnyView(SkinChips(m: m, c: c, variant: v.chips)) },
            board: { m, c in AnyView(m.selectedTab == .platforms ? AnyView(SkinPlatformList(m: m, c: c)) : AnyView(SkinDepartures(m: m, c: c, variants: v))) },
            callingPoints: { m, c in
                guard let row = m.rows.first(where: { $0.id == m.expandedRowID }) else { return AnyView(EmptyView()) }
                return AnyView(SkinCallingCard(row: row, c: c))
            },
            boardMessages: { m, c in AnyView(SkinMessages(m: m, c: c)) },
            boardFooter: { m, c in AnyView(SkinFooter(m: m, c: c)) },
            states: { m, c in AnyView(SkinStateBanner(m: m, c: c)) },
            platformHero: { m, c in AnyView(SkinPlatformIndicator(m: m, c: c)) },
            screenTitle: { m, c in AnyView(VStack(alignment: .leading, spacing: Space.xxs) {
                Text(m.title.text()).role(c.tokens.type.display).foregroundStyle(c.tokens.colors.textPrimary)
                Text(m.subtitle.text()).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textSecondary)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)) },
            search: { m, c in AnyView(SkinSearchBox(m: m, c: c)) },
            stationList: { m, c in AnyView(SkinStationLists(m: m, c: c)) })
        // P2-B-3: the board panel opens a row's calling points under that row (`SkinBoardRow`).
        skins.callingPointsInline = true
        return skins
    }
}

// MARK: boardHeader: the night plate

struct SkinStationPlate: View {
    let m: BoardModel
    let c: SlotContext
    var variant = SkinVariants.StationHeader.plate
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    var body: some View {
        if variant == .titleOnGround { SkinStationTitle(m: m, c: c) } else { plate }
    }

    /// The glyph on the square of the `background` colour: the plate's fill; under High Contrast the plate fill IS the solid
    /// background, so the solid foreground (R405: it was background on background and vanished).
    static func glyphInk(_ c: SlotContext) -> Color { c.isSolid ? c.tokens.colors.textPrimary : c.plateFill }

    private var plate: some View {
        Button { c.send(.search) } label: {
            HStack(spacing: Space.m) {
                // The station's own mode (Change 133): a bus only at a bus stop (every row a bus), the hub's leading mode otherwise.
                SkinModeBadge(symbol: m.headerGlyph.symbolName, official: ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, mode: m.headerGlyph.wireMode),
                                  ground: c.plateFill, c: c, font: c.tokens.type.title.font,
                                  plainInk: Self.glyphInk(c), plainFill: c.tokens.colors.background)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(m.station.value).role(c.tokens.type.title).foregroundStyle(c.plateText)
                        .accessibilityAddTraits(.isHeader)
                    ChassisTick { date in
                        if let s = m.sourceLine(now: date) {
                            Text(s.text()).role(c.tokens.type.body).foregroundStyle(c.plateSecondary)
                                .accessibilityLabel(s.text(.spoken))
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "magnifyingglass").foregroundStyle(c.plateSecondary).accessibilityHidden(true)
            }
            .padding(Space.m)
            .skinPlate(c.tokens, size: .l, fill: c.plateFill)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Phrase(.boardSearchPrompt).text(.spoken))
        .a11yID(A11yID.boardSearch)
    }
}

/// The station's name as the title on the ground, the live state under it (Convoy's deck): no plate behind the name.
struct SkinStationTitle: View {
    let m: BoardModel
    let c: SlotContext
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    var body: some View {
        Button { c.send(.search) } label: {
            HStack(alignment: .top, spacing: Space.m) {
                SkinModeBadge(symbol: m.headerGlyph.symbolName, official: ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, mode: m.headerGlyph.wireMode),
                                  ground: c.tokens.colors.background, c: c, font: c.tokens.type.title.font,
                                  plainInk: c.tokens.colors.textPrimary, plainFill: c.tokens.colors.surface,
                                  plainEdge: (c.edgeColor(c.tokens.colors.separator), c.edgeWidth(1)))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(m.station.value).role(c.tokens.type.display).foregroundStyle(c.tokens.colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    ChassisTick { date in
                        if let s = m.sourceLine(now: date) {
                            HStack(spacing: Space.xs) {
                                Circle().fill(c.tokens.colors.liveText).frame(width: 8, height: 8).accessibilityHidden(true)
                                Text(s.text()).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.liveText)
                                    .accessibilityLabel(s.text(.spoken))
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "magnifyingglass").foregroundStyle(c.tokens.colors.textPrimary).accessibilityHidden(true)
            }
            // The whole header is the button (the gap between the name and the magnifier too), as the plate's fill makes it.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Phrase(.boardSearchPrompt).text(.spoken))
        .a11yID(A11yID.boardSearch)
    }
}

// MARK: boardTabs

struct SkinTabs: View {
    let m: BoardModel
    let c: SlotContext
    var variant = SkinVariants.Tabs.segmented

    var body: some View {
        if variant == .capsules { capsules } else { segmented }
    }

    /// The selected capsule: the theme's selected fill and label; under High Contrast (where the fill would be the solid
    /// background, and the selected capsule has no outline to tell it apart) the solid foreground filled, words in the background.
    static func selected(_ c: SlotContext) -> (fill: Color, ink: Color) {
        c.isSolid ? (c.tokens.colors.textPrimary, c.tokens.colors.background) : (c.selectedFill, c.selectedText)
    }

    /// Each tab its own capsule: the selected one filled (no outline), the others on the surface with the theme's edge.
    private var capsules: some View {
        ChassisTabRow(spacing: Space.xs) {
            ForEach(m.tabs, id: \.self) { t in
                let on = t == m.selectedTab
                Button { c.send(.selectTab(t)) } label: {
                    ChassisTabLabel(selected: on) { weight in
                        Text(m.tabPhrase(t).text()).role(c.tokens.type.body).fontWeight(weight)
                    }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44 - 2 * Space.s)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, Space.s)
                        .foregroundStyle(on ? Self.selected(c).ink : c.tokens.colors.textPrimary)
                        .background(Capsule().fill(on ? Self.selected(c).fill : c.tokens.colors.surface))
                        .overlay(Capsule().stroke(c.edgeColor(c.tokens.colors.separator).opacity(on ? 0 : 1), lineWidth: c.edgeWidth(1)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .a11yID(A11yID.boardTab(t.rawValue))
            }
        }
    }

    private var segmented: some View {
        ChassisTabRow(spacing: Space.xxs) {
            ForEach(m.tabs, id: \.self) { t in
                let on = t == m.selectedTab
                Button { c.send(.selectTab(t)) } label: {
                    ChassisTabLabel(selected: on) { weight in
                        Text(m.tabPhrase(t).text()).role(c.tokens.type.body).fontWeight(weight)
                    }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, Space.s)
                        .foregroundStyle(on ? c.selectedText : c.tokens.colors.textPrimary)
                        .background(RoundedRectangle(cornerRadius: c.tokens.shape.radiusS)
                            .fill(on ? c.selectedFill : .clear)
                            .overlay(RoundedRectangle(cornerRadius: c.tokens.shape.radiusS).stroke(on ? c.tokens.colors.separator : .clear)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .a11yID(A11yID.boardTab(t.rawValue))
            }
        }
        .padding(Space.xxs)
        .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.background, hairline: true)
    }
}

// MARK: boardFilters

struct SkinChips: View {
    let m: BoardModel
    let c: SlotContext
    var variant = SkinVariants.Chips.capsule

    var body: some View {
        ChassisHorizontalScroll {
            HStack(spacing: Space.s) {
                ForEach(m.filters, id: \.self) { f in
                    let on = f == m.selectedFilter
                    Button { c.send(.setFilter(f)) } label: {
                        Text(m.filterText(f))
                            .role(c.tokens.type.body)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, Space.xs + 2)
                            .foregroundStyle(on ? c.tokens.colors.background : c.tokens.colors.textPrimary)
                            .background(chipShape.fill(on ? c.tokens.colors.textPrimary : c.tokens.colors.surface))
                            .overlay(chipShape.stroke(c.edgeColor(c.tokens.colors.separator), lineWidth: c.edgeWidth(1)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(m.filterText(f, .spoken))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .a11yID(A11yID.boardFilter(f.a11yKey))
                }
            }
        }
    }
}

extension SkinChips {
    /// The chip's outline: a capsule, or a rounded rectangle of the small radius.
    fileprivate var chipShape: AnyShape {
        variant == .rounded ? AnyShape(RoundedRectangle(cornerRadius: c.tokens.shape.radiusS)) : AnyShape(Capsule())
    }
}

// MARK: board: the amber LED mirror

/// LED column widths, scaled with the text so times never truncate (S3
/// acceptance 5); the destination column takes what is left.
struct SkinBoardColumns {
    /// The widths at the default size; each scales with the footnote style.
    static let base = (time: CGFloat(52), platform: CGFloat(30), expected: CGFloat(74))
    /// The least room a destination keeps beside the other three columns; below it the row takes another arrangement.
    /// 96 pt is about ten letters of the board role at xxLarge, where the columns leave ~94 pt: so the destination takes
    /// its own line from there (`SkinBoardRowArrangement.at`).
    static let minDestination: CGFloat = 96
    @ScaledMetric(relativeTo: .footnote) var time: CGFloat = Self.base.time
    @ScaledMetric(relativeTo: .footnote) var platform: CGFloat = Self.base.platform
    @ScaledMetric(relativeTo: .footnote) var expected: CGFloat = Self.base.expected
}

/// How a board row is laid out at a text size (Change 248). The time, platform and status columns scale with the text,
/// so the destination's share of a 375 pt row shrinks: 139 pt at the default size, ~90 pt at xxLarge, ~60 pt at
/// xxxLarge (JB's size), and from accessibility2 the four columns no longer fit at all. So from xxLarge the destination
/// has a line of its own, and at the accessibility sizes every part does, as the accessible layout (AR3, spec 4).
enum SkinBoardRowArrangement: Equatable {
    /// Time, destination, platform and status on one line, in columns.
    case columns
    /// Time, platform and status on one line; the destination and direction on their own line under them.
    case destinationBelow
    /// Every part on its own line.
    case stacked

    static func at(_ size: DynamicTypeSize) -> Self {
        size.isAccessibilitySize ? .stacked : size >= .xxLarge ? .destinationBelow : .columns
    }

    /// Whether the time and the status may take more than one line. In the stacked row (review r2 of #341, B2) they are
    /// no longer framed to a column, and at the accessibility sizes a status ("Due, checking", "Delayed · last expected
    /// 23:59") is wider than the row, so it wraps, whole words, rather than run off the screen. With the destination below
    /// (review r3, B1: xxLarge and xxxLarge, JB's size) a one-line status wider than its column ran left over the platform
    /// ("DUE, CHECKING" over the "T 4" of "PLAT 4") and the time; there it takes the room the platform leaves and wraps.
    ///
    /// KB2 (Change 296, J26 D2): the columns row's status wraps too, whole words, inside its column (two lines at most); one
    /// line at its own width ran left through the gap over the platform ("DUE, CHECKING" over the stop letter). The time
    /// itself is one whole token at every arrangement (P2-B-2).
    var timeAndStatusWrap: Bool { true }
}

struct SkinBoardPanel: View {
    let m: BoardModel
    let c: SlotContext
    var variants = SkinVariants()
    private let cols = SkinBoardColumns()
    @Environment(\.dynamicTypeSize) private var typeSize

    /// No row and no column headings to draw (past the columns arrangement, JB's text size and up): the state line above already
    /// says why, and what is left is only the panel's padding on its fill, a stray black dot (Wayfinder) or hollow ring (Grid)
    /// under the notice (M0-P4/P6 recheck). With the headings (KB2: a board with no row keeps the heading of its points) the
    /// panel is drawn as before.
    var body: some View {
        if m.rows.isEmpty && SkinBoardRowArrangement.at(typeSize) != .columns {
            // One clear point, not nothing: the slot still draws (Theme Lab and slot presence read a zero-size view as missing).
            Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
        } else {
            panel
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            // The column headings only head columns: with the destination on its own line they would head nothing.
            if SkinBoardRowArrangement.at(typeSize) == .columns {
                HStack(spacing: Space.s) {
                    // KB2: every heading is one line. The platform column is at least as wide as its heading ("STOP" is
                    // wider than the scaled 30 pt at some faces and sizes) and the status column at least as wide as the
                    // longest status word ("CANCELLED"); the rows reserve the same widths (`platformColumn`,
                    // `columnStatus`), so heading and cells stay aligned.
                    // The rows' times are at least the column wide and five flaps are wider: the heading keeps the width they have,
                    // so DEST stands over the destinations (in the row's lettering, as the flaps in the rows are).
                    ZStack(alignment: .leading) {
                        if variants.flaps { SkinFlaps(text: SkinFlaps.clock, c: c, ink: .clear).role(c.tokens.type.board).hidden().frame(height: 0) }
                        heading(.boardColumnTime)
                    }
                    .frame(minWidth: cols.time, alignment: .leading)
                    heading(.boardColumnDestination).frame(maxWidth: .infinity, alignment: .leading)
                    SkinColumnFloor(minWidth: cols.platform) { heading(m.pointColumnPhrase).hidden(); heading(m.pointColumnPhrase) }
                    SkinColumnFloor(minWidth: cols.expected) { SkinStatusWords(c: c); heading(.boardColumnExpected) }
                }
                .accessibilityHidden(true)
                if variants.ruled { SkinFlapRule(c: c) }
            }
            // A hairline between rows, for a theme that declares one (`boardRule`); the Split-flap style always has one.
            SkinRows(rows: m.rows, c: c, rule: c.declared(.boardRule) ?? (variants.ruled ? c.boardRule : nil)) { r, c in
                SkinBoardRow(r: r, m: m, c: c, variants: variants)
            }
            // The ticker belongs to the first train only, as on the platform
            // board; stops it will no longer call at are left out.
            // Departures only: an arrival's calling points are stops it has left.
            // P2-B-3: only while no row is open. An open row shows its own stops under it, and a ticker for the first train
            // beside them would be a second service on the sign.
            if m.expandedRowID == nil, m.selectedTab != .arrivals, let first = m.rows.first, !first.isCancelled,
               case let stops = first.callingPoints.filter({ !$0.cancelled }), !stops.isEmpty {
                Text(Phrase(.boardCallingAt, text: ["stops": stops.map(\.name.value).joined(separator: ", ")]).text())
                    .role(c.tokens.type.board)
                    .foregroundStyle(c.boardSecondary(dim: 0.8))
                    .lineLimit(1)
                    .padding(.top, Space.xs)
                    .accessibilityHidden(true)
            }
        }
        .padding(Space.m)
        .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.boardBackground)
        .skinBoardEdge(c, size: .m)
    }

    private func heading(_ key: CopyKey) -> some View { heading(Phrase(key)) }

    private func heading(_ phrase: Phrase) -> some View {
        Text(phrase.text(.short)).role(c.tokens.type.caption).foregroundStyle(c.boardSecondary(dim: 0.65))
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}

/// The departures of a board, one `row` each, in the mark the rider's route gives it (Settings › Boards) and, between two, a
/// hairline when there is one.
struct SkinRows<Row: View>: View {
    let rows: [BoardRowModel]
    let c: SlotContext
    let rule: Color?
    @ViewBuilder let row: (BoardRowModel, SlotContext) -> Row

    var body: some View {
        ForEach(rows) { r in
            if let rule, r.id != rows.first?.id {
                Rectangle().fill(rule).frame(height: 1).accessibilityHidden(true)
            }
            row(r, c.boardMarked(r.routeMark))
                // Change 263: a refresh keeps the rider's place on the board (the row's id is stable across polls).
                .chassisScrollAnchor(r.anchorID)
        }
    }
}

/// What a departure row is in every board style, round whatever `content` draws: one button that follows the vehicle, one
/// spoken label, the "Stops" control, and the open row's calling points under it.
struct SkinRowShell<Content: View>: View {
    @Environment(\.chassisClock) private var clock
    let r: BoardRowModel
    let m: BoardModel
    let c: SlotContext
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            rowButton
            // "Stops": the calling points, inline; a tap on the row itself follows the vehicle (R89).
            StopsControl(row: r, expanded: m.expandedRowID == r.id, font: c.tokens.type.caption.font,
                         color: c.boardAccent, send: c.send)
            // P2-B-3: the toggled row's calling points open directly under that row, and under no other. This is the only
            // place they are drawn on the sign (no "Calling at" ticker, no card below the sign), so everything shown on the
            // board refers to the one service the rider opened.
            if m.expandedRowID == r.id, !r.callingPoints.isEmpty {
                SkinInlineCalls(row: r, c: c)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var rowButton: some View {
        // L2-A: the whole row takes the tap. A plain-style Button takes touches only where its label draws, so a row with
        // a short line plate ("Central") had a dead middle where a long one ("Hammersmith & City") reached.
        Button { c.send(r.tapIntent) } label: { content.contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spokenLabel(now: clock.now(), source: m.sourceLine(now: clock.now()) ?? m.provider, expanded: m.expandedRowID == r.id))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(m.hint?.text(.spoken) ?? "")
        .accessibilityAction { c.send(r.tapIntent) }
        .a11yID(A11yID.boardRow(r.id))
    }
}

struct SkinBoardRow: View {
    let r: BoardRowModel
    let m: BoardModel
    let c: SlotContext
    var variants = SkinVariants()
    /// False draws the main line alone (the row's detail line is not part of the columns; a drawn test measures the columns).
    var showsDetail = true
    private let cols = SkinBoardColumns()
    @Environment(\.dynamicTypeSize) private var typeSize
    private var arrangement: SkinBoardRowArrangement { .at(typeSize) }

    var body: some View {
        SkinRowShell(r: r, m: m, c: c) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Group {
                    switch arrangement {
                    case .columns:
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            time.frame(minWidth: cols.time, alignment: .leading)
                            destination(lines: nil).frame(maxWidth: .infinity, alignment: .leading)
                            platformColumn
                            columnStatus
                        }
                    case .destinationBelow:
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                time.frame(minWidth: cols.time, alignment: .leading)
                                Spacer(minLength: 0)
                                // "Plat 4" / "Stop K" at its own width, against the status column.
                                platformCell
                                // At least the status column's width, so short statuses still line up; a wider one takes
                                // the room the platform leaves (first, over the spacer) and wraps there (review r3, B1).
                                status.multilineTextAlignment(.trailing)
                                    .frame(minWidth: cols.expected, alignment: .trailing)
                                    .layoutPriority(1)
                            }
                            destination(lines: 2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    case .stacked:
                        // Every part on its own line; the time and status wrap at the row's width (`timeAndStatusWrap`).
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            time
                            destination(lines: nil)
                            platformCell
                            status
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .role(c.tokens.type.board, reporting: .destination)
                .foregroundStyle(rowInk)
                if showsDetail {
                    // The Split-flap style names the operator and keeps the plate under its destination's size.
                    let under = variants.ruled ? c.tokens.type.board : nil
                    if arrangement == .columns {
                        // Under the destination: inset by the time column as this row draws it, not by a width set elsewhere.
                        SkinRowDetail(r: r, c: c, inAlert: variants.cancelledDetailInAlert, namesOperator: variants.ruled, under: under) {
                            time.role(c.tokens.type.board).frame(minWidth: cols.time, alignment: .leading)
                        }
                    } else {
                        SkinRowDetail(r: r, c: c, inAlert: variants.cancelledDetailInAlert, namesOperator: variants.ruled, under: under)
                    }
                }
            }
        }
    }

    private var rowInk: Color { r.isCancelled ? c.tokens.colors.boardAlert : c.tokens.colors.boardText }

    private var time: some View {
        // P2-B-2: a clock is one whole token at every arrangement. It was framed to `cols.time` and, where the row wraps
        // (`timeAndStatusWrap`), broke mid-number ("08:1" / "9") when the board face at JB's size is wider than that
        // frame. The frame is a minimum now: the column keeps its width and a wider time takes the room it needs.
        Group {
            if variants.flaps {
                SkinFlaps(text: BoardFormat.clock(r.scheduled.value), c: c, ink: rowInk)
            } else {
                Text(BoardFormat.clock(r.scheduled.value)).strikethrough(variants.strikeCancelledTime && r.isCancelled)
                    .boardLine(wraps: false)
            }
        }
        .reportsField(.scheduled)
    }

    private var status: some View {
        SkinRowStatus(r: r).foregroundStyle(c.statusInk(r)).boardLine(wraps: arrangement.timeAndStatusWrap).reportsField(.status)
    }

    /// The platform or stop as the row draws it in `arrangement` (review r2 of #341, B3): under the "Plat"/"Stop" heading
    /// the number alone; with no headings (from xxLarge) its own phrase, "Plat 4" or "Stop K", so the number says what it
    /// is and a bus boarding point stays a Stop.
    static func platformText(_ r: BoardRowModel, _ arrangement: SkinBoardRowArrangement) -> String {
        arrangement == .columns ? r.platform?.value ?? r.platformPhrase.text(.short) : r.platformPhrase.text(.short)
    }

    /// The destination and, on its own line under it, the direction, so neither cuts the other (audit C6). `lines`: how
    /// many lines the name may take (nil: as many as it needs, whole words).
    private func destination(lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if lines == 1 {
                Text(r.destination.value).lineLimit(1)
            } else {
                WholeWordText(r.destination.value).lineLimit(lines).fixedSize(horizontal: false, vertical: true)
            }
            if let d = r.direction {
                SkinDirection(d: d, c: c).font(c.tokens.type.caption.font)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .reportsField(.destination)
    }

    /// The changed platform's pill: the status colour with the action's ink; under High Contrast (where both are solid
    /// colours of the same kind) no fill, the number outlined in the solid foreground.
    static func pill(_ c: SlotContext) -> (fill: Color?, ink: Color) {
        c.isSolid ? (nil, c.tokens.colors.boardText) : (c.boardStatus, c.actionText)
    }

    /// The platform / stop cell in the columns row (KB2): at least the scaled column, the column heading's own width and
    /// its own, so a heading wider than 30 pt ("STOP") makes its column wider in the header and in every row alike, and the
    /// status column beside it keeps its place.
    private var platformColumn: some View {
        SkinColumnFloor(minWidth: cols.platform, widensToContent: true) {
            Text(m.pointColumnPhrase.text(.short)).role(c.tokens.type.caption).lineLimit(1).fixedSize().hidden()
            platformCell
        }
    }

    /// The status in its column (KB2): whole words, right-aligned, up to two lines inside the column's width, a word wider
    /// than the column shrinking the text (`WholeWordText`) rather than running left over the platform. The column is at
    /// least as wide as the longest status word, as in the header. A ticking countdown keeps ticking.
    private var columnStatus: some View {
        SkinColumnFloor(minWidth: cols.expected) {
            SkinStatusWords(c: c)
            VStack(alignment: .trailing, spacing: 0) {
                if r.isCancelled {
                    WholeWordText(Phrase(.boardCancelled).text(.short))
                } else if let s = r.status {
                    if s.key == .boardExpected, let e = r.expected { WholeWordText(BoardFormat.clock(e.value)) } else { WholeWordText(s.text(.short)) }
                } else {
                    ChassisTick { WholeWordText(r.countdown(now: $0).text()) }
                }
            }
            .foregroundStyle(c.statusInk(r))
            .lineLimit(2).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            .reportsField(.status)
        }
    }

    /// The platform / stop cell: the number (the board's accent when it just changed), on a pill when the theme asks.
    private var platformCell: some View { platformMark.reportsField(.platform) }

    @ViewBuilder private var platformMark: some View {
        let text = Text(Self.platformText(r, arrangement))
        // A platform number on flaps like the time; a pier's name ("Greenwich") is too long for them.
        if variants.flaps, let p = r.platform?.value, p.count <= 3, arrangement == .columns {
            SkinFlaps(text: p, c: c, ink: r.platformChange == nil ? rowInk : c.boardAccent)
        } else if variants.platformChangePill, r.platformChange != nil, r.platform != nil {
            let pill = Self.pill(c)
            text.foregroundStyle(pill.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, Space.xs)
                .background(Capsule().fill(pill.fill ?? .clear))
                .overlay { if pill.fill == nil { Capsule().stroke(pill.ink, lineWidth: max(1, c.tokens.shape.stroke)) } }
        } else {
            text.foregroundStyle(r.platformChange == nil ? c.tokens.colors.boardText : c.boardAccent).lineLimit(1).fixedSize()
        }
    }

}

extension SlotContext {
    /// A delayed or expected row's status is emphasised (`boardStatus`, the board's own text unless the theme says); a
    /// cancelled row keeps the alert colour of the whole row.
    func statusInk(_ r: BoardRowModel) -> Color {
        guard !r.isCancelled, r.isDelayed || r.status?.key == .boardExpected else { return r.isCancelled ? tokens.colors.boardAlert : tokens.colors.boardText }
        return boardStatus
    }
}

/// The EXPECTED column: the board's own words; a TfL row (no status) shows its countdown.
struct SkinRowStatus: View {
    let r: BoardRowModel

    var body: some View {
        if r.isCancelled {
            Text(Phrase(.boardCancelled).text(.short))
        } else if let s = r.status {
            if s.key == .boardExpected, let e = r.expected { Text(BoardFormat.clock(e.value)) } else { Text(s.text()) }
        } else {
            TickingText({ r.countdown(now: $0).text() })
        }
    }
}

/// A row's second line, smaller: its route or line on a plate, the change, via, origin, coaches, reason, "may be delayed",
/// replacement bus, train position.
struct SkinRowDetail<Indent: View>: View {
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours
    let r: BoardRowModel
    let c: SlotContext
    /// A cancelled row's reason in the board's alert colour.
    var inAlert = false
    /// Names the operator in words too, where no plate does (National Rail, a replacement bus).
    var namesOperator = false
    /// A board style's row: the role its destination is drawn in, so the line's plate is lettered smaller than it.
    var under: TypeRole?
    /// What stands left of the row's destination (the board's time column), drawn hidden before the line: the line starts where
    /// the destination starts, however wide that is (five flaps are wider than a plain clock).
    @ViewBuilder var indent: Indent

    var body: some View {
        // M0-P9-B-1: the route (bus) or line (tube, DLR...) on its plate in the official colour, so a stop served by one route still
        // says which bus this is. Operators (National Rail, a replacement bus) name no line and get no plate.
        let badge = r.lineBadgeKey.flatMap { key in r.line.value.isEmpty ? nil : key }
        let operatorName = namesOperator && badge == nil && !r.line.value.isEmpty ? r.line.value : nil
        let parts = ([
            (.line, operatorName), (.platform, r.platformChange?.text()), (.via, r.vias.first?.value), (.origin, r.origin?.text()),
            (.terminus, r.terminus?.text()), (.replacementBus, r.replacementBus?.text()), (.coaches, r.coaches?.text()),
            (.uncertainty, r.uncertainty?.text()), (.reason, r.reason?.value), (.position, r.currentLocation?.value),
        ] as [(SlotField, String?)]).compactMap { field, words in words.map { (field, $0) } }
        if !parts.isEmpty || badge != nil {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                if Indent.self != EmptyView.self {
                    // Its width alone counts: no height, and no say in where the line's baseline is.
                    indent.hidden().frame(height: 0).alignmentGuide(.firstTextBaseline) { _ in 0 }.accessibilityHidden(true)
                }
                if let badge {
                    SkinLinePlate(label: r.line.value,
                                      official: ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, key: badge),
                                      ground: c.tokens.colors.boardBackground, c: c, under: under)
                        .reportsField(.line)
                }
                if !parts.isEmpty {
                    Text(parts.map(\.1).joined(separator: " · "))
                        .font(c.tokens.type.caption.font)
                        .foregroundStyle(inAlert && r.isCancelled ? c.tokens.colors.boardAlert : c.boardSecondary(dim: 0.75))
                        .fixedSize(horizontal: false, vertical: true)
                        .reportsFields(parts.map(\.0))
                }
            }
        }
    }
}

extension SkinRowDetail where Indent == EmptyView {
    /// The line from the row's leading edge.
    init(r: BoardRowModel, c: SlotContext, inAlert: Bool = false, namesOperator: Bool = false, under: TypeRole? = nil) {
        self.init(r: r, c: c, inAlert: inAlert, namesOperator: namesOperator, under: under) { EmptyView() }
    }
}

/// The longest words a status column holds, drawn hidden in the board role: they set the column's floor, in the header and
/// in every row alike, so no status word is wider than its column (KB2, J26 D2).
struct SkinStatusWords: View {
    let c: SlotContext

    var body: some View {
        // The words the column draws: the short copy of a status (the cell reads `.short`, so "Delayed · last expected 08:19"
        // is "Delayed · 08:19" in two lines, not cut) and the countdown's "Due, checking" (full copy, `countdown`).
        let words = [Phrase(.boardCancelled), Phrase(.boardDelayed), Phrase(.boardOnTime)].flatMap { WholeWordFit.words(in: $0.text(.short)) }
            + WholeWordFit.words(in: Phrase(.boardDueChecking).text())
        ZStack(alignment: .trailing) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, w in Text(w).role(c.tokens.type.board).lineLimit(1).fixedSize() }
        }
        .hidden().accessibilityHidden(true)
    }
}

/// A column of two subviews, a hidden one that sets the width and the content: the column is never narrower than
/// `minWidth` or than the hidden view (nor, with `widensToContent`, than the content), the content is given exactly that
/// width and sits at its trailing edge, and the column's text baseline is the content's, so a row's
/// `.firstTextBaseline` stack still lines the column up with its neighbours.
struct SkinColumnFloor: Layout {
    var minWidth: CGFloat
    var widensToContent = false

    private func width(_ subviews: Subviews) -> CGFloat {
        guard subviews.count == 2 else { return minWidth }
        let ghost = subviews[0].sizeThatFits(.unspecified).width
        return max(minWidth, ghost, widensToContent ? subviews[1].sizeThatFits(.unspecified).width : 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let w = width(subviews)
        return CGSize(width: w, height: subviews[1].sizeThatFits(ProposedViewSize(width: w, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                           cache: inout ()) -> CGFloat? {
        guard subviews.count == 2 else { return nil }
        return bounds.minY + subviews[1].dimensions(in: ProposedViewSize(width: bounds.width, height: nil))[guide]
    }
}

private extension View {
    /// One line at its own width, or (`wraps`) as many lines as the row's width needs, whole words.
    @ViewBuilder func boardLine(wraps: Bool) -> some View {
        if wraps { lineLimit(nil).fixedSize(horizontal: false, vertical: true) } else { lineLimit(1).fixedSize() }
    }
}

// MARK: The direction label

/// Sign word regular and first; the app's worked-out heading italic ("NB") with its arrow, the arrow in the heading's
/// colour and size and silent to VoiceOver (the label is read as one: "Eastbound, as signed, heading north, worked out
/// by the app"). Words and the arrow's turn come from the model; this only styles them.
public struct SkinDirection: View {
    let d: TripDirectionModel
    let c: SlotContext

    public init(d: TripDirectionModel, c: SlotContext) {
        self.d = d
        self.c = c
    }

    public var body: some View {
        // On one line when it fits; else the sign on its own line(s), the heading and arrow under it (never split).
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                if let sign = d.sign { Text(sign.text()).fixedSize() }
                heading
            }
            VStack(alignment: .leading, spacing: 0) {
                if let sign = d.sign { Text(sign.text()).fixedSize(horizontal: false, vertical: true) }
                heading
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(d.spoken())
    }

    @ViewBuilder private var heading: some View {
        if let h = d.heading {
            HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
                Text(h.text()).boundItalic()
                HeadingArrow(d.headingPoint)
            }
            .fixedSize()
        }
    }
}

// MARK: Platforms tab

struct SkinPlatformList: View {
    let m: BoardModel
    let c: SlotContext

    /// The side of the platform number's square at a text size (`scale`: the footnote style's scale there): 44 pt at the
    /// default size, growing with the numerals (footnote) so "10B" fits it at every size (Change 248; Grid's numerals
    /// overflowed a fixed 44 pt from accessibility1).
    static func plateSide(scale: CGFloat) -> CGFloat { 44 * max(1, scale) }
    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 44
    private var plate: CGFloat { Self.plateSide(scale: scaled / 44) }

    var body: some View {
        VStack(spacing: Space.s) {
            ForEach(m.platformGroups) { g in
                Button { c.send(.openPlatform(g.platform.value)) } label: {
                    HStack(spacing: Space.m) {
                        Text(g.platform.value)
                            .role(c.tokens.type.numerals)
                            .foregroundStyle(c.tokens.colors.boardText)
                            .frame(width: plate, height: plate)
                            .skinPlate(c.tokens, size: .s, fill: c.tokens.colors.boardBackground)
                            .skinBoardEdge(c, size: .s)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text(g.heading.text()).multilineTextAlignment(.leading)
                            if let d = g.direction { SkinDirection(d: d, c: c) }
                        }
                        .role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(c.tokens.colors.textSecondary)
                    }
                    .padding(Space.m)
                    .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(g.spoken())
                .accessibilityAddTraits(.isButton)
                .chassisScrollAnchor("platform-\(g.id)")
                .a11yID(A11yID.boardPlatform(g.platform.value))
            }
        }
    }
}

// MARK: callingPoints

/// An open row's calling points, on the board panel under their row: the stop, its time, a cancelled stop struck through.
/// The row's own spoken label already reads them ("Calling at ..."), so this is hidden from VoiceOver. Names wrap and the
/// time keeps its width, so nothing is cut at a large text size.
struct SkinInlineCalls: View {
    let row: BoardRowModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(Phrase(.boardCallingPointsTitle).text())
                .role(c.tokens.type.caption).foregroundStyle(c.boardSecondary(dim: 0.65))
            ForEach(row.callingPoints) { p in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Circle().stroke(c.tokens.colors.boardText, lineWidth: 1.5).frame(width: 8, height: 8)
                    Text(p.name.value).strikethrough(p.cancelled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Space.s)
                    if let t = p.expected ?? p.scheduled { Text(BoardFormat.clock(t.value)).monospacedDigit().fixedSize() }
                }
                .role(c.tokens.type.caption)
                .foregroundStyle(p.cancelled ? c.tokens.colors.boardAlert : c.tokens.colors.boardText)
            }
        }
        .padding(.vertical, Space.xs)
        .accessibilityHidden(true)
        .reportsSlot(.callingPoints)
    }
}

struct SkinCallingCard: View {
    let row: BoardRowModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(Phrase(.boardCallingPointsTitle).text())
                .role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
            ForEach(row.callingPoints) { p in
                HStack(spacing: Space.s) {
                    Circle().stroke(c.tokens.colors.textPrimary, lineWidth: 2).frame(width: 10, height: 10)
                    Text(p.name.value).role(c.tokens.type.body).strikethrough(p.cancelled)
                    Spacer()
                    if let t = p.expected ?? p.scheduled { Text(BoardFormat.clock(t.value)).role(c.tokens.type.body).monospacedDigit() }
                }
                .foregroundStyle(c.tokens.colors.textPrimary)
            }
        }
        .padding(Space.m)
        .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Phrase(.boardCallingAt, text: ["stops": row.callingPoints.map(\.name.value).joined(separator: ", ")]).text(.spoken))
    }
}

// MARK: boardMessages

struct SkinMessages: View {
    let m: BoardModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(Array(m.messages.enumerated()), id: \.offset) { _, msg in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(c.noticeMark).accessibilityHidden(true)
                    Text(msg.value).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary)
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
    }
}

// MARK: boardFooter

struct SkinFooter: View {
    let m: BoardModel
    let c: SlotContext

    var body: some View {
        HStack {
            if let hint = m.hint { Text(hint.text()).accessibilityLabel(hint.text(.spoken)) }
            Spacer()
            Button { c.send(.refresh) } label: {
                HStack(spacing: Space.xxs) {
                    Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                    TickingText({ m.updated(now: $0)?.text(.short) ?? "" }, spoken: { m.updated(now: $0)?.text(.spoken) ?? "" })
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Phrase(.actionRefresh).text(.spoken))
            .a11yID(A11yID.boardRefresh)
        }
        .font(c.tokens.type.caption.font)
        .foregroundStyle(c.tokens.colors.textSecondary)
    }
}

// MARK: states

struct SkinStateBanner: View {
    let m: BoardModel
    let c: SlotContext

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: icon).foregroundStyle(c.tokens.colors.accent).accessibilityHidden(true)
            TickingText({ m.stateLine(now: $0)?.text() ?? "" }, spoken: { m.stateLine(now: $0)?.text(.spoken) ?? "" })
                .font(c.tokens.type.body.font.weight(.semibold))
                .foregroundStyle(c.tokens.colors.textPrimary)
            Spacer(minLength: 0)
            if case .failed = m.content {
                Button { c.send(.retry) } label: { Image(systemName: "arrow.clockwise") }
                    .foregroundStyle(c.tokens.colors.accent)
                    .accessibilityLabel(Phrase(.actionRetry).text(.spoken))
                    .a11yID(A11yID.boardRetry)
            }
        }
        .padding(Space.m)
        .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
    }

    private var icon: String {
        switch (m.content, m.freshness) {
        case (.loading, _): "hourglass"
        case (_, .offline): "wifi.slash"
        case (.failed, _): "exclamationmark.triangle"
        case (.empty, _): "moon.zzz"
        default: "clock.arrow.circlepath"
        }
    }
}

// MARK: platformHero: the platform indicator

struct SkinPlatformIndicator: View {
    @Environment(\.chassisClock) private var clock
    let m: PlatformViewModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Button { c.send(.closePlatform) } label: {
                HStack(spacing: Space.xxs) {
                    Image(systemName: "chevron.left").accessibilityHidden(true)
                    Text(m.station.value)
                }
                .role(c.tokens.type.body)
                .foregroundStyle(c.tokens.colors.accentText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Phrase(.actionBack).text(.spoken))
            .a11yID(A11yID.boardPlatformBack)
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(m.title.text()).role(c.tokens.type.display).foregroundStyle(c.tokens.colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let d = m.direction {
                    SkinDirection(d: d, c: c).role(c.tokens.type.caption)
                        .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                        .background(Capsule().fill(c.tokens.colors.surface))
                        .foregroundStyle(c.tokens.colors.textPrimary)
                        .accessibilityLabel(d.text(.spoken))
                }
            }
            let signLine = [m.lines?.value, m.towards.map { Phrase(.boardTowards, text: ["place": $0.value]).text() }]
                .compactMap { $0 }.joined(separator: " · ")
            if !signLine.isEmpty {
                Text(signLine)
                    .role(c.tokens.type.body)
                    .foregroundStyle(c.tokens.colors.textSecondary)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text(m.platform.value)
                    .role(c.tokens.type.display)
                    .scaleEffect(1.6, anchor: .leading)
                    .padding(.bottom, Space.s)
                    .accessibilityHidden(true)
                ForEach(m.rows) { r in
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        HStack {
                            Text(BoardFormat.clock(r.scheduled.value))
                            Text(r.destination.value).lineLimit(1)
                            // No shared direction for the stop: each row says its own.
                            if m.direction == nil, let d = r.direction { SkinDirection(d: d, c: c).font(c.tokens.type.caption.font) }
                            Spacer()
                            if r.isCancelled { Text(Phrase(.boardCancelled).text(.short)) }
                            else if let s = r.status { Text(s.text()) }
                            else { TickingText({ r.countdown(now: $0).text() }) }
                        }
                        .role(c.tokens.type.board)
                        if r.id == m.first?.id {
                            let extra = [m.coaches?.text(), r.reason?.value].compactMap { $0 }.joined(separator: " · ")
                            // A theme whose hero is a light card declares its own colours and gets the words undimmed (the alert colour at
                            // 0.8 on yellow would drop under 4.5:1).
                            if !extra.isEmpty { Text(extra).font(c.tokens.type.caption.font).opacity(c.declared(.heroFill) != nil ? 1 : c.tokens.dim(0.8)) }
                        }
                    }
                    .foregroundStyle(r.isCancelled ? c.heroAlert : c.heroText)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(r.spokenLabel(now: clock.now(), source: m.provider))
                }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .skinPlate(c.tokens, size: .m, fill: c.heroFill)
            .skinBoardEdge(c, size: .m)
            .foregroundStyle(c.heroText)
            if let first = m.first, !first.callingPoints.isEmpty {
                SkinCallingCard(row: first, c: c)
            }
        }
    }
}

// MARK: search, stationList

struct SkinSearchBox: View {
    let m: FindBoardModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(c.tokens.colors.textSecondary).accessibilityHidden(true)
                ChassisSearchField(model: m, send: c.send, promptColor: c.isSolid ? nil : c.tokens.colors.textSecondary)
                    .foregroundStyle(c.tokens.colors.textPrimary)
            }
            .role(c.tokens.type.body)
            .padding(Space.m)
            .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
            if let s = m.searchState {
                Text(s.text()).role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textSecondary)
                    .accessibilityLabel(s.text(.spoken))
            }
        }
    }
}

struct SkinStationLists: View {
    let m: FindBoardModel
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            ForEach(m.sections, id: \.section) { s in
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let t = s.section.title {
                        Text(t.text()).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(s.rows.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Divider().overlay(c.tokens.colors.separator) }
                            Button { c.send(.openBoard(stationID: r.id, name: r.name.value)) } label: { SkinStationRow(r: r, c: c, nearby: s.section == .nearby) }
                                .buttonStyle(.plain)
                                .a11yID(A11yID.findResult(r.id))
                        }
                    }
                    .skinPlate(c.tokens, size: .m, fill: c.tokens.colors.surface)
                }
            }
        }
    }
}

struct SkinStationRow: View {
    let r: StationRowModel
    let c: SlotContext
    let nearby: Bool
    @Environment(\.chassisLineColour) private var lineSource
    @Environment(\.chassisGlyphColours) private var glyphColours

    /// The glyph on the plate fill: the plate's words colour (the solid foreground under High Contrast, R405). Not `textOnAccent`: that
    /// is the words on the ACCENT fill (ink on Wayfinder's Signal Orange, Change 230), not on the plate.
    static func glyphInk(_ c: SlotContext) -> Color { c.plateText }

    var body: some View {
        HStack(spacing: Space.m) {
            SkinModeBadge(symbol: r.glyph.symbolName, official: ChassisOfficial.colour(env: lineSource, glyphs: glyphColours, mode: r.glyph.wireMode),
                              ground: c.tokens.colors.surface, c: c, size: 30,
                              plainInk: Self.glyphInk(c), plainFill: c.plateFill)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(r.name.value).role(c.tokens.type.body).fontWeight(.semibold).foregroundStyle(c.tokens.colors.textPrimary)
                // A bus stop's letter and its direction (Change 143): two stops of one name must read differently. The
                // letter and the flag's "towards" are signage, in regular type, the flag alone; with no flag the line is
                // the app's worked-out bound in italics with its needle (TripDirectionText draws whichever the model has).
                if let stop = r.stop {
                    Text(stop.text()).font(c.tokens.type.caption.font).foregroundStyle(c.tokens.colors.textSecondary)
                }
                if let d = r.direction {
                    TripDirectionText(d).font(c.tokens.type.caption.font).foregroundStyle(c.tokens.colors.textSecondary)
                }
                if let sub = r.walk?.text() ?? r.lines?.value {
                    Text(sub).font(c.tokens.type.caption.font).foregroundStyle(c.tokens.colors.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: nearby ? "location" : (r.isFavourite ? "star.fill" : "chevron.right"))
                .foregroundStyle(c.tokens.colors.accent)
                .accessibilityHidden(true)
        }
        .padding(Space.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
    }
}
