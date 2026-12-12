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
/// whichever screen presented it (already theme-reactive). It now tracks the live Theme and
/// carries the same CommuterMark wordmark used elsewhere.
///
/// List|Map toggle added (Apple Maps integration, build 7 — see
/// apple-maps-implementation-plan.md §2.6). The list states below are
/// unchanged from build 6; Map is new and reuses the same `onSelect`
/// closure so picking a station behaves identically either way.
struct StationSearchView: View {
    let onSelect: (Station) -> Void

    @Environment(AppSettings.self) var settings
    @Environment(RiderLocation.self) var location
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var store = ambient.stores.stationSearch()
    @State private var searchTask: Task<Void, Never>?
    @State private var mode: ViewMode
    /// One-time visual cue for the List|Map toggle — product audit
    /// 2026-10-06, fix B: the Map mode (and the Nearby-stations feature
    /// behind it) had no affordance anywhere else in the app pointing to
    /// it, so a person doing the obvious thing (typing a station name)
    /// would never notice it exists. Not a tour, just a one-time nudge
    /// that disappears the first time Map is actually used, persisted
    /// via `@AppStorage` so it only ever shows once per install.
    @Environment(AppPrefs.self) private var prefs
    private var hasSeenMapToggle: Bool { get { prefs.hasSeenMapToggle } nonmutating set { prefs.hasSeenMapToggle = newValue } }

    /// M0-K81 (theme-2): the sheet draws in the live look and Appearance, so it agrees with
    /// the window's pinned scheme and its system chrome (Cancel pill, segmented control, search field).
    /// Opens on the list; on the map for `AppFeatureTests` (the segment cannot be tapped there).
    init(opensOn mode: ViewMode = .list, onSelect: @escaping (Station) -> Void) {
        _mode = State(initialValue: mode); self.onSelect = onSelect
    }

    private var screen: ThemeManager.Resolved { ThemeManager.resolved(settings: settings, scheme: systemScheme) }
    private var tokens: ThemeTokens { screen.tokens }
    private var isDarkMap: Bool { screen.isDark }

    /// Pins shown on the map: a typed query always shows search results
    /// (same data the List mode shows), regardless of location state;
    /// an empty query shows the nearby list, which is empty when
    /// location access isn't available yet — never a crash, just no
    /// pins (the denied/restricted banner explains why).
    private var mapStations: [Station] {
        query.isEmpty ? store.nearby : store.results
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
                    Button("Cancel") { dismiss() }
                        .tint(tokens.accent)
                }
            }
        }
        .searchable(text: $query, prompt: "Station name")
        // Change 229: Return opens the first result (one thumb, no reach for the row).
        .onSubmit(of: .search) {
            if let first = ReturnKey.target(rows: store.results, topIsSure: store.topIsSure) { selectStation(first) }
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
            if store.isLoading {
                ProgressView()
                    .tint(tokens.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(tokens.background)
            } else if let errorMessage = store.errorMessage {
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
            } else if store.results.isEmpty {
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
                List(store.results) { station in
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
                        }
                    }
                    .listRowBackground(tokens.surface)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(tokens.background)
                .safeAreaInset(edge: .bottom) {
                    // Change 229: the broker could not add its rows (bus stops): the stations above are all there is.
                    if let listNotice = store.listNotice {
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
                if let url = URL(string: ambient.settingsURLString) {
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
        store.picked(station)
        onSelect(station)
        dismiss()
    }

    private func refreshNearbyIfNeeded() async {
        guard mode == .map, query.isEmpty, let fix = location.location else { return }
        await store.loadNearby(fix, radius: settings.nearbyRadiusM, types: settings.nearbyTypesQueryParam)
    }

    private var enabledModes: Set<String> { Set(settings.enabledModes.map(\.rawValue)) }

    /// The app's own list answers at once; the broker is asked once the typing stops (300 ms), so every keystroke
    /// doesn't fire a broker request.
    private func scheduleSearch(for text: String) {
        searchTask?.cancel()
        guard let ask = store.begin(text, favourites: settings.savedStations, here: location.location?.coordinate,
                                    enabledModes: enabledModes) else { return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms debounce
            guard !Task.isCancelled else { return }
            await store.finish(ask, enabledModes: enabledModes)
        }
    }
}

/// List vs Map toggle (Apple Maps integration, build 7).
enum ViewMode: String, CaseIterable, Identifiable {
    case list, map
    var id: Self { self }
    var label: String { self == .list ? "List" : "Map" }
}


/// A result's second line: what serves it, in words.
extension StationSearchCleanup {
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
