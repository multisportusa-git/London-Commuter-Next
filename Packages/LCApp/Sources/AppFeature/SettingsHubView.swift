import Presentation
import Application
import Domain
import LookFeature
#if DEBUG
import CommuterThemes
#endif
import SwiftUI

// Settings S0 (2026-10-07): the new Settings hub — replaces the old flat
// SettingsView() at ContentView.swift's Settings tab. Per
// SETTINGS_IMPLEMENTATION_PLAN.md S0.2, row values are placeholders for
// now ("") — live value summaries are Settings S1 work. The six rows
// below navigate to the pages in SettingsPages.swift, each hosting the
// exact controls SettingsView.swift already had, just regrouped.

struct SettingsHubView: View {
    @EnvironmentObject var commute: CommuteStore
    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @EnvironmentObject var landing: LandingConfig
    @Environment(\.colorScheme) var colorScheme
    /// Settings › Look (Change 217): the saved template · theme, re-read each time the hub appears (the Look page
    /// saves through CommuterData's `LabsLook` and reloads `LiveLook`, so a template or theme change applies at once).
    @State private var lookSummary: String = LookPickerModel.savedSummary(store: AppAmbient.labsLook)
    @State private var lookSpoken: String = LookPickerModel.savedSummary(store: AppAmbient.labsLook, .spoken)

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: colorScheme).tokens
    }

    /// The scheme of the ground this hub paints (Core): Night and High Contrast dark, Day light, Auto the phone's.
    private var pageScheme: ColorScheme {
        ThemeManager.chromeScheme(settings: settings, scheme: colorScheme)
    }

    private var locationStatusLabel: String {
        switch location.status {
        case .notDetermined: return "Not yet requested"
        case .denied, .restricted: return "Off — tap to allow"
        case .authorizedWhenInUse: return "While using"
        case .authorizedAlways: return "Always"
        @unknown default: return "Unknown"
        }
    }

    // MARK: Settings S1.6 — live hub value summaries (spec §5)

    private var resolvedTheme: AppTheme {
        ThemeManager.resolvedTheme(settings.theme, systemScheme: colorScheme)
    }

    private var boardsSummary: String {
        "\(settings.boardStyle.name) · \(settings.boardContentMode.label)"
    }

    private var mapsSummary: String {
        "\(settings.mapMarkerStyle.label) · Apple labels \(settings.mapAppleTransit ? "On" : "Off")"
    }

    private var transitModesSummary: String {
        if settings.enabledModes.count == TransitMode.allCases.count { return "All 7" }
        if settings.enabledModes.isEmpty { return "None" }
        return TransitMode.allCases.filter { settings.enabledModes.contains($0) }.map(\.label).joined(separator: ", ")
    }

    private var appearanceSummary: String {
        let themeLabel = resolvedTheme.label.capitalized
        let scalePart = "\(Int(settings.textScale))%"
        if resolvedTheme == .highContrast {
            return "\(themeLabel) · \(scalePart)"
        }
        return "\(themeLabel) · \(settings.palette.name) · \(scalePart)"
    }

    @ViewBuilder private var sectionA: some View {
        Section {
            CommuteHeroCard(tokens: tokens)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }

    }

    @ViewBuilder private var sectionB: some View {
        Section {
            NavigationLink(value: SettingsRoute.boards) {
                SettingsRow(icon: "rectangle.on.rectangle", iconColor: Color(hex: "#FF6A00"),
                            title: "Boards", value: boardsSummary, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("boards"))
            NavigationLink(value: SettingsRoute.maps) {
                SettingsRow(icon: "map", iconColor: Color(hex: "#1F8A4C"),
                            title: "Maps", value: mapsSummary, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("maps"))
            NavigationLink(value: SettingsRoute.modes) {
                SettingsRow(icon: "tram.fill", iconColor: Color(hex: "#437EC1"),
                            title: "Transit Modes", value: transitModesSummary, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("modes"))
            // Change 228 (JB 17 Oct): fares on the route cards, off by default.
            Toggle(isOn: $settings.showFares) {
                SettingsRow(icon: "sterlingsign.circle", iconColor: Color(hex: "#1F8A4C"),
                            title: "Show fares", tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("show-fares"))
        } header: {
            Text("What you see").foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)

    }

    @ViewBuilder private var sectionC: some View {
        Section {
            NavigationLink(value: SettingsRoute.landing) {
                SettingsRow(icon: "hand.wave.fill", iconColor: Color(hex: "#FF6A00"),
                            title: "Landing page", value: landing.shownGreeting, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("landing"))
            NavigationLink(value: SettingsRoute.tabBar) {
                SettingsRow(icon: "dock.rectangle", iconColor: Color(hex: "#2E7D6B"),
                            title: "Button bar order", value: "", tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("tab-order"))
            NavigationLink(value: SettingsRoute.appearance) {
                SettingsRow(icon: "paintbrush.fill", iconColor: Color(hex: "#8A4FD1"),
                            title: "Appearance", value: appearanceSummary, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("appearance"))
            NavigationLink(value: SettingsRoute.look) {
                SettingsRow(icon: "square.on.square", iconColor: Color(hex: "#8A4FD1"),
                            title: CopyKey.lookTitle.text(), value: lookSummary, tokens: tokens)
            }
            .accessibilityValue(lookSpoken)
            .a11yID(A11yID.settingsRow("look"))
        } header: {
            Text("How it looks").foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)

    }

    @ViewBuilder private var sectionD: some View {
        Section {
            NavigationLink(value: SettingsRoute.commute) {
                SettingsRow(icon: "arrow.left.arrow.right", iconColor: Color(hex: "#B8780A"),
                            title: "Commute", value: "", tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("commute"))
        } header: {
            Text("Commute").foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)

    }

    @ViewBuilder private var moreSection: some View {
        Section {
            Button {
                if location.status == .denied || location.status == .restricted,
                   let url = URL(string: AppAmbient.settingsURLString) {
                    AppAmbient.openURL(url)
                }
            } label: {
                SettingsRow(icon: "location.fill", iconColor: Color(hex: "#5B6168"),
                            title: "Location", value: locationStatusLabel, showsChevron: true, tokens: tokens)
            }
            .buttonStyle(.plain)
            .a11yID(A11yID.settingsRow("location"))

            NavigationLink(value: SettingsRoute.about) {
                SettingsRow(icon: "info.circle.fill", iconColor: Color(hex: "#6B7280"),
                            title: "About & Data", value: SettingsView.buildLabel, tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("about"))
        } header: {
            Text("More").foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)

    }

    @ViewBuilder private var labsSection: some View {
        // Labs (ADR-008, S3.2): a journey's new screens, turned on or off
        // here (or on with -labs for one run). With no choice made, New
        // Board and Trip are on, and Classic turns them off (the toggles are disabled while
        // Classic is chosen; saved choices come back when it is left) (Change 222).
        Section {
            Toggle(isOn: Binding(
                get: { AppAmbient.labs.isOn(.newBoard) },
                set: { AppAmbient.labs.set(.newBoard, on: $0) }
            )) {
                SettingsRow(icon: "flask.fill", iconColor: Color(hex: "#7C3AED"),
                            title: "New Board", tokens: tokens)
            }
            .disabled(AppAmbient.labs.isForcedOn(.newBoard) || AppAmbient.labs.isClassicRun)
            .a11yID(A11yID.settingsRow("labs-new-board"))
            // Cycle 1 PR-C: the trip overlay (On board pill, one app-wide lock) and "Track" / "I'm on this"
            // starting the new trip. Off by default; off is exactly the app as it was.
            Toggle(isOn: Binding(
                get: { AppAmbient.labs.isOn(.newTrip) },
                set: { AppAmbient.labs.set(.newTrip, on: $0) }
            )) {
                SettingsRow(icon: "flask.fill", iconColor: Color(hex: "#7C3AED"),
                            title: "New Trip", tokens: tokens)
            }
            .disabled(AppAmbient.labs.isForcedOn(.newTrip) || AppAmbient.labs.isClassicRun)
            .a11yID(A11yID.settingsRow("labs-new-trip"))
            // Change 237: the Commute tab on the new layers, in the chosen Look. On by default; off is the original tab.
            Toggle(isOn: Binding(
                get: { AppAmbient.labs.isOn(.newCommute) },
                set: { AppAmbient.labs.set(.newCommute, on: $0) }
            )) {
                SettingsRow(icon: "flask.fill", iconColor: Color(hex: "#7C3AED"),
                            title: "New Commute", tokens: tokens)
            }
            .disabled(AppAmbient.labs.isForcedOn(.newCommute) || AppAmbient.labs.isClassicRun)
            .a11yID(A11yID.settingsRow("labs-new-commute"))
            // Change 239: the Stations tab as the new Find / Near me. On by default (N9, K13); off is the original screen.
            Toggle(isOn: Binding(
                get: { AppAmbient.labs.isOn(.newNearMe) },
                set: { AppAmbient.labs.set(.newNearMe, on: $0) }
            )) {
                SettingsRow(icon: "flask.fill", iconColor: Color(hex: "#7C3AED"),
                            title: "New Near me", tokens: tokens)
            }
            .disabled(AppAmbient.labs.isForcedOn(.newNearMe) || AppAmbient.labs.isClassicRun)
            .a11yID(A11yID.settingsRow("labs-new-near-me"))
        } header: {
            Text("Labs").foregroundColor(tokens.muted)
        } footer: {
            Text(AppAmbient.labs.isClassicRun
                 ? "Classic is chosen in Look, so these stay off. Choose another look to use them."
                 : CopyKey.settingsLabsFooter.text())
                .foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)

    }

    @ViewBuilder private var developerSection: some View {
        #if DEBUG
        // S3.4: requests, cache hits, last errors, GPS, flags, build.
        Section {
            NavigationLink {
                DiagnosticsView(labs: AppAmbient.labs, counter: AppAmbient.counter, buildLabel: AppAmbient.buildLabel,
                                gpsAccuracy: location.location?.horizontalAccuracy,
                                themeID: AppAmbient.liveLook.look.theme.id.rawValue)
            } label: {
                SettingsRow(icon: "stethoscope", iconColor: Color(hex: "#5B6168"),
                            title: "Diagnostics", tokens: tokens)
            }
            .a11yID(A11yID.settingsRow("diagnostics"))
        } header: {
            Text("Developer").foregroundColor(tokens.muted)
        }
        .listRowBackground(tokens.surface)
        #endif
    }

    var body: some View {
        NavigationStack(path: $commute.settingsPath) {
            List {
                sectionA
                sectionB
                sectionC
                sectionD
                moreSection
                labsSection
                developerSection
            }
            .navigationTitle("Settings")
            // KS H-1: the hub paints the look's own ground and rows, like every page pushed from it, so Night's white row titles
            // never sit on the system's light list (a Night page on a light phone), and its bar takes that ground's scheme
            // (settingsNavBar). The system's own colours inside it (chevrons, toggles, separators) take the page scheme too.
            .scrollContentBackground(.hidden)
            .background(tokens.background.ignoresSafeArea())
            .listRowSeparatorTint(tokens.divider)
            .environment(\.colorScheme, pageScheme)
            .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsLockControl() } }
            .onChange(of: commute.settingsPath) {
                lookSummary = LookPickerModel.savedSummary(store: AppAmbient.labsLook)
                lookSpoken = LookPickerModel.savedSummary(store: AppAmbient.labsLook, .spoken)
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                // The lock works everywhere (JB 21 Oct): every Settings subpage carries the same control as the hub.
                Group {
                    switch route {
                    case .commute: CommuteSettingsPage()
                    case .boards: BoardsSettingsPage()
                    case .appearance: AppearanceSettingsPage()
                    case .look:
                        // KS4 F2: the Look page is a Form in the package, so the look's ground and scheme are put on it here.
                        LookSettingsPage(isLocked: settings.isLocked, flags: AppAmbient.labs,
                                         model: LookPickerModel(store: AppAmbient.labsLook, glyphStore: AppAmbient.glyphStore,
                                                                args: AppAmbient.launch, live: AppAmbient.liveLook))
                            .settingsListGround(settings: settings, systemScheme: colorScheme, ground: tokens.background, separator: tokens.divider)
                    case .maps: MapsSettingsPage()
                    case .modes: TransitModesSettingsPage()
                    case .landing: LandingSettingsPage()
                    case .tabBar: TabBarSettingsPage()
                    case .about: AboutSettingsPage()
                    }
                }
                .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsLockControl() } }
            }
        }
    }
}

extension View {
    /// KS4 (F1, F2): a List or Form page paints the look's own ground, not the system's grouped one, and takes the scheme of
    /// that ground (Night and High Contrast dark, Day light, Auto the phone's) so the system's colours inside it (row
    /// backgrounds of a Form, primary and secondary text, chevrons, toggles) agree with it; the bar follows too.
    func settingsListGround(settings: AppSettings, systemScheme: ColorScheme, ground: Color, separator: Color) -> some View {
        let dark = ThemeManager.chromeScheme(settings: settings, scheme: systemScheme) == .dark
        return self
            .scrollContentBackground(.hidden)
            .background(ground.ignoresSafeArea())
            .listRowSeparatorTint(separator)
            .environment(\.colorScheme, dark ? .dark : .light)
            .settingsNavBar(settings: settings, systemScheme: systemScheme, background: ground)
    }
}
