import Presentation
import Application
import Domain
import LookFeature
import CoreLocation
import MapKit
import SwiftUI

// Choosing the journey the Commute tab follows, and building one leg by
// leg (2026-10-07).
//
// One model behind everything: a CommuteRoute is a list of legs (board
// here, ride this line, get off there). A journey picked from the
// options becomes one; so does one built by hand; the saved morning and
// evening commutes are two of them. Whatever is chosen, the Commute
// board, the stage tabs and the journey map all follow it.
//
// Apple Maps can show transit routes but has no way to hand one back to
// another app, so the options are listed here (from the same TfL
// planner) and any Apple Maps route can be rebuilt with the leg editor.

// MARK: - Choose a journey

struct JourneyChooserView: View {
    let trip: Trip
    /// Back to the Commute tab once a journey is chosen or saved.
    var close: () -> Void = {}
    /// Q3: the Planner's one-off search plans under the rider's routing preference and the mode pills' selection
    /// (`modes` nil = every mode); the Commute tab's own chooser leaves both off and plans as it always did.
    var plannerSearch = false
    var modes: String? = nil
    /// Q3: runs just before "Use for this trip" pins (the Planner stores its one-off trip then, never at Search).
    var beforeUse: () -> Void = {}

    @EnvironmentObject var settings: AppSettings
    @Environment(CommuteStore.self) var commute
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tripBridge) private var tripBridge
    @State private var store = ambient.stores.journeyChooser()
    @State private var chosen: JourneyRoute?
    @State private var editing: EditorTarget?
    @State private var showing: JourneyRoute?
    @State private var pendingJourney: JourneyRoute?
    // Change 02 (2026-10-09): "Save to My Routes" - the route awaiting a
    // name, and the name being typed for it.
    @State private var savingRoute: JourneyRoute?
    @State private var savingRouteName: String = ""
    /// Why a save was refused (Change 159, R104): nothing was saved.
    @State private var refusal: String?

    struct EditorTarget: Identifiable, Hashable {
        let id = UUID()
        let route: CommuteRoute?
        let purpose: CommuteRouteEditor.Purpose
    }

    var body: some View {
        coreWithNavigations
            .alert("Save route", isPresented: Binding(get: { savingRoute != nil }, set: { if !$0 { savingRoute = nil } })) {
                TextField("Name", text: $savingRouteName)
                Button("Save") {
                    if let route = savingRoute, !savingRouteName.trimmingCharacters(in: .whitespaces).isEmpty {
                        settings.addSavedRoute(SavedRoute(name: savingRouteName, route: CommuteRoute(journey: route, trip: trip), createdAt: ambient.now()))
                    }
                    savingRoute = nil
                }
                Button("Cancel", role: .cancel) { savingRoute = nil }
            } message: {
                Text("Give this route a name so you can find it again in Settings › Route › My saved routes.")
            }
            .alert("Not saved", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
                Button("OK", role: .cancel) { refusal = nil }
            } message: {
                Text(refusal ?? "")
            }
    }

    private var coreWithNavigations: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        return scrollContent(style)
            .background(style.tokens.background.ignoresSafeArea())
            .navigationTitle("Choose journey")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editing) { target in
                CommuteRouteEditor(trip: trip, initial: target.route, purpose: target.purpose) { close() }
            }
            .navigationDestination(item: $showing) { route in showingDestination(route) }
            .navigationDestination(item: $pendingJourney) { route in pendingDestination(route) }
            .confirmationDialog("Use this journey", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                                titleVisibility: .visible, presenting: chosen) { route in
                dialogActions(for: route)
            } message: { route in
                Text(route.legs.filter { !$0.isWalking }.map { $0.lineName?.isEmpty == false ? $0.lineName! : $0.label }.joined(separator: " › "))
            }
            .task {
                #if DEBUG
                if ambient.launch.string(.qaEditor) != nil, editing == nil {
                    editing = EditorTarget(route: commute.commuteRoute(for: trip), purpose: defaultPurpose)
                }
                #endif
                await load()
            }
    }

    @ViewBuilder
    private func showingDestination(_ route: JourneyRoute) -> some View {
        JourneyView(trip: trip, route: route,
                    onCommit: {
                        beforeUse()
                        commute.pin(CommuteRoute(journey: route, trip: trip), for: trip,
                                    startAt: DepartureFormatting.date(fromISO8601: route.departureTime, near: ambient.now()))
                        close()
                    },
                    commitLabel: CopyKey.journeyChooseThis.text(.full))
    }

    @ViewBuilder
    private func pendingDestination(_ route: JourneyRoute) -> some View {
        let r = route, b = tripBridge
        JourneyView(trip: trip, route: r,
                    onCommit: {
                        beforeUse()
                        if b?.imOnThisPlannedJourney(r).isAnswered != true {
                            commute.pin(CommuteRoute(journey: r, trip: trip), for: trip,
                                        startAt: DepartureFormatting.date(fromISO8601: r.departureTime, near: ambient.now()))
                        }
                        close()
                    },
                    commitLabel: CopyKey.journeyStartOnBoard.text(.full),
                    isOnBoardFlow: true)
    }

    private func scrollContent(_ style: LCStyle) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerSection(style)
                current(style)
                sectionTitle("LEAVING NOW", style)
                leavingNowSection(style)
                sectionTitle("YOUR OWN ROUTE", style)
                yourOwnRouteSection(style)
            }
            .padding(16)
        }
    }

    private func headerSection(_ style: LCStyle) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(lcDisplayName(trip.origin.name)) to \(lcDisplayName(trip.destination.name))")
                .font(style.f(22, .bold)).foregroundColor(style.tokens.ink)
            Text("Pick the journey the Commute tab follows.")
                .font(style.f(14)).foregroundColor(style.tokens.muted)
        }
    }

    @ViewBuilder
    private func leavingNowSection(_ style: LCStyle) -> some View {
        if store.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
        } else if store.options.isEmpty {
            Text(plannerSearch && ModeSelection.isNone(param: modes) ? Phrase(.stateModesOff).text() : "No journeys found right now.")
                .font(style.f(14)).foregroundColor(style.tokens.muted)
        }
        ForEach(Array(store.options.enumerated()), id: \.offset) { _, route in
            Button { chosen = route } label: { JourneyOptionCard(route: route, style: style, showFares: settings.showFares) }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func yourOwnRouteSection(_ style: LCStyle) -> some View {
        Button {
            editing = EditorTarget(route: commute.commuteRoute(for: trip), purpose: defaultPurpose)
        } label: {
            actionRow("plus.square.on.square", "Build a route leg by leg",
                      "Choose each station, the transit type and the line.", style)
        }
        .buttonStyle(.plain)
        Button { openAppleMaps() } label: {
            actionRow("map", "Compare in Apple Maps",
                      "Apple Maps can't send a route back to other apps. Seen one you like? Build it here with the same lines.", style)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func dialogActions(for route: JourneyRoute) -> some View {
        Button("Use for this trip") {
            pendingJourney = route
            chosen = nil
        }
        if trip.direction == .toWork || trip.direction == nil {
            Button("Save as my morning commute") {
                if let why = commute.saveMorning(CommuteRoute(journey: route, trip: trip), eveningReverses: commute.eveningRoute == nil) {
                    refusal = why
                } else { close() }
            }
        }
        if trip.direction == .toHome || trip.direction == nil {
            Button("Save as my evening commute") {
                if let why = commute.saveEvening(CommuteRoute(journey: route, trip: trip)) {
                    refusal = why
                } else { close() }
            }
        }
        Button("Save to My Routes…") {
            savingRouteName = "\(lcDisplayName(trip.origin.name)) to \(lcDisplayName(trip.destination.name))"
            savingRoute = route
        }
        Button("Edit legs first") {
            editing = EditorTarget(route: CommuteRoute(journey: route, trip: trip), purpose: defaultPurpose)
        }
        Button("Show on the map") { showing = route }
        Button("Cancel", role: .cancel) {}
    }

    /// R104, Change 166: the editor opens on the journey context's own slot; a one-off or detour (no commute slot)
    /// opens on "This trip only", never on a commute slot its legs don't belong to.
    private var defaultPurpose: CommuteRouteEditor.Purpose {
        guard let context = trip.context else { return trip.direction == .toHome ? .evening : .morning }
        switch context.saveSlot {
        case .morning: return .morning
        case .evening: return .evening
        case nil: return .thisTrip
        }
    }

    @ViewBuilder
    private func current(_ style: LCStyle) -> some View {
        if let route = commute.commuteRoute(for: trip), let source = commute.routeSource(for: trip) {
            VStack(alignment: .leading, spacing: 8) {
                Text(source.uppercased()).font(style.f(11, .bold)).kerning(0.6).foregroundColor(style.tokens.accent)
                LegChips(route: route, style: style)
                HStack(spacing: 10) {
                    Button("Edit") { editing = EditorTarget(route: route, purpose: defaultPurpose) }
                        .font(style.f(15, .bold))
                    if source == "Picked for this trip" {
                        Button("Back to my saved route") { commute.clearPinned() }.font(style.f(15, .semibold))
                    }
                }
                .foregroundColor(style.tokens.accent)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.accent, lineWidth: 1.5))
        }
    }

    private func sectionTitle(_ text: String, _ style: LCStyle) -> some View {
        Text(text).font(style.f(12, .bold)).kerning(0.8).foregroundColor(style.tokens.muted).padding(.top, 6)
    }

    private func actionRow(_ symbol: String, _ title: String, _ detail: String, _ style: LCStyle) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundColor(style.tokens.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(style.f(16, .bold)).foregroundColor(style.tokens.ink)
                Text(detail).font(style.f(13)).foregroundColor(style.tokens.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundColor(style.tokens.muted)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
    }

    private func load() async {
        await store.load(trip, preference: plannerSearch ? settings.plannerPreference : nil, modes: modes,
                         followed: { commute.commuteRoute(for: trip) })
    }

    private func openAppleMaps() {
        guard let a = trip.origin.coordinate, let b = trip.destination.coordinate else { return }
        ambient.openTransitDirections((a, lcDisplayName(trip.origin.name)), (b, lcDisplayName(trip.destination.name)))
    }
}

/// Change 11 (2026-10-10): the route's price, computed by the broker
/// from TfL / National Rail pay-as-you-go fares. Shown on every route
/// card when Settings › Show fares is on (Change 228, default off);
/// nothing is drawn when it is off or the broker has no fare for the route.
struct FareLine: View {
    let fare: JourneyFare
    let style: LCStyle

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "sterlingsign.circle").font(.system(size: 13 * style.scale, weight: .semibold))
                .foregroundColor(style.tokens.muted)
            Text(fare.shortText).font(style.f(15, .bold)).foregroundColor(style.tokens.ink).monospacedDigit()
            if !fare.detailText.isEmpty {
                Text(fare.detailText).font(style.f(12.5)).foregroundColor(style.tokens.muted)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fare \(fare.shortText), \(fare.detailText)")
    }
}

/// One option in the chooser: times, the rides as chips, changes.
struct JourneyOptionCard: View {
    let route: JourneyRoute
    let style: LCStyle
    /// Settings › Show fares (Change 228).
    let showFares: Bool

    var body: some View {
        // Change 12: leave-to-arrive, matching the minutes beside it
        // (the planner's duration counts the walk to the first station).
        let board = DepartureFormatting.date(fromISO8601: route.departureTime).map(DepartureFormatting.clockTime(from:)) ?? "-"
        let arrive = DepartureFormatting.date(fromISO8601: route.arrivalTime).map(DepartureFormatting.clockTime(from:)) ?? "-"
        let rides = route.legs.filter { !$0.isWalking }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(board) – \(arrive)").font(style.f(17, .bold)).foregroundColor(style.tokens.ink).monospacedDigit()
                Spacer()
                Text("\(route.durationMinutes) min").font(style.f(17, .bold)).foregroundColor(style.tokens.ink)
            }
            RouteStrip(legs: route.legs, style: style)
            if let fare = FareDisplay.shown(route.fare, showFares: showFares) { FareLine(fare: fare, style: style) }
            Text(rides <= 1 ? "Direct · no changes" : "\(rides - 1) change\(rides == 2 ? "" : "s")")
                .font(style.f(13, .semibold)).foregroundColor(rides <= 1 ? style.good : style.warn)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Choose this journey")
    }
}

// RideChip deleted (glyph system, 2026-10-07) — IdentityChip replaces it
// at every call site, resolving colour from TransitPalette instead of
// the leg's own (sometimes wrong/invisible) `hex`/`leg.color`.

/// A saved route's legs as chips, with where each ride is boarded.
struct LegChips: View {
    let route: CommuteRoute
    let style: LCStyle

    /// Change 06 (2026-10-09): "cardinal directions for all routes" -- each leg's arrival station carries the ride's
    /// direction, worked out from the leg's end points (a route-planning leg has no official TfL feed). R168 (Change
    /// 183): in the Change 124 form, the italic bound + compass needle (`TripDirectionText`), never "[EB]".
    private struct ChainPart: Identifiable {
        let id: Int
        let name: String
        let direction: DirectionLabel?
    }

    private var chain: [ChainPart] {
        let origin = route.legs.first?.from.map { ChainPart(id: 0, name: lcDisplayName($0.name), direction: nil) }
        let legs = route.legs.enumerated().map { i, leg in
            ChainPart(id: i + 1, name: leg.to.map { lcDisplayName($0.name) } ?? "?",
                      direction: DirectionLabel.legacy(sign: nil, workedOut: leg.inferredDirection))
        }
        return [origin].compactMap { $0 } + legs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Saved route: glyph + chip per ride (Phase 2.3).
            RouteStrip(commuteLegs: route.legs, style: style)
            // Each stop and its direction wrap as one piece (a wrap never parts a bound from its stop); VoiceOver reads
            // the chain as one phrase, without the arrows.
            FlowRow(spacing: 4) {
                ForEach(chain) { part in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if part.id > 0 { Text("→").accessibilityHidden(true) }
                        Text(part.name)
                        if let direction = part.direction { TripDirectionText(TripDirectionModel(direction)).legacyBoundFace(style, 13) }
                    }
                    .fixedSize()
                }
            }
            .font(style.f(13)).foregroundColor(style.tokens.muted)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Build a route leg by leg

struct CommuteRouteEditor: View {
    enum Purpose: String, CaseIterable, Identifiable {
        case morning, evening, thisTrip
        var id: String { rawValue }
        var label: String {
            switch self {
            case .morning: return "Morning commute"
            case .evening: return "Evening commute"
            case .thisTrip: return "This trip only"
            }
        }
    }

    let trip: Trip?
    let onDone: () -> Void
    /// Opened from Choose journey: onDone already returns to the Commute tab.
    private var popsToRoot: Bool { trip != nil }

    @EnvironmentObject var settings: AppSettings
    @Environment(CommuteStore.self) var commute
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var legs: [CommuteLeg]
    @State private var purpose: Purpose
    @State private var eveningReverses = true
    @State private var picking: PickField?
    @State private var errorText: String?
    @State private var editEvening: CommuteRoute?

    struct PickField: Identifiable {
        let id = UUID()
        let leg: UUID
        let isFrom: Bool
    }

    init(trip: Trip?, initial: CommuteRoute?, purpose: Purpose, onDone: @escaping () -> Void = {}) {
        self.trip = trip
        self.onDone = onDone
        var start = initial?.legs ?? []
        if start.isEmpty {
            start = [CommuteLeg(from: trip?.origin, to: trip?.destination, mode: Self.guessMode(trip?.origin))]
        }
        _legs = State(initialValue: start)
        _purpose = State(initialValue: purpose)
    }

    private static func guessMode(_ station: Station?) -> String {
        guard let station else { return "tube" }
        return ModeBadge.badges(for: station).first?.mode ?? "tube"
    }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                purposePicker(style)
                ForEach(Array(legs.enumerated()), id: \.element.id) { index, leg in
                    LegEditorCard(index: index, leg: binding(for: leg.id), canDelete: legs.count > 1, style: style,
                                  pickFrom: { picking = PickField(leg: leg.id, isFrom: true) },
                                  pickTo: { picking = PickField(leg: leg.id, isFrom: false) },
                                  delete: { withAnimation { legs.removeAll { $0.id == leg.id } } })
                }
                Button {
                    withAnimation {
                        let last = legs.last
                        legs.append(CommuteLeg(from: last?.to, to: nil, mode: last?.mode ?? "tube"))
                    }
                } label: {
                    Label("Add a leg", systemImage: "plus.circle.fill")
                        .font(style.f(16, .bold)).foregroundColor(style.tokens.accent)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 14).stroke(style.tokens.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                }
                if purpose == .morning {
                    Toggle(isOn: $eveningReverses) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Evening: same route reversed").font(style.f(15, .semibold)).foregroundColor(style.tokens.ink)
                            Text(eveningReverses ? "Going home follows these legs backwards."
                                                 : "You'll set the way home separately next.")
                                .font(style.f(12)).foregroundColor(style.tokens.muted)
                        }
                    }
                    .tint(style.tokens.accent)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14).fill(style.tokens.surface))
                }
                if let errorText {
                    Text(errorText).font(style.f(13, .semibold)).foregroundColor(style.bad)
                }
                Button { save() } label: {
                    Text(saveTitle).font(style.f(17, .bold))
                        .foregroundColor(style.isDark ? Color(hex: "#14171C") : .white)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(RoundedRectangle(cornerRadius: 14).fill(style.isDark ? Color(hex: "#F5F1E8") : Color(hex: "#14171C")))
                }
            }
            .padding(16)
        }
        .background(style.tokens.background.ignoresSafeArea())
        .navigationTitle("Route legs")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picking) { field in
            StationSearchView { station in
                guard let i = legs.firstIndex(where: { $0.id == field.leg }) else { return }
                if field.isFrom { legs[i].from = station } else {
                    legs[i].to = station
                    // The next leg starts where this one ends.
                    if legs.indices.contains(i + 1), legs[i + 1].from == nil { legs[i + 1].from = station }
                }
                if legs[i].line.isEmpty, field.isFrom { legs[i].mode = Self.guessMode(station) }
            }
        }
        .navigationDestination(item: $editEvening) { route in
            CommuteRouteEditor(trip: nil, initial: route, purpose: .evening, onDone: onDone)
        }
    }

    private var saveTitle: String {
        switch purpose {
        case .morning: return "Save morning commute"
        case .evening: return "Save evening commute"
        case .thisTrip: return "Use for this trip"
        }
    }

    private func binding(for id: UUID) -> Binding<CommuteLeg> {
        Binding(get: { legs.first { $0.id == id } ?? CommuteLeg() },
                set: { new in if let i = legs.firstIndex(where: { $0.id == id }) { legs[i] = new } })
    }

    private func purposePicker(_ style: LCStyle) -> some View {
        let choices: [Purpose] = trip == nil ? [.morning, .evening] : [.morning, .evening, .thisTrip]
        return HStack(spacing: 0) {
            ForEach(choices) { choice in
                Button { purpose = choice; errorText = nil } label: {
                    Text(choice.label).font(style.f(13, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(purpose == choice ? style.tokens.surface : .clear)
                        .foregroundColor(purpose == choice ? style.tokens.ink : style.tokens.muted)
                        .cornerRadius(9)
                }
                .accessibilityAddTraits(purpose == choice ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 12).fill(style.tokens.divider))
    }

    private func save() {
        let route = CommuteRoute(legs: legs)
        guard route.isComplete else {
            errorText = "Every leg needs a start and a finish."
            return
        }
        switch purpose {
        case .morning:
            // Change 159 (R104): refused legs (Work to Home on the Morning tab) save nothing and leave Home/Work.
            if let refusal = commute.saveMorning(route, eveningReverses: eveningReverses, builtByHand: true) {
                errorText = refusal
                return
            }
            if !eveningReverses {
                editEvening = commute.eveningRoute ?? route.reversed
                return
            }
        case .evening:
            if let refusal = commute.saveEvening(route, builtByHand: true) {
                errorText = refusal
                return
            }
        case .thisTrip:
            // Change 158: a one-off only when the legs run between other places than the trip.
            if let trip {
                commute.pin(route, for: trip, oneOff: ThisTripOverride.isOneOff(routeOrigin: route.origin, routeDestination: route.destination,
                                                                               tripOrigin: trip.origin, tripDestination: trip.destination))
            }
        }
        onDone()
        if !popsToRoot { dismiss() }
    }
}

/// One leg: where you board, where you get off, how, and on which line -
/// with the lines that actually run between the two stations offered.
struct LegEditorCard: View {
    let index: Int
    @Binding var leg: CommuteLeg
    let canDelete: Bool
    let style: LCStyle
    let pickFrom: () -> Void
    let pickTo: () -> Void
    let delete: () -> Void

    @State private var suggestions: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("LEG \(index + 1)").font(style.f(12, .bold)).kerning(0.8).foregroundColor(style.tokens.muted)
                Spacer()
                if canDelete {
                    Button(role: .destructive, action: delete) {
                        Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundColor(style.bad)
                            .frame(width: 44, height: 32)
                    }
                    .accessibilityLabel("Delete leg \(index + 1)")
                }
            }
            stationRow("FROM", leg.from, symbol: "circle", action: pickFrom)
            stationRow("TO", leg.to, symbol: "smallcircle.filled.circle", action: pickTo)
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(CommuteLeg.modes, id: \.self) { mode in
                        let badge = ModeBadge.forMode(mode)
                        let on = leg.mode == mode
                        Button {
                            if leg.mode != mode { leg.mode = mode; leg.line = "" }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: badge.symbol).font(.system(size: 11, weight: .bold))
                                Text(badge.name).font(style.f(12, .semibold))
                            }
                            .foregroundColor(on ? .white : badge.color)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Capsule().fill(on ? badge.color : badge.color.opacity(0.12)))
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(mode)
                    }
                }
            }
            .onAppear { proxy.scrollTo(leg.mode, anchor: .center) }
            .onChange(of: leg.mode) { proxy.scrollTo(leg.mode, anchor: .center) }
            }
            lineField
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Runs between these stations").font(style.f(12)).foregroundColor(style.tokens.muted)
                    FlowRow(spacing: 6) {
                        ForEach(suggestions, id: \.self) { name in
                            Button {
                                leg.line = name
                                if let mode = CommuteLeg.mode(forLine: name) { leg.mode = mode }
                            } label: {
                                Text(name).font(style.f(12, .bold))
                                    .foregroundColor(leg.line == name ? style.tokens.onFill : style.tokens.ink)
                                    .padding(.horizontal, 10).frame(height: 28)
                                    .background(Capsule().fill(leg.line == name ? style.tokens.fill : style.tokens.divider))
                            }
                        }
                    }
                }
            }
            // Change 158 (R100): a typed line the planner doesn't run between these stops is said here, before
            // "Use for this trip", and again on the journey card.
            if let warning = LineChoice.editorWarning(wanted: leg.line, offered: suggestions) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(style.f(12, .semibold)).foregroundColor(style.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        .task(id: "\(leg.from?.id ?? "")>\(leg.to?.id ?? "")|\(leg.from?.name ?? "")>\(leg.to?.name ?? "")") { await suggest() }
    }

    @ViewBuilder
    private var lineField: some View {
        HStack(spacing: 10) {
            Text("LINE").font(style.f(11, .bold)).kerning(0.6).foregroundColor(style.tokens.muted).frame(width: 44, alignment: .leading)
            let fixed = CommuteLeg.lines(for: leg.mode)
            if fixed.isEmpty {
                TextField("", text: $leg.line, prompt: Text(leg.mode == "bus" ? "Route, e.g. 180 (blank = any)" : (leg.mode == "national-rail" ? "Operator, e.g. Southeastern (blank = any)" : "Any")).foregroundColor(style.tokens.muted))
                    .font(style.f(16, .semibold)).foregroundColor(style.tokens.ink)
                    .textInputAutocapitalization(leg.mode == "bus" ? .characters : .words)
                    .autocorrectionDisabled()
            } else {
                Menu {
                    Button("Any \(ModeBadge.forMode(leg.mode).name) line") { leg.line = "" }
                    ForEach(fixed, id: \.self) { name in Button(name) { leg.line = name } }
                } label: {
                    HStack {
                        Text(leg.lineLabel).font(style.f(16, .semibold)).foregroundColor(style.tokens.ink)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .bold)).foregroundColor(style.tokens.muted)
                    }
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 12).fill(style.tokens.background))
    }

    private func stationRow(_ title: String, _ station: Station?, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundColor(style.tokens.accent).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(style.f(11, .bold)).kerning(0.6).foregroundColor(style.tokens.muted)
                    Text(station.map { lcDisplayName($0.name) } ?? "Choose a station")
                        .font(style.f(16, .bold)).foregroundColor(station == nil ? style.tokens.accent : style.tokens.ink).lineLimit(1)
                }
                Spacer()
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundColor(style.tokens.muted)
            }
            .padding(.horizontal, 12).frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 12).fill(style.tokens.background))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title.capitalized): \(station.map { lcDisplayName($0.name) } ?? "not set")")
    }

    /// Lines the planner actually uses between the two stations.
    private func suggest() async {
        suggestions = await ambient.stores.legs.linesRunning(on: leg, at: ambient.now())
    }
}

// MARK: - Planner tab (Q3)

/// Q3 (JB 23 Oct): the Planner tab is the one-off trip planner. Where from (the phone's position, editable), where to, the
/// mode pills the Near Me map carries, and Search; the results are the Choose journey page (planned under Settings' routing
/// preference), whose tap opens "Use this journey".
struct PlannerView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(CommuteStore.self) var commute
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @State private var store = ambient.stores.planner()
    @State private var modeFilter: Set<StationModeFilter> = []
    @State private var picking: Field?
    @State private var results: Trip?
    @State private var returnTab: AppTab = .toWork

    private enum Field: Identifiable { case origin, destination; var id: Int { self == .origin ? 0 : 1 } }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PlannerModeBanner(selected: modeFilter, hidden: PlannerModes.hiddenPills(enabled: settings.enabledModesQueryParam)) { mode in
                        if modeFilter.contains(mode) { modeFilter.remove(mode) } else { modeFilter.insert(mode) }
                    }
                    .padding(.horizontal, -16)
                    fieldRow("From", value: store.origin.map { lcDisplayName($0.name) } ?? fromPlaceholder, id: A11yID.plannerFrom, style: style) { picking = .origin }
                    fieldRow("To", value: store.destination.map { lcDisplayName($0.name) } ?? "Where to?", id: A11yID.plannerTo, style: style) { picking = .destination }
                    if let notice = store.notice {
                        Text(notice).font(style.f(13)).foregroundColor(style.tokens.muted)
                    }
                    if PlannerModes.isUnplannable(modeFilter) {
                        Text("Ferry and Cable car can't be planned yet, so this search uses every mode.")
                            .font(style.f(13)).foregroundColor(style.tokens.muted)
                    }
                    Text("Planned by \(settings.journeyPriority.label.lowercased()). Change it in Settings.")
                        .font(style.f(13)).foregroundColor(style.tokens.muted)
                    let canSearch = store.trip != nil
                    let colours = PlannerSearchButtonColours.resolve(accentHex: style.tokens.accent.hexString ?? "", groundHex: style.tokens.background.hexString ?? "", enabled: canSearch)
                    Button { search() } label: {
                        Text("Search").font(style.f(17, .bold)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundColor(Color(hex: colours.labelHex))
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: colours.plateHex)))
                    }
                    .buttonStyle(.plain)
                    .a11yID(A11yID.plannerSearch)
                    .disabled(!canSearch)
                }
                .padding(16)
            }
            .background(style.tokens.background.ignoresSafeArea())
            .navigationTitle("Planner")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: Binding(get: { results != nil }, set: { if !$0 { results = nil } })) {
                if let trip = results {
                    JourneyChooserView(trip: trip, close: { results = nil; commute.selectedTab = returnTab },
                                       plannerSearch: true, modes: modesParam, beforeUse: {
                        // The rider's direction before the one-off replaces the trip, so the Commute tab opened is theirs.
                        let direction = commute.trip(location: location.directionFix(now: ambient.now()))?.direction
                        returnTab = direction == .toHome ? .toHome : .toWork
                        commute.setDetour(origin: trip.origin, destination: trip.destination)
                    })
                }
            }
            .sheet(item: $picking) { field in
                StationSearchView { station in
                    if field == .origin { store.chooseOrigin(station) } else { store.chooseDestination(station) }
                }
                .liveLook(ambient.liveLook)
            }
        }
        .onChange(of: location.location) { _, fix in store.follow(fix) }
        .onAppear {
            // A place the landing page left is searched for by itself, once both ends are known.
            Task { if await store.open(at: location.location) { search() } }
        }
    }

    private func fieldRow(_ title: String, value: String, id: String, style: LCStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title.uppercased()).font(style.f(12, .bold)).kerning(0.8).foregroundColor(style.tokens.muted)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false).frame(minWidth: 48, alignment: .leading)
                Text(value).font(style.f(17, .semibold)).foregroundColor(style.tokens.ink).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "magnifyingglass").foregroundColor(style.tokens.accent)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(style.tokens.surface))
        }
        .buttonStyle(.plain)
        .a11yID(id)
    }

    /// Say why there is no start yet; "Finding" only while a fix can still arrive.
    private var fromPlaceholder: String {
        switch location.status {
        case .notDetermined: return "Allow location, or choose a start"
        case .denied, .restricted: return "Location is off, choose a start"
        default: return "Finding your location… or choose a start"
        }
    }

    /// The pills' selection as the broker's `modes` param; nothing selected (or only modes the broker has no token for) = all.
    private var modesParam: String? { PlannerModes.param(for: modeFilter, enabled: settings.enabledModesQueryParam) }

    private func search() { results = store.trip }
}

extension AppSettings {
    /// Settings > Journey priority, as the planner is asked.
    var plannerPreference: PlannerPreference {
        PlannerPreference(enabledModes: enabledModesQueryParam, priority: journeyPriority.rawValue,
                          byPreferredMode: journeyPriority == .preferredMode)
    }
}
