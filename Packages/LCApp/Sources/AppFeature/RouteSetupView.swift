import Presentation
import Domain
import Application
import SwiftUI
import MapKit

// Route Setup screen, ported from the Design canvas's Planner.dc.html.
// Two entry modes (Journey Planner / Manual Legs) — "Single Line" was
// removed (2026-10-04): Manual Legs now covers that case and also
// carries a transit-line selection for the route. The app's `Route`
// model (Models.swift) only has origin + optional destination — there
// is no multi-leg representation yet. In every mode, Save keeps both
// FROM and TO (an earlier build dropped the destination in the old
// Single Line mode, so a chosen destination never reached the board):
//   - Manual Legs: from/to (+ optional selected line) saved directly.
//   - Journey Planner: from/to, calls the broker's /v1/journey and
//     lets the user commit one of the returned routes (or just Save).
// This screen is shared by both commute periods (Morning/Evening) —
// settings.commutePeriod decides the subtitle shown and which WINDOW
// pair (settings.activeWindow{Start,End}Minutes) is being edited; the
// origin/destination route itself is still a single shared Route.
// WINDOW FROM/TO are real time pickers.

enum RouteEntryMode: String, CaseIterable {
    case planner, manual
}

struct RouteSetupView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemScheme
    @State private var mode: RouteEntryMode
    @State private var origin: Station
    @State private var destination: Station?
    @State private var pickingField: PickingField?
    @State private var routes: [JourneyRoute] = []
    @State private var selectedRouteIndex: Int?
    @State private var isLoadingRoutes = false
    @State private var routesError: String?
    @State private var windowStart: Date
    @State private var windowEnd: Date
    @State private var selectedLine: String

    let onSave: (Route, Int, Int) -> Void

    enum PickingField: Identifiable {
        case from, to
        var id: Self { self }
    }

    init(route: Route, windowStartMinutes: Int, windowEndMinutes: Int, selectedLine: String = "",
         onSave: @escaping (Route, Int, Int) -> Void) {
        _origin = State(initialValue: route.origin)
        _destination = State(initialValue: route.destination)
        _mode = State(initialValue: .manual)
        _windowStart = State(initialValue: Self.date(fromMinutes: windowStartMinutes))
        _windowEnd = State(initialValue: Self.date(fromMinutes: windowEndMinutes))
        _selectedLine = State(initialValue: selectedLine)
        self.onSave = onSave
    }

    private static func date(fromMinutes minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: AppAmbient.now()) ?? AppAmbient.now()
    }

    private static func minutes(from date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Unified onto ThemeManager.tokens (JB, 2026-10-05): this screen
    /// used to be frozen to the mockup's own light palette, so it stuck
    /// out against a Night or High Contrast selection everywhere else
    /// in the app. `tokens.background` doubles as the inactive-chip/
    /// track color (it already matches the mockup's `#EDF1F4` in Day),
    /// and `tokens.divider` covers hairlines and borders.
    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Set up a route").font(.system(size: 20, weight: .bold)).foregroundColor(tokens.ink)
                        Text(settings.commutePeriod.label).font(.system(size: 13)).foregroundColor(tokens.muted)
                    }
                    entryModeControl
                    ticketCard
                    if mode == .planner {
                        plannerResults
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .background(tokens.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .sheet(item: $pickingField) { field in
            StationSearchView { station in
                switch field {
                case .from: origin = station
                case .to: destination = station
                }
                if mode == .planner { fetchRoutes() }
            }
        }
        .task {
            if mode == .planner { fetchRoutes() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrandMark(size: 22)
            (Text("London").fontWeight(.medium) + Text("Commuter").fontWeight(.bold).foregroundColor(tokens.wordmarkAccent))
                .font(.system(size: 13))
                .foregroundColor(tokens.ink)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .foregroundColor(tokens.muted)
                    .frame(width: 32, height: 32)
            }
        }
    }

    private var entryModeControl: some View {
        HStack(spacing: 0) {
            modeButton("JOURNEY PLANNER", .planner)
            modeButton("MANUAL LEGS", .manual)
        }
        .padding(4)
        .background(tokens.divider)
        .cornerRadius(12)
    }

    private func modeButton(_ title: String, _ value: RouteEntryMode) -> some View {
        Button {
            mode = value
            if mode == .planner { fetchRoutes() }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(mode == value ? tokens.background : tokens.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(mode == value ? tokens.ink : Color.clear)
                .cornerRadius(9)
        }
    }

    private var stripeColor: Color {
        switch mode {
        // Fixed brand accent, not a theme token — sourced from the shared
        // palette so it tracks TransitPalette if that purple ever changes.
        case .manual: return Color(hex: TransitPalette.identityHex(line: "Elizabeth line", mode: nil))
        case .planner: return tokens.accent
        }
    }

    private var ticketCard: some View {
        VStack(spacing: 0) {
            Rectangle().fill(stripeColor).frame(height: 6)

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 4) {
                        Circle().strokeBorder(tokens.muted, lineWidth: 2).frame(width: 9, height: 9)
                        Rectangle().fill(tokens.divider).frame(width: 1, height: 30)
                        Circle().fill(tokens.accent).frame(width: 9, height: 9)
                    }
                    .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 10) {
                        fromToField(label: "FROM", value: origin.name) { pickingField = .from }
                        Rectangle().fill(tokens.divider).frame(height: 1)
                        fromToField(label: "TO", value: destination?.name ?? "Choose a destination") { pickingField = .to }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        if let destination {
                            let oldOrigin = origin
                            origin = destination
                            self.destination = oldOrigin
                            if mode == .planner { fetchRoutes() }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .foregroundColor(tokens.muted)
                            .frame(width: 32, height: 32)
                            .background(tokens.background)
                            .cornerRadius(10)
                    }
                }

                if mode == .manual {
                    // Multi-leg commutes (2026-10-07): every leg's stations,
                    // transit type and line, saved as the morning or evening
                    // commute the Commute tab follows.
                    NavigationLink {
                        CommuteRouteEditor(trip: nil,
                                           initial: settings.commutePeriod == .morning ? commute.morningRoute
                                               : (commute.eveningRoute ?? commute.morningRoute?.reversed),
                                           purpose: settings.commutePeriod == .morning ? .morning : .evening)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 15, weight: .semibold))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Build your commute leg by leg").font(.system(size: 14, weight: .bold))
                                Text("Stations, transit type and line for each leg; add or delete legs.")
                                    .font(.system(size: 11)).foregroundColor(tokens.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundColor(tokens.muted)
                        }
                        .foregroundColor(tokens.ink)
                        .padding(12)
                        .background(tokens.background)
                        .cornerRadius(12)
                    }
                    lineSelector
                }
                if mode == .planner {
                    prioritySelector
                }

                HStack(spacing: 10) {
                    windowField("WINDOW FROM", $windowStart)
                    windowField("WINDOW TO", $windowEnd)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)

            HStack(spacing: 4) {
                ForEach(0..<18, id: \.self) { _ in
                    Circle().fill(tokens.background).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 10)
            Rectangle().fill(tokens.divider).frame(height: 1)

            HStack {
                Text("REF \(refCode)").font(.system(size: 9)).foregroundColor(tokens.muted)
                Spacer()
                Button(action: save) {
                    Text("Save route")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(tokens.background)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(tokens.ink)
                        .cornerRadius(10)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .background(tokens.surface)
        .cornerRadius(18)
        .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }

    private func fromToField(label: String, value: String, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 9.5)).foregroundColor(tokens.muted)
                Text(value).font(.system(size: 15, weight: .semibold)).foregroundColor(tokens.ink)
            }
        }
        .buttonStyle(.plain)
    }

    /// Manual Legs' transit-line selection (feature, 2026-10-04):
    /// choosing a line here both tags the route for AppSettings.isOnRoute
    /// (powers the bold/gray route-highlighting on the board) and is
    /// what the Line Timeline drill-down looks up via LineColors.tflLineID.
    private var lineSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LINE").font(.system(size: 9.5)).foregroundColor(tokens.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    lineChip(name: "", label: "Any line")
                    ForEach(LineColors.selectableLines, id: \.self) { name in
                        lineChip(name: name, label: name)
                    }
                }
            }
        }
    }

    // Deliberate deviation from a plain LineChip swap: this is a
    // selection pill with its own selected/unselected visual language
    // (inverted fill + ink/background text), not a display chip, so a
    // full LineChip here would fight that state and double up the
    // label. Keeping the small swatch, just sourcing its colour from
    // the shared palette instead of the old standalone table.
    private func lineChip(name: String, label: String) -> some View {
        let isSelected = selectedLine == name
        let swatchHex = name.isEmpty ? "#8A8680" : TransitPalette.identityHex(line: name, mode: nil)
        return Button {
            selectedLine = name
        } label: {
            HStack(spacing: 6) {
                if !name.isEmpty {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: swatchHex)).frame(width: 8, height: 8)
                }
                Text(label).font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(isSelected ? tokens.background : tokens.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? tokens.ink : tokens.background)
            .cornerRadius(100)
        }
        .buttonStyle(.plain)
    }

    /// Journey Planner's trip-priority picker (feature, 2026-10-05):
    /// how the broker/TfL should rank route options — see
    /// AppSettings.JourneyPriority. Only shown in Journey Planner mode;
    /// Manual Legs has no ranking to pick, the person is already
    /// choosing the exact route.
    private var prioritySelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PRIORITY").font(.system(size: 9.5)).foregroundColor(tokens.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(JourneyPriority.allCases) { priority in
                        priorityChip(priority)
                    }
                }
            }
        }
    }

    private func priorityChip(_ priority: JourneyPriority) -> some View {
        let isSelected = settings.journeyPriority == priority
        return Button {
            settings.journeyPriority = priority
            fetchRoutes()
        } label: {
            Text(priority.label.uppercased())
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(isSelected ? tokens.background : tokens.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isSelected ? tokens.ink : tokens.background)
                .cornerRadius(100)
        }
        .buttonStyle(.plain)
    }

    private func windowField(_ label: String, _ value: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9)).foregroundColor(tokens.muted)
            DatePicker(label, selection: value, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
                .environment(\.locale, Locale(identifier: "en_GB"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tokens.background)
        .cornerRadius(10)
    }

    private var refCode: String {
        "LC-\(origin.id.suffix(3))-\(destination?.id.suffix(3) ?? "---")"
    }

    private var plannerResults: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoadingRoutes {
                ProgressView().frame(maxWidth: .infinity, alignment: .center).padding(.top, 8)
            } else if let routesError {
                Text(routesError)
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
            } else if destination == nil {
                Text("Choose a destination to see route options")
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
            } else if routes.isEmpty {
                Text("No routes found")
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
            } else {
                Text("\(routes.count) ROUTES FOUND")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(tokens.muted)
                ForEach(Array(routes.enumerated()), id: \.offset) { index, route in
                    routeCard(route, index: index)
                }
            }
        }
    }

    /// Reveal (tap the card) and confirm (tap "Use this route") are two
    /// separate, clearly-labeled actions — product audit 2026-10-06, fix
    /// B. The previous single button overloaded both onto one tap
    /// target whose label changed meaning after the first tap ("Select
    /// this route" → "Use this route"), which read as "pick this one"
    /// rather than "show me the map" and buried the map behind a
    /// disguised intermediate step. Now: tapping anywhere in the card's
    /// info area only ever expands/collapses that route's map (free to
    /// browse, never commits); the "Use this route" button always means
    /// exactly what it says and saves immediately, whether or not the
    /// card happened to be expanded first. (The map-reveal-before-save
    /// ordering bug this screen's Git history mentions — save() calling
    /// dismiss() before a render pass could show the map — no longer
    /// applies: there's no state where tapping to reveal the map and
    /// tapping to save are the same action.)
    private func routeCard(_ route: JourneyRoute, index: Int) -> some View {
        let isSelected = selectedRouteIndex == index
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                selectedRouteIndex = isSelected ? nil : index
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .lastTextBaseline) {
                        Text("\(route.durationMinutes) min").font(.system(size: 20, weight: .bold)).foregroundColor(tokens.ink)
                        Spacer()
                        Text("\(DepartureFormatting.clockTime(fromISO8601: route.departureTime)) – \(DepartureFormatting.clockTime(fromISO8601: route.arrivalTime))")
                            .font(.system(size: 12))
                            .foregroundColor(tokens.muted)
                        Image(systemName: isSelected ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(tokens.muted)
                    }
                    HStack(spacing: 4) {
                        // Pulled forward from Phase 3 (apple-maps-implementation-
                        // plan.md §3.1): BrokerClient now always sends
                        // `geometry=1` (build 7, §2.3), so walking legs start
                        // arriving in every journey response from this build
                        // on — filtering them back out of the chip row restores
                        // build-6's chip behaviour (walking legs are for the
                        // map, added in Phase 3, not this chip list; transferNote
                        // was already computed server-side ignoring walking legs).
                        ForEach(route.legs.filter { !$0.isWalking }) { leg in
                            RoundedRectangle(cornerRadius: 2).fill(Color(hex: leg.color)).frame(width: 9, height: 9)
                            Text(leg.label).font(.system(size: 12)).foregroundColor(tokens.muted)
                        }
                        Text("· \(route.transferNote)").font(.system(size: 11.5)).foregroundColor(tokens.muted)
                    }
                    // Change 11: the broker-computed fare; Change 228: only with Settings › Show fares on.
                    if let fare = FareDisplay.shown(route.fare, showFares: settings.showFares) {
                        HStack(spacing: 6) {
                            Text(fare.shortText).font(.system(size: 14, weight: .bold)).foregroundColor(tokens.ink)
                            if !fare.detailText.isEmpty {
                                Text(fare.detailText).font(.system(size: 11.5)).foregroundColor(tokens.muted)
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            if isSelected {
                routeMap(route)
            }

            Button {
                selectedRouteIndex = index
                save()
            } label: {
                Text("Use this route")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(tokens.onFill)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(tokens.fill)
                    .cornerRadius(10)
            }
        }
        .padding(14)
        .background(tokens.surface)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(isSelected ? tokens.accent : tokens.divider, lineWidth: 2))
        .cornerRadius(16)
    }

    /// Route-context map for the selected card only (apple-maps-
    /// implementation-plan.md §3.1) — keeps the results list light,
    /// since rendering an MKMapView per unselected card would be
    /// wasteful. Hidden entirely (not shown empty) when no leg carries
    /// path geometry: an older/undeployed broker, or a Route fetched
    /// without `?geometry=1`, leaves every leg's `coordinates` empty.
    @ViewBuilder
    private func routeMap(_ route: JourneyRoute) -> some View {
        if route.legs.contains(where: { !$0.coordinates.isEmpty }) {
            VStack(alignment: .leading, spacing: 8) {
                StationMapView(stations: routeMapPins(route),
                                polylines: route.legs.map { ($0.coordinates.map(\.cl), $0.color) },
                                interactive: false,
                                palette: MapPalette(tokens: tokens, isDark: isDarkMap))
                    .frame(height: 220)
                    .cornerRadius(12)

                Button {
                    openInAppleMaps(route)
                } label: {
                    Label("Open in Apple Maps", systemImage: "map")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(tokens.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(tokens.background)
                        .cornerRadius(10)
                }
            }
        }
    }

    private var isDarkMap: Bool {
        ThemeManager.resolvedTheme(settings.theme, systemScheme: systemScheme) != .day
    }

    /// Pins for the route map: this screen's own origin/destination
    /// (the ones actually searched/selected — carry coordinates when
    /// the broker/search provided them) plus a synthesized pin at the
    /// end of every non-final, non-walking leg (a change of transit) —
    /// apple-maps-implementation-plan.md §3.1.
    private func routeMapPins(_ route: JourneyRoute) -> [Station] {
        var pins = [origin, destination].compactMap { $0 }
        let nonWalking = route.legs.filter { !$0.isWalking }
        for (index, leg) in nonWalking.enumerated() where index < nonWalking.count - 1 {
            guard let last = leg.coordinates.last else { continue }
            pins.append(Station(id: "xfer-\(index)", name: leg.to ?? "Change",
                                 lat: last.latitude, lon: last.longitude))
        }
        return pins
    }

    /// "Open in Apple Maps" target: the end of the first walking leg
    /// (walk to the first station) when there is one, otherwise the
    /// journey's destination — apple-maps-implementation-plan.md §3.1.
    private func openInAppleMaps(_ route: JourneyRoute) {
        if let walk = route.legs.first(where: { $0.isWalking }), let end = walk.coordinates.last {
            AppAmbient.openWalkingDirections(end, walk.to ?? "Start of journey")
        } else if let coordinate = destination?.coordinate {
            AppAmbient.openWalkingDirections(coordinate, destination?.name ?? "Destination")
        }
    }

    private func fetchRoutes() {
        guard mode == .planner, let destination else { return }
        Task {
            isLoadingRoutes = true
            routesError = nil
            do {
                routes = try await fetchRoutesForCurrentPriority(to: destination)
                // Auto-expand the top (broker-recommended) route's map —
                // product audit 2026-10-06, fix B: the map used to be
                // reachable only behind a tap that looked like "pick
                // this one," not "show me the map," so most people
                // never saw it existed. Showing it by default for the
                // first route means zero taps are needed to discover
                // the feature at all; tapping a different card still
                // switches which one is expanded.
                selectedRouteIndex = routes.isEmpty ? nil : 0
            } catch let error as BrokerError {
                routesError = error.errorDescription
                routes = []
                selectedRouteIndex = nil
            } catch {
                routesError = "Unknown error: \(error.localizedDescription)"
                routes = []
                selectedRouteIndex = nil
            }
            isLoadingRoutes = false
        }
    }

    /// Calls the broker per the current priority picker.
    ///
    /// `.preferredMode` is implemented here, client-side, rather than as
    /// a broker `priority` value: it restricts the search to Settings'
    /// enabled transit modes (the same `modes` filter the departure
    /// board uses), then retries unfiltered only if that comes back
    /// with no routes at all — "preferred... when available" degrading
    /// to "any mode" rather than showing a dead end. Every other
    /// priority (including `.leastExpensive`, which the broker's own
    /// journeyPreferenceFor already falls back to TfL's default for —
    /// see that function's doc comment) is sent straight through as
    /// the `priority` param.
    private func fetchRoutesForCurrentPriority(to destination: Station) async throws -> [JourneyRoute] {
        if settings.journeyPriority == .preferredMode {
            let preferred = try await AppAmbient.broker.fetchJourneyRoutes(
                from: origin.id, to: destination.id, modes: settings.enabledModesQueryParam)
            if !preferred.isEmpty { return preferred }
            return try await AppAmbient.broker.fetchJourneyRoutes(from: origin.id, to: destination.id)
        }
        return try await AppAmbient.broker.fetchJourneyRoutes(
            from: origin.id, to: destination.id, priority: settings.journeyPriority.rawValue)
    }

    private func save() {
        settings.selectedLineName = mode == .manual ? selectedLine : ""
        onSave(Route(origin: origin, destination: destination),
               Self.minutes(from: windowStart), Self.minutes(from: windowEnd))
        dismiss()
    }
}

#Preview {
    RouteSetupView(route: Route(origin: Station(id: "940GZZLUEUS", name: "Euston"), destination: nil),
                   windowStartMinutes: 480, windowEndMinutes: 600) { _, _, _ in }
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
        .environmentObject(CommuteStore(defaults: MemoryKeyValueStore()))
}
