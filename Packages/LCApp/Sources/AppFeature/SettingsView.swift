import Presentation
import Application
import Domain
import SwiftUI
import CoreLocation

// Appearance settings screen, ported section-by-section from the
// Design canvas's Settings.dc.html: Theme, Color palette, Board style,
// Board color (Split-flap only), Font, Text size (presets + slider),
// Density, and the live Preview card.
//
// Unified onto ThemeManager.tokens (JB, 2026-10-05): the screen used
// to be frozen to the mockup's light-surface styling regardless of the
// selected Theme, so switching to Night (or High Contrast) left this
// screen looking disconnected from the rest of the app. It now tracks
// the live theme/palette like the Preview card below already did.
// `sectionLabelColor`/`cardBorderColor`/`trackColor` map onto
// `tokens.muted`/`tokens.divider`; `activeBackground`/
// `activeForeground` become an ink/background inversion for selected
// chips, so this still reads correctly in every theme without adding
// new token fields beyond `divider`.

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var systemScheme

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }
    private var screenBackground: Color { tokens.background }
    private var sectionLabelColor: Color { tokens.muted }
    private var trackColor: Color { tokens.divider }
    private var cardBorderColor: Color { tokens.divider }
    private var inkColor: Color { tokens.ink }
    private var mutedColor: Color { tokens.muted }
    private var accentOrange: Color { tokens.accent }
    private var activeBackground: Color { tokens.ink }
    private var activeForeground: Color { tokens.background }
    private var cardBackground: Color { tokens.surface }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // What the app shows comes before how it looks.
                boardStyleSection
                appBoardOnlyNote
                themeSection
                paletteSection
                boardContentSection
                transitModesSection
                nearbyMapSection
                routeLabelsSection
                boardColorSection
                fontSection
                textSizeSection
                densitySection
                previewSection
                locationSection
                attributionSection
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(screenBackground.ignoresSafeArea())
        // Was "Appearance" — product audit 2026-10-06, fix D: this
        // screen also holds Board content filters, Transit mode
        // toggles, Board color, location status and data-source
        // attribution, none of which are "appearance." "Settings" is
        // the one title that actually matches everything here, and
        // this remains the app's only settings/info surface.
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Was barely legible: a plain Text placed in the nav bar's
            // trailing slot still picked up the surrounding toolbar's
            // shared glass/pill background on newer OS builds, which
            // combined with the muted color to make it nearly invisible
            // (product feedback, 2026-10-06). `sharedBackgroundVisibility`
            // is iOS 26+ only (confirmed via a real CI build failure,
            // not assumed — iOS 18 was an incorrect first guess) and
            // opts this one item out of that shared background so it's
            // plain text again; raised the color/weight too so it reads
            // clearly against either background on any OS version this
            // still builds against (deployment target 16).
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Text(Self.buildLabel)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(inkColor.opacity(0.85))
                        .accessibilityLabel("Version \(Self.buildLabel)")
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Text(Self.buildLabel)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(inkColor.opacity(0.85))
                        .accessibilityLabel("Version \(Self.buildLabel)")
                }
            }
        }
    }

    /// e.g. "v1.0 (14)" — marketing version and build number from Info.plist (CommuterCore.BuildInfo).
    static var buildLabel: String { AppAmbient.buildLabel }

    // MARK: Sections

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, design: .monospaced))
            .kerning(1.2)
            .foregroundColor(sectionLabelColor)
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Theme")
            HStack(spacing: 0) {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        settings.theme = theme
                    } label: {
                        Text(theme.label)
                            .font(.system(size: 10, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.theme == theme ? activeBackground : .clear)
                            .foregroundColor(settings.theme == theme ? activeForeground : mutedColor)
                            .cornerRadius(9)
                    }
                }
            }
            .padding(4)
            .background(trackColor)
            .cornerRadius(12)

            Text(settings.theme.detail)
                .font(.system(size: 11))
                .foregroundColor(mutedColor)
        }
    }

    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Color palette")
            HStack(alignment: .top, spacing: 12) {
                ForEach(AppPalette.allCases) { palette in
                    Button {
                        settings.palette = palette
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                Circle()
                                    .fill(Color(hex: "#1C1C1E"))
                                    .frame(width: 46, height: 46)
                                Circle()
                                    .fill(Color(hex: palette.swatchHex))
                                    .frame(width: 18, height: 18)
                            }
                            .overlay(
                                Circle().stroke(
                                    settings.palette == palette
                                        ? Color(hex: palette.swatchHex)
                                        : .clear,
                                    lineWidth: 3
                                )
                            )
                            Text(palette.name)
                                .font(.system(size: 10.5,
                                              weight: settings.palette == palette ? .heavy : .semibold))
                                .foregroundColor(settings.palette == palette ? inkColor : mutedColor)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var boardStyleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Board style")
            VStack(spacing: 8) {
                ForEach(BoardStyle.allCases) { style in
                    Button {
                        settings.boardStyle = style
                    } label: {
                        HStack(spacing: 12) {
                            Text("08:14")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: style.swatchForegroundHex))
                                .frame(width: 44, height: 32)
                                .background(Color(hex: style.swatchBackgroundHex))
                                .cornerRadius(6)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(style.name)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(inkColor)
                                Text(style.detail)
                                    .font(.system(size: 11))
                                    .foregroundColor(mutedColor)
                            }
                            Spacer()
                            if settings.boardStyle == style {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(accentOrange)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.boardStyle == style ? accentOrange : cardBorderColor,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                }
            }
        }
    }

    /// Explains the App-board-only scope of every section below it —
    /// product audit 2026-10-06, fix D: Theme, Palette, Font, Text size
    /// and Density were a deliberate Phase 6 decision to only apply to
    /// the App board style (Split-flap/Minimal/Widget are fixed-look
    /// ports of their own Design canvas mockups), but nothing on this
    /// screen said so — switching to another board style made every
    /// one of those settings appear to silently stop working, with no
    /// explanation in sight.
    private var appBoardOnlyNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundColor(mutedColor)
            Text("Theme, Palette, Font, Text size and Density below only apply to the App board style. Split-flap, Minimal and Widget each use their own fixed look.")
                .font(.system(size: 11.5))
                .foregroundColor(mutedColor)
        }
        .padding(.horizontal, 2)
    }

    /// Feature, 2026-10-04: what the board displays — every transit at
    /// the station ("All transits & platforms", the long-standing
    /// default) or only the ones matching the saved commuter route
    /// ("Your commuter route only", via AppSettings.isOnRoute). Only
    /// applies to the App board style — Literal/Minimal/Widget are
    /// fixed-look ports of their own Design canvas mockups and always
    /// show everything, per JB's decision (see Theme/appearance note
    /// above ContentView.appBoard).
    private var boardContentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Board content")
            VStack(spacing: 8) {
                ForEach(BoardContentMode.allCases) { mode in
                    Button {
                        settings.boardContentMode = mode
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.label)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(inkColor)
                                Text(mode.detail)
                                    .font(.system(size: 11))
                                    .foregroundColor(mutedColor)
                            }
                            Spacer()
                            if settings.boardContentMode == mode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(accentOrange)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.boardContentMode == mode ? accentOrange : cardBorderColor,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                }
            }

            if settings.boardContentMode == .all {
                VStack(spacing: 8) {
                    boardContentToggle(
                        title: "Bold your route",
                        detail: "Departures on your commuter route are shown in bold.",
                        isOn: $settings.highlightRouteBold
                    )
                    boardContentToggle(
                        title: "Gray everything else",
                        detail: "Departures not on your commuter route are shown in gray.",
                        isOn: $settings.dimNonRouteGray
                    )
                }
                .padding(.top, 2)
            }
        }
    }

    private func boardContentToggle(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(inkColor)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(mutedColor)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(accentOrange)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardBorderColor, lineWidth: 1.5))
        .cornerRadius(12)
    }

    /// Feature, 2026-10-05: which transportation modes count toward a
    /// departure board, station search, and Journey Planner search —
    /// JB's "users should have ability to choose modes of
    /// transportation (toggle)" request. Every mode defaults to on
    /// (AppSettings.enabledModes' own default), so this reads as
    /// "untick what you don't want" rather than an opt-in list that
    /// starts empty.
    private var transitModesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Transit modes")
            Text("Choose which modes appear on your boards and in Journey Planner searches.")
                .font(.system(size: 11.5))
                .foregroundColor(mutedColor)
                .padding(.bottom, 4)
            VStack(spacing: 8) {
                ForEach(TransitMode.allCases) { mode in
                    boardContentToggle(
                        title: mode.label,
                        detail: mode.detail,
                        isOn: transitModeBinding(mode)
                    )
                }
            }
        }
    }

    /// Set<TransitMode> membership as a Bool binding, for the per-mode
    /// toggle rows above — SwiftUI's Toggle needs a Binding<Bool>, and
    /// AppSettings stores the modes as a Set (see its own doc comment
    /// for why: a comma-joined UserDefaults string, not per-mode keys).
    private func transitModeBinding(_ mode: TransitMode) -> Binding<Bool> {
        Binding(
            get: { settings.enabledModes.contains(mode) },
            set: { isOn in
                if isOn {
                    settings.enabledModes.insert(mode)
                } else {
                    settings.enabledModes.remove(mode)
                }
            }
        )
    }

    /// Nearby-stations map customization (product audit 2026-10-06,
    /// item K): the Map tab of Station Search used to have a fixed,
    /// code-only transit-type filter (rail + Underground, bus
    /// deliberately excluded) and a fixed 1500m default radius. This
    /// lets the person change both; `BrokerClient.fetchNearbyStations`
    /// and the broker's own `/v1/stations/nearby?types=&radius=`
    /// already read these values (see StationSearchView).
    private var nearbyMapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Nearby map")
            Text("Which transit types show as pins on the Nearby-stations map, and how far it searches.")
                .font(.system(size: 11.5))
                .foregroundColor(mutedColor)
                .padding(.bottom, 4)
            VStack(spacing: 8) {
                boardContentToggle(title: "Rail", detail: "National Rail, Overground, Elizabeth line",
                                    isOn: $settings.nearbyIncludeRail)
                boardContentToggle(title: "Underground", detail: "Tube, DLR and tram stops",
                                    isOn: $settings.nearbyIncludeUnderground)
                boardContentToggle(title: "Bus", detail: "Individual bus/tram stops near you",
                                    isOn: $settings.nearbyIncludeBus)
                boardContentToggle(title: "National Rail", detail: "Southeastern/Thameslink stations",
                                    isOn: $settings.nearbyIncludeNationalRail)
                boardContentToggle(title: "River Bus & Ferry", detail: "Uber Boat piers and the Woolwich Ferry",
                                    isOn: $settings.nearbyIncludeRiver)
            }
            HStack {
                Text("Search radius")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(inkColor)
                Spacer()
                Text("\(settings.nearbyRadiusM) m")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(sectionLabelColor)
            }
            .padding(.top, 2)
            Slider(value: Binding(
                get: { Double(settings.nearbyRadiusM) },
                set: { settings.nearbyRadiusM = Int($0) }
            ), in: 500...5000, step: 250)
            .tint(accentOrange)
        }
    }

    private var boardColorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("Board color")
            Text("Only applies to the Split-flap board style.")
                .font(.system(size: 11.5))
                .foregroundColor(mutedColor)
                .padding(.bottom, 4)

            HStack(spacing: 8) {
                ForEach(BoardColor.allCases) { color in
                    Button {
                        settings.boardColor = color
                    } label: {
                        VStack(spacing: 4) {
                            Text("08:14")
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: color.hex))
                            Text(color.name)
                                .font(.system(size: 9))
                                .foregroundColor(Color(hex: "#7A7A72"))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.boardColor == color
                                            ? Color(hex: color.hex)
                                            : Color(hex: "#2A2A28"),
                                        lineWidth: 2)
                        )
                        .cornerRadius(12)
                    }
                }
            }
            .opacity(settings.boardStyle == .literal ? 1 : 0.45)
            .disabled(settings.boardStyle != .literal)
        }
    }

    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Font")
            VStack(spacing: 8) {
                ForEach(AppFont.allCases) { font in
                    Button {
                        settings.font = font
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(font.label(newLayer: false))
                                    .font(font.font(size: 15, weight: .semibold))
                                    .foregroundColor(inkColor)
                                Text(font.hint(newLayer: false))
                                    .font(.system(size: 10))
                                    .foregroundColor(sectionLabelColor)
                            }
                            Spacer()
                            if settings.font == font {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(accentOrange)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.font == font ? accentOrange : cardBorderColor,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                }
            }
        }
    }

    private struct SizePreset: Identifiable {
        let label: String
        let value: Double
        let previewSize: CGFloat
        var id: String { label }
    }

    private let sizePresets: [SizePreset] = [
        SizePreset(label: "S", value: 85, previewSize: 11),
        SizePreset(label: "M", value: 100, previewSize: 13),
        SizePreset(label: "L", value: 115, previewSize: 15),
        SizePreset(label: "XL", value: 130, previewSize: 17),
    ]

    private var textSizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("Text size")
                Spacer()
                Text(settings.textScaleLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(sectionLabelColor)
            }

            HStack(spacing: 6) {
                ForEach(sizePresets) { preset in
                    Button {
                        settings.textScale = preset.value
                    } label: {
                        Text(preset.label)
                            .font(.system(size: preset.previewSize, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(settings.textScale == preset.value ? activeBackground : .clear)
                            .foregroundColor(settings.textScale == preset.value ? activeForeground : mutedColor)
                            .cornerRadius(9)
                    }
                }
            }

            HStack(spacing: 10) {
                Text("A").font(.system(size: 12)).foregroundColor(sectionLabelColor)
                Slider(value: $settings.textScale, in: 85...135, step: 1)
                    .tint(accentOrange)
                Text("A").font(.system(size: 20)).foregroundColor(sectionLabelColor)
            }
        }
    }

    private var routeLabelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Route map labels")
            HStack(spacing: 0) {
                ForEach([true, false], id: \.self) { all in
                    Button {
                        settings.routeLabelsAllStops = all
                    } label: {
                        Text(all ? "All stops" : "Next stop only")
                            .font(.system(size: 11.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.routeLabelsAllStops == all ? activeBackground : .clear)
                            .foregroundColor(settings.routeLabelsAllStops == all ? activeForeground : mutedColor)
                            .cornerRadius(9)
                    }
                    .accessibilityAddTraits(settings.routeLabelsAllStops == all ? .isSelected : [])
                }
            }
            .padding(4)
            .background(trackColor)
            .cornerRadius(12)
            Text(settings.routeLabelsAllStops
                 ? "Every stop on the route is named on the map. The start and finish are always named."
                 : "Only the next stop is named, with the start and finish.")
                .font(.system(size: 11))
                .foregroundColor(mutedColor)
        }
    }

    private var densitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Density")
            HStack(spacing: 0) {
                ForEach(BoardDensity.allCases) { density in
                    Button {
                        settings.density = density
                    } label: {
                        Text(density.label)
                            .font(.system(size: 11.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.density == density ? activeBackground : .clear)
                            .foregroundColor(settings.density == density ? activeForeground : mutedColor)
                            .cornerRadius(9)
                    }
                }
            }
            .padding(4)
            .background(trackColor)
            .cornerRadius(12)

            Text(settings.density.detail)
                .font(.system(size: 11))
                .foregroundColor(mutedColor)
        }
    }

    private var previewSection: some View {
        let tokens = ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
        let scale = settings.textScale / 100
        let pad = settings.density.rowPadding * scale
        let gap = settings.density.rowGap * scale
        let resolved = ThemeManager.resolvedTheme(settings.theme, systemScheme: systemScheme)
        let previewAccent = resolved == .highContrast ? Color.white : tokens.accent

        return VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Preview")
            VStack(alignment: .leading, spacing: gap) {
                IdentityChip(line: "Elizabeth line", mode: "elizabeth-line",
                             style: LCStyle(settings: settings, scheme: systemScheme), compact: true)
                HStack(alignment: .firstTextBaseline) {
                    Text("08:14")
                        .font(settings.font.font(size: 22 * scale, weight: .bold))
                        .foregroundColor(tokens.ink)
                    Spacer()
                    Text("4 MIN LATE")
                        .font(.system(size: 10.5 * scale, weight: .bold))
                        .foregroundColor(previewAccent)
                }
                Text("Platform 3 · Liverpool Street")
                    .font(settings.font.font(size: 12.5 * scale))
                    .foregroundColor(tokens.muted)
            }
            .padding(pad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tokens.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(tokens.surfaceBorder ?? .clear, lineWidth: 2)
            )
            .cornerRadius(16)
        }
    }
    // Required by the Rail Data Marketplace "Live Departure Board - Staff
    // Version" product's Open licence terms (attribution to Rail Delivery
    // Group required). Placed here rather than a separate About screen,
    // since this is currently the app's only settings/info surface.
    //
    // "Map data © Apple" line added — product audit 2026-10-06, fix D:
    // called out as a to-do in apple-maps-implementation-plan.md Phase 4
    // and never actually added until now.
    // TfL's open-data licence (verified against
    // https://tfl.gov.uk/corporate/terms-and-conditions/transport-data-service
    // on 2026-10-07) requires these exact three lines wherever the
    // Information is published — plan step 1.3a.
    private var attributionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Data sources")
            VStack(alignment: .leading, spacing: 4) {
                Text("Powered by TfL Open Data")
                Text("Contains OS data © Crown copyright and database rights 2016 and Geomni UK Map data © and database rights 2019")
                Text("National Rail data from National Rail Enquiries, provided by Rail Delivery Group under an Open licence.")
                Text("Rail track © OpenStreetMap contributors, under the Open Database License.")
                Text("Map data © Apple.")
            }
            .font(.system(size: 11))
            .foregroundColor(mutedColor)
        }
    }

    /// Location permission status, with a direct link into iOS Settings
    /// to change it — product audit 2026-10-06, fix D: previously there
    /// was no way to see or manage location access from inside the app
    /// at all; the only place a denied/restricted state was ever
    /// explained was StationSearchView's Map-mode banner, which only
    /// appears once you're already there and already denied.
    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Location access")
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(locationStatusLabel)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(inkColor)
                    Text("Used for Nearby stations on the map and the walk-time row.")
                        .font(.system(size: 11))
                        .foregroundColor(mutedColor)
                }
                Spacer()
                if location.status == .denied || location.status == .restricted {
                    Button("Open Settings") {
                        if let url = URL(string: AppAmbient.settingsURLString) {
                            AppAmbient.openURL(url)
                        }
                    }
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(accentOrange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(cardBackground)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(cardBorderColor, lineWidth: 1.5))
            .cornerRadius(12)
        }
    }

    private var locationStatusLabel: String {
        switch location.status {
        case .notDetermined: return "Not yet requested"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .authorizedWhenInUse, .authorizedAlways: return "Allowed"
        @unknown default: return "Unknown"
        }
    }
}

// T6: DeveloperAnsightSection (DEBUG-only Ansight enrolment) not carried: J item.

#Preview {
    NavigationView {
        SettingsView()
            .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
            .environment(RiderLocation(request: {}))
    }
}
