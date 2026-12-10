import Presentation
import Domain
import Application
import CoreLocation
import MapKit
import SwiftUI

// The Nearby tab (mockup "1 - Nearby stations map"), build 10.
//
// Map first: every station around you as a pill showing the walk in
// minutes, the nearest one selected, and a card underneath with its next
// departures - so "which station, and is there a train" is answered
// without a tap. From the card: the full leave-by board, or "home from
// here" for the night you are somewhere else.

struct NearbyView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var mode: ViewMode = .map
    @State private var nearby: [Station] = []
    @State private var selected: Station?
    @State private var departures: [Departure] = []
    @State private var departuresFor: String?
    /// R208: what the broker could not fetch for the selected station ("DLR times unavailable").
    @State private var unavailableNotice: String?
    @State private var query = ""
    @State private var results: [Station] = []
    @State private var searching = false
    @State private var camera: MapCameraPosition = .region(MapFit.region(for: []))
    @State private var loadError: String?
    @State private var fetchedAt: LocationFix?
    @State private var boardStation: Station?
    @State private var mapRegion: MKCoordinateRegion?
    @State private var recentredAt = Date.distantPast
    /// Change 36: the points the map is framed around, and whether the app still owns the framing. The map
    /// is re-fitted whenever its own size changes (the card below it grows as departures load), until you
    /// pan or zoom it or the app pans it to a selection; so the first picture depends only on the points
    /// and the final map size, never on the order things loaded in.
    @State private var framePoints: [Coordinate] = []
    @State private var autoFrame = true
    @State private var mapSize: CGSize = .zero
    /// Change 97 (F4): a search is running (the spinner), and the pins on
    /// the map are the saved ones from last time, being refreshed.
    @State private var isLoading = false
    @State private var showingCached = false
    /// Change 202 (R284): the saved list being shown, so it can say where and when it was found.
    @State private var restoredCache: NearbyCache?
    /// A dropped pin (long press, or "Search this area"): stations around
    /// it instead of around you, until you tap the locate button.
    @State private var pin: Coordinate?
    /// Built once per list, not on every map frame (it compares every
    /// station with every rail station).
    @State private var linkedRailCache: [String: Station] = [:]
    @FocusState private var searchFocused: Bool
    /// Change 160 (R125): a live, best-accuracy fix while the map is on screen, for the rider's dot (the shared
    /// LocationManager takes one 100 m fix for the nearby search and stops).
    /// Made once per view (as `@StateObject` did): the model is `@Observable`, the holder only keeps it.
    @StateObject private var riderFixHolder = OnceHolder { AppAmbient.makeContinuousLocation() }
    private var riderFix: ContinuousLocation { riderFixHolder.value }
    /// The stop the rider is at (within ~30 m on a good fresh fix): it gets the halo, and the dot is not drawn on it.
    @State private var riderAtStop: String?
    /// The smallest view the framing may zoom to: rider-centred framing (R125) goes in closer than the old fit.
    @State private var frameMinSpan = 0.01

    private var locationOff: Bool { location.status == .denied || location.status == .restricted }

    /// Change 202 (R284): the list on screen is the saved one and there is no fix that puts you near it (location off,
    /// denied, or none yet): it is where the stations were last found, never "near you", and carries no walk minutes.
    private var lastFoundTitle: String? {
        guard showingCached, pin == nil, let cache = restoredCache,
              cache.standing(near: locationOff ? nil : location.location, now: AppAmbient.now()) != .nearYou else { return nil }
        return cache.lastFoundTitle(place: cache.stations.first.map { lcDisplayName($0.name) }, timeZone: AppAmbient.timeZone)
    }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        NavigationStack {
            VStack(spacing: 0) {
                top(style)
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    searchResults(style)
                } else if mode == .map {
                    mapArea(style)
                    card(style)
                } else {
                    list(style)
                }
            }
            .background(style.tokens.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $boardStation) { StationBoardView(station: $0) }
        }
        .task(id: scenePhase == .active) {
            if scenePhase == .active { location.requestIfNeeded() }
            #if DEBUG
            // `-qaBoardId 490010374A -qaBoardName "North Greenwich"` opens
            // that stop's board, for screenshot QA without touch input.
            if boardStation == nil, let id = AppAmbient.launch.string(.qaBoardId) {
                boardStation = Station(id: id, name: AppAmbient.launch.string(.qaBoardName) ?? id,
                                       modes: AppAmbient.launch.string(.qaBoardMode).map { [$0] },
                                       lat: AppAmbient.launch.double(.qaBoardLat),
                                       lon: AppAmbient.launch.double(.qaBoardLon))
            }
            #endif
        }
        .task { restoreCache() }
        .task(id: location.location) { if pin == nil { await loadNearby() } }
        .task(id: pin.map { "\($0.latitude),\($0.longitude)" }) { if pin != nil { await loadNearby() } }
        .onChange(of: nearby.map(\.id)) { _, _ in
            linkedRailCache = computeLinkedRail()
            updateRiderAtStop()
        }
        .onChange(of: riderFix.location) { _, _ in updateRiderAtStop() }
        .task(id: "\(selected?.id ?? "")|\(scenePhase == .active)") { if scenePhase == .active { await pollDepartures() } }
        .task(id: query) { await search() }
        .onChange(of: selected?.id) {
            // Keep the picked station (and its callout) on screen.
            // Change 04 (2026-10-09): skip this while the shared screen
            // lock (settings.isLocked) is on -- locking means the map
            // view holds still, same as "lock" freezing the Board/Commute
            // screens elsewhere in the app, so a station auto-selected as
            // you walk doesn't yank the map out from under you.
            guard !settings.isLocked,
                  AppAmbient.now().timeIntervalSince(recentredAt) > 2,
                  let c = selected?.coordinate, let region = mapRegion, MapFollow.needsPan(c, in: region, margin: 0.22) else { return }
            autoFrame = false
            withAnimation(.easeInOut(duration: 0.4)) {
                camera = .region(MKCoordinateRegion(center: c.cl, span: region.span))
            }
        }
    }

    // MARK: Top bar

    private func top(_ style: LCStyle) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text("Stations").font(style.f(24, .bold)).foregroundColor(style.tokens.ink).lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                HStack(spacing: 0) {
                    ForEach(ViewMode.allCases) { m in
                        Button { mode = m } label: {
                            Text(m.label).font(style.f(15, .semibold))
                                .foregroundColor(mode == m ? style.tokens.ink : style.tokens.muted)
                                .padding(.horizontal, 16).frame(height: 40)
                                .background(RoundedRectangle(cornerRadius: 8)
                                    .fill(mode == m ? style.tokens.surface : .clear)
                                    .shadow(color: .black.opacity(mode == m ? 0.18 : 0), radius: 1.5, y: 1))
                        }
                        .accessibilityAddTraits(mode == m ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 10).fill(style.tokens.divider))
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(style.tokens.muted)
                TextField("", text: $query, prompt: Text("Station or stop name").foregroundColor(style.tokens.muted))
                    .font(style.f(16)).foregroundColor(style.tokens.ink)
                    .focused($searchFocused).submitLabel(.search).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = ""; searchFocused = false } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(style.tokens.muted)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(style.tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
    }

    // MARK: Map

    private func isBusStop(_ station: Station) -> Bool {
        if let kind = station.kind { return kind == "bus-stop" }
        let modes = station.modes ?? []
        return modes == ["bus"] || (modes.isEmpty && station.id.hasPrefix("490"))
    }

    /// A National Rail entry standing on the same spot as a TfL station
    /// of the same name (Woolwich Arsenal: DLR interchange + Southeastern)
    /// is one place on the map. Keyed by the TfL station's id.
    private var linkedRail: [String: Station] { linkedRailCache }

    private func computeLinkedRail() -> [String: Station] {
        var links: [String: Station] = [:]
        let tfl = nearby.filter { !StationSearchCleanup.isNationalRailCRS($0.id) && !isBusStop($0) && $0.coordinate != nil }
        for rail in nearby where StationSearchCleanup.isNationalRailCRS(rail.id) {
            guard let rc = rail.coordinate else { continue }
            let key = TripPlan.placeKey(rail.name)
            if let match = tfl.first(where: { station in
                guard let c = station.coordinate, TripPlan.placeKey(station.name) == key else { return false }
                return CLLocation(latitude: c.latitude, longitude: c.longitude)
                    .distance(from: CLLocation(latitude: rc.latitude, longitude: rc.longitude)) < 400
            }) {
                links[match.id] = rail
            }
        }
        return links
    }

    /// Every station near you, plus the nearest bus stops - drawn small
    /// so they never bury the stations - and whatever is selected.
    private var pinned: [Station] {
        let links = linkedRail
        let hidden = Set(links.values.map(\.id))
        let mapped = nearby.filter { $0.coordinate != nil && !hidden.contains($0.id) }
        var stations = Array(mapped.filter { !isBusStop($0) }.prefix(40)) + Array(mapped.filter(isBusStop).prefix(20))
        if let selected, selected.coordinate != nil, !stations.contains(where: { $0.id == selected.id }) {
            stations.append(selected)
        }
        // Bus stops first so stations draw on top of them.
        return stations.sorted { isBusStop($0) && !isBusStop($1) }
    }

    private func badges(_ station: Station) -> [ModeBadge] {
        var all = ModeBadge.badges(for: station)
        if linkedRail[station.id] != nil, !all.contains(where: { $0.mode == "national-rail" }) {
            all = ModeBadge.badges(for: Station(id: station.id, name: station.name,
                                                modes: (station.modes ?? []) + ["national-rail"]))
        }
        // Buses at a station are implied; the marker shows the railways.
        let trimmed = all.filter { $0.mode != "bus" }
        return trimmed.isEmpty ? all : trimmed
    }

    private func walkMinutes(_ station: Station) -> Int? {
        guard lastFoundTitle == nil else { return nil }
        if let minutes = station.walkMinutes { return max(1, minutes) }
        guard let here = location.location, let c = station.coordinate else { return nil }
        let metres = RoutePath.metres(here.coordinate, Coordinate(latitude: c.latitude, longitude: c.longitude)) * 1.3
        return max(1, Int((metres / 80).rounded(.up)))
    }

    /// Station names that fit at this zoom without overlapping (nearest
    /// first); the rest appear as you zoom in. Bus stops carry no name.
    private func namedStations(_ size: CGSize) -> Set<String> {
        let order = Dictionary(nearby.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let items = pinned.filter { !isBusStop($0) && $0.id != selected?.id }
            .sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
            .compactMap { station -> BubbleDeclutter.Item? in
                guard let c = station.coordinate else { return nil }
                return BubbleDeclutter.Item(id: station.id, coordinate: c, text: lcDisplayName(station.name), priority: 1)
            }
        return BubbleDeclutter.visible(items, region: mapRegion, size: size,
                                       avoiding: selected?.coordinate.map { [$0] } ?? [], labelsBelow: true)
    }

    private func mapArea(_ style: LCStyle) -> some View {
        GeometryReader { geo in
            stationMap(style, named: namedStations(geo.size))
                .onChange(of: geo.size, initial: true) { _, size in mapResized(to: size) }
        }
        // R125: the live fix runs only while the map is on screen, and only once location is allowed (it never asks).
        .onAppear { startRiderFix() }
        .onChange(of: location.status) { _, _ in startRiderFix() }
        .onDisappear { riderFix.stop() }
    }

    private func startRiderFix() {
        guard location.status == .authorizedWhenInUse || location.status == .authorizedAlways else { riderFix.stop(); return }
        riderFix.start()
    }

    /// Where the rider's dot goes: the live fix, else the last one-off fix.
    private var riderLocation: LocationFix? {
        guard !locationOff else { return nil }
        return riderFix.location ?? location.location
    }

    /// R125: the stop or station the rider is standing at gets the halo (R121's rule).
    private func updateRiderAtStop() {
        let here = riderLocation
        let stations = pinned
        let previous = riderAtStop.flatMap { id in stations.firstIndex { $0.id == id } }
        let index = RiderMarker.coinciding(rider: here?.coordinate, accuracy: here?.horizontalAccuracy,
                                           age: here.map { AppAmbient.now().timeIntervalSince($0.timestamp) },
                                           glyphs: stations.map(\.coordinate), previous: previous)
        let id = index.map { stations[$0].id }
        if id != riderAtStop { riderAtStop = id }
    }

    private func stationMap(_ style: LCStyle, named: Set<String>) -> some View {
        MapReader { proxy in
        // R136: while locked the map holds still (no pan, pinch, rotate, double tap or pitch); the lock shield and the
        // window's map switch-off block it too.
        Map(position: $camera, interactionModes: settings.isLocked ? [] : .all) {
            ForEach(pinned) { station in
                if let coordinate = station.coordinate {
                    Annotation("", coordinate: coordinate.cl, anchor: isBusStop(station) && station.id != selected?.id ? .center : .bottom) {
                        marker(station, style, named: named.contains(station.id))
                    }
                    .annotationTitles(.hidden)
                }
            }
            if let pin {
                Marker("Dropped pin", systemImage: "mappin", coordinate: pin.cl).tint(Color(hex: "#D7263D"))
            }
            // Change 160 (R125): the rider's dot is no longer MapKit's own (it stayed under the stop glyphs however
            // it was ordered, field test 15 Oct 10:37): it is drawn over the map below, above every glyph.
        }
        .overlay {
            // R125: the rider's position, always above the stop glyphs; at a stop, the halo on that stop instead.
            if riderAtStop == nil, let here = riderLocation, here.coordinate.isUsablePlace,
               let point = proxy.convert(here.coordinate.cl, to: .local) {
                RiderDotView(accuracyPoints: accuracyPoints(here.horizontalAccuracy))
                    .position(point)
                    .allowsHitTesting(false)
            }
        }
        // Long press: stations around that spot (Change 97, F4).
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                .onEnded { value in
                    if case .second(true, let drag?) = value, let spot = proxy.convert(drag.location, from: .local) {
                        dropPin(at: spot.domain)
                    }
                }
        )
        }
        .onMapCameraChange(frequency: .continuous) { context in mapRegion = context.region }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in userTookTheMap() })
        .simultaneousGesture(MagnifyGesture().onChanged { _ in userTookTheMap() })
        #if DEBUG
        .onMapCameraChange(frequency: .onEnd) { context in
            let r = context.region
            AppAmbient.log("map settled span \(String(format: "%.4f", r.span.latitudeDelta))x\(String(format: "%.4f", r.span.longitudeDelta)) centre \(String(format: "%.4f", r.center.latitude)),\(String(format: "%.4f", r.center.longitude))")
        }
        #endif
        // Change 14 (2026-10-10): Settings > Maps > "Apple transit labels"
        // shows Apple's own public-transport layer (real roundels, Apple's
        // licence) under the app's markers; off keeps the map bare.
        .mapStyle(.standard(emphasis: .muted,
                            pointsOfInterest: settings.mapAppleTransit ? .including([.publicTransport]) : .excludingAll))
        .mapControls { MapCompass() }
        .environment(\.colorScheme, style.isDark ? .dark : .light)
        .overlay(alignment: .topTrailing) {
            // Change 04 (2026-10-09): lock this map's view, same shared
            // toggle used on the Board/Commute screens -- while locked,
            // the map holds its current pan/zoom and won't auto-centre.
            VStack(spacing: 8) {
                LockButton(activeColor: Color(hex: "#0A6CFF"), inactiveColor: .secondary, size: 15)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white).shadow(color: .black.opacity(0.15), radius: 3, y: 2))
                Button { backToYou() } label: {
                    Image(systemName: "location.fill").font(.system(size: 17)).foregroundColor(Color(hex: "#0A6CFF"))
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white).shadow(color: .black.opacity(0.15), radius: 3, y: 2))
                }
                .disabled(settings.isLocked)
                .opacity(settings.isLocked ? 0.45 : 1)
                .accessibilityLabel("Centre on my location")
            }
            .padding(12)
        }
        .overlay(alignment: .bottom) { searchHereButton(style) }
        .overlay(alignment: .top) {
            if let pin {
                HStack(spacing: 8) {
                    Image(systemName: "mappin").foregroundColor(Color(hex: "#FF6B7A"))
                    Text("Stations near the dropped pin").lineLimit(1)
                    Button { backToYou() } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Back to stations near you")
                    if isLoading { ProgressView().tint(.white).controlSize(.small) }
                }
                .font(style.f(13, .bold)).foregroundColor(.white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Capsule().fill(Color(hex: "#14171C")))
                .padding(.top, 12)
            } else if isLoading, !locationOff {
                HStack(spacing: 8) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text(showingCached ? "Updating stations near you" : "Finding stations near you")
                }
                .font(style.f(13, .bold)).foregroundColor(.white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(Capsule().fill(Color(hex: "#14171C")))
                .padding(.top, 12)
                .transition(.opacity)
            } else if locationOff {
                Button { if let url = URL(string: AppAmbient.settingsURLString) { openURL(url) } } label: {
                    Text("Turn on Location to see stations near you")
                        .font(style.f(13, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Capsule().fill(Color(hex: "#14171C")))
                }
                .padding(.top, 12)
            } else if let loadError {
                Text(loadError).font(style.f(13, .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(Capsule().fill(Color(hex: "#14171C"))).padding(.top, 12)
            }
        }
    }

    @ViewBuilder
    private func marker(_ station: Station, _ style: LCStyle, named: Bool) -> some View {
        let isSelected = station.id == selected?.id
        let minutes = walkMinutes(station).map { "\($0) min" } ?? ""
        let modeBadges = badges(station)
        let riderHere = station.id == riderAtStop
        let spoken = "\(lcDisplayName(station.name)), \(modeBadges.map(\.name).joined(separator: ", ")), \(minutes) walk"
            + (riderHere ? ". You're here" : "")
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selected = station }
        } label: {
            if isBusStop(station) && !isSelected {
                BusStopDot().frame(width: 36, height: 36).contentShape(Rectangle())
            } else if settings.mapMarkerStyle == .walkPills && !isSelected {
                // Change 14: Settings > Maps > Station markers = Walk pills.
                WalkPill(name: named ? lcDisplayName(station.name) : nil, minutes: minutes, dark: style.isDark)
            } else {
                StationMarker(name: lcDisplayName(station.name), detail: minutes, badges: modeBadges,
                              selected: isSelected, compact: isBusStop(station) || !named, dark: style.isDark)
            }
        }
        .buttonStyle(.plain)
        // R125: the rider is at this stop: a soft blue halo round its glyph (R121), the glyph whole on top. A
        // background, so the glyph's frame and anchor are unchanged.
        .background { if riderHere { RiderHaloView() } }
        .zIndex(isSelected ? 2 : (isBusStop(station) ? 0 : 1))
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Animated by default (the first fit and the button); re-fits after a resize are not (see `mapResized`).
    private func recentre(animated: Bool = true) {
        // You, the selected place, and the nearest few stations (not bus
        // stops - they are always close and would zoom the map right in).
        var points = nearby.filter { !isBusStop($0) }.prefix(5).compactMap(\.coordinate)
        if let chosen = selected?.coordinate { points.append(chosen) }
        frameMinSpan = 0.01
        if let pin {
            points.append(pin)
        } else if let here = riderLocation?.coordinate ?? location.location?.coordinate {
            // Change 160 (R125): around you, the map opens centred on you, close enough in to tell the nearest stop
            // apart (it used to fit the five nearest stations: a 2 km view with the bus stops heaped on your dot).
            let rideable = StationMapFraming.framePoints(rider: here, stops: nearby.compactMap(\.coordinate),
                                                         selected: selected?.coordinate)
            if rideable.isEmpty { points.append(here) } else { points = rideable; frameMinSpan = 0.002 }
        }
        framePoints = points
        autoFrame = true
        recentredAt = AppAmbient.now()
        let target = framedRegion(in: mapSize) ?? MapFit.region(for: points, padding: 1.45, minSpan: frameMinSpan)
        #if DEBUG
        AppAmbient.log("map recentre points=\(points.count) size \(Int(mapSize.width))x\(Int(mapSize.height)) target \(String(format: "%.4f", target.span.latitudeDelta))x\(String(format: "%.4f", target.span.longitudeDelta))")
        #endif
        if animated { withAnimation { camera = .region(target) } } else { camera = .region(target) }
    }

    /// The region around `framePoints`, reshaped to the map's own shape so showing it needs no fitting by
    /// MapKit (see `GeoRegion.fitted`). Nil until there are points and a size.
    private func framedRegion(in size: CGSize) -> MKCoordinateRegion? {
        guard !framePoints.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let base = MapFit.region(for: framePoints, padding: 1.45, minSpan: frameMinSpan)
        let fitted = GeoRegion(latitude: base.center.latitude, longitude: base.center.longitude,
                               latitudeDelta: base.span.latitudeDelta, longitudeDelta: base.span.longitudeDelta)
            .fitted(toViewWidth: Double(size.width), height: Double(size.height))
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: fitted.latitude, longitude: fitted.longitude),
                                  span: MKCoordinateSpan(latitudeDelta: fitted.latitudeDelta, longitudeDelta: fitted.longitudeDelta))
    }

    /// The map's size changed (first layout, the card below it growing, rotation): re-fit while the app owns
    /// the framing. Not while the screen is locked (the map holds still) or once you have moved it.
    private func mapResized(to size: CGSize) {
        mapSize = size
        #if DEBUG
        AppAmbient.log("map size \(Int(size.width))x\(Int(size.height)) autoFrame=\(autoFrame) points=\(framePoints.count)")
        #endif
        guard autoFrame, !settings.isLocked, let region = framedRegion(in: size) else { return }
        camera = .region(region)
    }

    private func userTookTheMap() {
        guard autoFrame else { return }
        autoFrame = false
        #if DEBUG
        AppAmbient.log("map taken by the user: auto framing off")
        #endif
    }

    // MARK: Card

    /// Lines seen in the live departures, in order of appearance.
    private var servedLines: [String] {
        var seen = Set<String>()
        // National Rail rows' "line" is the operator, already a chip above.
        return departures.filter { $0.operatorName == nil }.map(\.line)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private func card(_ style: LCStyle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(style.tokens.divider).frame(width: 36, height: 5).frame(maxWidth: .infinity)
            if let station = selected {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lcDisplayName(station.name)).font(style.f(20, .bold)).foregroundColor(style.tokens.ink)
                            .lineLimit(2).minimumScaleFactor(0.8)
                        // Which side of the road (Change 96): JB boarded from
                        // the stop for the other direction on 2026-10-13.
                        if let side = station.sideLabel {
                            Text(side).font(style.f(14, .semibold)).foregroundColor(style.tokens.ink)
                                .lineLimit(2).minimumScaleFactor(0.8)
                        }
                    }
                    Spacer(minLength: 0)
                    if let minutes = walkMinutes(station) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(minutes) min").font(style.f(20, .bold)).foregroundColor(style.isDark ? Color(hex: "#7FB2FF") : Color(hex: "#0A55CC"))
                            Text(station.distanceM.map { "\(pin == nil ? "walk" : "from pin") · \($0) m" } ?? "walk").font(style.f(13)).foregroundColor(style.tokens.muted)
                        }
                    }
                }
                modeChips(station, style).padding(.top, -6)
                if departuresFor == station.id, !servedLines.isEmpty, departures.contains(where: { $0.operatorName == nil }) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(servedLines.prefix(10), id: \.self) { line in
                                IdentityChip(line: line, mode: nil, style: style, compact: true)
                            }
                        }
                    }
                    .accessibilityLabel("Lines: \(servedLines.joined(separator: ", "))")
                }
                VStack(spacing: 0) {
                    if departuresFor != station.id {
                        cardNote("Loading departures", style)
                    } else if let unavailableNotice {
                        // R208: never "No live departures" (or a list that looks complete) when a part failed.
                        cardNote(unavailableNotice, style)
                    } else if departures.isEmpty {
                        cardNote(isBusStop(station) || station.kind == "pier" ? "No live departures from this stop right now" : "No live departures right now", style)
                    }
                    ForEach(departuresFor == station.id ? Array(departures.prefix(3)) : []) { departure in
                        Divider().overlay(style.tokens.divider)
                        HStack(spacing: 10) {
                            IdentityChip(line: departure.line, mode: departure.mode, style: style, compact: true)
                            Text(departure.destinationWithDirection).font(style.f(15, .semibold)).foregroundColor(style.tokens.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            let platform = PlatformFormatting.cleanPlatform(departure.platform)
                            if !platform.isEmpty {
                                Text(departure.pointLabel(platform, .short)).font(style.f(15)).foregroundColor(style.tokens.muted).lineLimit(1)
                            }
                            Text(departure.countdownText(now: AppAmbient.now(), listedAt: AppAmbient.now()))
                                .font(style.f(15, .bold)).foregroundColor(style.tokens.ink)
                                .lineLimit(1).fixedSize()
                        }
                        .frame(height: 40)
                    }
                }
                HStack(spacing: 10) {
                    boardButton(station, style)
                    if let target = onwardTarget(from: station) {
                        Button {
                            commute.setDetour(origin: station, destination: target.station)
                            commute.selectedTab = .commute
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: target.symbol)
                                Text(target.label)
                            }
                            .font(style.f(16, .bold)).foregroundColor(style.tokens.ink)
                            .padding(.horizontal, 16).frame(height: 50)
                            .background(RoundedRectangle(cornerRadius: 14).stroke(style.tokens.ink, lineWidth: 2))
                        }
                        .accessibilityLabel("\(target.label) from \(lcDisplayName(station.name))")
                    }
                }
            } else {
                HStack(spacing: 10) {
                    if isLoading || (loadError == nil && !locationOff) { ProgressView() }
                    cardNote(locationOff && pin == nil ? "Search for a station above, or turn on Location."
                             : (loadError ?? (pin == nil ? "Finding stations near you" : "Finding stations near the pin")), style)
                }
                .padding(.vertical, 20)
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 14)
        .background(style.tokens.surface)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 8, y: -4)
        .padding(.top, -20)
    }

    /// One chip per mode, in that mode's colour, plus National Rail
    /// operators seen on the board (Southeastern, Thameslink...).
    private func modeChips(_ station: Station, _ style: LCStyle) -> some View {
        let all = ModeBadge.badges(for: station) + (linkedRail[station.id].map { ModeBadge.badges(for: $0) } ?? [])
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.mode).inserted }
        var operatorSeen = Set<String>()
        let operators = departuresFor == station.id
            ? departures.compactMap(\.operatorName).filter { !$0.isEmpty && operatorSeen.insert($0).inserted } : []
        let kindLabel: String? = {
            switch station.kind {
            case "bus-stop": return "Bus stop"
            case "bus-station": return "Bus station"
            case "pier": return "Pier"
            default: return nil
            }
        }()
        return ScrollView(.horizontal, showsIndicators: false) {
            // Phase 2.4: every mode at the place as a glyph cluster (+N
            // beyond four), then the place kind as text, then operators.
            HStack(spacing: 8) {
                ModeCluster(modes: unique, style: style, size: 22, max: 6)
                if let kindLabel {
                    Text(kindLabel).font(style.f(12, .semibold)).foregroundColor(style.tokens.muted)
                }
                ForEach(operators.prefix(3), id: \.self) { name in
                    LineChip(line: name, mode: "national-rail", style: style, compact: true)
                }
            }
        }
    }

    @ViewBuilder
    private func boardButton(_ station: Station, _ style: LCStyle) -> some View {
        let label = Text("Open departure board").font(style.f(16, .bold))
            .foregroundColor(style.isDark ? Color(hex: "#14171C") : .white)
            .frame(maxWidth: .infinity).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 14).fill(style.isDark ? Color(hex: "#F5F1E8") : Color(hex: "#14171C")))
        if let rail = linkedRail[station.id] {
            Menu {
                Button {
                    boardStation = station
                } label: {
                    Label(ModeBadge.badges(for: station).filter { $0.mode != "national-rail" }.map(\.name).joined(separator: " & "),
                          systemImage: ModeBadge.badges(for: station).first?.symbol ?? "tram.fill")
                }
                Button { boardStation = rail } label: { Label("National Rail", systemImage: "train.side.front.car") }
            } label: { label }
        } else {
            Button { boardStation = station } label: { label }
        }
    }

    private func cardNote(_ text: String, _ style: LCStyle) -> some View {
        Text(text).font(style.f(14)).foregroundColor(style.tokens.muted)
            .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 40)
    }

    /// "Home" from a station that isn't your home station; otherwise
    /// "Work". Nothing until Home and Work are set.
    private func onwardTarget(from station: Station) -> (station: Station, label: String, symbol: String)? {
        guard let home = commute.home, let work = commute.work else { return nil }
        let heading = commute.trip(location: location.directionFix(now: AppAmbient.now()))?.direction ?? .toHome  // Change 214: same fix as Commute
        let preferred = heading == .toWork ? work : home
        let target = preferred.id == station.id ? (heading == .toWork ? home : work) : preferred
        guard target.id != station.id else { return nil }
        return target.id == home.id ? (home, "Home", "house.fill") : (work, "Work", "briefcase.fill")
    }

    // MARK: List and search

    private func list(_ style: LCStyle) -> some View {
        List {
            if !settings.savedStations.isEmpty {
                Section("Saved") {
                    ForEach(settings.savedStations) { stationRow($0, style) }
                        .onDelete { settings.removeSavedStations(at: $0) }
                }
            }
            Section(nearby.isEmpty ? "" : (lastFoundTitle ?? "Near you")) {
                if nearby.isEmpty {
                    Text(locationOff ? "Turn on Location to list stations near you." : (loadError ?? "Finding stations near you"))
                        .font(style.f(14)).foregroundColor(style.tokens.muted)
                        .listRowBackground(style.tokens.surface)
                }
                ForEach(nearby) { stationRow($0, style) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func stationRow(_ station: Station, _ style: LCStyle) -> some View {
        Button { boardStation = station } label: {
            HStack(spacing: 12) {
                // Phase 2.4: the station's modes as a cluster (Stratford ≥4 + "+N").
                ModeCluster(modes: ModeBadge.badges(for: station), style: style, size: 18, max: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lcDisplayName(station.name)).font(style.f(16, .semibold)).foregroundColor(style.tokens.ink)
                    Text(StationSearchCleanup.label(for: station)).font(style.f(13)).foregroundColor(style.tokens.muted)
                }
                Spacer()
                if let minutes = walkMinutes(station) {
                    Text("\(minutes) min walk").font(style.f(14, .semibold)).foregroundColor(style.tokens.muted)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(style.tokens.muted)
            }
            .frame(minHeight: 44)
        }
        .listRowBackground(style.tokens.surface)
    }

    private func searchResults(_ style: LCStyle) -> some View {
        List {
            if results.isEmpty {
                Text(searching ? "Searching" : "No stations found")
                    .font(style.f(14)).foregroundColor(style.tokens.muted)
                    .listRowBackground(style.tokens.surface)
            }
            ForEach(results) { station in
                Button {
                    query = ""
                    searchFocused = false
                    if let coordinate = station.coordinate, mode == .map {
                        selected = station
                        withAnimation { camera = .region(MKCoordinateRegion(center: coordinate.cl, span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))) }
                    } else {
                        boardStation = station
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lcDisplayName(station.name)).font(style.f(16, .semibold)).foregroundColor(style.tokens.ink)
                        Text(StationSearchCleanup.label(for: station)).font(style.f(13)).foregroundColor(style.tokens.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .listRowBackground(style.tokens.surface)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: Data

    private func loadNearby() async {
        let centre = pin.map { LocationFix(coordinate: $0, altitude: 0, horizontalAccuracy: 0, verticalAccuracy: -1, timestamp: AppAmbient.now()) } ?? location.location
        guard let here = centre else { return }
        if let fetchedAt, RoutePath.metres(fetchedAt.coordinate, here.coordinate) < 150, !nearby.isEmpty { return }
        let aroundYou = pin == nil
        isLoading = true
        defer { isLoading = false }
        do {
            // Stations are sparse and bus stops dense: stations come from
            // at least 3 km around (so Woolwich's DLR, Elizabeth line and
            // piers show from Charlton), bus stops only from your radius.
            let lat = here.coordinate.latitude, lon = here.coordinate.longitude
            let stationTypes = settings.nearbyStationTypesQueryParam
            // Around a dropped pin, 1.5 km is enough and twice as quick: the
            // 3 km search took about 8 s on the phone (Change 97).
            let wideRadius = max(settings.nearbyRadiusM, aroundYou ? 3000 : 1500)
            async let wide: [Station] = {
                // A 3 km TfL search is slow uncached; one retry covers a
                // timeout before giving up.
                if let first = try? await AppAmbient.broker.fetchNearbyStations(lat: lat, lon: lon, radius: wideRadius, types: stationTypes) {
                    return first
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                return try await AppAmbient.broker.fetchNearbyStations(lat: lat, lon: lon, radius: wideRadius, types: stationTypes)
            }()
            // nil when the bus search failed twice: then the bus stops already
            // on the map stay (found on the phone 2026-10-14: at launch the
            // bus search came back empty and wiped them, Change 97).
            let busRadius = min(settings.nearbyRadiusM, 600)
            async let buses: [Station]? = settings.nearbyIncludeBus ? {
                for attempt in 0..<2 {
                    do {
                        return try await AppAmbient.broker.fetchNearbyStations(lat: lat, lon: lon, radius: busRadius, types: "bus")
                    } catch {
                        #if DEBUG
                        print("[LC-VERIFY] nearby buses failed attempt=\(attempt) \(error)")
                        #endif
                        if Task.isCancelled { return nil }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                }
                return nil
            }() : []
            // Bus stops usually come back first: draw them straight away
            // rather than waiting for the slow wide search (Change 97).
            let fetchedBuses = await buses
            let busStops = fetchedBuses ?? (aroundYou ? nearby.filter(isBusStop) : [])
            if nearby.isEmpty {
                nearby = busStops.filter(isBusStop).sorted { ($0.distanceM ?? .max) < ($1.distanceM ?? .max) }
            }
            var stations = try await wide.filter { !isBusStop($0) }
            let known = Set(stations.map(\.id))
            stations += busStops.filter { isBusStop($0) && !known.contains($0.id) }
            stations.sort { ($0.distanceM ?? .max) < ($1.distanceM ?? .max) }
            // A newer fix cancelled this load part-way (the bus search came
            // back "cancelled"): the newer load fills the map, not this one.
            if Task.isCancelled { return }
            nearby = stations
            fetchedAt = here
            showingCached = false
            restoredCache = nil
            loadError = stations.isEmpty ? "No stations within \(settings.nearbyRadiusM) m" : nil
            if aroundYou, !stations.isEmpty {
                let cache = NearbyCache(lat: here.coordinate.latitude, lon: here.coordinate.longitude, fetchedAt: AppAmbient.now(), stations: stations)
                if let data = try? JSONEncoder().encode(cache) { AppAmbient.standard.set(data, forKey: NearbyCache.defaultsKey) }
            }
            #if DEBUG
            let kinds = Dictionary(grouping: stations, by: { $0.kind ?? "?" }).mapValues(\.count)
            print("[LC-VERIFY] nearby OK count=\(stations.count) kinds=\(kinds) first=\(stations.first?.name ?? "-")")
            #endif
            if selected == nil || !aroundYou || selected.map(isBusStop) == true && !stations.contains(where: { $0.id == selected?.id }) {
                // A rail or tube station nearby beats the bus stop outside
                // the door as the thing to show first.
                let mapped = stations.filter { $0.coordinate != nil }
                selected = mapped.first { !isBusStop($0) } ?? mapped.first
                recentre()
            }
        } catch {
            // A newer location update cancels this load (`.task(id:)`); that
            // is not a failure and must not flash an error (Change 30).
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError { return }
            loadError = (error as? BrokerError)?.errorDescription ?? "Couldn't load nearby stations"
            // A real failure (for example a slow uncached 3 km search timing
            // out twice) used to stay until the phone moved; try once more.
            if nearby.isEmpty {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled, nearby.isEmpty { await loadNearby() }
            }
        }
    }

    /// Change 97 (F4): the last list, drawn at once while the fresh search
    /// runs, when you are still within 500 m of where it was fetched.
    private func restoreCache() {
        guard nearby.isEmpty, pin == nil, let data = AppAmbient.standard.data(forKey: NearbyCache.defaultsKey),
              let cache = try? JSONDecoder().decode(NearbyCache.self, from: data),
              cache.standing(near: locationOff ? nil : location.location, now: AppAmbient.now()) != nil else { return }
        nearby = cache.stations
        showingCached = true
        restoredCache = cache
        let mapped = cache.stations.filter { $0.coordinate != nil }
        selected = mapped.first { !isBusStop($0) } ?? mapped.first
        recentre(animated: false)
    }

    /// The locate button, or ✕ on the pin: stations around you again (your
    /// saved list at once, then refreshed), a fresh fix, and the map on you.
    /// Found on the phone: ✕ left the pin's stations, labelled as walks.
    private func backToYou() {
        location.requestIfNeeded()
        if pin != nil {
            pin = nil
            nearby = []
            selected = nil
            departures = []
            departuresFor = nil
            fetchedAt = nil
            restoreCache()
            Task { await loadNearby() }
        }
        recentre()
    }

    private func dropPin(at spot: Coordinate) {
        pin = spot
        selected = nil
        fetchedAt = nil
        // Clear the old pins, so the pin's own bus stops draw as soon as
        // they arrive (the slow station search follows).
        nearby = []
        departures = []
        departuresFor = nil
        recentre()
    }

    /// "Search this area": once you have moved the map well away from the
    /// stations shown, search around its centre (Change 97, F4).
    @ViewBuilder
    private func searchHereButton(_ style: LCStyle) -> some View {
        if !autoFrame, let centre = mapRegion?.center, !isLoading,
           (fetchedAt.map { RoutePath.metres($0.coordinate, centre.domain) > 400 } ?? true) {
            Button { dropPin(at: centre.domain) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Search this area")
                }
                .font(style.f(14, .bold)).foregroundColor(.white)
                .padding(.horizontal, 16).frame(height: 40)
                .background(Capsule().fill(Color(hex: "#0A55CC")).shadow(color: .black.opacity(0.25), radius: 4, y: 2))
            }
            .padding(.bottom, 30)
            .accessibilityHint("Shows stations around the middle of the map")
        }
    }

    private func pollDepartures() async {
        guard let station = selected else { return }
        let rail = linkedRail[station.id]
        while !Task.isCancelled {
            if let fetched = try? await AppAmbient.broker.fetchArrivalsReport(for: station.id, modes: settings.boardModesQueryParam(for: station)),
               station.id == selected?.id {
                var merged = fetched.departures
                if let rail, let more = try? await AppAmbient.broker.fetchArrivals(for: rail.id) { merged += more }
                departures = merged.sorted { $0.liveSecondsToArrive(now: AppAmbient.now()) < $1.liveSecondsToArrive(now: AppAmbient.now()) }
                unavailableNotice = fetched.unavailableNotice
                departuresFor = station.id
            } else if departuresFor != station.id {
                departures = []
                unavailableNotice = nil
                departuresFor = station.id
            }
            try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; return }
        searching = true
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        let found = (try? await AppAmbient.broker.searchStations(query: text)) ?? []
        guard !Task.isCancelled else { return }
        results = found.filter(StationSearchCleanup.isBoardStation)
        searching = false
    }
}


// MARK: - Map markers
//
// ModeGlyph and BusStopDot moved to TransitGlyph.swift (glyph system,
// 2026-10-07) so the Settings and Commute surfaces can share them.

/// A station on the map: its mode glyphs in a white plate with the name
/// underneath (Apple Maps style); when selected, the name and walk time
/// ride above in a dark callout pointing at the plate.
struct StationMarker: View {
    let name: String
    let detail: String
    let badges: [ModeBadge]
    let selected: Bool
    var compact = false
    var dark = false

    var body: some View {
        VStack(spacing: 3) {
            if selected {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text(name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: "#9FC4FF"))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(Color(hex: "#14171C")))
                    CalloutPointer().fill(Color(hex: "#14171C")).frame(width: 14, height: 7)
                }
                .fixedSize()
                .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 2) {
                ForEach(badges.prefix(3), id: \.mode) { ModeGlyph(badge: $0, size: selected ? 26 : (compact ? 18 : 22)) }
            }
            .padding(2.5)
            .background(RoundedRectangle(cornerRadius: selected ? 9 : 8, style: .continuous).fill(.white))
            .shadow(color: .black.opacity(selected ? 0.35 : 0.22), radius: selected ? 4 : 2, y: 1)
            if !selected && !compact {
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dark ? Color.white : Color(hex: "#1D232B"))
                    .multilineTextAlignment(.center).lineLimit(2)
                    .frame(maxWidth: 96)
                    .shadow(color: dark ? .black : .white, radius: 0.8)
                    .shadow(color: dark ? .black : .white, radius: 0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The little downward triangle under a callout bubble.
struct CalloutPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Mode markers (Stations map, 2026-10-07)
//
// ModeBadge moved to TransitGlyph.swift (glyph system, 2026-10-07).


/// Change 14 (2026-10-10): the "Walk pills" station marker - a plain
/// walk-time capsule (name when it fits), closer to Apple's own style,
/// for JB's field test against the glyph markers.
private struct WalkPill: View {
    let name: String?
    let minutes: String
    let dark: Bool

    var body: some View {
        VStack(spacing: 2) {
            // Same look as the Settings > Maps preview: a small dark pill.
            Text(minutes.isEmpty ? "Station" : minutes)
                .font(.system(size: 12, weight: .bold)).monospacedDigit()
                .foregroundColor(.white)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(Color(hex: "#48484A")))
                .overlay(Capsule().stroke(.white.opacity(0.85), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            if let name {
                Text(name).font(.system(size: 11, weight: .semibold))
                    .foregroundColor(dark ? .white : Color(hex: "#14171C"))
                    .shadow(color: dark ? .black : .white, radius: 2)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Change 160 (R125): the rider's dot over the stops

extension NearbyView {
    /// The fix's accuracy as a glow radius on the map, in points (capped so a vague fix doesn't flood the map).
    fileprivate func accuracyPoints(_ accuracy: Double) -> Double {
        guard accuracy.isFinite, accuracy > 0, let region = mapRegion, mapSize.height > 0 else { return 0 }
        let metresPerPoint = region.span.latitudeDelta * 111_320 / Double(mapSize.height)
        guard metresPerPoint.isFinite, metresPerPoint > 0 else { return 0 }
        return min(accuracy / metresPerPoint, 160)
    }
}

/// The rider's blue dot, as MapKit draws it (white ring, system location blue, a soft accuracy glow), but drawn
/// by the app so it sits above the stop glyphs (R125).
struct RiderDotView: View {
    let accuracyPoints: Double

    var body: some View {
        let blue = Color(uiColor: .systemBlue)
        ZStack {
            if accuracyPoints > 11 {
                Circle().fill(blue.opacity(0.14)).frame(width: accuracyPoints * 2, height: accuracyPoints * 2)
            }
            Circle().fill(.white).frame(width: 22, height: 22).shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            Circle().fill(blue).frame(width: 16, height: 16)
        }
        .accessibilityElement()
        .accessibilityLabel("Your location")
    }
}
