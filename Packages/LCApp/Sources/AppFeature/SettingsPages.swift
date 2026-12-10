import Presentation
import Application
import Domain
import LookFeature
import SwiftUI

// Settings S0 (2026-10-07): the six pages the hub's rows navigate to.
// Each computes its own `tokens` from the environment and hosts the
// section views from SettingsSections.swift — grouped per
// SETTINGS_REDESIGN.md's IA, with zero behaviour change from today.

private func pageTokens(_ settings: AppSettings, _ scheme: ColorScheme) -> ThemeTokens {
    ThemeManager.resolved(settings: settings, scheme: scheme).tokens
}

struct CommuteSettingsPage: View {
    @EnvironmentObject var commute: CommuteStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }

    @Environment(AppPrefs.self) private var prefs

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                CommuteHeroCard(tokens: tokens)
                // Q5: the journey is never started by a GPS position; at a transit stop the app only asks.
                Toggle(isOn: Bindable(prefs).smartStart) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smart journey start").font(.system(size: 15, weight: .semibold)).foregroundColor(tokens.ink)
                        Text("At a TfL or rail stop the app asks if you want to start. It never starts by itself.")
                            .font(.system(size: 12.5)).foregroundColor(tokens.muted)
                    }
                }
                .a11yID(A11yID.settingsRow("smart-start"))
                // Change 355 (A134): Track on the Commute tab can start the trip directly (no preview step), off by default.
                Toggle(isOn: Bindable(prefs).tripAutoStart) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Start trips automatically").font(.system(size: 15, weight: .semibold)).foregroundColor(tokens.ink)
                        Text("Track on the Commute tab starts the trip at once, skipping the pre-board preview.")
                            .font(.system(size: 12.5)).foregroundColor(tokens.muted)
                    }
                }
                .a11yID(A11yID.settingsRow("trip-auto-start"))
                // Walk-time toggle (pilot): off shows every coming train from where the rider is, with no Leave by.
                Toggle(isOn: Bindable(prefs).includeWalkTime) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include walking time to the stop").font(.system(size: 15, weight: .semibold)).foregroundColor(tokens.ink)
                        Text("Off: every coming train is shown from where you are, with no Leave by. Use it when you can reach the platform yourself.")
                            .font(.system(size: 12.5)).foregroundColor(tokens.muted)
                    }
                }
                .a11yID(A11yID.settingsRow("include-walk-time"))
                Text("Editing Home, Work, travel windows and journey priority from here is coming in a later phase. For now, use the Commute tab (Home/Work) and the Board tab's \u{201C}Edit Journey\u{201D} (windows, priority).")
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
                // Change 02 (2026-10-09): a general saved-routes list,
                // independent of the morning/evening commute above and
                // of the (not-yet-built) windows/priority editing this
                // page still defers to the Board tab.
                myRoutesRow
            }
            .padding(16)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Commute")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension CommuteSettingsPage {
    fileprivate var myRoutesRow: some View {
        NavigationLink(destination: SavedRoutesListView()) {
            HStack {
                Image(systemName: "list.star")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(tokens.accent)
                    .frame(width: 24)
                Text("My saved routes")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tokens.ink)
                Spacer()
                Text(settings.savedRoutes.isEmpty ? "None yet" : "\(settings.savedRoutes.count)")
                    .font(.system(size: 14))
                    .foregroundColor(tokens.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(tokens.muted.opacity(0.6))
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(tokens.surface)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(tokens.divider, lineWidth: 1.5))
            .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }
}

struct BoardsSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }
    private var resolvedTheme: AppTheme { ThemeManager.resolvedTheme(settings.theme, systemScheme: colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                SettingsBoardStyleSection(tokens: tokens, lockedNote: AppAmbient.labs.isOn(.newBoard) ? "The board is drawn in your Look (template and theme). Board style applies to the Classic board." : nil)
                SettingsPreviewSection(tokens: tokens, resolvedTheme: resolvedTheme)
                SettingsBoardContentSection(tokens: tokens)
                if settings.boardStyle == .literal {
                    SettingsBoardColorSection(tokens: tokens)
                }
                SettingsDensitySection(tokens: tokens)
                if settings.boardStyle != .app {
                    SettingsAppBoardOnlyNote(tokens: tokens)
                }
            }
            .padding(16)
            .animation(.default, value: settings.boardStyle)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Boards")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppearanceSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }
    private var resolvedTheme: AppTheme { ThemeManager.resolvedTheme(settings.theme, systemScheme: colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                if AppAmbient.labs.isClassicRun {
                    SettingsPreviewSection(tokens: tokens, resolvedTheme: resolvedTheme)
                } else {
                    // P1-AP-1 (JB D1-D3, 21 Oct): on the new layer the Preview is the running look, drawn with these choices.
                    AppearanceLookPreview(look: AppAmbient.liveLook.look, captionColor: tokens.muted)
                }
                SettingsThemeSection(tokens: tokens)
                if resolvedTheme != .highContrast {
                    SettingsPaletteSection(tokens: tokens, lockedNote: AppAmbient.labs.isClassicRun ? nil : AppAmbient.liveLook.look.theme.paletteNote)
                }
                SettingsFontSection(tokens: tokens)
                SettingsTextSizeSection(tokens: tokens)
            }
            .padding(16)
            .animation(.default, value: resolvedTheme)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Appearance")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MapsSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                SettingsMapMarkerStyleSection(tokens: tokens)
                SettingsAppleTransitSection(tokens: tokens)
                SettingsNearbyMapSection(tokens: tokens)
                SettingsRouteLabelsSection(tokens: tokens)
            }
            .padding(16)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Maps")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TransitModesSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                SettingsTransitModesSection(tokens: tokens)
            }
            .padding(16)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("Transit Modes")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) var colorScheme
    private var tokens: ThemeTokens { pageTokens(settings, colorScheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {  // Change 03 (2026-10-09): widened from 22pt for section breathing room
                SettingsAttributionSection(tokens: tokens)
                // Q1: the header banner shows Apple Weather everywhere, so its attribution is always here.
                SettingsWeatherAttributionSection(tokens: tokens)
                SettingsLocationSection(tokens: tokens)
                Text("London Commuter " + AppAmbient.buildLongLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(tokens.muted)
            }
            .padding(16)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle("About & Data")
        .settingsNavBar(settings: settings, systemScheme: colorScheme, background: tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// P2-A-1 (KR7): the navigation bar (title, back chevron, buttons) takes the scheme of the ground the page paints, so Night
    /// and High Contrast read on a light phone. The bar's own background is the page's, so the two always agree.
    func settingsNavBar(settings: AppSettings, systemScheme: ColorScheme, background: Color) -> some View {
        let scheme = ThemeManager.chromeScheme(settings: settings, scheme: systemScheme)
        return self
            .toolbarBackground(background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(scheme == .dark ? .dark : .light, for: .navigationBar)
    }
}
