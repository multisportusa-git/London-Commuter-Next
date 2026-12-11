import Presentation
import Application
import Domain
import LookFeature
import SwiftUI

/// Home and Work, each a row that opens the station picker. Used on the
/// first-run screen and on its own pushed screen.
struct PlacesEditor: View {
    let style: LCStyle
    @EnvironmentObject var commute: CommuteStore
    @State private var pickingHome = false
    @State private var pickingWork = false

    var body: some View {
        VStack(spacing: 10) {
            row("house.fill", "HOME STATION", commute.home) { pickingHome = true }
                .sheet(isPresented: $pickingHome) { StationSearchView { commute.home = $0 } }
            row("briefcase.fill", "WORK STATION", commute.work) { pickingWork = true }
                .sheet(isPresented: $pickingWork) { StationSearchView { commute.work = $0 } }
        }
    }

    private func row(_ symbol: String, _ title: String, _ station: Station?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundColor(style.tokens.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(style.f(12, .bold)).kerning(0.6).foregroundColor(style.tokens.muted)
                    Text(station.map { lcDisplayName($0.name) } ?? "Choose a station")
                        .font(style.f(18, .bold))
                        .foregroundColor(station == nil ? style.tokens.accent : style.tokens.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundColor(style.tokens.muted)
            }
            .padding(.horizontal, 16).frame(height: 68)
            .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        }
        .accessibilityLabel("\(title.capitalized): \(station.map { lcDisplayName($0.name) } ?? "not set")")
    }
}

struct PlacesScreen: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(\.colorScheme) private var scheme
    @State private var editing: CommuteRouteEditor.Purpose?
    /// R276 (Change 201): one tap only asks; the saved routes go from the confirmation alone (Cancel is the default).
    @State private var confirmFastest = false

    /// Names what will be removed: the saved morning and evening routes (R276).
    private var fastestConfirmTitle: String {
        let names = [commute.morningRoute.map { _ in "morning" }, commute.eveningRoute.map { _ in "evening" }].compactMap { $0 }
        return "Remove your saved \(names.joined(separator: " and ")) route\(names.count == 1 ? "" : "s")?"
    }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("The app works out which way you're going from where you are and the time of day.")
                    .font(style.f(15)).foregroundColor(style.tokens.muted)
                PlacesEditor(style: style)
                Text("COMMUTE ROUTES").font(style.f(12, .bold)).kerning(0.8).foregroundColor(style.tokens.muted).padding(.top, 8)
                routeRow("sunrise.fill", "MORNING", commute.morningRoute, empty: "Fastest route each time", style) { editing = .morning }
                routeRow("moon.stars.fill", "EVENING", commute.eveningRoute ?? (commute.eveningReversesMorning ? commute.morningRoute?.reversed : nil),
                         empty: "Fastest route each time", note: commute.eveningRoute == nil && commute.morningRoute != nil && commute.eveningReversesMorning ? "Morning route, reversed" : nil,
                         style) { editing = .evening }
                if commute.morningRoute != nil || commute.eveningRoute != nil {
                    Button("Go back to the fastest route each time") {
                        confirmFastest = true
                    }
                    .font(style.f(14, .semibold)).foregroundColor(style.bad)
                    .confirmationDialog(fastestConfirmTitle, isPresented: $confirmFastest, titleVisibility: .visible) {
                        Button("Remove saved routes", role: .destructive) {
                            commute.morningRoute = nil
                            commute.eveningRoute = nil
                            commute.eveningReversesMorning = true
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The app will plan the fastest route each time instead.")
                    }
                }
            }
            .padding(16)
        }
        .navigationDestination(item: $editing) { purpose in
            CommuteRouteEditor(trip: nil,
                               initial: purpose == .morning ? commute.morningRoute
                                   : (commute.eveningRoute ?? commute.morningRoute?.reversed ?? (commute.work.map { w in CommuteRoute(legs: [CommuteLeg(from: w, to: commute.home)]) })),
                               purpose: purpose)
        }
        .background(style.tokens.background.ignoresSafeArea())
        .navigationTitle("Home and work")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension PlacesScreen {
    fileprivate func routeRow(_ symbol: String, _ title: String, _ route: CommuteRoute?, empty: String, note: String? = nil,
                              _ style: LCStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundColor(style.tokens.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(style.f(12, .bold)).kerning(0.6).foregroundColor(style.tokens.muted)
                    if let route {
                        LegChips(route: route, style: style)
                        if let note { Text(note).font(style.f(12)).foregroundColor(style.tokens.muted) }
                    } else {
                        Text(empty).font(style.f(16, .semibold)).foregroundColor(style.tokens.ink)
                        Text("Tap to build one leg by leg").font(style.f(12)).foregroundColor(style.tokens.accent)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundColor(style.tokens.muted)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
