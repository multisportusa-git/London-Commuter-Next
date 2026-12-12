@testable import AppFeature
import Application
import CoreLocation
import Domain
import Foundation
import MapKit
import Presentation
import SwiftUI
import UIKit

/// The rider a screen is drawn for, fresh for each test: with home, work and saved things, or with none.
@MainActor
struct Rider {
    let settings: AppSettings, commute: CommuteStore, location: RiderLocation, landing: LandingConfig, prefs: AppPrefs, trip: TripRoot
    let scheme: ColorScheme, answers: World.Answers
    /// The rider's own home, whose id and place no other test shares: a question named after them is this test's, never a
    /// late one of the test before.
    let home: Station
    static let work = Station(id: "940GZZLUCYF", name: "Canary Wharf", modes: ["tube"], lat: 51.5035, lon: -0.0187)
    var commuteRoute: CommuteRoute { CommuteRoute(legs: [CommuteLeg(from: home, to: Self.work, mode: "tube", line: "Jubilee"), CommuteLeg(from: Self.work, to: home, mode: "bus", line: "")]) }
    var saved: SavedRoute { SavedRoute(name: "By the river", route: commuteRoute, createdAt: World.now) }
    private static var made = 0
    var trips: Trip { Trip(origin: home, destination: Self.work, direction: .toWork, reason: "Morning") }
    var journey: JourneyRoute {
        let recorded: [JourneyRoute] = World.recorded("journey")
        return answers == .data ? recorded[0] : JourneyRoute(durationMinutes: 0, departureTime: "", arrivalTime: "", legs: [], transferNote: "")
    }
    var style: LCStyle { LCStyle(settings: settings, scheme: scheme) }
    var tokens: AppFeature.ThemeTokens { style.tokens }
    var has: Bool { answers == .data }

    init(_ answers: World.Answers, _ scheme: ColorScheme, tab: AppTab = .commute) {
        self.answers = answers; self.scheme = scheme
        Self.made += 1
        home = Station(id: "HOME\(Self.made)", name: "Charlton", modes: ["national-rail"], lat: 51.4868 + Double(Self.made) * 0.000001, lon: 0.0313)
        let store = MemoryKeyValueStore(), clock = Clock(fixed: World.now), has = answers == .data
        settings = AppSettings(defaults: store)
        location = RiderLocation(status: has ? .authorizedWhenInUse : .denied,
                                 location: has ? LocationFix(coordinate: Coordinate(latitude: home.lat!, longitude: 0.0313), altitude: 10, horizontalAccuracy: 10,
                                                             verticalAccuracy: 5, course: 0, speed: 0, timestamp: World.now) : nil, request: {})
        commute = CommuteStore(defaults: store, launch: DebugLaunch(arguments: ["tests"]), gazetteer: nil, location: location, clock: clock, wallClock: clock)
        landing = LandingConfig(defaults: store)
        prefs = AppPrefs(app: store, standard: store)
        trip = TripRoot(session: { nil }, now: { World.now })
        commute.selectedTab = tab
        if has {
            commute.home = home; commute.work = Self.work; commute.morningRoute = commuteRoute
            settings.savedStations = [home, Self.work]; settings.savedRoutes = [saved]
            settings.showFares = true
        } else {
            landing.bubbles = []
        }
    }
}

/// One screen of AppFeature as the suite draws it.
struct Screen {
    /// The view's type, as the coverage test reads it in the source; `detail` tells two cases of one type apart.
    let type: String, detail: String
    /// The questions it must ask of the ports, in order, as the start of each recorded line: the first before any answer is
    /// given. With some, the picture must change once they are answered.
    let asks: @MainActor (Rider) -> [String]
    let tab: AppTab
    let view: @MainActor (Rider) -> AnyView
    var id: String { detail.isEmpty ? type : "\(type) \(detail)" }

    init<V: View>(_ type: String, _ detail: String = "", tab: AppTab = .commute, asks: @escaping @MainActor (Rider) -> [String] = { _ in [] },
                  @ViewBuilder _ view: @escaping @MainActor (Rider) -> V) {
        self.type = type; self.detail = detail; self.tab = tab; self.asks = asks; self.view = { AnyView(view($0)) }
    }
}

extension Screen {
    private static let badges = ["tube", "bus", "dlr", "national-rail", "nonsense"].map(ModeBadge.forMode)
    @MainActor private static func stack<V: View>(@ViewBuilder _ v: () -> V) -> some View { NavigationStack { v() } }

    static let all: [Screen] = [
        // The window and its tabs
        Screen("AppRootView") { r in
            AppRootView(settings: r.settings, commute: r.commute, location: r.location, landing: r.landing, prefs: r.prefs,
                        tripRoot: TripRootWiring(root: r.trip, screen: nil, look: nil), onLaunch: {}) },
        Screen("ContentView", "commute", tab: .commute, asks: { $0.has ? ["provider journey \($0.home.id)", "provider arrivals \($0.home.id)", "provider board \($0.home.id)"] : [] }) { _ in ContentView() },
        Screen("ContentView", "board", tab: .board, asks: { [$0.has ? "provider board \($0.home.id)" : "provider board"] }) { _ in ContentView() },
        Screen("ContentView", "near me", tab: .nearby, asks: { $0.has ? ["provider nearby \($0.home.lat!)"] : [] }) { _ in ContentView() },
        Screen("ContentView", "planner", tab: .planner) { _ in ContentView() },
        Screen("ContentView", "settings", tab: .settings) { _ in ContentView() },
        Screen("CommuteTab", asks: { $0.has ? ["provider journey \($0.home.id)", "provider arrivals \($0.home.id)"] : [] }) { _ in CommuteTab() },
        Screen("WeatherView", asks: { [$0.has ? "weather report \($0.home.lat!)" : "weather report"] }) { _ in WeatherView() },
        Screen("SplashScreenView") { _ in SplashScreenView() },
        Screen("LandingView") { _ in LandingView(onDone: {}) },
        Screen("LandingTabBar") { _ in LandingTabBar(onDone: {}) },
        Screen("LandingPlacePicker") { r in LandingPlacePicker(title: "Where to?", places: r.has ? ["Bank", "Euston"] : [], empty: "No places yet", style: r.style, onPick: { _ in }) },
        Screen("LandingSettingsPage") { _ in stack { LandingSettingsPage() } },
        Screen("LandingBubbleEditor") { r in stack { LandingBubbleEditor(bubbleID: r.landing.bubbles.first?.id ?? "gone") } },
        Screen("TabBarSettingsPage") { _ in stack { TabBarSettingsPage() } },
        Screen("SmartStartSheet", "known direction") { r in
            SmartStartSheet(station: r.home, knownDirection: .toWork, store: ambient.stores.smartStart(), onClose: {}) },
        Screen("SmartStartSheet", asks: { ["broker arrivals \($0.home.id)"] }) { r in
            SmartStartSheet(station: r.home, knownDirection: nil, store: ambient.stores.smartStart(), onClose: {}) },
        // Journeys
        Screen("JourneyChooserView", asks: { ["broker journey \($0.home.id)"] }) { r in stack { JourneyChooserView(trip: r.trips) {} } },
        Screen("PlannerView") { _ in stack { PlannerView() } },
        Screen("CommuteRouteEditor", "morning") { r in stack { CommuteRouteEditor(trip: nil, initial: r.has ? r.commuteRoute : nil, purpose: .morning) } },
        Screen("CommuteRouteEditor", "this trip") { r in stack { CommuteRouteEditor(trip: r.trips, initial: r.has ? r.commuteRoute : CommuteRoute(legs: []), purpose: .thisTrip) } },
        Screen("LegEditorCard", asks: { $0.has ? ["broker journey \($0.home.id)"] : [] }) { r in
            LegEditorCard(index: 0, leg: .constant(r.has ? r.commuteRoute.legs[0] : CommuteLeg()), canDelete: r.has, style: r.style, pickFrom: {}, pickTo: {}, delete: {}) },
        Screen("LegChips") { r in LegChips(route: r.has ? r.commuteRoute : CommuteRoute(legs: [CommuteLeg()]), style: r.style) },
        Screen("FareLine") { r in FareLine(fare: r.has ? World.recorded("fare") : JourneyFare(totalPence: 0, display: "£0.00"), style: r.style) },
        Screen("JourneyOptionCard") { r in JourneyOptionCard(route: r.journey, style: r.style, showFares: true) },
        Screen("JourneyView", asks: { $0.has ? ["broker journey \($0.journey.legs.first { !$0.isWalking }!.fromId!)"] : [] }) { r in stack { JourneyView(trip: r.trips, route: r.journey) } },
        Screen("JourneyTrackerMap") { r in
            let line = [CLLocationCoordinate2D(latitude: 51.4868, longitude: 0.0313), .init(latitude: 51.5035, longitude: -0.0187)]
            JourneyTrackerMap(legs: r.has ? [JourneyMapLeg(index: 0, walking: false, coordinates: line, cumulative: [0, 4000], start: 0, end: 4000, finalStart: 3000, color: .gray,
                                                           done: false, isFinal: true, vehicleSymbol: "tram.fill", vehicleNoun: "train")] : [],
                              tracking: ambient.stores.journeyTracking(r.journey, verify: { _ in }),
                              stops: r.has ? [TrackerStopMark(id: 0, coordinate: line[0], name: "Charlton", role: .origin, progress: .here, showBubble: true, bubbleBelow: false,
                                                              attention: false, lastStop: false, lineColor: .gray)] : [],
                              passedColor: .gray, casingColor: .white, finalColor: .red, isDark: r.scheme == .dark, initialFocus: r.has ? line : [], onRegionChange: { _ in }) },
        Screen("TrackerHostingAnnotationView") { r in
            Shown { () -> UIView in
                let v = TrackerHostingAnnotationView(annotation: MKPointAnnotation(), reuseIdentifier: "t")
                v.host(AnyView(StopMarkView(name: r.has ? "Bank" : "", role: .origin, progress: .here, lineColor: .red, showBubble: true, dark: false)))
                return v
            } },
        Screen("TrackerChevron") { _ in TrackerChevron(index: 1, count: 3, heading: 45) },
        Screen("RailTrackCredit") { _ in RailTrackCredit() },
        Screen("StopMarkView") { r in
            VStack { ForEach(Array([StopRole.origin, .change, .destination, .mine, .intermediate].enumerated()), id: \.offset) { _, role in
                HStack { ForEach(Array([StopProgress.passed, .here, .next, .ahead].enumerated()), id: \.offset) { _, progress in
                    StopMarkView(name: r.has ? "Bank" : "", role: role, progress: progress, lineColor: .red, showBubble: r.has, dark: r.scheme == .dark)
                } } } } },
        Screen("AttentionHalo") { _ in AttentionHalo() },
        Screen("VehicleMarker") { _ in HStack { ForEach(Array([VehiclePhase.moving, .finalApproach, .stopped].enumerated()), id: \.offset) { _, p in VehicleMarker(symbol: "tram.fill", lineColor: .red, phase: p) } } },
        Screen("RiderHaloView") { _ in RiderHaloView() },
        Screen("HeadingNoseView") { _ in HeadingNoseView(rotation: 90) },
        Screen("NoseChevron") { _ in NoseChevron().frame(width: 20, height: 20) },
        Screen("SavedRoutesListView") { _ in stack { SavedRoutesListView() } },
        Screen("SavedRouteDetailView") { r in stack { SavedRouteDetailView(saved: r.has ? r.saved : SavedRoute(name: "", route: CommuteRoute(legs: []), createdAt: World.now)) } },
        // Places and stations
        Screen("PlacesEditor") { r in PlacesEditor(style: r.style) },
        Screen("PlacesScreen") { _ in stack { PlacesScreen() } },
        Screen("StationSearchView", "list") { _ in StationSearchView { _ in } },
        Screen("StationSearchView", "map", asks: { $0.has ? ["broker nearby \($0.home.lat!)"] : [] }) { _ in StationSearchView(opensOn: .map) { _ in } },
        Screen("StationMapView") { r in StationMapView(stations: r.has ? World.recorded("stations-nearby") : [], userLocation: r.location.location, selectedID: nil,
                                                       palette: MapPalette(tokens: r.tokens, isDark: r.scheme == .dark)) },
        Screen("StationPinView") { r in
            Shown { () -> UIView in
                let station = r.has ? r.home : Station(id: "", name: "")
                let v = StationPinView(annotation: StationAnnotation(station: station, coordinate: .init(latitude: 51.4868, longitude: 0.0313)), reuseIdentifier: "p")
                v.configure(with: station, selected: r.has, palette: MapPalette(tokens: r.tokens, isDark: r.scheme == .dark))
                return v
            } },
        Screen("StationMarker") { r in VStack { StationMarker(name: r.has ? "Bank" : "", detail: r.has ? "6 min" : "", badges: r.has ? badges : [], selected: true)
            StationMarker(name: "Bank", detail: "", badges: badges, selected: false, compact: true, dark: true) } },
        Screen("CalloutPointer") { _ in CalloutPointer().frame(width: 14, height: 7) },
        // Settings
        Screen("SettingsHubView") { _ in SettingsHubView() },
        Screen("CommuteSettingsPage") { _ in stack { CommuteSettingsPage() } },
        Screen("BoardsSettingsPage") { _ in stack { BoardsSettingsPage() } },
        Screen("AppearanceSettingsPage") { _ in stack { AppearanceSettingsPage() } },
        Screen("MapsSettingsPage") { _ in stack { MapsSettingsPage() } },
        Screen("TransitModesSettingsPage") { _ in stack { TransitModesSettingsPage() } },
        Screen("AboutSettingsPage") { _ in stack { AboutSettingsPage() } },
        Screen("SettingsRow") { r in SettingsRow(icon: "gear", iconColor: .red, title: "Boards", tokens: r.tokens) },
        Screen("CommuteHeroCard") { r in CommuteHeroCard(tokens: r.tokens) },
        Screen("SettingsToggleRow") { r in SettingsToggleRow(title: "Fares", detail: "Show them", isOn: .constant(r.has), tokens: r.tokens) },
        Screen("SettingsChoiceRow") { r in SettingsChoiceRow(title: "Line", detail: "", isSelected: r.has, tokens: r.tokens, pick: {}) },
        Screen("SettingsThemeSection") { r in SettingsThemeSection(tokens: r.tokens) },
        Screen("SettingsBoardStyleSection") { r in SettingsBoardStyleSection(tokens: r.tokens) },
        Screen("SettingsBoardContentSection") { r in SettingsBoardContentSection(tokens: r.tokens) },
        Screen("SettingsTransitModesSection") { r in SettingsTransitModesSection(tokens: r.tokens) },
        Screen("SettingsMapMarkerStyleSection") { r in SettingsMapMarkerStyleSection(tokens: r.tokens) },
        Screen("SettingsAppleTransitSection") { r in SettingsAppleTransitSection(tokens: r.tokens) },
        Screen("SettingsNearbyMapSection") { r in SettingsNearbyMapSection(tokens: r.tokens) },
        Screen("SettingsFontSection") { r in SettingsFontSection(tokens: r.tokens) },
        Screen("SettingsTextSizeSection") { r in SettingsTextSizeSection(tokens: r.tokens) },
        Screen("SettingsRouteLabelsSection") { r in SettingsRouteLabelsSection(tokens: r.tokens) },
        Screen("SettingsLocationSection") { r in SettingsLocationSection(tokens: r.tokens) },
        Screen("SettingsWeatherAttributionSection") { r in SettingsWeatherAttributionSection(tokens: r.tokens) },
        Screen("SettingsAttributionSection") { r in SettingsAttributionSection(tokens: r.tokens) },
        // The marks
        Screen("LogoChevron") { _ in LogoChevron(points: [(23, 11), (38, 20), (23, 29)]).stroke(.red, lineWidth: 4).frame(width: 64, height: 64) },
        Screen("LogoMark") { r in LogoMark(tokens: r.tokens) },
        Screen("Wordmark") { r in Wordmark(tokens: r.tokens) },
        Screen("SplashCurve") { r in SplashCurve(points: r.has ? [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40), CGPoint(x: 120, y: 20)] : [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40)]).stroke(.red, lineWidth: 4) },
        Screen("BrandMark") { _ in BrandMark() },
        Screen("SplashMark") { _ in SplashMark(progress: 0.7) },
        Screen("ModeGlyph") { _ in HStack { ForEach(badges, id: \.self) { ModeGlyph(badge: $0) } } },
        Screen("LineChip") { r in VStack { LineChip(line: "Jubilee", mode: "tube", style: r.style); LineChip(line: r.has ? "486" : "", mode: r.has ? "bus" : nil, style: r.style) } },
        Screen("RouteBadge") { r in RouteBadge(route: r.has ? "486" : "", style: r.style).background(.red) },
        Screen("IdentityChip") { r in VStack { IdentityChip(line: "Jubilee", mode: "tube", style: r.style); IdentityChip(line: "", mode: nil, style: r.style) } },
        Screen("RouteStrip") { r in VStack { RouteStrip(legs: r.journey.legs, style: r.style); RouteStrip(commuteLegs: r.commuteRoute.legs, style: r.style) } },
    ]
}

/// A UIKit view of AppFeature, shown as it is.
private struct Shown: UIViewRepresentable {
    let make: @MainActor () -> UIView
    func makeUIView(context: Context) -> UIView { make() }
    func updateUIView(_ view: UIView, context: Context) {}
}
