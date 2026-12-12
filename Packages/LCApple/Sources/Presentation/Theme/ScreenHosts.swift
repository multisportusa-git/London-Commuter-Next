import Application
import Domain
import SwiftUI

/// Text that is worked out again every second (countdowns, ages): the one
/// tick a theme gets from the Chassis (ADR-004). Themes style it; they do
/// not keep time themselves.
public struct TickingText: View {
    let make: (Date) -> String
    let spoken: ((Date) -> String)?

    public init(_ make: @escaping (Date) -> String, spoken: ((Date) -> String)? = nil) {
        self.make = make
        self.spoken = spoken
    }

    public var body: some View {
        ChassisTick { date in
            Text(make(date))
                .accessibilityLabel(spoken?(date) ?? make(date))
        }
    }
}

/// The Station Board in a theme: the Chassis builds each slot from the theme's skin and arranges them in order, or
/// (ADR-032) hands them to the template's screen renderer, which arranges them. Above the effective text-size limit
/// (`Template.textLimit`: the template's own where it renders the screen and declares one, capped by the theme's
/// `maxDynamicTypeInTemplates`; the theme's `maxDynamicType` otherwise) the theme's skins draw in one column in its
/// tokens (Change 248; the skins' board row stacks at the accessibility sizes, AR3); with no theme, the Chassis
/// accessible layout. High Contrast resolves the
/// tokens to the solid pair before any skin sees them. While the app is locked the controls are disabled and inert
/// and pull to refresh does nothing; scrolling still works (CLAUDE.md "Lock").
public struct BoardScreen: View {
    let model: BoardModel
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
    @Environment(\.chassisClock) private var clock
    @Environment(\.appLock) private var lock

    public init(model: BoardModel, send: @escaping (Intent) -> Void, refresh: @escaping @Sendable () async -> Void) {
        self.model = model
        self.send = send
        self.refresh = refresh
    }

    public var body: some View {
        if let theme {
            // Change 248: the theme's tokens and skins at every size; above the limit only the template's renderer
            // gives way to the one-column order (and its ground to the theme's background).
            let arranged = template.map { typeSize <= $0.textLimit($0.board, theme: theme) } ?? false
            let ctx = ChassisLockGate.context(tokens: theme.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, typeSize: typeSize, appearance: appearance), send: send, lock: lock)
            let slots = Self.slotViews(model, skins: theme.skins, ctx: ctx, now: clock.now())
            VStack(spacing: 0) {
                // G4: the lock control, pinned above whatever the template arranges (every template and theme; the theme's
                // control tint). Outside the scroll so it is always in reach, and in its own bar so no header is narrowed.
                ChassisLockBar(.board, tint: ctx.tokens.controlTint, send: ctx.send)
                ChassisScroll(isStatic: staticLayout) {
                    VStack(spacing: 0) {
                        // Change 227: the service notices, above whatever the template arranges (every template and theme).
                        // Nothing at all is added when there are none, so the screen is laid out exactly as before.
                        if !model.notices.isEmpty {
                            ServiceNoticeSlot(model.notices, tokens: ctx.tokens)
                                .padding(.horizontal, Space.l)
                                .padding(.top, Space.s)
                                .chassisLockGated(lock)
                        }
                        Group {
                            if arranged, let screen = template?.board.screen {
                                screen(model, ctx, slots)
                            } else {
                                VStack(alignment: .leading, spacing: Space.m) {
                                    slots.boardHeader
                                    if let v = slots.boardTabs { v }
                                    if let v = slots.boardFilters { v }
                                    if let v = slots.states { v }
                                    slots.board
                                    if let v = slots.callingPoints { v }
                                    if let v = slots.boardMessages { v }
                                    slots.boardFooter
                                }
                                .padding(.horizontal, Space.l)
                                .padding(.vertical, Space.s)
                            }
                        }
                        .chassisLockGated(lock)
                    }
                }
                .refreshable { await ChassisLockGate.refresh(refresh, lock: lock)() }
            }
            .background(ChassisGround(ground: arranged ? template?.board.ground : nil, ctx: ctx, solid: solid).ignoresSafeArea())
            .chassisA11yOverride()
            .chassisAnimation(.default, value: model.rows.map(\.id))
        } else {
            BoardChassisView(model: model, send: ChassisLockGate.send(send, lock: lock), refresh: ChassisLockGate.refresh(refresh, lock: lock))
        }
    }

    /// The slots the visibility rules ask for, in the default order, from the model alone (no theme): tabs only with
    /// more than one, filters not on Platforms, states only with a state line, calling points only for an expanded row,
    /// messages only when there are some. A template whose renderers draw the slots themselves uses this, so a theme with
    /// no skin for an optional slot cannot make it vanish; `slotViews` adds the theme's skins on top of the same rules.
    /// Pass the theme's `skins` to get the slots the host builds for it: a board skin that draws an open row's calling points
    /// itself (`callingPointsInline`) leaves no `callingPoints` slot below the board.
    public static func visibleSlots(_ model: BoardModel, now: Date, skins: BoardSkins? = nil) -> [SlotID] {
        var s: [SlotID] = [.boardHeader]
        if model.tabs.count > 1 { s.append(.boardTabs) }
        if model.filters.count > 1 && model.selectedTab != .platforms { s.append(.boardFilters) }
        if model.stateLine(now: now) != nil { s.append(.states) }
        s.append(.board)
        if model.expandedRowID != nil && skins?.callingPointsInline != true { s.append(.callingPoints) }
        if !model.messages.isEmpty { s.append(.boardMessages) }
        s.append(.boardFooter)
        return s
    }

    /// The board's slot views in the theme's skins, each nil when hidden: the visibility rules every arrangement
    /// shares (tabs only with more than one, filters not on Platforms, states only with a state line, calling points
    /// only for an expanded row, messages only when there are some; optional slots only when the theme draws them).
    /// Each reports its `SlotID` (slot presence, Theme Lab).
    @MainActor public static func slotViews(_ model: BoardModel, skins: BoardSkins, ctx: SlotContext, now: Date) -> BoardSlotViews {
        func tagged(_ id: SlotID, _ view: AnyView) -> AnyView { AnyView(view.reportsSlot(id)) }
        return BoardSlotViews(
            boardHeader: tagged(.boardHeader, skins.boardHeader(model, ctx)),
            boardTabs: model.tabs.count > 1 ? tagged(.boardTabs, skins.boardTabs(model, ctx)) : nil,
            boardFilters: model.filters.count > 1 && model.selectedTab != .platforms ? skins.boardFilters.map { tagged(.boardFilters, $0(model, ctx)) } : nil,
            states: model.stateLine(now: now) != nil ? tagged(.states, skins.states(model, ctx)) : nil,
            board: tagged(.board, skins.board(model, ctx)),
            callingPoints: model.expandedRowID != nil && !skins.callingPointsInline ? skins.callingPoints.map { tagged(.callingPoints, $0(model, ctx)) } : nil,
            boardMessages: !model.messages.isEmpty ? skins.boardMessages.map { tagged(.boardMessages, $0(model, ctx)) } : nil,
            boardFooter: tagged(.boardFooter, skins.boardFooter(model, ctx)))
    }
}

/// One platform's indicator (platformHero) with its next trains and the
/// first train's calling points. The board's state line comes first, so a
/// stale or offline platform says so (data-honesty rule 4); pull to refresh
/// and Escape (back to the board) work as on the board. A template's screen
/// renderer may arrange the two slots; the lock gate is the board's.
public struct PlatformScreen: View {
    let model: PlatformViewModel
    let board: BoardModel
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
    @Environment(\.chassisClock) private var clock
    @Environment(\.appLock) private var lock

    public init(model: PlatformViewModel, board: BoardModel, send: @escaping (Intent) -> Void, refresh: @escaping @Sendable () async -> Void) {
        self.model = model
        self.board = board
        self.send = send
        self.refresh = refresh
    }

    public var body: some View {
        let tokens = theme?.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, typeSize: typeSize, appearance: appearance) ?? ChassisDefaults.tokens.resolved(solid, reduceMotion: reduceMotion)
        let ctx = ChassisLockGate.context(tokens: tokens, send: send, lock: lock)
        let now = clock.now()
        // nil: no theme (the Chassis accessible layout). Change 248: a theme's skins draw at every size; above the
        // effective text-size limit (`Template.textLimit`) only the template's renderer and ground give way.
        let slots: PlatformSlotViews? = theme.map { Self.slotViews(model, board: board, skins: $0.skins, ctx: ctx, now: now) }
        let arranged = theme.flatMap { t in template.map { typeSize <= $0.textLimit($0.platform, theme: t) } } ?? false
        VStack(spacing: 0) {
            // G4: the board's lock control, pinned above the platform too (the platform replaces the board in its tab).
            ChassisLockBar(.platform, tint: tokens.controlTint, send: ctx.send)
            ChassisScroll(isStatic: staticLayout) {
                Group {
                    if arranged, let slots, let screen = template?.platform.screen {
                        screen(PlatformScreenModels(platform: model, board: board), ctx, slots)
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            if let slots {
                                if let v = slots.states { v }
                                slots.platformHero
                            } else {
                                ChassisDefaults.platformHero(model, board: board, now: now, send: ctx.send)
                                    .chassisGroundText(tokens)
                            }
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.vertical, Space.s)
                    }
                }
                .chassisLockGated(lock)
            }
            .refreshable { await ChassisLockGate.refresh(refresh, lock: lock)() }
        }
        .background(ChassisGround(ground: arranged ? template?.platform.ground : nil, ctx: ctx, solid: solid).ignoresSafeArea())
        .accessibilityAction(.escape) { ctx.send(.closePlatform) }
        .chassisA11yOverride()
    }

    /// The platform's slot views (states only with a state line), each reporting its `SlotID`.
    @MainActor public static func slotViews(_ model: PlatformViewModel, board: BoardModel, skins: BoardSkins, ctx: SlotContext,
                                            now: Date) -> PlatformSlotViews {
        PlatformSlotViews(
            states: board.stateLine(now: now) != nil ? AnyView(skins.states(board, ctx).reportsSlot(.states)) : nil,
            platformHero: AnyView(skins.platformHero(model, ctx).reportsSlot(.platformHero)))
    }
}

/// Find a board: title, search and the station lists (a template's screen renderer may arrange the three).
public struct FindBoardScreen: View {
    let model: FindBoardModel
    let send: (Intent) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.template) private var template
    @Environment(\.solidContrast) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisAppearanceChoice) private var appearance
    @Environment(\.appLock) private var lock

    public init(model: FindBoardModel, send: @escaping (Intent) -> Void) {
        self.model = model
        self.send = send
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.chassisStaticLayout) private var staticLayout

    public var body: some View {
        let tokens = theme?.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, typeSize: typeSize, appearance: appearance) ?? ChassisDefaults.tokens.resolved(solid, reduceMotion: reduceMotion)
        let ctx = ChassisLockGate.context(tokens: tokens, send: send, lock: lock)
        // nil: no theme. Change 248: a theme's skins at every size; above the limit only the renderer and ground give way.
        let slots: FindSlotViews? = theme.map { Self.slotViews(model, skins: $0.skins, ctx: ctx) }
        let arranged = theme.flatMap { t in template.map { typeSize <= $0.textLimit($0.find, theme: t) } } ?? false
        ChassisScroll(isStatic: staticLayout) {
            Group {
                if arranged, let slots, let screen = template?.find.screen {
                    screen(model, ctx, slots)
                } else {
                    VStack(alignment: .leading, spacing: Space.m) {
                        if let slots {
                            slots.screenTitle
                            slots.search
                            slots.stationList
                        } else {
                            ChassisDefaults.findBoard(model, ctx)
                        }
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                }
            }
            .chassisLockGated(lock)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(ChassisGround(ground: arranged ? template?.find.ground : nil, ctx: ctx, solid: solid).ignoresSafeArea())
        .chassisA11yOverride()
    }

    /// Find a board's slot views, each reporting its `SlotID`.
    @MainActor public static func slotViews(_ model: FindBoardModel, skins: BoardSkins, ctx: SlotContext) -> FindSlotViews {
        FindSlotViews(
            screenTitle: AnyView(skins.screenTitle(model, ctx).reportsSlot(.screenTitle)),
            search: AnyView(skins.search(model, ctx).reportsSlot(.search)),
            stationList: AnyView(skins.stationList(model, ctx).reportsSlot(.stationList)))
    }
}

/// What the Chassis draws when no theme is set (system colours, plain text).
enum ChassisDefaults {
    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: .white, surface: .white, surfaceRaised: .white, textPrimary: .black, textSecondary: .gray,
            textOnAccent: .white, accent: .black, live: .black, warning: .black, danger: .black, info: .black,
            separator: .gray, boardBackground: .white, boardText: .black, boardAlert: .black),
        type: ThemeTypography(
            display: TypeRole(.system, .bold, .largeTitle), title: TypeRole(.system, .semibold, .title3),
            body: TypeRole(.system, .regular, .body), caption: TypeRole(.system, .regular, .caption),
            numerals: TypeRole(.monospaced, .bold, .body), board: TypeRole(.monospaced, .regular, .body)),
        shape: ThemeShape(radiusS: 6, radiusM: 10, radiusL: 16, stroke: 1), material: .solid)

    /// The accessible layout of the platform view (AR3): stacked text.
    @MainActor static func platformHero(_ m: PlatformViewModel, board: BoardModel, now: Date, send: @escaping (Intent) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // Back is in the theme's text colour like the rest of the hero (the system blue is 3.15:1 on Wayfinder's paper,
            // below 4.5); the chevron says it is a control.
            Button { send(.closePlatform) } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: "chevron.backward").accessibilityHidden(true)
                    Text(Phrase(.actionBack).text())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Phrase(.actionBack).text(.spoken))
            .a11yID(A11yID.boardPlatformBack)
            if let line = board.stateLine(now: now) {
                Text(line.text()).font(.headline).accessibilityLabel(line.text(.spoken))
            }
            Text(m.title.text()).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            // The direction rule (CLAUDE.md): the sign alone in regular type, else the worked-out bound in italics with its needle.
            if let d = m.direction { TripDirectionText(d) }
            if let c = m.coaches { Text(c.text()) }
            ForEach(m.rows) { r in
                VStack(alignment: .leading) {
                    Text(BoardFormat.clock(r.scheduled.value)).font(.title3.bold())
                    WholeWordText(r.destination.value) { $0.font(.headline) }
                    // Rows that head apart each carry their own direction (the platform has none to share).
                    if m.direction == nil, let d = r.direction { TripDirectionText(d).font(.subheadline) }
                    if let s = r.status { Text(s.text()) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(r.spokenLabel(now: now, source: m.provider))
            }
            ForEach(m.first?.callingPoints ?? []) { p in
                Text(p.name.value + " " + ((p.expected ?? p.scheduled).map { BoardFormat.clock($0.value) } ?? ""))
            }
        }
    }

    /// The accessible layout of find a board (AR3): title, system search field, plain list. Drawn on the theme's
    /// ground, so every colour is the theme's (R74): never a system colour. Each row has its mode glyph (R72, hidden
    /// from VoiceOver, which is told the mode in the row's label) and, for a bus stop, its stop letter and the flag's
    /// "towards" (R73), so two stops of one name read differently.
    @MainActor static func findBoard(_ m: FindBoardModel, _ ctx: SlotContext) -> some View {
        AccessibleFindBoard(model: m, ctx: ctx)
    }
}

/// The accessible layout of find a board. A view of its own so it can read the environment the ground is drawn in
/// (the contrast of the quieter text colour is judged there, ADR-026 tokens may differ by appearance).
struct AccessibleFindBoard: View {
    let model: FindBoardModel
    let ctx: SlotContext
    @Environment(\.self) private var env

    var body: some View {
        let colors = ctx.tokens.colors
        // Once, not per row: the theme's quieter text where it reads on the ground, else its primary.
        let secondary = ctx.tokens.readableSecondary(in: ctx.tokens.groundEnvironment(from: env))
        VStack(alignment: .leading, spacing: Space.s) {
            Text(model.title.text()).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            ChassisSearchField(model: model, send: ctx.send, promptColor: secondary)
                .padding(Space.xs)
                .frame(minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(colors.textPrimary))
            if let s = model.searchState { Text(s.text()).accessibilityLabel(s.text(.spoken)) }
            ForEach(model.sections, id: \.section) { s in
                if let t = s.section.title { Text(t.text()).font(.headline).accessibilityAddTraits(.isHeader) }
                ForEach(s.rows) { r in
                    Button { ctx.send(.openBoard(stationID: r.id, name: r.name.value)) } label: {
                        HStack(alignment: .top, spacing: Space.s) {
                            FindRowGlyph(glyph: r.glyph)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(r.name.value)
                                if let stop = r.stop { Text(stop.text()).font(.footnote) }
                                if let d = r.direction { TripDirectionText(d).font(.footnote) }
                                if let sub = r.walk?.text() ?? r.lines?.value {
                                    Text(sub).font(.footnote).foregroundStyle(secondary)
                                }
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(r.accessibilityLabel)
                    .accessibilityAddTraits(.isButton)
                    .a11yID(A11yID.findResult(r.id))
                }
            }
        }
        .chassisGroundText(ctx.tokens)
    }
}

/// The mode glyph that leads an accessible find row: one fixed width (scaled with the text) so the names line up
/// whatever the symbol, decorative (VoiceOver is told the mode by the row's label).
struct FindRowGlyph: View {
    let glyph: StationGlyph
    @ScaledMetric(relativeTo: .headline) private var width: CGFloat = 26

    var body: some View {
        Image(systemName: glyph.symbolName).font(.headline).frame(width: width, alignment: .center).accessibilityHidden(true)
    }
}

/// K82B (M0-P8-T-1): the one pending scroll to the trip's question.
/// Asked when the question appears, taken once after the layout has settled; a drag by the rider, the question going away or
/// the screen leaving cancels it, so the page is never pulled back against the rider.
public struct QuestionScrollPlan: Equatable, Sendable {
    public private(set) var pending: SlotID?
    private var left = false
    public init() {}
    /// nil (the question answered) withdraws any pending scroll; a second request replaces the first.
    public mutating func request(_ slot: SlotID?) { pending = left ? nil : slot }
    public mutating func userScrolled() { pending = nil }
    public mutating func cancel() { pending = nil }
    /// The screen is shown (again): requests count.
    public mutating func appear() { left = false }
    /// The screen left: nothing pending, and a request still on its way (onAppear defers one turn) is ignored.
    public mutating func leave() { left = true; pending = nil }
    /// The slot to scroll to now, once.
    public mutating func take() -> SlotID? { defer { pending = nil }; return pending }
}

/// A scroll view, or (Theme Lab) the content at the top of a plain frame.
struct ChassisScroll<Content: View>: View {
    let isStatic: Bool
    /// OBS-2: a slot to bring into view when this becomes non-nil (the trip's "End this trip?" question), whose view carries `.id(slot)`.
    let bringIntoView: SlotID?
    @ViewBuilder let content: Content
    /// Change 263: keeps the rider's place when content around it changes (see `ScrollAnchor.swift`).
    @State private var anchors = ScrollAnchorHolder()
    /// K82B: the one pending scroll to the question and the task that will perform it (both cancelled on a drag, on dismissal, on leaving).
    @State private var plan = QuestionScrollPlan()
    @State private var scrollTask: Task<Void, Never>?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.chassisFloatingBar) private var floatingBar

    init(isStatic: Bool, bringIntoView: SlotID? = nil, @ViewBuilder content: () -> Content) {
        self.isStatic = isStatic
        self.bringIntoView = bringIntoView
        self.content = content()
    }

    private func scrollToQuestion(_ proxy: ScrollViewProxy) {
        scrollTask?.cancel()
        plan.request(bringIntoView)
        guard bringIntoView != nil else { return }
        // K82B (M0-P8-T-1): the Traveler trip moves the question from the sheet to above the map in the same update, so a scroll
        // now would run against the old layout. One scroll, a moment later, once the new layout is in place; a drag, the
        // question going away or the screen leaving cancels it.
        scrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let slot = plan.take() else { return }
            withAnimation { proxy.scrollTo(slot, anchor: .bottom) }
        }
    }

    private func cancelScroll() {
        scrollTask?.cancel()
        scrollTask = nil
        plan.cancel()
    }

    private func leaveScroll() {
        cancelScroll()
        plan.leave()
    }

    var body: some View {
        if isStatic {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    content
                        .coordinateSpace(.named(ChassisScrollSpace.name))
                        #if canImport(UIKit)
                        .background(ScrollAnchorFinder(holder: anchors))
                        #endif
                }
                // U-2: the last row scrolls up clear of the floating tab bar (the TabView draws it over every tab's page).
                .contentMargins(.bottom, ChassisScrollLayout.bottomMargin(barShown: floatingBar, typeSize), for: .scrollContent)
                .onPreferenceChange(ChassisScrollAnchorKey.self) { anchors.layout($0) }
                // OBS-2: the slot's end (its buttons) lands in view (onChange runs after the view update that added the question).
                .onChange(of: bringIntoView) { _, _ in scrollToQuestion(proxy) }
                // A trip that opens already asking (relaunch mid-question, QA) gets no change event: scroll once it is laid out.
                .onAppear { plan.appear(); Task { @MainActor in scrollToQuestion(proxy) } }
                .onDisappear { leaveScroll() }
                // The rider's own drag wins over a scroll still waiting for the layout.
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                    if plan.pending != nil { cancelScroll() }
                })
            }
        }
    }
}

/// A horizontal row that scrolls (filter chips), or (Theme Lab) the row as
/// it starts, clipped. Themes use this instead of a horizontal ScrollView.
public struct ChassisHorizontalScroll<Content: View>: View {
    @Environment(\.chassisStaticLayout) private var staticLayout
    @ViewBuilder let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        if staticLayout {
            ClipToProposedWidth { content }.clipped()
        } else {
            // R136 (JB, 15 Oct): while locked only a page scrolls up and down; a chip row does not pan sideways. So the
            // row takes the disabled state from the lock gate (ChassisLockGate) with its chips: a disabled ScrollView
            // doesn't pan. (Before R136 the row stayed enabled so it kept panning.) The window shield blocks the
            // sideways pan as well (LockShieldPolicy).
            ScrollView(.horizontal, showsIndicators: false) { content }
        }
    }
}

/// Lays its one child out at its ideal width but reports only the width it
/// was offered, so a long row is cut at the screen edge instead of widening
/// the screen (Theme Lab's static chips).
struct ClipToProposedWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        return CGSize(width: proposal.width ?? ideal.width, height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: nil, height: bounds.height))
    }
}

/// The find-a-board search field (the `search` slot's control): typing
/// sends `setQuery`. Theme Lab draws it as its text, since a live text
/// field cannot be rendered to a PNG. Themes style it; the words are the
/// model's prompt.
public struct ChassisSearchField: View {
    let model: FindBoardModel
    let send: (Intent) -> Void
    /// The placeholder's colour when the field is drawn on a themed ground (the Chassis accessible layout); nil leaves
    /// the placeholder to the surrounding style, as a theme's own skin has always had it.
    let promptColor: Color?
    @Environment(\.chassisStaticLayout) private var staticLayout

    public init(model: FindBoardModel, send: @escaping (Intent) -> Void, promptColor: Color? = nil) {
        self.model = model
        self.send = send
        self.promptColor = promptColor
    }

    public var body: some View {
        if staticLayout {
            if let promptColor, model.query.value.isEmpty {
                Text(model.prompt.text()).foregroundStyle(promptColor).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(model.query.value.isEmpty ? model.prompt.text() : model.query.value)
                    .opacity(model.query.value.isEmpty ? 0.6 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let promptColor {
            TextField(text: query, prompt: Text(model.prompt.text()).foregroundStyle(promptColor)) { Text(model.prompt.text(.spoken)) }
                .autocorrectionDisabled()
                .accessibilityLabel(model.prompt.text(.spoken))
                .submitLabel(.go)
                .onSubmit(openTopHit)
                .a11yID(A11yID.findField)
        } else {
            TextField(model.prompt.text(), text: query)
                .autocorrectionDisabled()
                .accessibilityLabel(model.prompt.text(.spoken))
                .submitLabel(.go)
                .onSubmit(openTopHit)
                .a11yID(A11yID.findField)
        }
    }

    /// Return opens the first result (Change 229: one thumb, no reach for the row).
    private func openTopHit() {
        if let top = model.topHit { send(.openBoard(stationID: top.id, name: top.name.value)) }
    }

    private var query: Binding<String> { Binding(get: { model.query.value }, set: { send(.setQuery($0)) }) }
}
