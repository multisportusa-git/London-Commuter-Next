import Presentation
import Application
import Domain
import SwiftUI

// Change 02 (2026-10-09): "My saved routes" - a general list beyond the
// two fixed morning/evening commute slots (SettingsSections.swift's
// `savedRoutesRow`), reached from Settings › Route. Saved from
// JourneyChooserView's "Save to My Routes…" action.
struct SavedRoutesListView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(\.colorScheme) private var scheme
    @State private var renaming: SavedRoute?
    @State private var renameText: String = ""
    @State private var viewing: SavedRoute?
    /// Why "Use as morning/evening commute" was refused (Change 159, R104): nothing was saved.
    @State private var refusal: String?

    private var style: LCStyle { LCStyle(settings: settings, scheme: scheme) }

    var body: some View {
        Group {
            if settings.savedRoutes.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(settings.savedRoutes) { saved in
                        Button { viewing = saved } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(saved.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(style.tokens.ink)
                                Text(saved.route.summary)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(style.tokens.muted)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        // KS4 F1: the row sits on the look's surface, not the system's list row.
                        .listRowBackground(style.tokens.surface)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            // Change 30: a custom swipeActions replaces the
                            // default onDelete swipe, so a saved route could
                            // not be deleted at all. Delete is explicit.
                            Button("Delete", role: .destructive) {
                                if let i = settings.savedRoutes.firstIndex(where: { $0.id == saved.id }) {
                                    settings.removeSavedRoutes(at: IndexSet(integer: i))
                                }
                            }
                            Button("Rename") {
                                renameText = saved.name
                                renaming = saved
                            }
                            .tint(style.tokens.accent)
                        }
                        .contextMenu {
                            Button("Use as morning commute") {
                                refusal = commute.saveMorning(saved.route, eveningReverses: commute.eveningRoute == nil)
                            }
                            Button("Use as evening commute") {
                                refusal = commute.saveEvening(saved.route)
                            }
                            Button("Rename") {
                                renameText = saved.name
                                renaming = saved
                            }
                            Button("Delete", role: .destructive) {
                                if let i = settings.savedRoutes.firstIndex(where: { $0.id == saved.id }) {
                                    settings.removeSavedRoutes(at: IndexSet(integer: i))
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        settings.removeSavedRoutes(at: offsets)
                    }
                }
                .listStyle(.plain)
                .settingsListGround(settings: settings, systemScheme: scheme, ground: style.tokens.background,
                                    separator: style.tokens.divider)
            }
        }
        .background(style.tokens.background.ignoresSafeArea())
        .navigationTitle("My saved routes")
        .settingsNavBar(settings: settings, systemScheme: scheme, background: style.tokens.background)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $viewing) { saved in
            SavedRouteDetailView(saved: saved)
        }
        .alert("Rename route", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let id = renaming?.id, !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    settings.renameSavedRoute(id, to: renameText)
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Not saved", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) { refusal = nil }
        } message: {
            Text(refusal ?? "")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .font(.system(size: 32)).foregroundColor(style.tokens.muted)
            Text("No saved routes yet").font(.system(size: 15, weight: .semibold)).foregroundColor(style.tokens.ink)
            Text("Pick \"Save to My Routes…\" when choosing a journey to keep it here.")
                .font(.system(size: 13)).foregroundColor(style.tokens.muted)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A saved route's legs and a shortcut to make it the morning/evening
/// commute - viewing doesn't change what the Commute tab follows.
private struct SavedRouteDetailView: View {
    let saved: SavedRoute
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var refusal: String?

    private var style: LCStyle { LCStyle(settings: settings, scheme: scheme) }

    /// KS L-2: the two buttons' words are the palette accent only where that reads on this page (Monochrome's pale grey on Day
    /// was 1.4:1, so they looked disabled); else the page's ink.
    private var buttonColor: Color {
        guard let accent = style.tokens.accent.hexString, let ground = style.tokens.background.hexString,
              let ink = style.tokens.ink.hexString else { return style.tokens.ink }
        return Color(hex: ReadableAccent.hex(accent: accent, surface: ground, ink: ink))
    }

    var body: some View {
        // KS L-2: the ground is its own full-size layer behind the scroll view (Night left light strips at the page's edges when
        // it was the scroll view's background) and the content fills the width.
        ZStack {
            style.tokens.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(saved.name).font(style.f(22, .bold)).foregroundColor(style.tokens.ink)
                    LegChips(route: saved.route, style: style)
                    VStack(spacing: 10) {
                        Button("Use as morning commute") {
                            refusal = commute.saveMorning(saved.route, eveningReverses: commute.eveningRoute == nil)
                            if refusal == nil { dismiss() }
                        }
                        Button("Use as evening commute") {
                            refusal = commute.saveEvening(saved.route)
                            if refusal == nil { dismiss() }
                        }
                        if let refusal {
                            // Change 159 (R104): a route the wrong way round is not saved, and says why.
                            Text(refusal).font(style.f(13, .semibold)).foregroundColor(style.bad)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(style.f(15, .bold))
                    .foregroundColor(buttonColor)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .settingsNavBar(settings: settings, systemScheme: scheme, background: style.tokens.background)
        .navigationBarTitleDisplayMode(.inline)
    }
}
