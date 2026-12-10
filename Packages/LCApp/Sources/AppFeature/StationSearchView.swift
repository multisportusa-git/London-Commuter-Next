import Domain
import Presentation
import Application
import SwiftUI
import MapKit
import UIKit

/// Real station search, backed by the broker's `/v1/stations/search`
/// endpoint (which proxies TfL — the app never calls TfL directly).
/// Replaces the old hardcoded 3-station test picker.
///
/// Unified onto ThemeManager.tokens (JB, 2026-10-05): this sheet used
/// to render in plain system colors (.primary/.secondary/.gray) with
/// no app branding at all, so it felt like a different app from
/// whichever screen presented it (ContentView or RouteSetupView, both
/// already theme-reactive). It now tracks the live Theme/Palette and
/// carries the same CommuterMark wordmark used elsewhere.
///
/// List|Map toggle added (Apple Maps integration, build 7 — see
/// apple-maps-implementation-plan.md §2.6). The list states below are
/// unchanged from build 6; Map is new and reuses the same `onSelect`
/// closure so picking a station behaves identically either way.
struct StationSearchView: View {
    let onSelect: (Station) -> Void
    /// When false, selecting a station calls `onSelect` without
    /// dismissing the sheet — used by My Stations' "Add station" flow
    /// (manual multi-station entry, 2026-10-06) so the person can add
    /// several stations in one visit instead of being kicked back out
    /// after the first pick. Defaults to true, so every existing call
    /// site (pick-my-board-station, pick-a-destination) keeps its
    /// original single-select-then-dismiss behavior unchanged.
    var dismissesOnSelect: Bool = true

    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var results: [Station] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// One line under the list when the broker could not add its rows (Change 229): the stations shown are all there is.
    @State private var listNotice: String?
    /// Whether Return may open the first result (not a guess at a typo).
    @State private var topIsSure = false
    /// Change 244 (R277): a QA launch records into the scratch, never the rider's prefs.
    private let recents: RecentStations = AppAmbient.recents
    @State private var searchTask: Task<Void, Never>?
    @State private var mode: ViewMode = .list
    @State private var nearby: [Station] = []
    /// One-time visual cue for the List|Map toggle — product audit
    /// 2026-10-06, fix B: the Map mode (and the Nearby-stations feature
    /// behind it) had no affordance anywhere else in the app pointing to
    /// it, so a person doing the obvious thing (typing a station name)
    /// would never notice it exists. Not a tour, just a one-time nudge
    /// that disappears the first time Map is actually used, persisted
    /// via `@AppStorage` so it only ever shows once per install.
    @Environment(AppPrefs.self) private var prefs
    private var hasSeenMapToggle: Bool { get { prefs.hasSeenMapToggle } nonmutating set { prefs.hasSeenMapToggle = newValue } }

    /// M0-K81 (theme-2): the sheet draws in the live look and Appearance (Classic: the legacy palette), so it agrees with
    /// the window's pinned scheme and its system chrome (Cancel pill, segmented control, search field).
    private var screen: ThemeManager.Resolved { ThemeManager.resolved(settings: settings, scheme: systemScheme) }
    private var tokens: ThemeTokens { screen.tokens }
    private var isDarkMap: Bool { screen.isDark }

    /// Pins shown on the map: a typed query always shows search results
    /// (same data the List mode shows), regardless of location state;
    /// an empty query shows the nearby list, which is empty when
    /// location access isn't available yet — never a crash, just no
    /// pins (the denied/restricted banner explains why).
    private var mapStations: [Station] {
        query.isEmpty ? nearby : results
    }
    private static let londonFallback = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
        latitudinalMeters: 8000, longitudinalMeters: 8000
    )

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // K81 follow-up: the system's segmented control draws its selected segment itself; this one draws the derived
                // fill and words (`ThemeTokens.fill` / `onFill`), 4.5:1 or better in every look.
                ChassisSegmented(
                    ViewMode.allCases.map { ChassisSegmented<ViewMode>.Option(tag: $0, label: $0.label) },
                    selection: $mode,
                    colours: SegmentedColours(selectedFill: tokens.fill, selectedText: tokens.onFill, text: tokens.ink,
                                              track: tokens.surface, edge: tokens.divider),
                    font: .system(size: 15, weight: .semibold), accessibilityLabel: "View")
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, mode == .list && !hasSeenMapToggle ? 2 : 4)
                .background(tokens.background)

                if mode == .list && !hasSeenMapToggle {
                    Button {
                        mode = .map
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "map")
                                .font(.system(size: 11, weight: .bold))
                            Text("Tip: switch to Map to see stations near you and their walk time")
                                .font(.system(size: 11.5, weight: .medium))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(tokens.accent)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                    }
                    .buttonStyle(.plain)
                }

                Group {
                    switch mode {
                    case .list:
                        listBody
                    case .map:
                        mapBody
                    }
                }
            }
            .background(tokens.background)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        BrandMark(size: 16)
                        (Text("Find a ").foregroundColor(tokens.ink) + Text("Station").fontWeight(.bold).foregroundColor(tokens.wordmarkAccent))
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(dismissesOnSelect ? "Cancel" : "Done") { dismiss() }
                        .tint(tokens.accent)
                }
            }
        }
        .searchable(text: $query, prompt: "Station name")
        // Change 229: Return opens the first result (one thumb, no reach for the row).
        .onSubmit(of: .search) {
            if let first = ReturnKey.target(rows: results, topIsSure: topIsSure) { selectStation(first) }
        }
        .onChange(of: query) { newValue in
            scheduleSearch(for: newValue)
        }
        .onChange(of: mode) { newMode in
            guard newMode == .map else { return }
            hasSeenMapToggle = true
            location.requestIfNeeded()
            Task { await refreshNearbyIfNeeded() }
        }
        .task(id: location.location) {
            await refreshNearbyIfNeeded()
        }
    }

    private var listBody: some View {
        Group {
            if isLoading {
                ProgressView()
                    .tint(tokens.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(tokens.background)
            } else if let errorMessage {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(Color(hex: "#C0392B"))
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundColor(tokens.muted)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tokens.background)
            } else if results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundColor(tokens.muted)
                    Text(query.isEmpty ? "Search for a station" : "No matching stations")
                        .font(.subheadline)
                        .foregroundColor(tokens.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tokens.background)
            } else {
                List(results) { station in
                    // Visible confirmation for the non-dismissing "Add
                    // station" flow (My Stations, 2026-10-06): without
                    // this, tapping a result in that mode did nothing
                    // the person could see (no dismiss, no change to
                    // the still-visible results list), so it read as a
                    // dead tap even though `onSelect` had actually
                    // fired and saved the station. Only relevant when
                    // `dismissesOnSelect` is false — the single-select
                    // call sites dismiss immediately, so this would
                    // never be visible there anyway.
                    let isAdded = !dismissesOnSelect
                        && settings.savedStations.contains(where: { $0.id == station.id })
                    Button {
                        selectStation(station)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(station.name)
                                    .foregroundColor(tokens.ink)
                                Text(StationSearchCleanup.label(for: station))
                                    .font(.caption)
                                    .foregroundColor(tokens.muted)
                            }
                            .padding(.vertical, 2)
                            if isAdded {
                                Spacer()
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(tokens.accent)
                            }
                        }
                    }
                    .disabled(isAdded)
                    .listRowBackground(tokens.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(tokens.background)
                .safeAreaInset(edge: .bottom) {
                    // Change 229: the broker could not add its rows (bus stops): the stations above are all there is.
                    if let listNotice {
                        Text(listNotice)
                            .font(.footnote)
                            .foregroundColor(tokens.muted)
                            .frame(maxWidth: .infinity)
                            .padding(10)
                            .background(tokens.surface)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var mapBody: some View {
        switch location.status {
        case .denied, .restricted:
            ZStack(alignment: .bottom) {
                StationMapView(stations: mapStations, userLocation: nil,
                                palette: MapPalette(tokens: tokens, isDark: isDarkMap),
                                onSelect: selectStation, fallbackRegion: Self.londonFallback)
                locationDeniedBanner
            }
        default:
            StationMapView(stations: mapStations, userLocation: location.location,
                            palette: MapPalette(tokens: tokens, isDark: isDarkMap),
                            onSelect: selectStation, fallbackRegion: Self.londonFallback)
        }
    }

    private var locationDeniedBanner: some View {
        VStack(spacing: 8) {
            Text("Turn on Location in Settings to see nearby stations")
                .font(.caption)
                .foregroundColor(tokens.ink)
                .multilineTextAlignment(.center)
            Button("Open Settings") {
                if let url = URL(string: AppAmbient.settingsURLString) {
                    openURL(url)
                }
            }
            .font(.caption.bold())
            .foregroundColor(tokens.accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(tokens.surface.opacity(0.95))
    }

    private func selectStation(_ station: Station) {
        recents.record(station)
        onSelect(station)
        if dismissesOnSelect {
            dismiss()
        }
    }

    @MainActor
    private func refreshNearbyIfNeeded() async {
        guard mode == .map, query.isEmpty, let fix = location.location else { return }
        do {
            nearby = try await AppAmbient.broker.fetchNearbyStations(
                lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                radius: settings.nearbyRadiusM, types: settings.nearbyTypesQueryParam)
        } catch {
            // Nearby is supplementary to search, not the screen's main
            // function — a failed fetch here leaves the map showing no
            // pins rather than replacing the whole Map tab with an error
            // state the way a failed *search* does in listBody.
        }
    }

    /// What the ranker knows (Change 229): saved and recent stations, and where the phone is.
    private var searchContext: StationSearchContext {
        let here = location.location?.coordinate
        return StationSearchContext(favouriteIDs: Set(settings.savedStations.map(\.id)),
                                    recentIDs: recents.load().map(\.id), lat: here?.latitude, lon: here?.longitude)
    }

    /// Change 229 (JB: "route the legacy Stations search through the new ranker"): from two letters the app's own
    /// station list answers at once, typos and short names included, ranked; the broker's answer (bus stops, and
    /// anything the list lacks) follows below it, debounced so every keystroke doesn't fire a broker request, and
    /// asked for the name the query was read as.
    private func scheduleSearch(for text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard SearchText.isSearchable(trimmed) else {
            results = []
            errorMessage = nil
            isLoading = false
            return
        }
        let answer = AppAmbient.search?.local(trimmed, context: searchContext)
        let local = answer?.stations ?? []
        results = StationSearchCleanup.clean(local, enabledModes: settings.enabledModes)
        errorMessage = nil
        isLoading = results.isEmpty
        topIsSure = answer?.topIsSure ?? false
        listNotice = nil
        let ask = answer?.brokerQuery ?? trimmed
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms debounce
            guard !Task.isCancelled else { return }
            await performSearch(ask, also: answer?.alsoAsk, ifEmpty: answer?.askIfEmpty, query: trimmed, local: local)
        }
    }

    @MainActor
    private func performSearch(_ ask: String, also: String?, ifEmpty: String?, query text: String, local: [Station]) async {
        // The tidy-up applies to the local rows first, so a hub the settings hide is not also dropped from the broker's.
        let shown = StationSearchCleanup.clean(local, enabledModes: settings.enabledModes)
        do {
            var stations = try await AppAmbient.broker.searchStations(query: ask)
            // The query as typed, always; then the name it was read as, for an alias too, or when the typed query finds
            // nothing (TfL's search has no typo tolerance). A failure of the second leaves the first's answer.
            if let name = also ?? (stations.isEmpty ? ifEmpty : nil), !Task.isCancelled,
               let more = try? await AppAmbient.broker.searchStations(query: name) {
                let have = Set(stations.map(\.id))
                stations += more.filter { !have.contains($0.id) }
            }
            guard !Task.isCancelled else { return }
            // The local rows stay first, as they were; the broker's own copies of them are dropped.
            let merged = AppAmbient.search.map { $0.merge(local: shown, broker: stations, query: text).map { $0.station } } ?? stations
            results = StationSearchCleanup.clean(merged, enabledModes: settings.enabledModes)
            listNotice = nil
        } catch {
            guard !Task.isCancelled else { return }
            if shown.isEmpty {
                errorMessage = (error as? BrokerError)?.errorDescription ?? "Unknown error: \(error.localizedDescription)"
            } else {
                // Stations from the app's own list stay, said to be all there is (data honesty: bus stops are missing).
                let offline = (error as? URLError)?.code == .notConnectedToInternet || (error as? URLError)?.code == .networkConnectionLost
                listNotice = (offline ? CopyKey.stateOfflineStationsOnly : CopyKey.stateSearchFailed).text()
            }
        }
        if !Task.isCancelled { isLoading = false }
    }
}

/// List vs Map toggle (Apple Maps integration, build 7).
enum ViewMode: String, CaseIterable, Identifiable {
    case list, map
    var id: Self { self }
    var label: String { self == .list ? "List" : "Map" }
}

#Preview {
    StationSearchView(onSelect: { _ in })
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
        .environment(RiderLocation(request: {}))
}

/// Station search tidy-up: the pure part (names, which results have a
/// board) is in CommuterCore; the Settings-dependent filtering stays here.
extension StationSearchCleanup {
    /// TransitMode's rawValue vocabulary ("rail") differs from the
    /// broker's own mode strings in Station.modes ("national-rail") —
    /// this is the one place that difference needs bridging, to compare
    /// a result's modes against Settings' enabled set.
    private static func brokerToken(for mode: TransitMode) -> String {
        mode == .rail ? "national-rail" : mode.rawValue
    }

    /// Whether a result matches Settings' enabled transit-mode toggles.
    /// nil `enabledModes` (no filter requested — e.g. a preview, or a
    /// future caller that doesn't have Settings handy) always matches.
    /// A result with no `modes` field at all (older broker) also always
    /// matches, the same lenient fallback `isBoardStation` above takes —
    /// there's nothing here to filter against.
    static func matchesEnabledModes(_ s: Station, enabledModes: Set<TransitMode>?) -> Bool {
        guard let enabledModes else { return true }
        let enabledTokens = Set(enabledModes.map(brokerToken))
        if isNationalRailCRS(s.id) { return enabledTokens.contains("national-rail") }
        guard let modes = s.modes else { return true }
        return !Set(modes).isDisjoint(with: enabledTokens)
    }

    /// Change 229: the tidy-up is CommuterCore's `tidy`, which keeps each bus stop's letter and "towards" and both
    /// sides of a road (rebuilding rows from id, name and modes lost the side, and dropped the second side as a
    /// duplicate of the first, so the one left could be the wrong way).
    static func clean(_ raw: [Station], enabledModes: Set<TransitMode>? = nil) -> [Station] {
        tidy(raw) { matchesEnabledModes($0, enabledModes: enabledModes) }
    }

    /// e.g. "Underground · Elizabeth line · Overground", "National Rail".
    static func label(for s: Station) -> String {
        // A bus stop says which side of the road it is (Change 96).
        if let side = s.sideLabel { return "Bus · \(side)" }
        if isNationalRailCRS(s.id) { return "National Rail" }
        // Change 229: the official line names when the app's own list has them, so the two Edgware Roads differ.
        if let lines = s.lines, !lines.isEmpty { return lines.joined(separator: " · ") }
        if let modes = s.modes, !modes.isEmpty {
            let names: [String: String] = ["tube": "Underground", "elizabeth-line": "Elizabeth line",
                                           "overground": "Overground", "dlr": "DLR", "tram": "Tram",
                                           "bus": "Bus", "national-rail": "National Rail",
                                           "river-bus": "River Bus", "cable-car": "Cable car"]
            return modes.compactMap { names[$0] }.joined(separator: " · ")
        }
        if s.id.hasPrefix("HUB") { return "Interchange" }
        if s.id.hasPrefix("940GZZLU") { return "Underground" }
        if s.id.hasPrefix("940GZZDL") { return "DLR" }
        if s.id.hasPrefix("940GZZCR") { return "Tram" }
        if s.id.hasPrefix("910G") { return "Rail" }
        return "Station"
    }
}

/// Manual multi-station entry (product request, 2026-10-06) — a
/// person's saved list of commuter stations, separate from the single
/// `lastStation`/board concept everywhere else in this app. Lives in
/// the new "Stations" tab (see `ContentView.stationsTab`). Tapping a
/// row sets it as the live board's station (same `onSelect` contract
/// `StationSearchView` has always used); "+" opens Station Search in
/// its non-dismissing "Add" mode so several stations can be added in
/// one visit, and swipe-to-delete removes one.
struct MyStationsView: View {
    let currentStationId: String
    let onSelect: (Station) -> Void

    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var systemScheme
    @State private var showAddStation = false

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }

    var body: some View {
        Group {
            if settings.savedStations.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(settings.savedStations) { station in
                        Button {
                            onSelect(station)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(station.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(tokens.ink)
                                    if let modes = station.modes, !modes.isEmpty {
                                        Text(modes.joined(separator: ", ").capitalized)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(tokens.muted)
                                    }
                                }
                                Spacer()
                                if station.id == currentStationId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(tokens.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        // KS4 sweep: the row sits on the look's surface, not the system's list row.
                        .listRowBackground(tokens.surface)
                    }
                    .onDelete { offsets in
                        settings.removeSavedStations(at: offsets)
                    }
                }
                .listStyle(.plain)
                .settingsListGround(settings: settings, systemScheme: systemScheme, ground: tokens.background,
                                    separator: tokens.divider)
            }
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Stations")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showAddStation = true
                } label: {
                    Image(systemName: "plus")
                        .foregroundColor(tokens.accent)
                }
            }
        }
        .sheet(isPresented: $showAddStation) {
            // onSelect is StationSearchView's first (unlabeled-at-call-site
            // via trailing closure) property, so it must come first/last
            // consistently — can't mix a labeled dismissesOnSelect: before
            // a trailing closure for onSelect (confirmed via a real CI
            // build failure: "incorrect argument labels in call"). Passing
            // both by label, in declaration order, instead.
            StationSearchView(
                onSelect: { station in settings.addSavedStation(station) },
                dismissesOnSelect: false
            )
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 34))
                .foregroundColor(tokens.muted)
            Text("No stations added yet")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tokens.ink)
            Text("Add the stations you commute through — tap + to search and add as many as you like.")
                .font(.system(size: 12.5))
                .foregroundColor(tokens.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Button {
                showAddStation = true
            } label: {
                Text("Add a station")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(tokens.onFill)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(tokens.fill)
                    .cornerRadius(10)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
