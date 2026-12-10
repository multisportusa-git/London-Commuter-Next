import Presentation
import Domain
import Application
import SwiftUI
import CoreLocation

// Settings S0 (2026-10-07): standalone copies of SettingsView's section
// builders, each taking `tokens: ThemeTokens` explicitly and declaring
// its own @EnvironmentObject/@Environment, so the new Settings pages
// (SettingsPages.swift) can embed them as real child views.
//
// Why duplicated rather than calling into SettingsView's own private
// vars: SettingsView's section builders are instance computed
// properties that read `self.settings`/`self.location` via
// @EnvironmentObject. Constructing `SettingsView()` ad hoc from inside
// another view's body and calling a property on it directly does not
// go through SwiftUI's real view-rendering/environment-injection path
// (that only happens for values SwiftUI itself discovers while
// diffing a returned body), so it would crash with "No
// ObservableObject of type AppSettings found." Real, independent View
// structs embedded as children of the new pages get the environment
// correctly, the standard SwiftUI way.
//
// `SettingsView.swift` is left completely untouched here and still
// compiles/works as the old flat screen (now unreferenced from
// ContentView, which points at SettingsHubView instead) — per
// `SETTINGS_IMPLEMENTATION_PLAN.md` S1.7, it's deleted once Phase S1
// finishes giving every one of its sections a permanent new home.

func settingsSectionLabel(_ text: String, color: Color) -> some View {
    Text(text.uppercased())
        .font(.system(size: 10, design: .monospaced))
        .kerning(1.2)
        .foregroundColor(color)
}

/// Exact copy of SettingsView.boardContentToggle — a labelled toggle row.
struct LegacyToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let tokens: ThemeTokens
    /// Phase 2.5: the mode's glyph leads the row (Transit modes only).
    var badge: ModeBadge? = nil
    /// The switch cannot be changed (the last transit mode on stays on); `hint` tells VoiceOver why.
    var disabled: Bool = false
    var hint: String? = nil

    /// The accent, unless it is too close to the card to read as "on" (Monochrome's pale grey on white; P1-E-3).
    private var onTint: Color {
        guard let accent = tokens.accent.hexString, let surface = tokens.surface.hexString else { return tokens.accent }
        return Color(hex: SwitchTint.onHex(accent: accent, surface: surface))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let badge {
                ModeGlyph(badge: badge, size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(tokens.ink)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(tokens.muted)
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(onTint)
                .disabled(disabled)
                .accessibilityHint(hint ?? "")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tokens.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tokens.divider, lineWidth: 1.5))
        .cornerRadius(12)
    }
}

struct SettingsThemeSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Theme", color: tokens.muted)
            HStack(spacing: 0) {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        settings.theme = theme
                    } label: {
                        Text(theme.label)
                            .font(.system(size: 10, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.theme == theme ? tokens.ink : .clear)
                            .foregroundColor(settings.theme == theme ? tokens.background : tokens.muted)
                            .cornerRadius(9)
                    }
                }
            }
            .padding(4)
            .background(tokens.divider)
            .cornerRadius(12)

            Text(settings.theme.detail)
                .font(.system(size: 11))
                .foregroundColor(tokens.muted)
        }
    }
}

struct SettingsPaletteSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    /// KY (Change 297, JB 22 Oct): non-nil when the running look keeps its own colours (Hallows and the like): the Palette is
    /// greyed out, cannot be tapped, and this line (the look's own reason) sits under it. The stored Palette is untouched.
    var lockedNote: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Color palette", color: tokens.muted)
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
                                .foregroundColor(settings.palette == palette ? tokens.ink : tokens.muted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(lockedNote != nil)
                    .accessibilityHint(lockedNote ?? "")
                }
            }
            .opacity(lockedNote == nil ? 1 : 0.35)
            if let lockedNote {
                Text(lockedNote)
                    .font(.system(size: 11))
                    .foregroundColor(tokens.muted)
            }
        }
    }
}

struct SettingsBoardStyleSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    /// K83C (M0-P9-S-1): non-nil where the new Board is the one drawn (the look owns its face): the four styles are greyed out,
    /// cannot be tapped, and this line sits under them. The stored style is untouched (Classic keeps using it).
    var lockedNote: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Board style", color: tokens.muted)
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
                                    .foregroundColor(tokens.ink)
                                Text(style.detail)
                                    .font(.system(size: 11))
                                    .foregroundColor(tokens.muted)
                            }
                            Spacer()
                            if settings.boardStyle == style {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(tokens.accent)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(tokens.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.boardStyle == style ? tokens.accent : tokens.divider,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                    .disabled(lockedNote != nil)
                    .accessibilityHint(lockedNote ?? "")
                }
            }
            .opacity(lockedNote == nil ? 1 : 0.35)
            if let lockedNote {
                Text(lockedNote)
                    .font(.system(size: 11))
                    .foregroundColor(tokens.muted)
            }
        }
    }
}

struct SettingsAppBoardOnlyNote: View {
    let tokens: ThemeTokens
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundColor(tokens.muted)
            Text("Theme, Palette, Font, Text size and Density below only apply to the App board style. Split-flap, Minimal and Widget each use their own fixed look.")
                .font(.system(size: 11.5))
                .foregroundColor(tokens.muted)
        }
        .padding(.horizontal, 2)
    }
}

struct SettingsBoardContentSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Board content", color: tokens.muted)
            VStack(spacing: 8) {
                ForEach(BoardContentMode.allCases) { mode in
                    Button {
                        settings.boardContentMode = mode
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.label)
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(tokens.ink)
                                Text(mode.detail)
                                    .font(.system(size: 11))
                                    .foregroundColor(tokens.muted)
                            }
                            Spacer()
                            if settings.boardContentMode == mode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(tokens.accent)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(tokens.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.boardContentMode == mode ? tokens.accent : tokens.divider,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                }
            }

            if settings.boardContentMode == .all {
                VStack(spacing: 8) {
                    LegacyToggleRow(title: "Bold your route",
                                    detail: "Departures on your commuter route are shown in bold.",
                                    isOn: $settings.highlightRouteBold, tokens: tokens)
                    LegacyToggleRow(title: "Gray everything else",
                                    detail: "Departures not on your commuter route are shown in gray.",
                                    isOn: $settings.dimNonRouteGray, tokens: tokens)
                }
                .padding(.top, 2)
            }
        }
    }
}

struct SettingsTransitModesSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens

    private func binding(_ mode: TransitMode) -> Binding<Bool> {
        Binding(
            get: { settings.enabledModes.contains(mode) },
            set: { isOn in
                if isOn {
                    settings.enabledModes.insert(mode)
                } else if ModeSelection.canTurnOff(mode.rawValue, enabled: Set(settings.enabledModes.map(\.rawValue))) {
                    // Never the last one: with none on every board would answer a question nobody asked (P1-E-4).
                    settings.enabledModes.remove(mode)
                }
            }
        )
    }

    private func isLastOn(_ mode: TransitMode) -> Bool {
        !ModeSelection.canTurnOff(mode.rawValue, enabled: Set(settings.enabledModes.map(\.rawValue)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Transit modes", color: tokens.muted)
            Text("Choose which modes appear on your boards and in Journey Planner searches.")
                .font(.system(size: 11.5))
                .foregroundColor(tokens.muted)
                .padding(.bottom, 4)
            VStack(spacing: 8) {
                ForEach(TransitMode.allCases) { mode in
                    LegacyToggleRow(title: mode.label, detail: mode.detail, isOn: binding(mode), tokens: tokens,
                                    badge: ModeBadge.forMode(mode.rawValue),
                                    disabled: isLastOn(mode), hint: isLastOn(mode) ? "At least one mode stays on" : nil)
                }
            }
        }
    }
}

/// Settings S1.3: how the Stations map draws each stop. Two
/// OptionCards built from the real `StationMarker` component (the one
/// NearbyView actually renders), so what JB taps here is a true preview,
/// not a mockup — a Walk-pill illustration stands in for the style the
/// map itself doesn't render yet (see the card's own open item below).
struct SettingsMapMarkerStyleSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens

    private let sampleBadges = [ModeBadge.forMode("tube"), ModeBadge.forMode("elizabeth-line")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Station markers", color: tokens.muted)
            HStack(spacing: 10) {
                ForEach(MapMarkerStyle.allCases) { style in
                    Button {
                        settings.mapMarkerStyle = style
                    } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#DCE3E8")).frame(height: 64)
                                if style == .glyphs {
                                    StationMarker(name: "Stratford", detail: "6 min", badges: sampleBadges, selected: false, compact: true)
                                } else {
                                    Text("6 min")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Capsule().fill(Color(hex: "#5B6168")))
                                }
                            }
                            Text(style.label)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(settings.mapMarkerStyle == style ? tokens.ink : tokens.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(tokens.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(settings.mapMarkerStyle == style ? tokens.accent : tokens.divider, lineWidth: 1.5)
                        )
                        .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(settings.mapMarkerStyle.detail)
                .font(.system(size: 11))
                .foregroundColor(tokens.muted)
            Text("Try both on the Stations map; this is a field-test choice.")
                .font(.system(size: 10.5))
                .foregroundColor(tokens.muted.opacity(0.8))
        }
    }
}

struct SettingsAppleTransitSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Apple transit labels", color: tokens.muted)
            LegacyToggleRow(title: "Show Apple's transit lines underneath",
                             detail: "Apple Maps' own roundels and line marks show through the map, under our markers.",
                             isOn: $settings.mapAppleTransit, tokens: tokens)
        }
    }
}

struct SettingsNearbyMapSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Nearby map", color: tokens.muted)
            Text("Which transit types show as pins on the Nearby-stations map, and how far it searches.")
                .font(.system(size: 11.5))
                .foregroundColor(tokens.muted)
                .padding(.bottom, 4)
            VStack(spacing: 8) {
                LegacyToggleRow(title: "Rail", detail: "National Rail, Overground, Elizabeth line",
                                isOn: $settings.nearbyIncludeRail, tokens: tokens)
                LegacyToggleRow(title: "Underground", detail: "Tube, DLR and tram stops",
                                isOn: $settings.nearbyIncludeUnderground, tokens: tokens)
                LegacyToggleRow(title: "Bus", detail: "Individual bus/tram stops near you",
                                isOn: $settings.nearbyIncludeBus, tokens: tokens)
                LegacyToggleRow(title: "National Rail", detail: "Southeastern/Thameslink stations",
                                isOn: $settings.nearbyIncludeNationalRail, tokens: tokens)
                LegacyToggleRow(title: "River Bus & Ferry", detail: "Uber Boat piers and the Woolwich Ferry",
                                isOn: $settings.nearbyIncludeRiver, tokens: tokens)
            }
            HStack {
                Text("Search radius")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(tokens.ink)
                Spacer()
                Text("\(settings.nearbyRadiusM) m")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(tokens.muted)
            }
            .padding(.top, 2)
            Slider(value: Binding(
                get: { Double(settings.nearbyRadiusM) },
                set: { settings.nearbyRadiusM = Int($0) }
            ), in: 500...5000, step: 250)
            .tint(tokens.accent)
        }
    }
}

struct SettingsBoardColorSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            settingsSectionLabel("Board color", color: tokens.muted)
            Text("Only applies to the Split-flap board style.")
                .font(.system(size: 11.5))
                .foregroundColor(tokens.muted)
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
}

struct SettingsFontSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Font", color: tokens.muted)
            VStack(spacing: 8) {
                ForEach(AppFont.allCases) { font in
                    Button {
                        settings.font = font
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(font.label(newLayer: !AppAmbient.labs.isClassicRun))
                                    .font(font.font(size: 15, weight: .semibold))
                                    .foregroundColor(tokens.ink)
                                Text(font.hint(newLayer: !AppAmbient.labs.isClassicRun))
                                    .font(.system(size: 10))
                                    .foregroundColor(tokens.muted)
                            }
                            Spacer()
                            if settings.font == font {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(tokens.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(tokens.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(settings.font == font ? tokens.accent : tokens.divider,
                                        lineWidth: 1.5)
                        )
                        .cornerRadius(12)
                    }
                }
            }
        }
    }
}

struct SettingsTextSizeSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens

    private struct SizePreset: Identifiable {
        let label: String
        let value: Double
        let previewSize: CGFloat
        var id: String { label }
    }
    private let presets: [SizePreset] = [
        SizePreset(label: "S", value: 85, previewSize: 11),
        SizePreset(label: "M", value: 100, previewSize: 13),
        SizePreset(label: "L", value: 115, previewSize: 15),
        SizePreset(label: "XL", value: 130, previewSize: 17),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                settingsSectionLabel("Text size", color: tokens.muted)
                Spacer()
                Text(settings.textScaleLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(tokens.muted)
            }

            HStack(spacing: 6) {
                ForEach(presets) { preset in
                    Button {
                        settings.textScale = preset.value
                    } label: {
                        Text(preset.label)
                            .font(.system(size: preset.previewSize, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(settings.textScale == preset.value ? tokens.ink : .clear)
                            .foregroundColor(settings.textScale == preset.value ? tokens.background : tokens.muted)
                            .cornerRadius(9)
                    }
                }
            }

            HStack(spacing: 10) {
                Text("A").font(.system(size: 12)).foregroundColor(tokens.muted)
                Slider(value: $settings.textScale, in: 85...135, step: 1)
                    .tint(tokens.accent)
                Text("A").font(.system(size: 20)).foregroundColor(tokens.muted)
            }
        }
    }
}

struct SettingsRouteLabelsSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Route map labels", color: tokens.muted)
            HStack(spacing: 0) {
                ForEach([true, false], id: \.self) { all in
                    Button {
                        settings.routeLabelsAllStops = all
                    } label: {
                        Text(all ? "All stops" : "Next stop only")
                            .font(.system(size: 11.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.routeLabelsAllStops == all ? tokens.ink : .clear)
                            .foregroundColor(settings.routeLabelsAllStops == all ? tokens.background : tokens.muted)
                            .cornerRadius(9)
                    }
                    .accessibilityAddTraits(settings.routeLabelsAllStops == all ? .isSelected : [])
                }
            }
            .padding(4)
            .background(tokens.divider)
            .cornerRadius(12)
            Text(settings.routeLabelsAllStops
                 ? "Every stop on the route is named on the map. The start and finish are always named."
                 : "Only the next stop is named, with the start and finish.")
                .font(.system(size: 11))
                .foregroundColor(tokens.muted)
        }
    }
}

struct SettingsDensitySection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Density", color: tokens.muted)
            HStack(spacing: 0) {
                ForEach(BoardDensity.allCases) { density in
                    Button {
                        settings.density = density
                    } label: {
                        Text(density.label)
                            .font(.system(size: 11.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(settings.density == density ? tokens.ink : .clear)
                            .foregroundColor(settings.density == density ? tokens.background : tokens.muted)
                            .cornerRadius(9)
                    }
                }
            }
            .padding(4)
            .background(tokens.divider)
            .cornerRadius(12)

            Text(settings.density.detail)
                .font(.system(size: 11))
                .foregroundColor(tokens.muted)
        }
    }
}

struct SettingsPreviewSection: View {
    @EnvironmentObject var settings: AppSettings
    let tokens: ThemeTokens
    let resolvedTheme: AppTheme

    var body: some View {
        let scale = settings.textScale / 100
        let pad = settings.density.rowPadding * scale
        let gap = settings.density.rowGap * scale
        let previewAccent = resolvedTheme == .highContrast ? Color.white : tokens.accent

        return VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Preview", color: tokens.muted)
            VStack(alignment: .leading, spacing: gap) {
                HStack(spacing: 8) {
                    IdentityChip(line: "Elizabeth line", mode: "elizabeth-line", style: LCStyle(settings: settings, scheme: .light), compact: true, showsMode: false)
                }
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
}

/// Settings S1.5: ported from SettingsView.locationSection (product
/// audit 2026-10-06, fix D) — the only in-app place location access is
/// explained, with a direct link to iOS Settings when denied/restricted.
struct SettingsLocationSection: View {
    @Environment(RiderLocation.self) var location
    let tokens: ThemeTokens

    private var statusLabel: String {
        switch location.status {
        case .notDetermined: return "Not yet requested"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .authorizedWhenInUse: return "While using the app"
        case .authorizedAlways: return "Always"
        @unknown default: return "Unknown"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Location access", color: tokens.muted)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusLabel)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(tokens.ink)
                    Text("Used for Nearby stations on the map and the walk-time row.")
                        .font(.system(size: 11))
                        .foregroundColor(tokens.muted)
                }
                Spacer()
                if location.status == .denied || location.status == .restricted {
                    Button("Open Settings") {
                        if let url = URL(string: AppAmbient.settingsURLString) {
                            AppAmbient.openURL(url)
                        }
                    }
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(tokens.accent)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(tokens.surface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(tokens.divider, lineWidth: 1.5))
            .cornerRadius(12)
        }
    }
}

/// Settings S1.5: Apple WeatherKit's required attribution line, shown
/// only when the optional Weather tab is on.
struct SettingsWeatherAttributionSection: View {
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Weather", color: tokens.muted)
            Text("Weather data from Apple Weather.")
                .font(.system(size: 11))
                .foregroundColor(tokens.muted)
        }
    }
}

struct SettingsAttributionSection: View {
    let tokens: ThemeTokens
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            settingsSectionLabel("Data sources", color: tokens.muted)
            VStack(alignment: .leading, spacing: 4) {
                Text("Powered by TfL Open Data")
                Text("Contains OS data © Crown copyright and database rights 2016 and Geomni UK Map data © and database rights 2019")
                Text("National Rail data from National Rail Enquiries, provided by Rail Delivery Group under an Open licence.")
                Text("Rail track © OpenStreetMap contributors, under the Open Database License.")
                Text("Map data © Apple.")
            }
            .font(.system(size: 11))
            .foregroundColor(tokens.muted)
        }
    }
}
