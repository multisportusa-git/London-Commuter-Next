import Application
import Domain
import SwiftUI

/// The Station Board in the Chassis accessible layout (S3.2): every board
/// slot as plain stacked text in system styles. It draws only with no theme
/// (Change 248: a chosen theme draws its own skins at every size, in one
/// column above its limit, stacked at the accessibility sizes, AR3). It holds no data of its own:
/// the model comes down, intents go up (ADR-006).
///
/// With Increase Contrast or Reduce Transparency on, everything is drawn in
/// the two solid colours (list and row backgrounds included); with Reduce
/// Motion on, rows do not animate.
public struct BoardChassisView: View {
    public let model: BoardModel
    public let send: (Intent) -> Void
    public let refresh: @Sendable () async -> Void
    @Environment(\.solidContrast) private var solid
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.chassisFloatingBar) private var floatingBar
    @Environment(\.chassisClock) private var clock
    @Environment(\.appLock) private var lock
    @Environment(\.colorScheme) private var scheme

    /// At accessibility sizes every part of a row has its own line (AR3,
    /// spec 4: time / destination+direction / platform / status); below
    /// them, parts that fit share a line.
    private var lineLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }

    public init(model: BoardModel, send: @escaping (Intent) -> Void, refresh: @escaping @Sendable () async -> Void) {
        self.model = model
        self.send = send
        self.refresh = refresh
    }

    public var body: some View {
        if staticLayout {
            // Theme Lab: the same sections, stacked (no List to render).
            VStack(alignment: .leading, spacing: Space.m) { sections.chassisLockGated(lock) }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(ChassisSystemGround(solid: solid, paper: true))
                .chassisA11yOverride()
        } else {
            list
        }
    }

    private var list: some View {
        List { sections.chassisLockGated(lock) }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(solid == nil ? .automatic : .hidden)
        // U-2: the last row clears the floating tab bar.
        .contentMargins(.bottom, ChassisScrollLayout.bottomMargin(barShown: floatingBar, typeSize), for: .scrollContent)
        .background(solid?.background ?? .clear)
        .refreshable { await ChassisLockGate.refresh(refresh, lock: lock)() }
        .chassisA11yOverride()
        .chassisAnimation(.default, value: model.rows.map(\.id))
    }

    @ViewBuilder private var sections: some View {
            lockRow
            header
            if !model.notices.isEmpty {
                Section { ServiceNoticeSlot(model.notices) }
            }
            if model.tabs.count > 1 { tabs }
            if model.filters.count > 1 && model.selectedTab != .platforms { filters }
            stateSection
            switch model.selectedTab {
            case .platforms:
                ForEach(model.platformGroups) { g in
                    Section {
                        ForEach(g.rows) { row($0) }
                    } header: {
                        lineLayout {
                            Text(g.heading.text())
                            if let d = g.direction { TripDirectionText(d) }
                        }
                        .foregroundStyle(primary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(g.spoken())
                    }
                }
            case .departures, .arrivals:
                Section {
                    ForEach(model.rows) { row($0) }
                }
            }
            if !model.messages.isEmpty { messages }
            footer
    }

    // Solid colours replace the system's grey styles under the override.
    private var primary: Color { solid?.foreground ?? .primary }
    // R94 (Change 157): the system's `.secondary` is under 4.5:1 in light mode; this reads in both.
    private var secondary: Color { solid?.foreground ?? ChassisSystemText.secondary }
    private var rowBackground: Color? { solid?.background }

    // MARK: the lock (G4)

    /// The lock control above the header (G4): with no theme the board is a system list, so it is the list's first row.
    private var lockRow: some View {
        Section { ChassisLockBar(.board, tint: primary, send: send) }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
    }

    // MARK: boardHeader

    private var header: some View {
        Section {
            Button { send(.search) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.station.value)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.6)
                        .font(.title2.bold())
                        .foregroundStyle(primary)
                    // The data's age ticks (R43): never the clock of the fetch.
                    ChassisTick { date in
                        if let source = model.sourceLine(now: date) {
                            Text(source.text())
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(secondary)
                                .accessibilityLabel(source.text(.spoken))
                        }
                    }
                }
            }
            .accessibilityHint(Phrase(.boardSearchPrompt).text(.spoken))
            .a11yID(A11yID.boardSearch)
        }
        .listRowBackground(rowBackground)
    }

    // MARK: boardTabs

    @ViewBuilder private var tabs: some View {
        if staticLayout {
            // Theme Lab: a segmented control cannot be rendered to a PNG.
            lineLayout {
                ForEach(model.tabs, id: \.self) { tab in
                    Text(model.tabPhrase(tab).text()).fontWeight(tab == model.selectedTab ? .bold : .regular)
                }
            }
        } else {
            segmentedTabs
        }
    }

    private var segmentedTabs: some View {
        Section {
            if typeSize >= .xLarge {
                // The system's segmented control cuts a label that does not fit its segment (KL, P1-C-3): from xLarge the
                // tabs are buttons that share a line while they fit and stack when they do not.
                ChassisTabRow(spacing: 8) {
                    ForEach(model.tabs, id: \.self) { tab in
                        let on = tab == model.selectedTab
                        Button { send(.selectTab(tab)) } label: {
                            ChassisTabLabel(selected: on, selectedWeight: .bold) { Text(model.tabPhrase(tab).text()).fontWeight($0) }
                                .foregroundStyle(primary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .padding(.horizontal, 8)
                                .overlay(Capsule().stroke(primary, lineWidth: on ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .a11yID(A11yID.boardTabs)
            } else {
                ChassisSegmented(
                    model.tabs.map { ChassisSegmented<BoardTab>.Option(tag: $0, label: model.tabPhrase($0).text(), spoken: model.tabPhrase($0).text(.spoken)) },
                    selection: Binding(get: { model.selectedTab }, set: { send(.selectTab($0)) }),
                    colours: .system(solid: solid, scheme: scheme),
                    accessibilityLabel: Phrase(.journeyBoard).text())
                .a11yID(A11yID.boardTabs)
            }
        }
        .listRowBackground(rowBackground)
    }

    // MARK: boardFilters

    private var filters: some View {
        Section {
            ChassisHorizontalScroll {
                HStack {
                    ForEach(model.filters, id: \.self) { f in
                        let selected = f == model.selectedFilter
                        Button { send(.setFilter(f)) } label: {
                            Text(model.filterText(f))
                                .fontWeight(selected ? .bold : .regular)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .overlay(Capsule().stroke(primary, lineWidth: selected ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(primary)
                        .accessibilityLabel(model.filterText(f, .spoken))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .a11yID(A11yID.boardFilter(f.a11yKey))
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .listRowBackground(rowBackground)
    }

    // MARK: states (ticks: a stale age counts up)

    @ViewBuilder
    private var stateSection: some View {
        if model.stateLine(now: clock.now()) != nil {
            Section {
                ChassisTick { date in
                    if let line = model.stateLine(now: date) {
                        HStack {
                            Text(line.text())
                                .font(.headline)
                                .foregroundStyle(primary)
                                .accessibilityLabel(line.text(.spoken))
                            Spacer()
                            if case .failed = model.content {
                                Button { send(.retry) } label: { Image(systemName: "arrow.clockwise") }
                                    .foregroundStyle(primary)
                                    .accessibilityLabel(Phrase(.stateFailed, ["provider": .phrase(model.provider)]).text(.spoken))
                                    .a11yID(A11yID.boardRetry)
                            }
                        }
                    }
                }
            }
            .listRowBackground(rowBackground)
        }
    }

    // MARK: board (one row = time / destination+direction / platform / status, AR3)

    private func row(_ r: BoardRowModel) -> some View {
        let expanded = model.expandedRowID == r.id
        return VStack(alignment: .trailing, spacing: 0) {
            rowContent(r)
            // "Stops": the calling points, inline; a tap on the row itself follows the vehicle (R89).
            StopsControl(row: r, expanded: expanded, font: .footnote.bold(), color: primary, send: send)
        }
        .listRowBackground(rowBackground)
    }

    private func rowContent(_ r: BoardRowModel) -> some View {
        let expanded = model.expandedRowID == r.id
        let source = model.sourceLine(now: clock.now()) ?? model.provider
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(BoardFormat.clock(r.scheduled.value))
                    .font(.title3.monospacedDigit().bold())
                    .strikethrough(r.isCancelled)
                Spacer()
                if !r.isCancelled {
                    // Only the countdown ticks, not the whole list.
                    ChassisTick { date in
                        Text(r.countdown(now: date).text())
                            .font(.title3.monospacedDigit())
                    }
                }
            }
            lineLayout {
                WholeWordText(r.destination.value) { $0.font(.headline) }
                // Sign word regular and first; the worked-out heading italic, with its arrow (CLAUDE.md).
                if let d = r.direction { TripDirectionText(d).font(.subheadline.bold()) }
            }
            ForEach(Array(r.vias.enumerated()), id: \.offset) { _, via in
                Text(via.value).font(.subheadline).foregroundStyle(secondary)
            }
            if let origin = r.origin { Text(origin.text()).font(.subheadline) }
            lineLayout {
                Text((r.platformChange ?? r.platformPhrase).text())
                    .font(.subheadline.bold())
                if let status = r.status { Text(status.text()).font(.subheadline) }
                if let coaches = r.coaches { Text(coaches.text()).font(.subheadline).foregroundStyle(secondary) }
            }
            if let bus = r.replacementBus { Text(bus.text()).font(.subheadline.bold()) }
            if let terminus = r.terminus { Text(terminus.text()).font(.subheadline).foregroundStyle(secondary) }
            if let location = r.currentLocation { Text(location.value).font(.footnote).foregroundStyle(secondary) }
            if let reason = r.reason { Text(reason.value).font(.footnote) }
            if let u = r.uncertainty { Text(u.text()).font(.footnote).foregroundStyle(secondary) }
            WholeWordText(r.line.value) { $0.font(.footnote).foregroundStyle(secondary) }
            if expanded && !r.callingPoints.isEmpty { callingPoints(r) }
        }
        .foregroundStyle(primary)
        // Every line at its full height; a word longer than the line shrinks
        // a little rather than being cut (largest text sizes).
        .fixedSize(horizontal: false, vertical: true)
        .minimumScaleFactor(0.6)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { send(r.tapIntent) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spokenLabel(now: clock.now(), source: source, expanded: expanded))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(model.hint?.text(.spoken) ?? "")
        .accessibilityAction { send(r.tapIntent) }
        .a11yID(A11yID.boardRow(r.id))
    }

    // MARK: callingPoints

    private func callingPoints(_ r: BoardRowModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(r.callingPoints) { c in
                HStack {
                    Text(c.name.value).strikethrough(c.cancelled)
                    Spacer()
                    if let t = c.expected ?? c.scheduled {
                        Text(BoardFormat.clock(t.value)).monospacedDigit()
                    }
                }
                .font(.footnote)
            }
        }
        .padding(.top, 4)
    }

    // MARK: boardMessages

    private var messages: some View {
        Section {
            ForEach(Array(model.messages.enumerated()), id: \.offset) { _, m in
                Text(m.value).font(.footnote).foregroundStyle(primary)
                    .listRowBackground(rowBackground)
            }
        }
    }

    // MARK: boardFooter (ticks: "Updated 30 s")

    private var footer: some View {
        Section {
            ChassisTick { date in
                if let updated = model.updated(now: date) {
                    Text(updated.text())
                        .font(.footnote)
                        .foregroundStyle(secondary)
                        .accessibilityLabel(updated.text(.spoken))
                }
            }
            if let hint = model.hint {
                Text(hint.text()).font(.footnote).foregroundStyle(secondary)
                    .accessibilityLabel(hint.text(.spoken))
            }
        }
        .listRowBackground(rowBackground)
    }
}
