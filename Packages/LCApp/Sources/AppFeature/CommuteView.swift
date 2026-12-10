import Presentation
import Application
import Domain
import LookFeature
import CoreLocation
import SwiftUI

// The Commute tab (build 10) - the app's first screen.
//
// It answers, without a tap: which way am I going, when do I leave, which
// train, when do I get there. Direction comes from CommuteStore (where
// you are, then time of day); the swap button overrides it.

struct CommuteView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = LeaveByModel()
    @State private var picking: PickTarget?
    @State private var showPlaces = false
    @State private var showChooser = false
    @State private var qaJourney: QAJourney?
    // Multi-leg trips: the route being followed, one board per boarding
    // station, and which of them is showing.
    @StateObject private var stageModel = LeaveByModel()
    @State private var stageRoute: JourneyRoute?
    @State private var selectedStage = 0
    @State private var manualStageAt: Date?
    /// The train being aimed for on the first leg: its real departure
    /// and the planner's assumed one. Later legs shift by the difference.
    @State private var aimed: (expected: Date, planned: Date)?
    /// Change 158 (R100/R103), Change 166: the planner's answer for the chosen route (planned and followed, or TfL's
    /// fastest instead), applied to the journey context only for the trip and route it was for; and any typed line it
    /// could not ride.
    @State private var planAnswer: JourneyContext.PlanAnswer?
    @State private var lineNotes: [String] = []
    /// R39 (Change 196): TfL's line status for the lines of the route on the card, keyed by those lines.
    @State private var lineStatus: (key: String, answer: LineStatusAnswer)?

    struct QAJourney: Hashable {
        let trip: Trip
        let route: JourneyRoute
        let departure: Departure
        static func == (a: QAJourney, b: QAJourney) -> Bool { a.departure.id == b.departure.id }
        func hash(into hasher: inout Hasher) { hasher.combine(departure.id) }
    }

    enum PickTarget: String, Identifiable {
        case home, work, detour
        var id: String { rawValue }
    }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        // Change 166: one journey context; the header, card, hero, tracker and a tracked trip all read it.
        // Change 214 (R25): the direction comes from a fix only with permission, precise, at most 100 m and 15 min old
        // (`directionFix`); otherwise the clock decides ("Morning"). Every screen passes the same fix (Change 166).
        let context = commute.context(location: location.directionFix(now: AppAmbient.now()))?.applying(planAnswer)
        let trip = context.map(Trip.init)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {  // Change 03 (2026-10-09): widened from 14pt for section breathing room
                    if let trip {
                        let stages = stageRoute.map(TripStage.stages(for:)) ?? []
                        let stage = min(selectedStage, max(0, stages.count - 1))
                        header(trip, context?.header, style)
                        if let route = stageRoute, !stages.isEmpty {
                            // Tap the journey to choose another one, or build your own.
                            Button { showChooser = true } label: {
                                routeSummary(route, stages, style, source: context?.cardLabel())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Choose a different journey")
                        }
                        if stages.count > 1 {
                            stageTabs(stages, selected: stage, style)
                        }
                        LeaveByBoard(model: stage == 0 ? model : stageModel, style: style, trip: trip,
                                     userLocation: location.location,
                                     locationNote: location.fixProblem(now: AppAmbient.now()).map(LeaveByFix.note),
                                     chosenRoute: commute.commuteRoute(for: trip))
                        elsewhereButton(style)
                    } else {
                        setup(style)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 28)
            }
            .background(style.tokens.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh(modes: settings.enabledModesQueryParam) }
            .onChange(of: (model.boarding ?? model.station)?.id) { _, _ in
                // Only when the Commute board starts somewhere other than
                // the trip's origin; otherwise the Board tab keeps it.
                guard let trip else { return }
                let stop = model.boarding ?? model.station
                commute.setBoardingStop(stop?.id == trip.origin.id ? nil : stop, for: trip)
            }
            .navigationDestination(isPresented: $showPlaces) { PlacesScreen() }
            .navigationDestination(isPresented: $showChooser) {
                if let trip { JourneyChooserView(trip: trip) { showChooser = false } }
            }
            .navigationDestination(item: $qaJourney) { target in
                JourneyView(trip: target.trip, route: target.route, departure: target.departure, plan: model.plan)
            }
        }
        // Restarted when the app comes back to the foreground, so the board
        // is fresh the moment the phone comes out of the pocket and does
        // not poll while it is in it.
        .task(id: "\(tripKey(trip))|\(trip.flatMap { commute.commuteRoute(for: $0)?.key } ?? "")|\(scenePhase == .active)") {
            guard let trip, scenePhase == .active else { return }
            // A chosen or saved route: follow exactly that, leg by leg.
            let chosen = commute.commuteRoute(for: trip)
            let noted = chosen == nil ? nil : await CommuteRouteResolver.resolveNoting(chosen!)
            guard !Task.isCancelled else { return }
            planAnswer = trip.context?.answer(planned: noted != nil)
            lineNotes = noted?.lineNotes ?? []
            if let chosen, let resolved = noted?.route {
                // Board where the planner says the first ride starts: that
                // stop is on the right side of the road. The saved origin
                // came from search and could be either side (Change 96).
                let ride = resolved.legs.first { !$0.isWalking }
                // Bus stops only: a rail leg's id is TfL's 910G..., and the
                // Darwin board is keyed by CRS (review, Change 96).
                let planned = ride.flatMap { leg -> Station? in
                    guard let id = leg.fromId, id.hasPrefix("490") else { return nil }
                    // Change 214 (R25): a (0,0) or out-of-range planner coordinate is no position.
                    let place = Coordinate.usablePlace(lat: leg.fromLat, lon: leg.fromLon)
                    return Station(id: id, name: leg.from ?? chosen.origin?.name ?? trip.origin.name,
                                   lat: place?.latitude, lon: place?.longitude)
                }
                let first = planned ?? chosen.origin.flatMap { $0.id.isEmpty ? nil : $0 } ?? trip.origin
                stageRoute = resolved
                aimed = nil
                selectedStage = 0
                model.configure(station: first, destination: trip.destination, preset: resolved)
                #if DEBUG
                print("[LC-VERIFY] commute route followed: \(chosen.summary) legs=\(resolved.legs.count) board=\(first.id)")
                #endif
                while !Task.isCancelled {
                    location.requestIfNeeded()
                    await model.refresh(modes: nil)
                    await model.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
                    followRoute()
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                }
                return
            }
            model.configure(station: trip.origin, destination: trip.destination)
            location.requestIfNeeded()
            await commute.resolveCoordinates()
            // Pick up coordinates that were just filled in.
            if let fresh = commute.trip(location: location.directionFix(now: AppAmbient.now())), fresh.origin.id == trip.origin.id {
                model.configure(station: fresh.origin, destination: fresh.destination)
            }
            while !Task.isCancelled {
                do {
                    // A fresh fix every cycle: you are moving, so the walk
                    // time and "which station am I at" must keep up.
                    location.requestIfNeeded()
                    await model.refresh(modes: settings.enabledModesQueryParam)
                    await model.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
                    followRoute()
                    #if DEBUG
                    // Change 169: the Commute model must name the same trip as this tab (field check, log only).
                    if let why = commute.modelDisagreement(location: location.directionFix(now: AppAmbient.now())) {
                        print("[LC-VERIFY] commute model disagrees: \(why)")
                    }
                    if let forced = AppAmbient.launch.int(.qaStage), manualStageAt == nil {
                        selectedStage = forced
                        manualStageAt = AppAmbient.now()
                    }
                    // `-qaChooser 1` opens Choose journey (and `-qaEditor 1`
                    // goes on to the leg editor) for screenshot QA.
                    if AppAmbient.launch.string(.qaChooser) != nil, !showChooser, stageRoute != nil {
                        showChooser = true
                    }
                    // `-qaJourney 1` opens the first catchable train's
                    // journey, for screenshot QA without touch input.
                    if AppAmbient.launch.string(.qaJourney) != nil, qaJourney == nil,
                       let row = model.best(in: model.rows(now: AppAmbient.now()), requireRoute: true), let route = row.route {
                        qaJourney = QAJourney(trip: trip, route: route, departure: row.departure)
                    }
                    #endif
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        .task(id: location.location) {
            await model.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
            await stageModel.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
        }
        // The board for a later stage: the station you change at.
        .task(id: "\(selectedStage)|\(stageRoute?.id ?? "")|\(scenePhase == .active)") {
            guard scenePhase == .active, selectedStage > 0, let trip, let route = stageRoute else { return }
            let stages = TripStage.stages(for: route)
            guard stages.indices.contains(selectedStage) else { return }
            let stage = stages[selectedStage]
            guard let station = await boardingStation(for: stage) else { return }
            stageModel.configure(station: station, destination: trip.destination, preset: stage.remainder)
            while !Task.isCancelled {
                // Still on the way here? Then only trains after you get
                // in are yours to catch.
                var onTheWay = true
                // Change 214 (R28): only a trusted fix whose accuracy circle is inside 300 m says you are there.
                if StageFollow.isAt(location.trustedFix(now: AppAmbient.now()), stage.coordinate) {
                    onTheWay = false
                }
                let shift = aimed.map { $0.expected.timeIntervalSince($0.planned) } ?? 0
                let reach = stage.reachStation?.addingTimeInterval(shift)
                stageModel.earliest = onTheWay && (reach ?? .distantPast) > AppAmbient.now() ? reach : nil
                await stageModel.refresh(modes: settings.enabledModesQueryParam)
                await stageModel.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        // Review of #220: a new trip OR a new chosen route (a Choose journey pick, a pin expiring, an edited saved route)
        // drops the route on screen, so the card never names the new choice over the old route while it is planned.
        .onChange(of: "\(tripKey(trip))|\(context?.planKey ?? "")") { _, _ in
            stageRoute = nil
            selectedStage = 0
            manualStageAt = nil
            aimed = nil
            planAnswer = nil
            lineNotes = []
        }
    }

    // MARK: Following the route

    /// Called after every refresh: keep the followed route current, and
    /// move to the next station's board once you are on your way there.
    private func followRoute() {
        var now = AppAmbient.now()
        #if DEBUG
        // `-qaTrainOffset 900`: act as if it were 900 s later, to verify
        // the clock-driven advance without riding the train.
        if let offset = AppAmbient.launch.double(.qaTrainOffset), aimed != nil {
            now = now.addingTimeInterval(offset)
        }
        #endif
        let rows = model.rows(now: now)
        let hero = model.best(in: rows, requireRoute: !model.unmatchedFallback)

        // Until you have set off, follow whichever route the best train
        // belongs to. Once a train is being aimed for, stay on its route.
        if let hero, let route = hero.route, let expected = hero.expected, let planned = route.plannedBoarding {
            if aimed == nil || now < aimed!.expected {
                aimed = (expected, planned)
                if stageRoute?.id != route.id { stageRoute = route }
            }
        } else if stageRoute == nil {
            stageRoute = model.plan.routes.first
        }
        guard let route = stageRoute else { return }
        let stages = TripStage.stages(for: route)
        guard stages.count > 1 else { selectedStage = 0; return }

        // A tab you picked yourself stays put for ten minutes.
        if let manualStageAt, now.timeIntervalSince(manualStageAt) < 600 { return }

        // Where are you? A trusted fix beside one of the stations settles it (Change 214, R28: Change 202's gate, and
        // the accuracy circle must sit inside 300 m). Real time for the fix's age.
        var here = location.trustedFix(now: AppAmbient.now())
        #if DEBUG
        // `-qaTrainOffset`: no position, as before Change 214 (the old age check used the offset clock), so a home
        // QA run near the first station still checks the clock-driven advance.
        if AppAmbient.launch.double(.qaTrainOffset) != nil, aimed != nil { here = nil }
        #endif
        if let near = StageFollow.stage(at: here, among: stages.map { (id: $0.id, coordinate: $0.coordinate) }) {
            if selectedStage != near { selectedStage = near }
            return
        }
        // Otherwise (underground, no signal) go by the clock: once the
        // train you were aiming for has left, you are heading for the
        // next station, and so on down the route.
        guard let aimed else { return }
        // A fresh fix that puts you well away from the first station when
        // its train left means you were not on it: aim for the next one
        // instead of following a train you never caught.
        // Change 214 (R28): "well away" means the whole accuracy circle is beyond 800 m.
        if selectedStage == 0, now > aimed.expected, StageFollow.isWellAway(here, from: stages.first?.coordinate) {
            self.aimed = nil
            return
        }
        let shift = aimed.expected.timeIntervalSince(aimed.planned)
        let departed = stages.filter { stage in
            guard let planned = stage.plannedDeparture else { return false }
            return now > planned.addingTimeInterval(shift + 45)
        }.count
        let auto = min(stages.count - 1, departed)
        if auto > selectedStage { selectedStage = auto }
        // Long after arrival, start again from the top.
        if let arrival = DepartureFormatting.date(fromISO8601: route.arrivalTime),
           now > arrival.addingTimeInterval(shift + 900) {
            self.aimed = nil
            selectedStage = 0
        }
    }

    /// The station to load a later stage's board from: the planner's own
    /// stop id when the broker supplies it, otherwise found by name.
    private func boardingStation(for stage: TripStage) async -> Station? {
        let coordinate = stage.coordinate
        if let id = stage.leg.fromId, !id.isEmpty {
            return Station(id: id, name: stage.leg.from ?? stage.boardName, lat: coordinate?.latitude, lon: coordinate?.longitude)
        }
        let found = (try? await AppAmbient.broker.searchStations(query: stage.boardName)) ?? []
        guard let match = found.first(where: StationSearchCleanup.isBoardStation) else { return nil }
        return Station(id: match.id, name: match.name, modes: match.modes,
                       lat: match.lat ?? coordinate?.latitude, lon: match.lon ?? coordinate?.longitude)
    }

    // MARK: Route summary and stage tabs

    /// "Direct", or where you change - the first thing to know about a
    /// route after its times.
    private func changesText(_ stages: [TripStage]) -> String {
        guard stages.count > 1 else { return "Direct · no changes" }
        let places = stages.dropFirst().map(\.boardName).filter { !$0.isEmpty }
        let count = stages.count - 1
        return "\(count) change\(count == 1 ? "" : "s") · at \(places.joined(separator: ", then "))"
    }

    /// R39 (Change 196): the cautions for the route on the card, from the status held for its lines.
    private func lineCautions(_ route: JourneyRoute) -> [LegCaution] {
        let key = LegCaution.lineIDs(route.legs).joined(separator: ",")
        guard let held = lineStatus, held.key == key else { return [] }
        return LegCaution.cautions(for: route.legs, answer: held.answer)
    }

    /// The map opens the route the card shows (matched by route id), never whichever route is best now.
    private func openJourneyMap(_ route: JourneyRoute) {
        guard let trip = commute.context(location: location.directionFix(now: AppAmbient.now())).map(Trip.init),
              let row = model.rows(now: AppAmbient.now()).first(where: { $0.route?.id == route.id }), let shown = row.route else {
            lineNotes.append("Route map not available right now.")
            return
        }
        qaJourney = QAJourney(trip: trip, route: shown, departure: row.departure)
    }

    private func routeSummary(_ route: JourneyRoute, _ stages: [TripStage], _ style: LCStyle, source: String? = nil) -> some View {
        let shift = aimed.map { $0.expected.timeIntervalSince($0.planned) } ?? 0
        // Change 12 (2026-10-10): one walk figure and one time span on the
        // whole card. The walk to the first station is the live Apple Maps
        // walk from where you are (the same figure the map callout shows and
        // "Leave now" is computed from) whenever it is known; the times run
        // from when you leave to when you arrive, and the minutes are that
        // span, so "23:25 - 00:09" can never sit next to "53 min" again.
        var legs = route.legs
        let startsWithWalk = legs.first?.isWalking == true
        if startsWithWalk, let live = model.walk, live.isWalkable { legs[0].durationMinutes = live.minutes }
        let firstWalk = startsWithWalk ? (legs[0].durationMinutes ?? 0) : 0
        let boardAt = route.plannedBoarding?.addingTimeInterval(shift)
        let leaveAt = boardAt?.addingTimeInterval(-Double(firstWalk) * 60)
        let arriveAt = DepartureFormatting.date(fromISO8601: route.arrivalTime)?.addingTimeInterval(shift)
        let span = (leaveAt != nil && arriveAt != nil) ? max(1, Int((arriveAt!.timeIntervalSince(leaveAt!) / 60).rounded())) : route.durationMinutes
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let leaveAt, let arriveAt {
                    Text("\(DepartureFormatting.clockTime(from: leaveAt)) – \(DepartureFormatting.clockTime(from: arriveAt))")
                        .font(style.f(17, .bold)).foregroundColor(style.tokens.ink).monospacedDigit()
                }
                Spacer()
                Text("\(span) min").font(style.f(17, .bold)).foregroundColor(style.tokens.ink)
            }
            // Phase 2.3: the journey as RouteStrip (glyph + chip per ride);
            // wraps onto a second line on long routes rather than truncating.
            // Q5: tapping the glyphs opens the journey map: the route, its stops and the train's live movement.
            Button { openJourneyMap(route) } label: { RouteStrip(legs: legs, style: style) }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the route on a map")
                .a11yID(A11yID.commuteRouteMap)
            // R100: a typed line the planner doesn't run between the stops is said, never silently swapped.
            ForEach(lineNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(style.f(13, .semibold)).foregroundColor(style.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // R39 (Change 196): a ride on a line TfL doesn't report as a good service (the 380 on diversion) carries TfL's
            // own reason; a status that couldn't be checked is said. The plan is never shown as clean.
            ForEach(Array(lineCautions(route).enumerated()), id: \.offset) { _, caution in
                Label(caution.text(), systemImage: "exclamationmark.triangle.fill")
                    .font(style.f(13, .semibold)).foregroundColor(style.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(caution.text(.spoken))
            }
            if let fare = FareDisplay.shown(route.fare, showFares: settings.showFares) { FareLine(fare: fare, style: style) }
            HStack {
                Text(changesText(stages)).font(style.f(13, .semibold))
                    .foregroundColor(stages.count > 1 ? style.warn : style.good)
                Spacer(minLength: 6)
                HStack(spacing: 3) {
                    Text(source ?? "Change").font(style.f(12, .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(style.tokens.accent)
                .lineLimit(1)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        .accessibilityElement(children: .combine)
        // R39 (Change 196): ask TfL's status for the card's lines; again when the route's lines change.
        .task(id: LegCaution.lineIDs(route.legs).joined(separator: ",")) {
            let ids = LegCaution.lineIDs(route.legs)
            let answer = await AppAmbient.broker.fetchLineStatus(ids)
            guard !Task.isCancelled else { return }
            lineStatus = (ids.joined(separator: ","), answer)
        }
    }

    private func stageTabs(_ stages: [TripStage], selected: Int, _ style: LCStyle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(stages) { stage in
                    let isSelected = stage.id == selected
                    Button {
                        selectedStage = stage.id
                        manualStageAt = AppAmbient.now()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.id == 0 ? "START" : "CHANGE \(stage.id)")
                                .font(style.f(11, .bold)).kerning(0.6)
                                .foregroundColor(isSelected ? style.tokens.accent : style.tokens.muted)
                            Text(stage.boardName).font(style.f(15, .bold))
                                .foregroundColor(isSelected ? style.tokens.ink : style.tokens.muted).lineLimit(1)
                            // Change 174 (R145): GLYPH, SPACE, DESCRIPTOR, as on the
                            // journey card (TransitGlyph.swift): the boarded mode glyph
                            // sits beside the line chip, not as a wide column that
                            // truncates the stop name. Same 20 pt glyph and 4 pt gap.
                            HStack(spacing: 4) {
                                ModeGlyph(badge: ModeBadge.forMode(stage.leg.mode ?? ""), size: 20, style: style)
                                IdentityChip(line: stage.leg.lineName?.isEmpty == false ? stage.leg.lineName! : stage.leg.label, mode: stage.leg.mode, style: style, compact: true, showsMode: false).fixedSize()
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 66, alignment: .leading)
                        .frame(minWidth: 130, maxWidth: 210, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(isSelected ? style.tokens.surface : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? style.tokens.accent : style.tokens.divider, lineWidth: isSelected ? 2 : 1))
                    }
                    .accessibilityLabel("\(stage.id == 0 ? "Start" : "Change \(stage.id)"): board at \(stage.boardName), \(stage.leg.label)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func tripKey(_ trip: Trip?) -> String {
        trip.map { "\($0.origin.id)>\($0.destination.id)" } ?? "none"
    }

    // MARK: Header

    /// Change 166: the words come from the journey context's `Header` (the same value the card, hero, tracker and a
    /// tracked trip read); `trip` is only the fallback for a trip made without one.
    private func header(_ trip: Trip, _ words: JourneyContext.Header?, _ style: LCStyle) -> some View {
        let icon = words.map { $0.kind == .oneOff ? "mappin.and.ellipse" : ($0.kind == .toWork ? "briefcase.fill" : "house.fill") }
            ?? (trip.isDetour ? "mappin.and.ellipse" : (trip.direction == .toWork ? "briefcase.fill" : "house.fill"))
        let chip = words?.chip() ?? (trip.isDetour ? "ONE-OFF TRIP" : (trip.direction?.title ?? ""))
        let origin = words?.origin ?? trip.origin
        let destination = words?.destination ?? trip.destination
        let end: JourneyContext.EndAction = words?.endAction
            ?? (trip.isThisTripOnly ? .endThisTripOnly(backToDetour: trip.thisTripOverDetour)
                : (trip.isDetour ? .endDetour : .flip(to: trip.direction == .toWork ? .toHome : .toWork)))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .bold))
                    Text(chip)
                        .font(style.f(12, .bold)).kerning(0.6)
                }
                .foregroundColor(style.tokens.onFill)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Capsule().fill(style.tokens.fill))
                .fixedSize()
                Text(words?.reason() ?? trip.reason).font(style.f(13)).foregroundColor(style.tokens.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                LivePill(style: style, updated: model.lastUpdated, failed: model.lastRefreshFailed)
            }
            HStack(alignment: .center, spacing: 10) {
                // Tapping the route itself edits Home and Work.
                Button { showPlaces = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(lcDisplayName(origin.name))
                        .font(style.f(15, .semibold)).foregroundColor(style.tokens.muted).lineLimit(1)
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold)).foregroundColor(style.tokens.muted)
                        Text(lcDisplayName(destination.name))
                            .font(style.f(26, .bold)).foregroundColor(style.tokens.ink)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit home and work stations")
                Spacer(minLength: 0)
                switch end {
                case .endThisTripOnly(let backToDetour):
                    // Change 158: ends the route picked for this trip only; the commute (or detour) comes back.
                    iconButton("xmark", label: words?.endLabel() ?? ThisTripOverride.endLabel(madeOnDetour: backToDetour), style) { commute.clearPinned() }
                case .endDetour:
                    iconButton("xmark", label: words?.endLabel() ?? "End this one-off trip", style) { commute.clearDetour() }
                case .flip(let to):
                    iconButton("arrow.up.arrow.down", label: words?.endLabel() ?? (to == .toHome ? "Switch to going home" : "Switch to going to work"), style) {
                        commute.flip(location: location.directionFix(now: AppAmbient.now()))
                    }
                }
                // One job, one tap: edit Home and Work. ("Go somewhere
                // else" is the button under the board; stations near
                // you are the Stations tab.)
                Button { showPlaces = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 17, weight: .bold)).foregroundColor(style.tokens.ink)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(style.tokens.surface))
                }
                .accessibilityLabel("Edit home and work stations")
            }
        }
    }

    private func iconButton(_ symbol: String, label: String, _ style: LCStyle, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold)).foregroundColor(style.tokens.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(style.tokens.surface))
        }
        .accessibilityLabel(label)
    }

    private func elsewhereButton(_ style: LCStyle) -> some View {
        Button { picking = .detour } label: {
            HStack(spacing: 8) {
                Image(systemName: "mappin.and.ellipse")
                Text(ElsewherePrompt.text(now: CommuteStore.resolvingNow()))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
            }
            .font(style.f(15, .semibold)).foregroundColor(style.tokens.ink)
            .padding(.horizontal, 14).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 14).fill(style.tokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
        }
        // Each picker hangs off the control that opens it.
        .sheet(item: $picking) { _ in
            StationSearchView { station in
                Task { await setDetour(to: station) }
            }
        }
    }

    /// R303: a one-off trip starts where the rider is (the station nearest a usable fix), else from the commute's origin.
    private func setDetour(to station: Station) async {
        await startDetour(commute: commute, location: location, to: station)
    }

    // MARK: First run

    private func setup(_ style: LCStyle) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up your commute")
                .font(style.f(28, .bold)).foregroundColor(style.tokens.ink)
            Text("Pick the station you leave from in the morning and the one you get off at for work. The app works out which way you're going from where you are and the time of day.")
                .font(style.f(15)).foregroundColor(style.tokens.muted)
            PlacesEditor(style: style)
        }
        .padding(.top, 24)
    }
}

/// Lays children out left to right, wrapping to a new line when the row
/// is full.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    // W3: sizing and placing share one rule (FlowLayoutMath), so a row sized as one line is never drawn as two.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return FlowLayoutMath.arrange(sizes: sizes, spacing: spacing, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let arranged = FlowLayoutMath.arrange(sizes: sizes, spacing: spacing, width: bounds.width)
        for (view, (origin, size)) in zip(subviews, zip(arranged.origins, sizes)) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
        }
    }
}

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

// MARK: - Change 237: the Commute tab on the new layers (Labs `newCommute`)

/// The Commute tab: with Labs `newCommute` on (the default outside Classic), the new screen (CommuterFeatures'
/// `CommuteTabStore`, drawn by the Chassis in the live Look, `LiveLook.shared`, Change 295); otherwise the original `CommuteView`, unchanged.
struct CommuteTab: View {
    var body: some View {
        if AppAmbient.labs.isOn(.newCommute) {
            NewCommuteTab()
        } else {
            CommuteView()
        }
    }
}

/// The new Commute tab's wiring: the store reads this app's saved commute (`CommuteStore.commuteSaved`, read only), its
/// direction and walk fixes, the Transit-mode toggles, the lock and the fares setting; the controls it doesn't own open
/// this app's own screens (Choose journey, Home and Work, the detour picker) and the flip and end write through the
/// legacy store as before. Track starts the new trip (`TripBridge`), or with Labs `newTrip` off opens the legacy tracker.
struct NewCommuteTab: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tripRoot) private var tripRoot
    @State private var store: CommuteTabStore?
    @State private var chooserTrip: Trip?
    @State private var tracker: LegacyTrackTarget?
    // FLOW-3: the themed pre-board preview the new trip opens for "Track" (the legacy `tracker` is now the `newTrip`-off path only).
    @State private var previewTarget: TripPreviewTarget?
    @State private var pickingDetour = false
    @State private var showPlaces = false

    /// R303: a one-off trip starts where the rider is (the station nearest a usable fix), else from the commute's origin.
    private func setDetour(to station: Station) async {
        await startDetour(commute: commute, location: location, to: station)
    }

    /// Q1: the Planner tab was tapped: open Choose journey for the current trip, once.
    private func openPlannerIfAsked() {
        guard commute.plannerPending else { return }
        commute.plannerPending = false
        if let context = commute.context(location: location.directionFix(now: AppAmbient.now())) { chooserTrip = Trip(context) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let store {
                    NewCommuteScreen(store: store, isActive: scenePhase == .active)
                } else {
                    ProgressView()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: commute.plannerPending) { _ in openPlannerIfAsked() }
            .onAppear { openPlannerIfAsked() }
            .navigationDestination(isPresented: Binding(get: { chooserTrip != nil }, set: { if !$0 { chooserTrip = nil } })) {
                if let trip = chooserTrip { JourneyChooserView(trip: trip) { chooserTrip = nil } }
            }
            .navigationDestination(isPresented: Binding(get: { tracker != nil }, set: { if !$0 { tracker = nil } })) {
                if let t = tracker { LineTimelineView(station: t.station, departure: t.departure) }
            }
            // FLOW-3: "Track" with the new trip on opens the themed pre-board preview in the chosen Look (pushed, as the
            // legacy tracker was). "I'm on this" hands over to the trip session; Back leaves, having started nothing.
            .navigationDestination(isPresented: Binding(get: { previewTarget != nil }, set: { if !$0 { previewTarget = nil } })) {
                if let t = previewTarget {
                    TripPreviewScreen(target: t, send: { tripRoot?.send($0) },
                                      onImOnThis: { startImOnThis($0) },
                                      onBack: { previewTarget = nil })
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
            .navigationDestination(isPresented: $showPlaces) { PlacesScreen() }
            .sheet(isPresented: $pickingDetour) {
                StationSearchView { station in
                    Task { await setDetour(to: station) }
                }
            }
        }
        .liveLook(AppAmbient.liveLook)
        .task { makeStore() }
        // Saved state changed (Settings, a flip, a pin, a detour): evaluate again, after the change has landed.
        .onReceive(commute.objectWillChange) { _ in Task { @MainActor in store?.inputsChanged() } }
        // K82A: boarding or ending a ride re-evaluates the tab at once (no wrong "Too tight" / stale verdict until the next poll).
        .onChange(of: tripRoot?.isRiding) { _, _ in store?.inputsChanged() }
        // The Board tab shows the stop the Commute tab boards at, when it isn't the trip's origin (Change 96).
        .onChange(of: store?.screen.needs.board?.id) { _, _ in followBoardingStop() }
    }

    /// FLOW-3: "I'm on this" on the themed preview. Hands the row to the trip session (same facts the legacy preview's
    /// "I'm on this" did, plus the whole route and journey context, Change 166/168), then leaves the preview: the
    /// started trip takes over in the overlay. Locked or nothing-to-start: the preview stays (the bridge is a no-op).
    private func startImOnThis(_ t: TripPreviewTarget) {
        guard let bridge = tripRoot?.bridge else { previewTarget = nil; return }
        let outcome = bridge.imOnThis(station: t.station, departure: t.departure, lineID: t.lineID, alight: t.alight,
                                      route: t.route, context: t.context)
        if outcome.closesLegacyScreen { previewTarget = nil }
    }

    private func followBoardingStop() {
        guard let screen = store?.screen, let context = screen.context else { return }
        let trip = Trip(context)
        let stop = screen.needs.board
        commute.setBoardingStop(stop?.id == trip.origin.id ? nil : stop, for: trip)
    }

    private func makeStore() {
        guard store == nil else { return }
        let commute = commute, location = location, settings = settings, root = tripRoot
        let inputs = CommuteStoreInputs(
            saved: { commute.commuteSaved },
            directionFix: {
                location.directionFix(now: AppAmbient.now()).map { CommuteFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, at: $0.timestamp) }
            },
            walkFix: {
                // A fresh fix every cycle: the rider is moving, so the walk and "at the stop" must keep up (as the legacy tab).
                location.requestIfNeeded()
                return location.trustedFix(now: AppAmbient.now())
            },
            modes: { settings.enabledModesQueryParam },
            isLocked: { settings.isLocked || root?.environmentLock.isLocked == true },
            showFares: { settings.showFares },
            lineID: { d in LineColors.tflLineID(for: d.line) ?? (d.mode.lowercased() == "bus" ? d.line.lowercased() : nil) },
            isRiding: { root?.isRiding == true },
            tripAutoStart: { TripAutostart.read(AppAmbient.standard) },
            includeWalk: { WalkTimeSetting.read(AppAmbient.standard) })
        // D8: the last good plan and board are kept across a launch (a QA run keeps its own file, as the trip does: R282).
        let made = CommuteTabStore(provider: AppAmbient.provider, inputs: inputs, bridge: { root?.bridge },
                                   now: { AppAmbient.clock.now() }, deadlines: AppAmbient.deadlines, planMemory: AppAmbient.commutePlanMemory)
        made.onFlip = { commute.flip(location: location.directionFix(now: AppAmbient.now())) }
        made.onEndTrip = { action in
            switch action {
            case .endThisTripOnly: commute.clearPinned()
            case .endDetour: commute.clearDetour()
            case .flip: commute.flip(location: location.directionFix(now: AppAmbient.now()))
            }
        }
        made.onChooseJourney = { context in chooserTrip = Trip(context) }
        made.onEditPlaces = { showPlaces = true }
        made.onGoElsewhere = { pickingDetour = true }
        made.onTrackUnavailable = { station, departure in tracker = LegacyTrackTarget(station: station, departure: departure) }
        made.onOpenRow = { target in previewTarget = target }
        store = made
    }
}

/// R303: the one-off ("Going somewhere else today?") was planned from the commute's origin (Charlton) even with the rider
/// standing at Aldgate. The origin is the station nearest the rider's usable fix; with no fix, or no station within
/// `DetourOrigin.maxMetres`, or the lookup failing, the commute's own origin as before.
@MainActor
func startDetour(commute: CommuteStore, location: RiderLocation, to station: Station) async {
    let fix = location.directionFix(now: AppAmbient.now())
    var from = commute.trip(location: fix)?.origin ?? commute.home
    if let fix,
       let near = try? await AppAmbient.broker.fetchNearbyStations(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                                      radius: Int(DetourOrigin.maxMetres)),
       let here = DetourOrigin.nearest(to: fix, among: near) {
        from = here
    }
    if let from { commute.setDetour(origin: from, destination: station) }
}
