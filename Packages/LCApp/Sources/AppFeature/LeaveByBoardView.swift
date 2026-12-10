import Domain
import Application
import Presentation
import LookFeature
import CoreLocation
import MapKit
import SwiftUI

// The leave-by board (mockup "2 - Leave-by board"), build 10.
//
// One component, two hosts: the Commute tab (a trip: only the trains that
// get you there, plus arrival time) and StationBoardView (any station:
// every departure). Both answer the same question first - "when do I have
// to walk out of the door" - in the hero slab, then list the board with a
// FROM HERE column instead of a bare status.

@MainActor
final class LeaveByModel: ObservableObject {
    @Published private(set) var station: Station?
    @Published private(set) var destination: Station?
    /// Where the Journey Planner says to board, when that is not the
    /// station itself (Woolwich Arsenal's planner answer for the City is
    /// the Elizabeth line from Woolwich, 300 m away). The board and the
    /// walk then follow the boarding station.
    @Published private(set) var boarding: Station?
    @Published private(set) var departures: [Departure] = []
    @Published private(set) var plan: TripPlan = .empty
    @Published private(set) var disruptions: [Disruption] = []
    /// R208: what the broker could not fetch for this board ("DLR times unavailable"), nil when nothing is missing.
    @Published private(set) var unavailableNotice: String?
    @Published private(set) var walk: WalkEstimate?
    @Published private(set) var walkPath: [Coordinate] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var lastRefreshFailed = false
    @Published var showAll = false
    /// False until the trip's plan has been asked for once: before
    /// that, "no trains for your trip" would be a guess.
    @Published private(set) var planLoaded = false
    /// On a change station's board while you are still on your way
    /// there: trains leaving before this moment are ones you cannot be
    /// on.
    @Published var earliest: Date?

    private var walkKey: (stationId: String, at: LocationFix, when: Date)?
    /// The last real estimate of each train on the board, so "Delayed" can say what it last expected (R22).
    private var expectedMemory = ExpectedMemory()
    /// When the last good plan came in; nil before the first.
    private(set) var planFetchedAt: Date?
    /// Set when the newest plan request failed (R26, Change 187): the hero says it can't plan the trip instead of
    /// "nothing to catch". Cleared by the next good plan or a new trip.
    @Published private(set) var planFailedAt: Date?
    /// Bumped on every new trip (`configure`): a plan request answers only the trip it was asked for (R26 review).
    private var planGeneration = 0
    #if DEBUG
    /// `-qaPlanFail N`: the first N plan requests fail, to see the R26 hero and its recovery on the phone.
    private var qaPlanFailuresLeft = AppAmbient.launch.int(.qaPlanFail) ?? 0
    #endif
    /// Set for a later stage of a multi-leg trip: the plan is the rest
    /// of an already-chosen route, so nothing is fetched or re-planned.
    private var presetKey: String?

    func configure(station: Station, destination: Station?, preset: JourneyRoute? = nil) {
        // Same stations, but coordinates have since been filled in: take
        // them, so the walk time can be worked out.
        if preset == nil, presetKey == nil, station.id == self.station?.id, destination?.id == self.destination?.id,
           self.station?.coordinate == nil, station.coordinate != nil {
            self.station = station
            self.destination = destination
            walkKey = nil
            return
        }
        if let preset {
            let key = "\(station.id)|\(preset.id)|\(preset.legs.count)"
            if key == presetKey { plan = TripPlan(routes: [preset]); return }
            presetKey = key
        } else {
            guard presetKey != nil || station.id != self.station?.id || destination?.id != self.destination?.id else { return }
            presetKey = nil
        }
        planGeneration += 1
        self.station = station
        self.destination = destination
        departures = []
        expectedMemory = ExpectedMemory()
        boarding = nil
        plan = .empty
        disruptions = []
        unavailableNotice = nil
        walk = nil
        walkPath = []
        walkKey = nil
        planFetchedAt = nil
        planFailedAt = nil
        errorMessage = nil
        lastUpdated = nil
        showAll = false
        isLoading = true
        planLoaded = preset != nil || destination == nil
        if let preset { plan = TripPlan(routes: [preset]) }
    }

    func refresh(modes: String?) async {
        guard let station else { return }
        let destination = self.destination
        do {
            // A stop the planner sent us to (the SL11 stop for Charlton ->
            // Liverpool Street) is shown whole: its mode was the planner's
            // choice, so the Transit-mode toggles must not empty it.
            let report = try await AppAmbient.broker.fetchArrivalsReport(for: (boarding ?? station).id, modes: boarding == nil ? modes : nil)
            let arrivals = report.departures
            guard station.id == self.station?.id else { return }
            unavailableNotice = report.unavailableNotice
            departures = LeaveBy.ordered(arrivals)  // R267 (Change 213): by instant, not by the mixed Z / +01:00 string
            expectedMemory.note(arrivals, now: AppAmbient.now())
            errorMessage = nil
            lastUpdated = AppAmbient.now()
            lastRefreshFailed = false
            #if DEBUG
            print("[LC-VERIFY] leaveby arrivals OK station=\(station.id) boarding=\(boarding?.id ?? "-") count=\(arrivals.count)")
            #endif
        } catch {
            guard station.id == self.station?.id else { return }
            if departures.isEmpty {
                errorMessage = (error as? BrokerError)?.errorDescription ?? error.localizedDescription
            } else {
                lastRefreshFailed = true
            }
        }
        isLoading = false
        await resolveTermini()

        if let fetched = try? await AppAmbient.broker.fetchDisruptions(for: station.id),
           station.id == self.station?.id {
            disruptions = fetched
        }

        // The plan (which line, which direction, how long) changes far
        // more slowly than the board - refetch every two minutes.
        defer { if station.id == self.station?.id { planLoaded = true } }
        if presetKey == nil, let destination, planFetchedAt.map({ AppAmbient.now().timeIntervalSince($0) > 120 }) ?? true {
            // R26 (Change 187): a failed request was dropped by `try?`, so the empty plan read as "nothing to catch".
            // Keep the last good plan and say the planner failed; the next refresh tries again.
            // The failure is stamped with the request's START time, so a request that began before a later success and
            // failed after it never marks the planner as failing (overlapping pull-to-refresh, review).
            let asked = AppAmbient.now(), generation = planGeneration
            let routes: [JourneyRoute]?
            do {
                #if DEBUG
                if qaPlanFailuresLeft > 0 { qaPlanFailuresLeft -= 1; throw URLError(.timedOut) }
                #endif
                routes = try await AppAmbient.broker.fetchJourneyRoutes(from: station.id, to: destination.id)
            } catch {
                routes = nil
                // A cancelled refresh (the screen went away, the trip changed) is not a planner failure.
                if !(error is CancellationError), !Task.isCancelled, generation == planGeneration,
                   station.id == self.station?.id, destination.id == self.destination?.id { planFailedAt = asked }
            }
            if let routes, generation == planGeneration, station.id == self.station?.id, destination.id == self.destination?.id {
                plan = TripPlan(routes: routes)
                planFetchedAt = AppAmbient.now()
                planFailedAt = nil
                planLoaded = true
                // Nothing on this station's board serves the trip, and
                // the planner names another stop to board at: follow it. R193 review: never away from a board that
                // lists the leg's line or a leg that starts here (no rail row matches on this refresh: no calls yet).
                if boarding == nil,
                   let leg = routes.first?.legs.first(where: { !$0.isWalking }),
                   LeaveBy.followsPlannerBoardingStop(departures: departures, plan: plan, leg: leg, station: station) {
                    var target: Station?
                    if let id = leg.fromId, !id.isEmpty, id != station.id {
                        target = Station(id: id, name: leg.from ?? station.name, lat: leg.fromLat, lon: leg.fromLon)
                    } else if let name = leg.from, TripPlan.placeKey(name) != TripPlan.placeKey(station.name) {
                        // Older broker: no stop id on the leg, so find the
                        // boarding stop by its name.
                        let found = (try? await AppAmbient.broker.searchStations(query: lcDisplayName(name))) ?? []
                        let key = TripPlan.placeKey(name)
                        if let match = found.first(where: { TripPlan.placeKey($0.name) == key && $0.id != station.id })
                            ?? found.first(where: { StationSearchCleanup.isBoardStation($0) && $0.id != station.id }) {
                            let start = leg.coordinates.first
                            target = Station(id: match.id, name: match.name, modes: match.modes,
                                             lat: match.lat ?? start?.latitude, lon: match.lon ?? start?.longitude)
                        }
                    }
                    if let target, station.id == self.station?.id {
                        boarding = target
                        walkKey = nil
                        if let moved = try? await AppAmbient.broker.fetchArrivals(for: target.id, modes: nil) {
                            departures = LeaveBy.ordered(moved)  // R267 (Change 213)
                        }
                    }
                }
            }
        }
        startRailCalls()
    }

    /// R193 (Change 194): where National Rail trains in the plan's minutes call after this station, so a loop train
    /// labelled with a London terminus is told from a London-bound one (a terminus can't). Fetched OFF the refresh (it
    /// never holds the board), at most 4 at a time, each train once in flight, 5 s timeout; a failure is not asked again
    /// for 60 s; an answer is refreshed after 3 min while its train is in a planned window; entries are dropped 30 min
    /// after they were fetched. The broker answers from the departure board of the station named in `upcoming`; a failed
    /// answer, or one without this station, leaves the calls unknown and the matcher then judges by the way the train
    /// runs, or refuses (review 1, S3-S5).
    private var railCallsInFlight: Set<String> = []
    private var railCallsFailedAt: [String: Date] = [:]
    private var railCallsFetchedAt: [String: Date] = [:]

    private func startRailCalls() {
        guard destination != nil, let station = boarding ?? station else { return }
        let now = AppAmbient.now()
        for (rid, at) in railCallsFetchedAt where now.timeIntervalSince(at) > 30 * 60 {
            railCallsFetchedAt[rid] = nil
            TripPlan.railCallsByRID[rid] = nil
        }
        let planned = plan.routes.compactMap(\.plannedBoarding)
        guard !planned.isEmpty else { return }
        // Review 2 (M): also the plan line's trains in the next hour, so a train after a planned one that has gone (or was
        // missed) can be matched by where it calls. Rows in the planned minutes first, then by time.
        let lines = Set(plan.services.map(\.lineKey))
        let wanted = departures.compactMap { d -> (rid: String, inWindow: Bool, at: Date)? in
            guard TripPlan.isNationalRail(d), lines.contains(TripPlan.lineKey(d.line)), let rid = d.serviceId, !rid.isEmpty,
                  !railCallsInFlight.contains(rid),
                  railCallsFailedAt[rid].map({ now.timeIntervalSince($0) > 60 }) ?? true,
                  railCallsFetchedAt[rid].map({ now.timeIntervalSince($0) > 180 }) ?? true,
                  let t = TripPlan.boardTime(d), t > now.addingTimeInterval(-120) else { return nil }
            let inWindow = planned.contains { abs(t.timeIntervalSince($0)) <= TripPlan.railMatchWindow }
            guard inWindow || t <= now.addingTimeInterval(3600) else { return nil }
            return (rid, inWindow, t)
        }
        .sorted { ($0.inWindow ? 0 : 1, $0.at) < ($1.inWindow ? 0 : 1, $1.at) }
        var seen = Set<String>()
        let order = wanted.map(\.rid).filter { seen.insert($0).inserted }
        for rid in order.prefix(max(0, 4 - railCallsInFlight.count)) {
            railCallsInFlight.insert(rid)
            Task { [weak self] in
                let calls = await AppAmbient.broker.fetchRailCalls(serviceId: rid, upcoming: [lcDisplayName(station.name)], timeout: 5)
                guard let self else { return }
                self.railCallsInFlight.remove(rid)
                guard station.id == (self.boarding ?? self.station)?.id else { return }
                if let calls, let after = TripPlan.callsAfter(calls, boarding: station.name, crs: TripPlan.crs(station.id)) {
                    TripPlan.railCallsByRID[rid] = after
                    self.railCallsFetchedAt[rid] = AppAmbient.now()
                    self.railCallsFailedAt[rid] = nil
                    self.objectWillChange.send()
                } else {
                    self.railCallsFailedAt[rid] = AppAmbient.now()
                }
            }
        }
    }

    /// National Rail departures say where they terminate but not which
    /// way they run. Look each terminus up once, so a train heading away
    /// from the trip is never offered.
    private func resolveTermini() async {
        guard destination != nil else { return }
        let names = Set(departures.filter { $0.direction.isEmpty }.map(\.destination))
        var changed = false
        for name in names.prefix(8) {
            let key = TripPlan.placeKey(name)
            guard TripPlan.terminusCoordinates[key] == nil else { continue }
            let found = (try? await AppAmbient.broker.searchStations(query: lcDisplayName(name))) ?? []
            // "Rainham (Kent)" must not resolve to Rainham in Essex.
            let display = lcDisplayName(name)
            if let match = found.first(where: { lcDisplayName($0.name).caseInsensitiveCompare(display) == .orderedSame && $0.coordinate != nil })
                ?? found.first(where: { TripPlan.placeKey($0.name) == key && $0.coordinate != nil }),
               let coordinate = match.coordinate {
                TripPlan.terminusCoordinates[key] = coordinate
                changed = true
            }
        }
        if changed { objectWillChange.send() }
    }

    func updateWalk(from location: LocationFix?) async {
        guard let station = boarding ?? station, let target = station.coordinate, let location else {
            walk = nil
            walkPath = []
            return
        }
        // Near the stop (Change 94, F1): the straight line is the walk, and
        // it is redone on every fix. A cached Apple Maps walk to the
        // station's entrance said "2 min" while JB stood on the platform.
        let straight = RoutePath.metres(location.coordinate, target)
        if straight <= 250 {
            walkKey = nil
            // 50 m of hysteresis, so standing on the edge doesn't flip
            // the hero between BOARD NOW and Too tight (review).
            let slack = walk?.atStop == true ? 50.0 : 0
            walk = WalkEstimate(seconds: Int(straight * 1.3 / 80 * 60), metres: Int(straight), routed: false,
                                // Change 202 (R285): only a fix under 30 s old says "At the stop" (BOARD NOW).
                                atStop: LeaveByFix.mayPlaceAtStop(location, now: AppAmbient.now())
                                    && WalkEstimate.isAtStop(distance: straight - slack, accuracy: location.horizontalAccuracy))
            walkPath = [location.coordinate, target]
            return
        }
        if let key = walkKey, key.stationId == station.id,
           RoutePath.metres(key.at.coordinate, location.coordinate) < 75, AppAmbient.now().timeIntervalSince(key.when) < 300 {
            return
        }
        let requested = station.id
        walkKey = (station.id, location, AppAmbient.now())
        if let route = await AppAmbient.walkRouting.route(from: location.coordinate, to: target) {
            // Superseded by a nearer fix (at the stop) while Maps answered.
            guard requested == (boarding ?? self.station)?.id, walkKey?.at == location else { return }
            walk = WalkEstimate(seconds: Int(route.seconds), metres: Int(route.metres), routed: true)
            walkPath = route.path
        } else {
            guard requested == (boarding ?? self.station)?.id, walkKey?.at == location else { return }
            // Straight line x 1.3 at 80 m/min - the same pace the
            // Nearby pills use.
            let metres = RoutePath.metres(location.coordinate, target) * 1.3
            walk = WalkEstimate(seconds: Int(metres / 80 * 60), metres: Int(metres), routed: false)
            walkPath = [location.coordinate, target]
        }
    }

    // MARK: Rows (the maths is CommuterCore's LeaveBy)

    typealias Row = LeaveBy.Row

    /// True when a trip is set but no departure could be tied to it, so
    /// the board is showing everything instead.
    private(set) var unmatchedFallback = false

    func rows(now: Date) -> [Row] {
        let result = LeaveBy.rows(departures: departures, plan: plan, hasDestination: destination != nil,
                                  walk: walk, earliest: earliest, showAll: showAll, now: now, memory: expectedMemory, listedAt: lastUpdated)
        unmatchedFallback = result.unmatchedFallback
        return result.rows
    }

    /// The train to aim for: of those you can still catch, the one that
    /// gets you there first - not simply the next to leave.
    func best(in rows: [Row], requireRoute: Bool) -> Row? {
        LeaveBy.best(in: rows, requireRoute: requireRoute, hasDestination: destination != nil, plan: plan)
    }

    /// The hero's row (R88, Change 150): for a trip, only a departure tied to the plan, even when nothing on the board
    /// matches and every departure is listed below.
    func hero(in rows: [Row]) -> Row? {
        LeaveBy.heroRow(in: rows, hasDestination: destination != nil, plan: plan)
    }
}

// MARK: - The board

struct LeaveByBoard: View {
    @ObservedObject var model: LeaveByModel
    let style: LCStyle
    /// nil on a plain station board.
    let trip: Trip?
    let userLocation: LocationFix?
    /// Change 202 (R285): "location off / approximate / unavailable" when the fix may not place the rider.
    let locationNote: String?
    /// Change 163 (R108): the route the Commute tab follows for this trip (the one-off's, else the commute's), for
    /// where the rider gets off. nil on a station board, or with no chosen route.
    var chosenRoute: CommuteRoute? = nil
    /// R39 (Change 196): TfL's line status for the plan's lines, keyed by those lines.
    @State private var lineStatus: (key: String, answer: LineStatusAnswer)?
    /// Cycle 1 PR-C: Labs `newTrip` hands "Track" to the new trip session (nil, or unavailable: today's tracker).
    @Environment(\.tripBridge) private var tripBridge
    @Environment(\.tripRoot) private var tripRoot

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let rows = model.rows(now: context.date)
            let hero = model.hero(in: rows)
            VStack(alignment: .leading, spacing: 12) {
                // Wiring PR (Change 120): a trip started here, not yet on board (no pill yet): one line back to it.
                // Never with Labs `newTrip` off or no trip running (no view at all, so no spacing either).
                if tripRoot?.showsInProgressRow == true { TripInProgressRow() }
                if tripRoot?.isRiding != true, let station = model.boarding ?? model.station, let target = station.coordinate, let walk = model.walk, walk.isWalkable {
                    walkStrip(station: station, target: target, walk: walk)
                }
                heroCard(hero, rows: rows, now: context.date)
                if let note = routeNote {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").font(.system(size: 13)).foregroundColor(style.tokens.accent)
                        Text(note).font(style.f(13)).foregroundColor(style.tokens.muted)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                }
                // R208: a hub part that could not be fetched is said, never a board that looks complete.
                if let notice = model.unavailableNotice {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundColor(style.warn)
                        Text(notice).font(style.f(13, .semibold)).foregroundColor(style.warn)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice)
                }
                if let disruption = model.disruptions.first {
                    disruptionBanner(disruption)
                }
                // R39 (Change 196): a planned ride on a line TfL doesn't report as a good service (the 380 on diversion)
                // is said with TfL's reason; a status that couldn't be checked is said. Never a clean plan.
                ForEach(Array(planCautions.enumerated()), id: \.offset) { _, caution in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundColor(style.warn)
                        Text(caution.text()).font(style.f(13, .semibold)).foregroundColor(style.warn)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(caution.text(.spoken))
                }
                table(rows, heroId: hero?.id, now: context.date)
                    // On the table (always drawn), so the check runs even while there is no caution to show.
                    .task(id: planLineKey) {
                        let ids = planLineIDs
                        let answer = await AppAmbient.broker.fetchLineStatus(ids)
                        guard !Task.isCancelled else { return }
                        lineStatus = (ids.joined(separator: ","), answer)
                    }
                footer
            }
        }
    }

    /// R39 (Change 196): every ride in the plan's routes, once each.
    private var planLineIDs: [String] { LegCaution.lineIDs(model.plan.routes.flatMap(\.legs)) }
    private var planLineKey: String { planLineIDs.joined(separator: ",") }
    private var planCautions: [LegCaution] {
        guard let held = lineStatus, held.key == planLineKey else { return [] }
        return LegCaution.cautions(for: model.plan.routes.flatMap(\.legs), answer: held.answer)
    }

    /// Change 163 (R108, R124): what this board knows of where the rider of `row` gets off, most trusted first: the
    /// one-off trip's legs, else the commute's; the row's planned journey; the trip's own destination. CommuterCore
    /// (`AlightResolver`) keeps only a leg that boards here and a stop the run calls at, and nothing when they disagree.
    /// Empty on a station board (no trip).
    private func alightHints(_ row: LeaveByModel.Row) -> [AlightCandidate] {
        guard let trip else { return [] }
        var out: [AlightCandidate] = []
        let source: AlightSource = trip.isThisTripOnly ? .oneOffTrip : .commuteLeg
        for leg in chosenRoute?.legs ?? [] {
            guard let to = leg.to else { continue }
            out.append(AlightCandidate(source: source, line: leg.line.isEmpty ? nil : leg.line, from: leg.from, to: to))
        }
        if let route = row.route { out += AlightCandidate.legs(of: route) }
        out.append(AlightCandidate(source: .plannedJourney, line: nil, from: nil, to: trip.destination))
        return out
    }

    /// Says so when the board is not simply "trains for your trip from
    /// your station".
    private var routeNote: String? {
        guard let trip else { return nil }
        if let boarding = model.boarding {
            return "TfL's fastest route boards at \(lcDisplayName(boarding.name)), not \(lcDisplayName(trip.origin.name)). Showing that board."
        }
        if model.unmatchedFallback, let leg = model.plan.routes.first?.legs.first(where: { !$0.isWalking }) {
            let from = leg.from.map { " from \(lcDisplayName($0))" } ?? ""
            return "TfL's fastest route is the \(leg.label)\(from). Nothing on this board matches it, so every departure is shown."
        }
        return nil
    }

    // MARK: Column widths - measured from the chosen font and text size,
    // so a wide face or a large size never runs the time into the name.

    private func width(_ text: String, _ size: CGFloat, _ weight: Font.Weight) -> CGFloat {
        let rendered = UIFontMetrics(forTextStyle: .body).scaledValue(for: size * style.scale)
        return (text as NSString).size(withAttributes: [.font: style.font.uiFont(size: rendered, weight: weight)]).width.rounded(.up)
    }
    /// Phase 2.1: the mode glyph leads each row in its own column, so the
    /// header and rows stay aligned (both use this one width).
    private var glyphWidth: CGFloat { 32 }
    private var timeWidth: CGFloat { max(width("00:00", 17, .bold), width("TIME", 12, .bold) + 4) + 6 }
    private var platWidth: CGFloat {
        max((["PLAT", "STOP", "PL/ST"].map { width($0, 12, .bold) }.max() ?? 0) + 4, width("12", 16, .semibold) + 14) + 2
    }
    private var reachWidth: CGFloat {
        if model.earliest != nil { return max(width("Before", 12, .semibold), width("you arrive", 12, .semibold), width("DEPARTS", 12, .bold) + 6) + 4 }
        if model.walk?.isWalkable == true { return max(width("Leave 00:00", 13, .bold), width("FROM HERE", 12, .bold) + 8) + 2 }
        return max(width("00 min", 14, .bold), width("DEPARTS", 12, .bold) + 6) + 2
    }

    // MARK: Walk strip

    private func walkStrip(station: Station, target: Coordinate, walk: WalkEstimate) -> some View {
        var points = model.walkPath
        points.append(target)
        if let userLocation { points.append(userLocation.coordinate) }
        return VStack(alignment: .leading, spacing: 0) {
        Map(position: .constant(.region(MapFit.region(for: points, padding: 1.7))), interactionModes: []) {
            UserAnnotation()
            if model.walkPath.count > 1 {
                MapPolyline(coordinates: model.walkPath.map(\.cl))
                    .stroke(Color(hex: "#0A6CFF"), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 9]))
            }
            Annotation("", coordinate: target.cl) {
                ZStack {
                    Circle().fill(Color(hex: "#14171C")).frame(width: 24, height: 24)
                    Circle().stroke(.white, lineWidth: 3).frame(width: 24, height: 24)
                    // Destination pin on the mini walk-route map, not a
                    // ModeCluster site — too small a dot to hold more than
                    // one colour; TransitPalette for consistency with
                    // everywhere else, kept as a single dot deliberately.
                    Circle().fill(Color(hex: TransitPalette.modeHex(station.modes?.first))).frame(width: 8, height: 8)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, style.isDark ? .dark : .light)
        .frame(height: 150)
        // Change 12 (2026-10-10): the walk figure and the Directions button
        // sit in a row under the map, not on it - the button used to cover
        // the station and the end of the walking route.
        HStack(spacing: 8) {
            Image(systemName: "figure.walk").font(.system(size: 14, weight: .semibold)).foregroundColor(style.tokens.ink)
            Text(walk.atStop ? "At the stop · \(walk.distanceLabel)" : "\(walk.minutes) min walk · \(walk.distanceLabel)")
                .font(style.f(14, .bold)).foregroundColor(style.tokens.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Button {
                AppAmbient.openWalkingDirections(target, lcDisplayName(station.name))
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .bold))
                    Text("Directions").font(style.f(14, .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#0A55CC")))
            }
            .accessibilityLabel("Walking directions to \(lcDisplayName(station.name)) in Maps")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(style.tokens.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.divider, lineWidth: 1))
    }

    // MARK: Hero

    @ViewBuilder
    private func heroCard(_ hero: LeaveByModel.Row?, rows: [LeaveByModel.Row], now: Date) -> some View {
        Group {
            if tripRoot?.isRiding == true {
                // K82A: on the vehicle there is no stop to reach: "Too tight" for the 486 the rider is riding would be a wrong answer.
                VStack(alignment: .leading, spacing: 6) {
                    heroLabel("ON BOARD")
                    Text("You're on your trip. Tap the On board pill at the top to open it.")
                        .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else if let hero, let expected = hero.expected {
                let platform = PlatformFormatting.cleanPlatform(hero.departure.platform)
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        switch hero.reach {
                        case .leave(let leaveBy):
                            heroLabel("LEAVE BY")
                            heroBig(DepartureFormatting.clockTime(from: leaveBy))
                        case .leaveNow:
                            heroLabel("LEAVE")
                            heroBig("NOW")
                        case .boardNow:
                            heroLabel("BOARD")
                            heroBig("NOW")
                        case .tooTight, .beforeArrival, .unknown, .wait:
                            heroLabel(model.earliest == nil ? nextLabel(hero.departure) : "YOUR CONNECTION")
                            // Late with no estimate: say so, not the timetable time it has missed (R22).
                            heroBig(hero.timing.isDelayedWithoutEstimate ? "DELAYED" : DepartureFormatting.clockTime(from: expected))
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        // K2 (Change 249): the official sign is said once, in full, on the detail line; never "· EB" as well.
                        let heroText = hero.departure.heroText(clock: DepartureFormatting.clockTime(from: expected), platform: platform)
                        Text(heroText.title)
                            .font(style.f(16, .bold)).foregroundColor(style.heroInk)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2).minimumScaleFactor(0.75)
                        Text(heroText.detail)
                            .font(style.f(14)).foregroundColor(style.heroMuted)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2).minimumScaleFactor(0.85)
                            .accessibilityLabel(heroText.spokenDetail)
                        Text(spareText(hero, expected: expected, now: now))
                            .font(style.f(14, .semibold)).foregroundColor(style.heroMuted)
                        if let trip, let route = hero.route, let arrival = model.plan.arrival(for: hero.departure, route: route) {
                            // Change 158 (JB 09:24): the trip's own places, "Leave Charlton Park Road · Arrive Wyndcliff
                            // Road 09:42"; the time is the followed route's arrival at its end, the trip's destination.
                            // Where this board's departures leave from: a change station on a later stage (review).
                            Text(trip.context?.heroLeave(boarding: model.boarding, board: model.station)
                                 ?? LeaveByHeroWords.leave(from: LeaveByHeroWords.leavePlace(boarding: model.boarding, board: model.station,
                                                                                            tripOrigin: trip.origin)))
                                .font(style.f(13, .semibold)).foregroundColor(style.heroMuted)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2).minimumScaleFactor(0.75)
                            Text(trip.context?.heroArrive(time: arrival.date, approximate: arrival.approximate)
                                 ?? LeaveByHeroWords.arrive(at: trip.destination, time: arrival.date, approximate: arrival.approximate))
                                .font(style.f(13, .semibold)).foregroundColor(style.heroInk)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(2).minimumScaleFactor(0.75)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } else if model.isLoading || (trip != nil && !model.planLoaded) {
                HStack { ProgressView().tint(.white); Text("Loading live departures").font(style.f(15, .semibold)).foregroundColor(style.heroInk); Spacer() }
            } else if let error = model.errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    heroLabel("CAN'T LOAD THE BOARD")
                    Text(error).font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let earliest = model.earliest {
                VStack(alignment: .leading, spacing: 6) {
                    heroLabel("YOUR CONNECTION")
                    Text("You reach \(lcDisplayName(model.station?.name ?? "this station")) about \(DepartureFormatting.clockTime(from: earliest)). Trains for then aren't on the live board yet.")
                        .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Nothing to aim for. R68 (Change 141): this said "No live departures towards Charlton" while the
                // plan's 486 was on the board, Too tight for the walk. Say what is there, or what the plan says next.
                switch LeaveBy.fallback(rows: rows, plan: model.plan, hasDestination: trip != nil, now: now,
                                        planFailedAt: model.planFailedAt, planFetchedAt: model.planFetchedAt) {
                case .onBoard(let row):
                    fallbackOnBoard(row)
                case .planned(let line, let when):
                    VStack(alignment: .leading, spacing: 6) {
                        heroLabel("NEXT ON YOUR PLAN")
                        Text(when.map { "\(line) at \(DepartureFormatting.clockTime(from: $0)), not on the live board yet." }
                             ?? "\(line): not on the live board.")
                            .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                case .unjudged(let line, let when):
                    // Change 299 (review F1): trains on the plan's line are listed, but their sign can't tell which is
                    // the plan's (a tube sign follows the line, not the leg): say so, never "not on the live board".
                    VStack(alignment: .leading, spacing: 6) {
                        heroLabel("NEXT ON YOUR PLAN")
                        Text((when.map { "\(line) at \(DepartureFormatting.clockTime(from: $0))." } ?? "\(line): every planned time has passed.")
                             + " Can't tell from the signs which train goes your way: check the front of the train.")
                            .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                case .cantPlan(let lastPlanAt):
                    // R26 (Change 187): the planner failed, so nothing ties the board to the trip. Say so. The board is
                    // called live only while its own data is live, checked every second like the live pill (the hero's
                    // own clock ticks every 10 s, which could call 20 s old data live: review).
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let copy = LeaveBy.cantPlanCopy(
                            lastPlanAt: lastPlanAt,
                            boardIsLive: LeaveBy.boardIsLive(updated: model.lastUpdated, refreshFailed: model.lastRefreshFailed,
                                                             now: tick.date),
                            clock: DepartureFormatting.clockTime(from:))
                        VStack(alignment: .leading, spacing: 6) {
                            heroLabel(copy.title.uppercased())
                            Text(copy.detail)
                                .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(copy.spoken)
                    }
                case .nothing:
                    VStack(alignment: .leading, spacing: 6) {
                        heroLabel("NOTHING TO CATCH RIGHT NOW")
                        Text(trip.map { "No live departures towards \(lcDisplayName($0.destination.name)) from \(lcDisplayName(model.station?.name ?? $0.origin.name))." } ?? "No live departures from this station.")
                            .font(style.f(15, .semibold)).foregroundColor(style.heroInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
        .background(style.heroBackground)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.isDark ? Color.white.opacity(0.14) : .clear, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// The trip's departure is on the board but can't be aimed for (R68): show it as it is. The state leads the label
    /// and VoiceOver, and the time is muted, so it never reads as the LEAVE BY time (Change 141 review).
    private func fallbackOnBoard(_ row: LeaveByModel.Row) -> some View {
        let copy = LeaveBy.fallbackCopy(row, hasTrip: trip != nil, walkMinutes: model.walk.map(\.minutes))
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                heroLabel(copy.label)
                Text(copy.big).font(style.f(44, .bold)).foregroundColor(copy.actionable ? style.heroTime : style.heroMuted)
                    .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(copy.detail)
                    .font(style.f(16, .bold)).foregroundColor(style.heroInk)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2).minimumScaleFactor(0.75)
                Text(copy.note)
                    .font(style.f(14, .semibold)).foregroundColor(style.heroMuted)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2).minimumScaleFactor(0.85)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.spoken(direction: copy.direction?.argument?.text(.spoken)))
    }

    private func heroLabel(_ text: String) -> some View {
        Text(text).font(style.f(13, .semibold)).kerning(0.6).foregroundColor(style.heroMuted)
    }

    private func heroBig(_ text: String) -> some View {
        Text(text).font(style.f(44, .bold)).foregroundColor(style.heroTime)
            .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
    }

    /// "NEXT BUS" at a bus stop: the hero said "NEXT TRAIN" for the 486.
    private func nextLabel(_ departure: Departure) -> String {
        departure.mode.lowercased() == "bus" ? "NEXT BUS" : "NEXT TRAIN"
    }

    private func spareText(_ row: LeaveByModel.Row, expected: Date, now: Date) -> String {
        if case .delayed(let last) = row.timing {
            return last.map { "last expected \(DepartureFormatting.clockTime(from: $0))" } ?? "no estimate yet"
        }
        switch row.reach {
        case .boardNow:
            // "At the stop" is on the walk strip: "· you're at the stop"
            // here was cut off on the phone (2026-10-13 23:06).
            let mins = Int(expected.timeIntervalSince(now) / 60)
            return mins < 1 ? "Due now" : "in \(mins) min"
        case .wait:
            return "in \(Int(expected.timeIntervalSince(now) / 60)) min"
        case .leave(let leaveBy):
            let spare = max(1, Int(leaveBy.timeIntervalSince(now) / 60))
            return "\(spare) min to spare"
        case .leaveNow:
            return "Go - it's tight"
        case .tooTight, .beforeArrival, .unknown:
            if let earliest = model.earliest {
                let wait = max(0, Int(expected.timeIntervalSince(earliest) / 60))
                return "\(wait) min after you arrive"
            }
            let mins = Int(expected.timeIntervalSince(now) / 60)
            if mins < 1 { return "Due now" }
            if model.walk == nil {
                return locationNote.map { "in \(mins) min · \($0)" } ?? "in \(mins) min"
            }
            return "in \(mins) min"
        }
    }

    // MARK: Disruption

    private func disruptionBanner(_ disruption: Disruption) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(style.bad).font(.system(size: 15))
            VStack(alignment: .leading, spacing: 2) {
                Text(disruption.category).font(style.f(13, .bold)).foregroundColor(style.tokens.ink)
                Text(disruption.description).font(style.f(12.5)).foregroundColor(style.tokens.muted).lineLimit(4)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(style.bad.opacity(0.12))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(style.bad.opacity(0.45), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Table

    private func table(_ rows: [LeaveByModel.Row], heroId: String?, now: Date) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: glyphWidth)
                Text("TIME").frame(width: timeWidth, alignment: .leading)
                // R102: a gap before the STOP/PLAT column, so a large text size never runs them together.
                Text("DESTINATION").lineLimit(1).minimumScaleFactor(0.6).padding(.trailing, 8).frame(maxWidth: .infinity, alignment: .leading)
                // Change 131: "STOP" at a bus or tram stop, never "PLAT".
                let point = rows.map(\.departure).pointColumnHeading
                Text(point.text).accessibilityLabel(point.spoken).frame(width: platWidth, alignment: .leading)
                Text(model.walk?.isWalkable == true && model.walk?.atStop != true ? "FROM HERE" : "DEPARTS").lineLimit(1).frame(width: reachWidth, alignment: .trailing)
            }
            .font(style.f(12, .bold)).kerning(0.6)
            .foregroundColor(style.tokens.muted)
            .padding(.horizontal, 10).frame(height: 36)

            if rows.isEmpty && !model.isLoading {
                Divider().overlay(style.tokens.divider)
                Text(model.errorMessage == nil ? "No departures" : "Board unavailable")
                    .font(style.f(14)).foregroundColor(style.tokens.muted).padding(20)
            }
            // The cap never pushes a catchable train off the list behind trains the walk can't make (E13).
            ForEach(LeaveBy.capped(rows, limit: trip == nil ? 20 : 12)) { row in
                Divider().overlay(style.tokens.divider)
                if let trip, let route = row.route {
                    NavigationLink {
                        JourneyView(trip: trip, route: route, departure: row.departure, plan: model.plan)
                    } label: {
                        tableRow(row, isHero: row.id == heroId, now: now)
                    }
                    .buttonStyle(.plain)
                    // At the stop (Change 94, F1): the vehicle you are about
                    // to board opens its tracker, where "I'm on this" is.
                    if row.isAtStopReach, row.id == heroId || row.isBoardNow, let station = model.boarding ?? model.station {
                        // Cycle 1 PR-C: with Labs `newTrip` on (and a session wired) "Track" starts the new trip and opens
                        // its screen instead of pushing the legacy tracker; otherwise today's link, unchanged.
                        let trackLabel = HStack(spacing: 6) {
                            Image(systemName: row.departure.mode.lowercased() == "bus" ? "bus.doubledecker.fill" : "tram.fill")
                            Text("Track this \(row.departure.mode.lowercased() == "bus" ? "bus" : "train") · I'm on it")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        }
                        .font(style.f(13, .bold)).foregroundColor(style.tokens.accent)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 10).padding(.bottom, 8)
                        if let tripBridge, tripBridge.isAvailable {
                            Button {
                                // Change 166: on the Commute tab the trip carries its journey context (the same trip).
                                // Change 168: and the row's planner route, so a trip with changes starts with all its legs.
                                tripBridge.track(station: station, departure: row.departure, lineID: LineColors.tflLineID(for: row.departure.line),
                                                 alight: TripBridge.alight(alightHints(row), station: station, departure: row.departure),
                                                 route: route, context: trip.context)
                            } label: { trackLabel }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Track the \(row.departure.line) to \(lcDisplayName(row.departure.destination))")
                        } else {
                            NavigationLink {
                                LineTimelineView(station: station, departure: row.departure, alightHints: alightHints(row))
                            } label: { trackLabel }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Track the \(row.departure.line) to \(lcDisplayName(row.departure.destination))")
                        }
                    }
                } else if let station = model.boarding ?? model.station {
                    // Station board: each cell drills down like the
                    // Board tab - time to the countdown timer, platform
                    // to that platform's board, destination to the
                    // stop-by-stop tracker.
                    tableRow(row, isHero: row.id == heroId, now: now, drill: station)
                }
            }
            if trip != nil, !model.plan.services.isEmpty, !model.unmatchedFallback {
                Divider().overlay(style.tokens.divider)
                Button { model.showAll.toggle() } label: {
                    Text(model.showAll ? "Show only trains for this trip" : "Show every departure from this station")
                        .font(style.f(14, .semibold)).foregroundColor(style.tokens.accent)
                        .frame(maxWidth: .infinity).frame(height: 48)
                }
            }
        }
        .background(style.tokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
    }

    private func tableRow(_ row: LeaveByModel.Row, isHero: Bool, now: Date, drill: Station? = nil) -> some View {
        let departure = row.departure
        let offTrip = trip != nil && row.route == nil && !model.unmatchedFallback
        let dim = !row.isCatchable || offTrip
        let ink = dim ? style.tokens.muted : style.tokens.ink
        let platform = PlatformFormatting.cleanPlatform(departure.platform)
        return HStack(spacing: 0) {
            // Phase 2.1: mode glyph leads the row (spec §2.1).
            ModeGlyph(badge: ModeBadge.forMode(departure.mode ?? ""), size: 24, style: style)
                .frame(width: glyphWidth, alignment: .leading)
            DrillLink(enabled: drill != nil, label: "Countdown to the \(DepartureFormatting.clockTime(fromISO8601: departure.expectedAt))") {
                if let drill { CountdownView(departure: departure, station: drill) }
            } content: {
            VStack(alignment: .leading, spacing: 0) {
                if departure.isDelayed {
                    Text(DepartureFormatting.clockTime(fromISO8601: departure.scheduledAt))
                        .font(style.f(12)).strikethrough().foregroundColor(style.tokens.muted)
                }
                Text(DepartureFormatting.clockTime(fromISO8601: departure.expectedAt))
                    .font(style.f(17, .bold)).foregroundColor(ink).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: timeWidth, alignment: .leading)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
            }

            DrillLink(enabled: drill != nil, label: "Track the \(departure.line) to \(lcDisplayName(departure.destination))") {
                if let drill { LineTimelineView(station: drill, departure: departure, alightHints: alightHints(row)) }
            } content: {
            VStack(alignment: .leading, spacing: 2) {
                Text(lcDisplayName(departure.destination))
                    .font(style.f(16, isHero ? .bold : .semibold)).foregroundColor(ink)
                    .lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    IdentityChip(line: departure.line, mode: departure.mode, style: style, compact: true)
                    if !departure.directionAbbreviation.isEmpty {
                        Text(departure.directionAbbreviation)
                            .font(style.f(13)).foregroundColor(style.tokens.muted).lineLimit(1)
                    }
                }
            }
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .contentShape(Rectangle())
            }

            DrillLink(enabled: drill != nil && !platform.isEmpty, label: "\(departure.pointLabel(platform)) board") {
                if let drill { PlatformBoardView(station: drill, platform: departure.platform, departures: model.departures) }
            } content: {
            Text(platform.isEmpty ? "-" : platform)
                .font(style.f(16, .semibold)).foregroundColor(ink)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, drill != nil && !platform.isEmpty ? 7 : 0)
                .padding(.vertical, drill != nil && !platform.isEmpty ? 3 : 0)
                .background(RoundedRectangle(cornerRadius: 6).fill(drill != nil && !platform.isEmpty ? style.tokens.background : .clear))
                .frame(width: platWidth, height: 62, alignment: .leading)
                .contentShape(Rectangle())
            }

            reachLabel(row, isHero: isHero, now: now)
                .frame(width: reachWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 62)
        .background(isHero ? style.highlightRow : Color.clear)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func reachLabel(_ row: LeaveByModel.Row, isHero: Bool, now: Date) -> some View {
        if row.isCancelled {
            Text("Cancelled").font(style.f(13, .bold)).foregroundColor(style.bad)
        } else {
            switch row.reach {
            case .leave(let leaveBy):
                Text("Leave \(DepartureFormatting.clockTime(from: leaveBy))")
                    .font(style.f(13, isHero ? .bold : .semibold))
                    .foregroundColor(isHero ? style.warn : style.tokens.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            case .leaveNow:
                Text("Leave now").font(style.f(13, .bold)).foregroundColor(style.warn)
            case .boardNow:
                Text("Board now").font(style.f(13, .bold)).foregroundColor(style.warn)
                    .lineLimit(1).minimumScaleFactor(0.8)
            case .wait:
                let mins = row.expected.map { Int($0.timeIntervalSince(now) / 60) } ?? 0
                Text("\(mins) min").font(style.f(14, .bold)).foregroundColor(style.tokens.ink)
            case .tooTight:
                Text(row.timing.hasLeft ? "Left" : "Too tight").font(style.f(13, .semibold)).foregroundColor(style.tokens.muted)
            case .beforeArrival:
                Text("Before you arrive").font(style.f(12, .semibold)).foregroundColor(style.tokens.muted)
                    .lineLimit(2).multilineTextAlignment(.trailing)
            case .unknown:
                if row.timing.isDelayedWithoutEstimate {
                    Text("Delayed").font(style.f(14, .bold)).foregroundColor(style.warn)
                } else {
                    let mins = row.expected.map { Int($0.timeIntervalSince(now) / 60) } ?? 0
                    Text(mins < 1 ? "Due" : "\(mins) min")
                        .font(style.f(14, .bold)).foregroundColor(style.tokens.ink)
                }
            }
        }
    }

    private var footer: some View {
        Group {
            if let updated = model.lastUpdated {
                Text(model.lastRefreshFailed
                     ? "Update failed - showing \(DepartureFormatting.clockTime(from: updated))"
                     : "Live · updated \(DepartureFormatting.clockTime(from: updated)) · refreshes every 8s")
            } else {
                Text(" ")
            }
        }
        .font(style.f(11)).foregroundColor(style.tokens.muted)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// A cell that is a NavigationLink on a station board and plain content
/// on the Commute tab (where the whole row opens the journey instead).
struct DrillLink<Destination: View, Content: View>: View {
    let enabled: Bool
    let label: String
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let content: () -> Content

    var body: some View {
        if enabled {
            NavigationLink(destination: destination, label: content)
                .buttonStyle(.plain)
                .accessibilityHint(label)
        } else {
            content()
        }
    }
}

enum MapFit {
    static func region(for points: [Coordinate], padding: Double = 1.5, minSpan: Double = 0.004) -> MKCoordinateRegion {
        let valid = points.filter { CLLocationCoordinate2DIsValid($0.cl) }
        guard let first = valid.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                                      span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12))
        }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in valid {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(minSpan, (maxLat - minLat) * padding),
                                   longitudeDelta: max(minSpan, (maxLon - minLon) * padding)))
    }
}

// MARK: - Any station's leave-by board (pushed from Nearby)

struct StationBoardView: View {
    let station: Station

    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = LeaveByModel()
    @State private var qaTrack: String?

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        let saved = settings.savedStations.contains { $0.id == station.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(lcDisplayName(station.name))
                        .font(style.f(24, .bold)).foregroundColor(style.tokens.ink)
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Spacer()
                    LivePill(style: style, updated: model.lastUpdated, failed: model.lastRefreshFailed)
                }
                LeaveByBoard(model: model, style: style, trip: nil,
                             userLocation: location.location,
                             locationNote: location.fixProblem(now: AppAmbient.now()).map(LeaveByFix.note))
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 28)
        }
        .background(style.tokens.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    if saved {
                        settings.savedStations.removeAll { $0.id == station.id }
                    } else {
                        settings.addSavedStation(station)
                    }
                } label: {
                    Image(systemName: saved ? "star.fill" : "star")
                }
                .accessibilityLabel(saved ? "Remove from saved stations" : "Save station")
            }
        }
        .refreshable { await model.refresh(modes: settings.boardModesQueryParam(for: station)) }
        .navigationDestination(item: $qaTrack) { id in
            if let departure = model.departures.first(where: { $0.id == id }) {
                LineTimelineView(station: station, departure: departure)
            }
        }
        .task(id: "\(station.id)|\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            model.configure(station: station, destination: nil)
            location.requestIfNeeded()
            while !Task.isCancelled {
                location.requestIfNeeded()
                await model.refresh(modes: settings.boardModesQueryParam(for: station))
                await model.updateWalk(from: location.trustedFix(now: AppAmbient.now()))
                #if DEBUG
                // `-qaTrackLine SL11` opens the tracker for the first
                // departure on that line.
                if qaTrack == nil, let line = AppAmbient.launch.string(.qaTrackLine),
                   let departure = model.departures.first(where: { $0.line.caseInsensitiveCompare(line) == .orderedSame }) {
                    qaTrack = departure.id
                }
                #endif
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        .task(id: location.location) { await model.updateWalk(from: location.trustedFix(now: AppAmbient.now())) }
    }
}

/// How fresh live data is, as JB specified (2026-10-06): green while
/// it is inside the 10-second refresh window, orange from 10 to 30
/// seconds old, red beyond 30 seconds (or never loaded).
enum Freshness {
    case live, stale, old

    init(updated: Date?, now: Date) {
        guard let updated else { self = .old; return }
        let age = now.timeIntervalSince(updated)
        self = age <= 10 ? .live : (age <= 30 ? .stale : .old)
    }

    var color: Color {
        switch self {
        case .live: return Color(hex: "#22A652")
        case .stale: return Color(hex: "#F28C28")
        case .old: return Color(hex: "#E5484D")
        }
    }

    var word: String {
        switch self {
        case .live: return "LIVE"
        case .stale: return "STALE"
        case .old: return "OLD"
        }
    }
}

/// The dot on its own, re-evaluated every second so it changes colour
/// the moment data ages past a threshold.
struct FreshnessDot: View {
    let updated: Date?
    var size: CGFloat = 8

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let freshness = Freshness(updated: updated, now: context.date)
            Circle().fill(freshness.color).frame(width: size, height: size)
                .accessibilityLabel(freshness == .live ? "Live" : (freshness == .stale ? "Data 10 to 30 seconds old" : "Data more than 30 seconds old"))
        }
    }
}

struct LivePill: View {
    let style: LCStyle
    let updated: Date?
    let failed: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let freshness = Freshness(updated: updated, now: context.date)
            HStack(spacing: 6) {
                Circle().fill(freshness.color).frame(width: 8, height: 8)
                Text(updated.map { "\(freshness.word) \(DepartureFormatting.clockTime(from: $0))" } ?? "LOADING")
                    .font(style.f(13, .bold))
                    .foregroundColor(style.tokens.ink)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(Capsule().fill(freshness.color.opacity(style.isDark ? 0.22 : 0.16)))
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
    }
}
