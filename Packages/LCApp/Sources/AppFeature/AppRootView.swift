import Presentation
import Application
import Domain
import LookFeature
import CommuterThemes
import SwiftUI

/// T6: v4 `LondonCommuterApp`'s window content (splash, landing, tabs, the trip overlay and the appearance hand-off), as a
/// view the composition root shows. What it needs from the device comes in: the shared objects, the trip wiring, and
/// `onLaunch` (Device's launch work: diagnostics, the watch link).
public struct AppRootView: View {
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var commute: CommuteStore
    private let location: RiderLocation
    private let landing: LandingConfig
    private let prefs: AppPrefs
    private let weather: any WeatherSource
    private let tripRoot: TripRootWiring
    private let onLaunch: @MainActor () -> Void
    @State private var showSplash = true
    /// Q4: the landing page, once per cold launch after the splash; Skip or a chosen place drops into the tabs.
    @State private var showLanding: Bool = {
        #if DEBUG
        // M0 audit U-6: any QA launch goes straight to the app; `-qaLanding` asks for the page.
        return LandingRules.showsOnLaunch(AppAmbient.launch)
        #else
        return true
        #endif
    }()

    public init(settings: AppSettings, commute: CommuteStore, location: RiderLocation, landing: LandingConfig, prefs: AppPrefs,
                weather: any WeatherSource, tripRoot: TripRootWiring, onLaunch: @escaping @MainActor () -> Void) {
        self.settings = settings; self.commute = commute; self.location = location; self.landing = landing; self.prefs = prefs
        self.weather = weather; self.tripRoot = tripRoot; self.onLaunch = onLaunch
    }

    /// Once, before the first screen: the Commuter renderers draw a mode's or line's glyph in its official colour (JB,
    /// 17 Oct); the one palette is `TransitPalette`.
    @MainActor public static func configure() {
        ChassisLineColourSource.current = { line, mode in
            let key = mode == .replacementBus ? "bus" : mode.rawValue
            guard TransitPalette.mode[key] != nil else { return nil }
            return Color(hex: TransitPalette.identityHex(line: line?.name ?? line?.id ?? "", mode: key))
        }
    }

    /// Hands the stored Appearance choice to the new layer (raw values shared with `AppearanceChoice.Mode`).
    private func syncAppearance() {
        ChassisAppearance.shared.update(settings.appearanceChoice)
    }

    private var windowPin: ColorScheme? {
        AppAmbient.labs.isClassicRun ? settings.appearanceChoice.requestedScheme
                                      : AppAmbient.liveLook.look.pinnedScheme(choice: settings.appearanceChoice)
    }

    private var qaScheme: ColorScheme? {
        #if DEBUG
        return AppAmbient.launch.qaColorScheme.map { $0 == .dark ? ColorScheme.dark : .light }
        #else
        return nil
        #endif
    }

    public var body: some View {
        ZStack {
            ContentView()
                .environmentObject(settings)
                .environment(location)
                .environmentObject(commute)
                .environmentObject(landing)
                .environment(prefs)
                .environment(\.weatherSource, weather)
                .tripRoot(tripRoot.root)
                .environment(\.tripScreenFactory, tripRoot.screen)

            if showLanding {
                LandingView(onDone: { withAnimation(.easeInOut(duration: 0.3)) { showLanding = false } })
                    .environmentObject(settings)
                    .environment(location)
                    .environmentObject(commute)
                    .environmentObject(landing)
                    .environment(prefs)
                    .environment(\.weatherSource, weather)
                    .transition(.opacity)
            }

            if showSplash {
                SplashScreenView()
                    .environmentObject(settings)
                    .transition(.opacity)
            }
        }
        // P1-AP-1, P1-AP-2 (J8, 21 Oct): Settings › Appearance (High Contrast, Day / Night, Text size) reaches every
        // new-layer screen in both windows: each draws through `.look`, which follows `ChassisAppearance.shared`.
        // RR: a trip starts or ends (a resumed one at launch too): the ride recorder follows it.
        .onChange(of: tripRoot.root.activeTripID, initial: true) { _, id in
            AppAmbient.tripRecording.tripChanged(id: id, autoStart: AppAmbient.recorder.autoStart,
                                                 meta: TripRideRecordingPolicy.meta(for: tripRoot.root.session?.current))
        }
        .onChange(of: settings.theme) { _, _ in syncAppearance() }
        .onChange(of: commute.reopenLanding) { _, ask in
            guard ask else { return }
            commute.reopenLanding = false
            withAnimation(.easeInOut(duration: 0.3)) { showLanding = true }
        }
        .onChange(of: settings.textScale) { _, _ in syncAppearance() }
        .onChange(of: settings.palette) { _, _ in syncAppearance() }
        .onChange(of: settings.font) { _, _ in syncAppearance() }
        // M0-P1-landing-1: the window takes the look's colour scheme, so the landing page's sheets (Favourites, Find a
        // Station) and every other presentation draw their chrome in it, not the phone's. Classic has no look: the
        // Appearance choice alone decides; Auto follows the system. KS item 6: DEBUG `-qaColorScheme light|dark` wins
        // over the pin (a nil override never clears it).
        .preferredColorScheme(Look.windowScheme(pinned: windowPin, qaOverride: qaScheme))
        .onAppear {
            syncAppearance()
            // R280 (P12): bound Documents/Rides at launch.
            AppAmbient.recorder.prune()
            onLaunch()
            // Quick, dynamic splash — gone within ~2.5s total.
            Task { @MainActor in
                    try? await Task.sleep(for: .seconds(SplashScreenView.duration + 0.15))
                withAnimation(.easeInOut(duration: 0.3)) {
                    if SplashScreenView.frozenTime == nil { showSplash = false }
                }
            }
            // Start listening for the Watch app's WatchConnectivity
            // requests (Phase 5 — relay architecture, not direct-to-broker).
            // T6: `-themeLabExport` (Theme Lab, DEBUG QA tool) not carried: J item.
            #if DEBUG
            // T6: Ansight start-up (DEBUG dev tool) not carried: J item.
            #endif
        }
    }
}
