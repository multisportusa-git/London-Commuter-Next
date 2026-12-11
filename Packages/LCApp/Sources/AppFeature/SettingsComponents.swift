import Presentation
import Application
import Domain
import SwiftUI
import LookFeature

// Settings S0 (2026-10-07): shared building blocks for the new Settings
// hub (SettingsHubView.swift) and its six pages (SettingsPages.swift).

/// A tappable hub row: icon, title, optional value text, chevron.
struct SettingsRow: View {
    let icon: String
    let iconColor: Color
    let title: String
    var value: String = ""
    /// Change 172: opt-in. A NavigationLink already draws the system chevron, and a Toggle drills nowhere,
    /// so only a non-link row that does drill somewhere (a Button) asks for its own.
    var showsChevron: Bool = false
    let tokens: ThemeTokens

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(iconColor)
                    .frame(width: 29, height: 29)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
            }
            Text(title)
                .font(.system(size: 15))
                .foregroundColor(tokens.ink)
            Spacer()
            if !value.isEmpty {
                Text(value)
                    .font(.system(size: 14))
                    .foregroundColor(tokens.muted)
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(tokens.muted.opacity(0.6))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

/// Home ⇄ Work hero shown at the top of the Settings hub. Reuses
/// `LegChips` (CommuteRoutes.swift) — the existing, already-shipped way
/// of rendering a saved `CommuteRoute`'s legs as IdentityChips — rather
/// than reimplementing route-chip rendering a second time. Full richness
/// (tap targets into the picker/editor, travel windows) lands in Settings
/// Phase S2; for S0 this is a read-only preview of what's already saved.
struct CommuteHeroCard: View {
    @Environment(CommuteStore.self) var commute
    @Environment(AppSettings.self) var settings
    @Environment(\.colorScheme) var colorScheme
    let tokens: ThemeTokens
    /// Q5: tapping the card opens the leg editor, where the rider saves it as the morning or the evening commute.
    @State private var editing = false

    private var style: LCStyle { LCStyle(settings: settings, scheme: colorScheme) }

    var body: some View {
        Button { editing = true } label: { card }
            .buttonStyle(.plain)
            .accessibilityHint("Edit this commute and save it as the morning or evening commute")
            .sheet(isPresented: $editing) {
                NavigationView {
                    CommuteRouteEditor(trip: nil,
                                       initial: commute.morningRoute ?? commute.eveningRoute,
                                       purpose: .morning) { editing = false }
                }
                .liveLook(ambient.liveLook)   // K82A: the sheet is its own presentation; without the look its nav title drew black on black
            }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(commute.home?.name.isEmpty == false ? commute.home!.name : "Home")
                    .font(.system(size: 15, weight: .semibold))
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(tokens.muted)
                Text(commute.work?.name.isEmpty == false ? commute.work!.name : "Work")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundColor(tokens.ink)

            if let route = commute.morningRoute, route.isComplete {
                LegChips(route: route, style: style)
            } else if commute.isConfigured {
                Text("No saved morning route yet — set one up from the Commute tab.")
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
            } else {
                Text("Set Home and Work from the Commute tab to see your route here.")
                    .font(.system(size: 12.5))
                    .foregroundColor(tokens.muted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tokens.surface)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tokens.surfaceBorder ?? tokens.divider, lineWidth: 1))
        .cornerRadius(16)
    }
}
