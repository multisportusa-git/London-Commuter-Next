import Presentation
import Application
import Domain
import LookFeature
import SwiftUI

// Q4 (JB, 23 Oct): the landing page shown once per cold launch after the splash. A greeting ("Heya", editable in
// Settings), "Where to from here?", a bubble-style destination search, and bubbles of quick destinations. It hands the
// chosen place to the Planner tab through UserDefaults (`planner.prefillDestination`, and `planner.prefillStart` only when
// the rider changed the start from the current location); the Planner reads and clears them.

// MARK: - Model

/// The landing page's saved settings: the greeting and the bubbles' names, places and order. Robust to bad stored data.
public final class LandingConfig: ObservableObject {
    static let greetingKey = "landing.greeting"
    static let bubblesKey = "landing.bubbles"
    static let defaultGreeting = LandingRules.defaultGreeting

    private let defaults: any KeyValueStore

    @Published var greeting: String {
        didSet { defaults.set(greeting, forKey: Self.greetingKey) }
    }
    @Published var bubbles: [LandingBubble] {
        didSet {
            if let data = try? JSONEncoder().encode(bubbles) { defaults.set(data, forKey: Self.bubblesKey) }
        }
    }

public     init(defaults: any KeyValueStore = AppAmbient.standard) {
        self.defaults = defaults
        greeting = defaults.string(forKey: Self.greetingKey) ?? Self.defaultGreeting
        let stored = defaults.data(forKey: Self.bubblesKey).flatMap { try? JSONDecoder().decode([LandingBubble].self, from: $0) }
        bubbles = LandingRules.sanitised(stored)
    }

    /// The greeting drawn: empty or blank falls back to "Heya".
    var shownGreeting: String { LandingRules.shownGreeting(greeting) }

    func rename(_ id: String, to name: String) { bubbles = LandingRules.renamed(bubbles, id: id, to: name) }

    func resetToDefaults() {
        greeting = Self.defaultGreeting
        bubbles = LandingRules.defaultBubbles()
    }
}

// MARK: - Layout

/// Bubbles that wrap onto as many lines as they need.
private struct LandingFlow: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - The page

struct LandingView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @EnvironmentObject var config: LandingConfig
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Called when the landing page is finished with (Skip, or a place handed to the Planner).
    let onDone: () -> Void

    @State private var destination: String?
    /// nil = the current location; set when the rider changed the start.
    @State private var startName: String?
    @State private var showDestinationSearch = false
    @State private var showStartSearch = false
    @State private var showFavourites = false
    @State private var pickerBubble: LandingBubble?
    @State private var appeared = false

    private var style: LCStyle { LCStyle(settings: settings, scheme: scheme) }

    var body: some View {
        let s = style
        ZStack(alignment: .topTrailing) {
            s.tokens.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Spacer().frame(height: 56)
                    Text(config.shownGreeting)
                        .font(s.f(44, .bold))
                        .foregroundColor(s.tokens.ink)
                        .accessibilityAddTraits(.isHeader)
                        .reveal(appeared, delay: 0.05, reduceMotion: reduceMotion)
                    Text("Where to from here?")
                        .font(s.f(26, .semibold))
                        .foregroundColor(s.tokens.accent)
                        .reveal(appeared, delay: 0.2, reduceMotion: reduceMotion)

                    searchBubble(s)
                        .reveal(appeared, delay: 0.35, reduceMotion: reduceMotion)

                    if let destination {
                        VStack(alignment: .leading, spacing: 12) {
                            Button { showStartSearch = true } label: {
                                HStack(spacing: 6) {
                                    Text("From:").foregroundColor(s.tokens.muted)
                                    Text(startName ?? "Current location").foregroundColor(s.tokens.ink)
                                    Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).foregroundColor(s.tokens.muted)
                                }
                                .font(s.f(16, .medium))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().fill(s.tokens.surface))
                                .overlay(Capsule().stroke(s.tokens.divider, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .a11yID(A11yID.landingStart)
                            .accessibilityLabel("From \(startName ?? "current location")")
                            .accessibilityHint("Change where you start")

                            Button { open(destination) } label: {
                                Text("Plan to \(destination)")
                                    .font(s.f(16, .semibold))
                                    .foregroundColor(s.tokens.onFill)
                                    .padding(.horizontal, 20).padding(.vertical, 12)
                                    .background(Capsule().fill(s.tokens.fill))
                            }
                            .buttonStyle(.plain)
                            .a11yID(A11yID.landingGo)
                        }
                        .transition(.opacity)
                    }

                    LandingFlow(spacing: 10) {
                        ForEach(config.bubbles) { bubble in
                            Button { tap(bubble) } label: {
                                Text(bubble.name)
                                    .font(s.f(15, .medium))
                                    .foregroundColor(s.tokens.ink)
                                    .lineLimit(1)
                                    .padding(.horizontal, 16).padding(.vertical, 10)
                                    .background(Capsule().fill(s.tokens.surface))
                                    .overlay(Capsule().stroke(bubble.isFavourites ? s.tokens.accent : s.tokens.divider, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .a11yID(A11yID.landingBubble(bubble.id))
                        }
                    }
                    .reveal(appeared, delay: 0.5, reduceMotion: reduceMotion)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: onDone) {
                Text("Skip")
                    .font(s.f(15, .semibold))
                    .foregroundColor(s.tokens.muted)
                    .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .padding(.top, 8).padding(.trailing, 8)
            .a11yID(A11yID.landingSkip)
            .accessibilityLabel("Skip")
            .accessibilityHint("Go to the app")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { LandingTabBar(onDone: onDone) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear {
            // The lock covers everywhere: a relaunch with the lock on goes straight to the app.
            if settings.isLocked { onDone() }
            appeared = true
        }
        .sheet(isPresented: $showDestinationSearch) {
            StationSearchView(onSelect: { station in
                withAnimation { destination = station.name }
            })
            .environmentObject(settings).environment(location).environmentObject(commute)
        }
        .sheet(isPresented: $showStartSearch) {
            StationSearchView(onSelect: { station in startName = station.name })
                .environmentObject(settings).environment(location).environmentObject(commute)
        }
        .sheet(isPresented: $showFavourites) {
            LandingPlacePicker(title: "Favourites", places: settings.savedStations.map(\.name),
                               empty: "No saved stations yet. Save some from Near Me or Board.", style: style) { open($0) }
        }
        .sheet(item: $pickerBubble) { bubble in
            LandingPlacePicker(title: bubble.name, places: bubble.places, empty: "No places in this group. Add some in Settings.", style: style) { open($0) }
        }
    }

    private func searchBubble(_ s: LCStyle) -> some View {
        Button { showDestinationSearch = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(s.tokens.muted)
                Text(destination ?? "Search for a place")
                    .foregroundColor(destination == nil ? s.tokens.muted : s.tokens.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(s.f(17))
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(Capsule().fill(s.tokens.surface))
            .overlay(Capsule().stroke(s.tokens.divider, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .a11yID(A11yID.landingSearch)
        .accessibilityLabel(destination.map { "Destination: \($0)" } ?? "Search for a destination")
    }

    private func tap(_ bubble: LandingBubble) {
        if bubble.isFavourites {
            showFavourites = true
        } else if bubble.places.count == 1, let only = bubble.places.first {
            open(only)
        } else {
            pickerBubble = bubble
        }
    }

    /// Hands the place to the Planner (which reads and clears the keys), then leaves the landing page.
    private func open(_ place: String) {
        let defaults = AppAmbient.standard
        defaults.set(place, forKey: "planner.prefillDestination")
        if let startName, !startName.isEmpty { defaults.set(startName, forKey: "planner.prefillStart") }
        else { defaults.removeObject(forKey: "planner.prefillStart") }
        pickerBubble = nil
        showFavourites = false
        commute.selectedTab = .planner
        onDone()
    }
}

private extension View {
    /// v27-style arrival: each element fades and rises in turn (not with Reduce Motion).
    func reveal(_ on: Bool, delay: Double, reduceMotion: Bool) -> some View {
        opacity(on || reduceMotion ? 1 : 0)
            .offset(y: on || reduceMotion ? 0 : 14)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.5).delay(delay), value: on)
    }
}

/// A small sheet listing places; tapping one opens it.
private struct LandingPlacePicker: View {
    let title: String
    let places: [String]
    let empty: String
    let style: LCStyle
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if places.isEmpty {
                    Text(empty).font(style.f(15)).foregroundColor(style.tokens.muted).padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    List(places, id: \.self) { place in
                        Button { onPick(place) } label: {
                            Text(place).font(style.f(16)).foregroundColor(style.tokens.ink)
                        }
                        .listRowBackground(style.tokens.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(style.tokens.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Settings

/// Settings > Landing page: the greeting, each bubble's name and places, and the bubbles' order.
struct LandingSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var config: LandingConfig
    @Environment(\.colorScheme) private var colorScheme

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: colorScheme).tokens
    }

    var body: some View {
        List {
            Section {
                TextField(LandingConfig.defaultGreeting, text: $config.greeting)
                    .foregroundColor(tokens.ink)
                    .a11yID(A11yID.landingGreetingField)
            } header: {
                Text("Greeting").foregroundColor(tokens.muted)
            } footer: {
                Text("Left empty it says \u{201C}Heya\u{201D}.").foregroundColor(tokens.muted)
            }
            .listRowBackground(tokens.surface)

            Section {
                ForEach(Array(config.bubbles.enumerated()), id: \.element.id) { index, bubble in
                    HStack {
                        if bubble.isFavourites {
                            VStack(alignment: .leading) {
                                Text(bubble.name).foregroundColor(tokens.ink)
                                Text("Your saved stations (not editable)").font(.footnote).foregroundColor(tokens.muted)
                            }
                        } else {
                            NavigationLink(destination: LandingBubbleEditor(bubbleID: bubble.id)) {
                                VStack(alignment: .leading) {
                                    Text(bubble.name).foregroundColor(tokens.ink)
                                    Text("\(bubble.places.count) place\(bubble.places.count == 1 ? "" : "s")")
                                        .font(.footnote).foregroundColor(tokens.muted)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0)
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move \(bubble.name) up")
                            .a11yID(A11yID.landingMoveUp(bubble.id))
                        Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == config.bubbles.count - 1)
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move \(bubble.name) down")
                            .a11yID(A11yID.landingMoveDown(bubble.id))
                    }
                }
            } header: {
                Text("Bubbles").foregroundColor(tokens.muted)
            } footer: {
                Text("The order here is the order on the landing page.").foregroundColor(tokens.muted)
            }
            .listRowBackground(tokens.surface)

            Section {
                Button("Reset to defaults", role: .destructive) { config.resetToDefaults() }
                    .a11yID(A11yID.landingReset)
            }
            .listRowBackground(tokens.surface)
        }
        .settingsListGround(settings: settings, systemScheme: colorScheme, ground: tokens.background, separator: tokens.divider)
        .navigationTitle("Landing page")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard config.bubbles.indices.contains(index), config.bubbles.indices.contains(target) else { return }
        config.bubbles.swapAt(index, target)
    }
}

/// One bubble's name and places.
struct LandingBubbleEditor: View {
    let bubbleID: String
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var config: LandingConfig
    @Environment(\.colorScheme) private var colorScheme
    @State private var newPlace = ""
    @State private var draftName = ""

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: colorScheme).tokens
    }
    private var index: Int? { config.bubbles.firstIndex { $0.id == bubbleID } }

    var body: some View {
        List {
            if let index {
                Section {
                    TextField("Name", text: $draftName)
                        .onChange(of: draftName) { _, new in config.rename(bubbleID, to: new) }
                        .onSubmit { draftName = config.bubbles.first { $0.id == bubbleID }?.name ?? draftName }
                        .foregroundColor(tokens.ink)
                        .a11yID(A11yID.landingBubbleName)
                } header: {
                    Text("Name").foregroundColor(tokens.muted)
                }
                .listRowBackground(tokens.surface)

                Section {
                    ForEach(config.bubbles[index].places, id: \.self) { place in
                        Text(place).foregroundColor(tokens.ink)
                    }
                    .onDelete { offsets in
                        if config.bubbles.indices.contains(index) { config.bubbles[index].places.remove(atOffsets: offsets) }
                    }
                    HStack {
                        TextField("Add a place", text: $newPlace)
                            .foregroundColor(tokens.ink)
                            .submitLabel(.done)
                            .onSubmit(addPlace)
                            .a11yID(A11yID.landingAddPlaceField)
                        Button("Add", action: addPlace)
                            .disabled(newPlace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .buttonStyle(.borderless)
                            .a11yID(A11yID.landingAddPlace)
                    }
                } header: {
                    Text("Places").foregroundColor(tokens.muted)
                } footer: {
                    Text("One place opens the Planner straight away; several show a short list to choose from. Swipe to remove.")
                        .foregroundColor(tokens.muted)
                }
                .listRowBackground(tokens.surface)
            }
        }
        .settingsListGround(settings: settings, systemScheme: colorScheme, ground: tokens.background, separator: tokens.divider)
        .onAppear { draftName = config.bubbles.first { $0.id == bubbleID }?.name ?? "" }
        .onDisappear { draftName = config.bubbles.first { $0.id == bubbleID }?.name ?? draftName }
        .navigationTitle(index.map { config.bubbles[$0].name } ?? "Bubble")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func addPlace() {
        let t = newPlace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let index, config.bubbles.indices.contains(index) else { return }
        if !config.bubbles[index].places.contains(t) { config.bubbles[index].places.append(t) }
        newPlace = ""
    }
}

// MARK: - Standard button bar (Q5)

extension TabBarItem {
    var a11yID: String {
        switch self {
        case .nearMe: return A11yID.tabStations
        case .planner: return A11yID.tabPlanner
        case .commute: return A11yID.tabCommute
        case .board: return A11yID.tabBoard
        case .settings: return A11yID.tabSettings
        }
    }

    /// The tab a button opens; Commute has none of its own (it asks To Work or To Home first).
    var appTab: AppTab? {
        switch self {
        case .nearMe: return .nearby
        case .planner: return .planner
        case .commute: return nil
        case .board: return .board
        case .settings: return .settings
        }
    }
}

/// The same bar drawn on the landing page: a tap leaves the landing and opens that tab (Commute asks To Work / To Home).
/// M0-K81-theme-3: drawn by `FloatingTabBar` (CommuterFeatures) in the live look, like the main tabs.
struct LandingTabBar: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(AppPrefs.self) private var prefs
    private var stored: String { get { prefs.tabOrder } nonmutating set { prefs.tabOrder = newValue } }
    @Environment(\.colorScheme) private var scheme
    @State private var askDirection = false
    let onDone: () -> Void

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        let tokens = style.tokens
        FloatingTabBar(
            items: TabBarItem.parse(stored), selected: TabBarItem.selected(by: commute.selectedTab),
            colours: FloatingTabBar.Colours(accent: tokens.accent, ink: tokens.ink, surface: tokens.surface, edge: tokens.divider),
            labelFont: style.f(11, .medium), a11yID: { $0.a11yID }
        ) { item in
            if let tab = item.appTab { commute.selectedTab = tab; onDone() } else { askDirection = true }
        }
        .disabled(settings.isLocked)
        .confirmationDialog("Commute", isPresented: $askDirection, titleVisibility: .visible) {
            Button("To Work") { commute.choose(.toWork, location: location.directionFix(now: AppAmbient.now())); onDone() }
            Button("To Home") { commute.choose(.toHome, location: location.directionFix(now: AppAmbient.now())); onDone() }
            Button("To Custom Leg(s)") { commute.openCustomLegs(location: location.directionFix(now: AppAmbient.now())); onDone() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Settings > Button bar order: move a button up or down, or reset to the default order.
struct TabBarSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(AppPrefs.self) private var prefs
    private var stored: String { get { prefs.tabOrder } nonmutating set { prefs.tabOrder = newValue } }
    @Environment(\.colorScheme) private var colorScheme

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: colorScheme).tokens
    }

    var body: some View {
        let order = TabBarItem.parse(stored)
        List {
            Section {
                ForEach(Array(order.enumerated()), id: \.element) { index, item in
                    HStack {
                        Label(item.title, systemImage: item.symbol).foregroundColor(tokens.ink)
                        Spacer()
                        Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0)
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move \(item.title) up")
                            .a11yID(A11yID.tabOrderUp(item.rawValue))
                        Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == order.count - 1)
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Move \(item.title) down")
                            .a11yID(A11yID.tabOrderDown(item.rawValue))
                    }
                }
            } header: {
                Text("Left to right").foregroundColor(tokens.muted)
            } footer: {
                Text("The order of the buttons at the bottom, here and on the landing page.").foregroundColor(tokens.muted)
            }
            .listRowBackground(tokens.surface)

            Section {
                Button("Reset to default order", role: .destructive) { stored = TabBarItem.encode(TabBarItem.defaultOrder) }
                    .a11yID(A11yID.tabOrderReset)
            }
            .listRowBackground(tokens.surface)
        }
        .settingsListGround(settings: settings, systemScheme: colorScheme, ground: tokens.background, separator: tokens.divider)
        .navigationTitle("Button bar order")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func move(_ index: Int, by delta: Int) {
        guard let moved = ButtonBarOrder.move(TabBarItem.parse(stored), index: index, by: delta) else { return }
        stored = TabBarItem.encode(moved)
    }
}

// MARK: - Smart journey start (Q5)

/// JB 23 Oct: no GPS position (Home, Work or any other) starts a journey. At a TfL or rail stop the app only ASKS: with a
/// known route "start your commute?"; without one, line, direction and time as bubbles. Manual start always works, and
/// the whole feature is a Settings toggle (Settings > Commute > Smart journey start).
extension SmartStart {
    static let enabledKey = "journey.smartStart"
    static var isEnabled: Bool { AppAmbient.standard.object(forKey: enabledKey) as? Bool ?? true }
}

struct SmartStartSheet: View {
    let station: Station
    let knownDirection: CommuteDirection?
    let onClose: () -> Void

    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(\.tripRoot) private var tripRoot
    @Environment(\.colorScheme) private var scheme

    @State private var departures: [Departure] = []
    @State private var loaded = false
    @State private var showBubbles = false
    @State private var line: String?
    @State private var direction: String?
    @State private var note: String?

    private var tokens: ThemeTokens { LCStyle(settings: settings, scheme: scheme).tokens }
    private var lines: [String] { Array(Set(departures.map(\.line))).sorted() }
    private var directions: [String] {
        guard let line else { return [] }
        return Array(Set(departures.filter { $0.line == line }.map(SmartStart.directionName))).filter { !$0.isEmpty }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("You are at \(lcDisplayName(station.name))").font(.title3.weight(.bold)).foregroundColor(tokens.ink)
            if let knownDirection, !showBubbles {
                Text("Start your commute \(knownDirection == .toWork ? "to work" : "to home")?").foregroundColor(tokens.ink)
                bubble("Yes, start") { commute.choose(knownDirection, location: location.directionFix(now: AppAmbient.now())); onClose() }
                bubble("Somewhere else") { showBubbles = true }
            } else if !loaded {
                ProgressView()
            } else if departures.isEmpty {
                Text("No services found here right now.").foregroundColor(tokens.muted)
            } else {
                Text("Which line?").foregroundColor(tokens.muted)
                row(lines, selected: line) { line = $0; direction = nil }
                if line != nil {
                    Text("Which direction?").foregroundColor(tokens.muted)
                    row(directions, selected: direction) { direction = $0 }
                }
                if let line, let direction {
                    Text("When?").foregroundColor(tokens.muted)
                    row(SmartStart.timeChoices.map(\.label), selected: nil) { label in
                        let minutes = SmartStart.timeChoices.first { $0.label == label }?.minutes ?? 0
                        start(line: line, direction: direction, minutes: minutes)
                    }
                }
            }
            if let note { Text(note).font(.footnote).foregroundColor(tokens.muted) }
            Spacer(minLength: 0)
            Button("Not now") { onClose() }.foregroundColor(tokens.muted)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .task {
            let all = (try? await AppAmbient.broker.fetchArrivals(for: station.id)) ?? []
            departures = all
            loaded = true
        }
    }

    private func start(line: String, direction: String, minutes: Int) {
        guard let dep = SmartStart.pick(departures, line: line, direction: direction, minutes: minutes) else {
            note = "Nothing on that line and direction in that time."
            return
        }
        if let bridge = tripRoot?.bridge, bridge.isAvailable {
            bridge.track(station: station, departure: dep)
            onClose()
        } else {
            note = "Tracking is not available right now; start from the Board."
        }
    }

    private func row(_ items: [String], selected: String?, _ tap: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack { ForEach(items, id: \.self) { item in bubble(item, chosen: item == selected) { tap(item) } } }
        }
    }

    private func bubble(_ title: String, chosen: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundColor(chosen ? tokens.onFill : tokens.accent)
                .background(Capsule().fill(chosen ? tokens.fill : tokens.accent.opacity(0.15)))
        }
        .buttonStyle(.plain)
    }
}
