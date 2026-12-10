import Domain
import Presentation
import Application
import LookFeature
import CoreLocation
import MapKit
import SwiftUI

// Journey on the map (mockup "3 - Journey on the map"), build 10.
//
// Opened by tapping a train on the Commute tab: the whole trip for THAT
// train - the route drawn in line colours, every stop named on the map,
// where you change, and when you arrive. Times come from TfL's Journey
// Planner, shifted to the train that was tapped; for the train you board
// they are replaced by live ones (Darwin calling points for National
// Rail, TfL's per-stop predictions otherwise), and a stop the train has
// already called at shows the time it actually got there.

struct JourneyView: View {
    let trip: Trip
    let route: JourneyRoute
    let departure: Departure?
    let plan: TripPlan
    /// Wiring PR: false when an outer tracker (LineTimelineView) already shows "Trip in progress · Open".
    var showsTripRow = true
    /// J13: "Choose this journey" callback; shown when non-nil.
    var onCommit: (() -> Void)? = nil
    /// Button label; default is "Choose this journey" (J13); "I'm on board, start trip" for J1 flow.
    var commitLabel: String = CopyKey.journeyChooseThis.text(.full)
    /// J1: triggers proximity check on appear and shows "Looks like you're at the station?" alert.
    var isOnBoardFlow: Bool = false

    @EnvironmentObject var settings: AppSettings
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    /// Wiring PR (Change 120): while a trip session runs this tracker polls nothing of its own (the session does).
    @Environment(\.tripRoot) private var tripRoot

    /// National Rail calling points of the boarded train (actual times).
    @State private var railCalls: [RailCall]?
    /// TfL: the last predicted time at each stop (by place key) for the
    /// boarded vehicle, and which stops are still being predicted - a stop
    /// that drops out has been called at, at its last predicted time.
    @State private var lastPredicted: [String: Date] = [:]
    /// Holds each stop's predicted time steady between fetches (R12).
    @State private var predictionSmoother: PredictionSmoother?
    @State private var stillPredicted: Set<String> = []
    @State private var mapRegion: MKCoordinateRegion?
    /// A TfL line's own track for a leg on it, by leg index (Change 57).
    @State private var trackLines: [Int: [Coordinate]] = [:]
    /// Smooth motion between the screen's ticks, stepped by the map every
    /// frame (Change 57, the route tracker's engine).
    @StateObject private var motion = JourneyMotion()
    /// Fixed start for the 1-second tick, so a redraw doesn't restart it.
    @State private var tickStart = AppAmbient.now()
    @State private var showProximityAlert = false

    /// A trip session is running (Labs `newTrip` on). Always false with the flag off.
    private var tripRunning: Bool { tripRoot?.suppressesLegacyTracking == true }

    private var transitLegs: [JourneyLeg] { route.legs.filter { !$0.isWalking } }
    private var boardLegIndex: Int? { route.legs.firstIndex { !$0.isWalking } }
    /// "bus", "train"...: what the rider boards first (R392: never a hard-coded "train").
    private var boardedVehicle: String { VehicleWord.word(forMode: boardLegIndex.flatMap { route.legs.indices.contains($0) ? route.legs[$0].mode : nil }) }

    /// Seconds between the tapped train and the one the planner assumed.
    private var shift: TimeInterval {
        guard let departure,
              let expected = DepartureFormatting.date(fromISO8601: departure.expectedAt),
              let planned = route.plannedBoarding else { return 0 }
        return expected.timeIntervalSince(planned)
    }

    private func clock(_ iso: String?) -> String? {
        guard let iso, let date = DepartureFormatting.date(fromISO8601: iso) else { return nil }
        return DepartureFormatting.clockTime(from: date.addingTimeInterval(shift))
    }

    private var isApproximate: Bool { transitLegs.count > 1 && abs(shift) > 120 }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        TimelineView(.periodic(from: tickStart, by: 1)) { _ in
            // The real clock, not the timeline entry's date: a redraw between
            // ticks (a map pan, new live data) would otherwise step the
            // motion's clock backwards (review, Change 57).
            let progress = tick(at: Self.trackingNow(AppAmbient.now()))
            VStack(spacing: 0) {
                header(style)
                journeyMap(style, progress)
                    .frame(height: 300)
                    .overlay(alignment: .bottomTrailing) {
                        trainPill(progress, style).padding(.trailing, 10).padding(.bottom, 30)
                    }
                    .overlay(alignment: .topLeading) {
                        if route.legs.contains(where: { !$0.isWalking && $0.mode != "bus" }) { RailTrackCredit() }
                    }
                ScrollView {
                    panel(style, progress)
                }
                .background(style.tokens.surface)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
                .shadow(color: .black.opacity(0.12), radius: 8, y: -4)
                .padding(.top, -20)
            if let action = onCommit {
                Divider()
                Button(action: action) {
                    Text(commitLabel).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            }
        }
        .onAppear { checkProximity() }
        .tripInProgressInset(showsTripRow)
        .background(style.tokens.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(scenePhase == .active)|\(tripRunning)") {
            // No double tracking: with a trip session running the journey stays drawn, read-only, without polls, and
            // live data from before the trip is dropped rather than left to age as if live.
            if tripRunning {
                railCalls = nil
                predictionSmoother = nil
                stillPredicted = []
                lastPredicted = [:]
            }
            guard scenePhase == .active, !tripRunning else { return }
            await pollLive()
        }
        .task { await loadTrackLines() }
        .alert(CopyKey.journeyStartPrompt.text(.full), isPresented: $showProximityAlert) {
            Button(CopyKey.journeyStartPromptConfirm.text(.full)) { onCommit?() }
            Button(CopyKey.journeyStartPromptNotNow.text(.full), role: .cancel) {}
        } message: {}
    }

    private func checkProximity() {
        guard isOnBoardFlow, !showProximityAlert,
              let leg = route.legs.first(where: { !$0.isWalking }),
              let lat = leg.fromLat, let lon = leg.fromLon,
              let fix = location.directionFix(now: AppAmbient.now()) else { return }
        let dist = CLLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
            .distance(from: CLLocation(latitude: lat, longitude: lon))
        if dist < 500 { showProximityAlert = true }
    }

    /// DEBUG: `-qaTrainOffset 600` views the journey as if it were 600s
    /// later, so in-transit tracking can be verified without waiting.
    private static func trackingNow(_ date: Date) -> Date {
        #if DEBUG
        if let offset = AppAmbient.launch.double(.qaTrainOffset) {
            return date.addingTimeInterval(offset)
        }
        #endif
        return date
    }

    // MARK: Live data

    private func pollLive() async {
        #if DEBUG
        let calls = timedLegs.flatMap(\.calls)
        print("[LC-VERIFY] journey calls=\(calls.count) board=\(calls.first.map { Int($0.time.timeIntervalSinceNow) } ?? -1)s end=\(calls.last.map { Int($0.time.timeIntervalSinceNow) } ?? -1)s located=\(route.legs.compactMap(\.stopCoords).count)")
        #endif
        guard let departure else { return }
        #if DEBUG
        print("[LC-VERIFY] journey live ids serviceId=\(departure.serviceId ?? "nil") vehicleId=\(departure.vehicleId ?? "nil")")
        #endif
        while !Task.isCancelled {
            if let rid = departure.serviceId, !rid.isEmpty {
                let boardCalls = timedLegs.first.map(\.calls) ?? []
                // Stops the train has yet to leave (a minute's grace).
                let upcoming = boardCalls.filter { ($0.actual == nil) && $0.time > AppAmbient.now().addingTimeInterval(-60) }.map(\.name)
                let passed = boardCalls.filter { $0.time <= AppAmbient.now().addingTimeInterval(-30) }.map(\.name)
                if let calls = await AppAmbient.broker.fetchRailCalls(serviceId: rid, upcoming: upcoming.isEmpty ? boardCalls.map(\.name) : upcoming,
                                                                        passed: passed) {
                    railCalls = calls
                    #if DEBUG
                    print("[LC-VERIFY] rail calls OK rid=\(rid) count=\(calls.count) actuals=\(calls.filter { $0.actualTime != nil }.count)")
                    #endif
                }
            } else if let vehicle = departure.vehicleId, !vehicle.isEmpty,
                      let raw = await AppAmbient.broker.fetchVehicleCalls(vehicleId: vehicle, line: departure.line) {
                var smoother = predictionSmoother ?? PredictionSmoother(mode: departure.mode, policy: .motion)
                let calls = smoother.ingest(raw, vehicle: vehicle)
                predictionSmoother = smoother
                var keys = Set<String>()
                for call in calls {
                    let key = TripPlan.placeKey(call.stopName)
                    keys.insert(key)
                    if let date = DepartureFormatting.date(fromISO8601: call.expectedAt) { lastPredicted[key] = date }
                }
                stillPredicted = keys
            }
            try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
    }

    // MARK: Timed calls

    private func stopCoordinate(_ leg: JourneyLeg, _ index: Int) -> Coordinate? {
        guard let coords = leg.stopCoords, coords.indices.contains(index), coords[index].count == 2,
              coords[index][0] != 0 || coords[index][1] != 0 else { return nil }
        return Coordinate(latitude: coords[index][0], longitude: coords[index][1])
    }

    /// The stations of a leg, boarding to alighting, and where each is.
    private func stations(_ leg: JourneyLeg) -> (names: [String], points: [Coordinate?]) {
        let stops = leg.stops ?? []
        let names = [leg.from ?? ""] + (stops.isEmpty ? [leg.to ?? ""] : stops)
        var points: [Coordinate?] = [self.start(of: leg)]
        points += stops.isEmpty ? [self.end(of: leg)] : stops.indices.map { stopCoordinate(leg, $0) }
        if points[points.count - 1] == nil { points[points.count - 1] = self.end(of: leg) }
        return (names, points)
    }

    /// A transit leg's line and its stations' places on it (Change 57): a
    /// TfL line's own track when it has arrived, else the planner's path,
    /// with National Rail's station-to-station chords rounded into curves.
    /// Built once per input and kept on `motion`.
    private func geometry(_ index: Int, _ leg: JourneyLeg) -> RouteGeometry {
        let points = stations(leg).points
        // The planner's own path is the track when it is denser than the
        // calls (DLR London City Airport-Woolwich Arsenal: 92 points for 2
        // stops); TfL's line shape is only the stations, so it is used only
        // when the planner sent no more than chords (Change 100).
        // Rail: London's track, shipped with the app, when it covers every
        // stretch of the leg (Change 101); else the planner's own path when
        // it is track, else the track fetched for it (Change 100).
        let network = networkTrack(leg, points)
        let detailed = network != nil || !RailTrack.isChords(leg.coordinates, stops: points.count)
        let track = network ?? (detailed ? nil : trackLines[index])
        let line = track ?? leg.coordinates
        var h = Hasher()
        h.combine(TrackerRouteOverlay.signature(line.map(\.cl)))
        h.combine(track != nil || detailed)
        h.combine(points.count)
        let signature = h.finalize()
        if let cached = motion.geometries[index], cached.signature == signature { return cached.geometry }
        let built = RouteGeometry.build(line: line, stops: points, trackShape: track != nil || detailed)
        motion.geometries[index] = (signature, built)
        motion.paths[index] = built.path
        #if DEBUG
        print("[LC-VERIFY] journey leg \(index) line source=\(built.source.rawValue) planner=\(leg.coordinates.count) drawn=\(built.path.coordinates.count) stations=\(points.count) length=\(Int(built.path.length))m")
        #endif
        return built
    }

    /// Every transit leg as an ordered list of calls, each with a time, a
    /// place on the leg's line and (for the boarded train) live data.
    /// Boarding and alighting times are TfL's; calls in between are spaced
    /// evenly and shown as estimates - unless live data for the boarded
    /// train says otherwise.
    private var timedLegs: [TrainProgress.Leg] {
        var result: [TrainProgress.Leg] = []
        var cursor = DepartureFormatting.date(fromISO8601: route.departureTime)?.addingTimeInterval(shift)
        let realNow = AppAmbient.now()
        for (index, leg) in route.legs.enumerated() {
            let minutes = Double(leg.durationMinutes ?? 0)
            let start = leg.departureTime.flatMap(DepartureFormatting.date(fromISO8601:))?.addingTimeInterval(shift) ?? cursor
            let end = leg.arrivalTime.flatMap(DepartureFormatting.date(fromISO8601:))?.addingTimeInterval(shift)
                ?? start?.addingTimeInterval(minutes * 60)
            cursor = end
            guard !leg.isWalking, let start, let end, end > start else { continue }

            let (names, points) = stations(leg)
            let geo = geometry(index, leg)
            let chainage = TrainProgress.callChainage(geo)
            let count = names.count

            let live = index == boardLegIndex
            var usedLive = false
            let step = end.timeIntervalSince(start) / Double(max(1, count - 1))
            var calls: [TrainProgress.Call] = []
            for (i, name) in names.enumerated() {
                let key = TripPlan.placeKey(name)
                var time = start.addingTimeInterval(step * Double(i))
                var exact = i == 0 || i == count - 1
                var actual: Date?
                var departure: Date?
                var left = false
                if live, let call = railCalls?.first(where: { TripPlan.placeKey($0.name) == key }) {
                    if let best = (i == 0 ? call.bestDeparture : call.bestArrival) ?? call.bestTime { time = best; exact = true }
                    actual = call.actualTime
                    departure = call.bestDeparture
                    left = call.actualDeparture != nil
                    usedLive = true
                } else if live, let predicted = lastPredicted[key] {
                    time = predicted
                    exact = true
                    if !stillPredicted.contains(key), predicted <= realNow { actual = predicted; left = true }
                    usedLive = true
                }
                if let previous = calls.last, time < previous.time { time = previous.time }
                let snapped = geo.snapped.indices.contains(i) ? geo.snapped[i] : nil
                calls.append(TrainProgress.Call(name: lcDisplayName(name), time: time, exact: exact, actual: actual,
                                                departure: departure.map { max($0, time) }, left: left,
                                                coordinate: snapped ?? points[i], chainage: chainage.indices.contains(i) ? chainage[i] : 0))
            }
            result.append(TrainProgress.Leg(legIndex: index, calls: calls, isLive: usedLive, vehicle: VehicleWord.word(forMode: leg.mode)))
        }
        return result
    }

    /// Once a second (Change 57, as the route tracker since Change 50): the
    /// times become the motion's target, and the screen is drawn from where
    /// the smoothly moving train actually is, so the list, the headline and
    /// the map agree with the marker.
    private func tick(at now: Date) -> TrainProgress {
        let legs = timedLegs
        let evidence = TrainProgress(legs: legs, now: now, liveLocation: departure?.currentLocation)
        let active = evidence.activeLeg
        if active?.legIndex != motion.activeLeg {
            // A different train (or none): start again, placed at the evidence.
            motion.activeLeg = active?.legIndex
            let bus = active.map { route.legs[$0.legIndex].mode == "bus" } ?? false
            motion.driver = MotionDriver(maxSpeed: bus ? 16 : TrainProgress.maxSpeed)
            motion.hadLive = false
        }
        // The planner's times giving way to live ones the first time: place
        // the train, don't glide it there.
        if active?.isLive == true, !motion.hadLive {
            motion.hadLive = true
            motion.driver.reset()
        }
        motion.clockOffset = Self.trackingNow(AppAmbient.now()).timeIntervalSince(AppAmbient.now())
        motion.driver.update(evidence.target, at: now)
        let shown = motion.driver.chainage.map {
            TrainProgress(legs: legs, now: now, liveLocation: departure?.currentLocation, drawn: $0)
        } ?? evidence
        motion.progress = shown
        // The ride recorder gets the rail tracker's working too: the
        // 13 Oct Thameslink recording had only GPS, so its overshoot left
        // no evidence (Change 100, F5).
        if AppAmbient.recorder.isRecording, AppAmbient.now().timeIntervalSince(motion.lastEstimateLog) >= 5 {
            motion.lastEstimateLog = AppAmbient.now()
            var row: [String: Any] = ["source": active?.isLive == true ? "Live · rail" : "Timetable", "headline": shown.headline]
            if let p = shown.position { row["s"] = p.chainage; row["leg"] = p.legIndex }
            if let v = shown.vehicle { row["call"] = v.index }
            if let t = evidence.target { row["target"] = t.chainage; row["upper"] = t.upper; row["speed"] = t.speed }
            if let calls = active?.calls {
                row["calls"] = calls.map { call -> [String: Any] in
                    var c: [String: Any] = ["name": call.name, "s": call.chainage, "left": call.left,
                                            "time": ISO8601DateFormatter().string(from: call.time)]
                    if let a = call.actual { c["actual"] = ISO8601DateFormatter().string(from: a) }
                    return c
                }
            }
            AppAmbient.recorder.log("railEstimate", row)
        }
        #if DEBUG
        if Int(now.timeIntervalSince1970) % 5 == 0, let p = shown.position, let v = shown.vehicle {
            let t = evidence.target
            print("[LC-VERIFY] journey track leg=\(p.legIndex) call=\(v.index)/\((active?.calls.count ?? 1) - 1) drawn=\(Int(p.chainage)) target=\(t.map { Int($0.chainage) } ?? -1) upper=\(t.map { Int($0.upper) } ?? -1) speed=\(t.map { String(format: "%.1f", $0.speed) } ?? "-") phase=\(shown.phase.map { "\($0)" } ?? "nil") live=\(active?.isLive ?? false) \(shown.headline)")
        }
        #endif
        return shown
    }

    /// A leg on a TfL line (Underground, Overground, DLR, Elizabeth line,
    /// tram, bus) is drawn on that line's own track, from the broker's line
    /// sequence (Change 57). National Rail has none: the broker knows its
    /// stations (TfL, the NaPTAN rail table) but not its track.
    /// A rail leg's track from the shipped network, if it covers every stretch.
    private func networkTrack(_ leg: JourneyLeg, _ points: [Coordinate?]) -> [Coordinate]? {
        guard leg.mode != "bus", !leg.isWalking, points.count > 1, let network = AppAmbient.railNetwork else { return nil }
        var ids = [String?](repeating: nil, count: points.count)
        ids[0] = leg.fromId
        ids[ids.count - 1] = leg.toId
        let run = network.track(ids: ids, coordinates: points)
        return run.onTrack == run.stretches && run.path.count > 1 ? run.path : nil
    }

    private func loadTrackLines() async {
        for (index, leg) in route.legs.enumerated() where !leg.isWalking && trackLines[index] == nil {
            let name = leg.lineName?.isEmpty == false ? leg.lineName! : leg.label
            let mode = leg.mode ?? ""
            let points = stations(leg).points
            // Already on the shipped track: nothing to fetch.
            if networkTrack(leg, points) != nil { continue }
            // The planner's own path is the track when it is dense enough.
            guard RailTrack.isChords(leg.coordinates, stops: points.count) else { continue }
            var piece: [Coordinate]?
            if mode == "bus" {
                // A bus leg: TfL's route line follows the road.
                guard let lineId = leg.lineId ?? Optional(name.lowercased()), let stationId = leg.fromId, !stationId.isEmpty,
                      let sequence = try? await AppAmbient.broker.fetchLineSequence(lineId: lineId, stationId: stationId,
                                                                                     towards: leg.to.map(lcDisplayName)),
                      !Task.isCancelled else { continue }
                let track = (sequence.path ?? []).compactMap { p -> Coordinate? in
                    p.count == 2 ? Coordinate(latitude: p[0], longitude: p[1]) : nil
                }
                if let a = points.first.flatMap({ $0 }), let b = points.last.flatMap({ $0 }) {
                    piece = RouteGeometry.trackPiece(track, from: a, to: b, calls: points.compactMap { $0 })
                }
            } else if let from = leg.fromId, !from.isEmpty, let to = leg.toId, !to.isEmpty {
                // Rail sent as station-to-station chords (TfL's line shape is
                // only the stations too): ask the planner for this leg's two
                // stations and take a journey whose track passes its calls in
                // order. On National Rail any operator will do: they share the
                // rails (Change 100; the 13 Oct Thameslink was drawn off the
                // track JB's GPS was on).
                guard let routes = try? await AppAmbient.broker.fetchJourneyRoutes(from: from, to: to, modes: RailTrack.plannerMode(mode)),
                      !Task.isCancelled else { continue }
                piece = RailTrack.pick(routes: routes, lineId: LineColors.tflLineID(for: name), lineName: name,
                                       stations: points, sameLine: mode != "national-rail")
            }
            guard let piece else {
                #if DEBUG
                print("[LC-VERIFY] journey leg \(index) no track for \(name) (planner points=\(leg.coordinates.count))")
                #endif
                continue
            }
            // Same place relative to the stations on the new line: no jump.
            let old = motion.geometries[index].map { TrainProgress.callChainage($0.geometry) }
            trackLines[index] = piece
            let new = TrainProgress.callChainage(geometry(index, leg))
            if motion.activeLeg == index, let old {
                motion.driver.remap(oldStops: old, newStops: new)
                motion.driver.update(nil, at: Self.trackingNow(AppAmbient.now()))
            }
            AppAmbient.recorder.log("geometry", ["leg": index, "line": name, "source": "planner-track", "points": piece.count,
                                                 "plannerPoints": leg.coordinates.count])
        }
    }

    private func trainPill(_ progress: TrainProgress, _ style: LCStyle) -> some View {
        let leg = progress.vehicle.flatMap { route.legs.indices.contains($0.legIndex) ? route.legs[$0.legIndex] : nil } ?? transitLegs.first
        let hex = leg.map { TransitPalette.identityHex(line: $0.lineName?.isEmpty == false ? $0.lineName! : $0.label, mode: $0.mode) }
        let symbol = ModeBadge.forMode(leg?.mode ?? "").symbol
        return HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
            Text(progress.headline).font(style.f(12, .bold)).lineLimit(1)
        }
        .foregroundColor(hex.map(TransitPalette.textColor(onHex:)) ?? .white)
        .padding(.horizontal, 10).frame(height: 28)
        .background(Capsule().fill(hex.map { Color(hex: $0) } ?? Color(hex: "#14171C")))
        .accessibilityLabel(progress.headline)
    }

    private func header(_ style: LCStyle) -> some View {
        HStack(alignment: .center, spacing: 12) {
            // Change 166: the journey context's own title when the trip came from the Commute tab.
            Text(trip.context?.trackerTitle() ?? "\(lcDisplayName(trip.origin.name)) to \(lcDisplayName(trip.destination.name))")
                .font(style.f(22, .bold)).foregroundColor(style.tokens.ink)
                .lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let first = transitLegs.first {
                // Phase 2.3/2.2 pattern: glyph leads the chip in the header.
                HStack(spacing: 6) {
                    ModeGlyph(badge: ModeBadge.forMode(first.mode ?? ""), size: 22, style: style)
                    IdentityChip(line: first.lineName?.isEmpty == false ? first.lineName! : first.label, mode: first.mode, style: style, showsMode: true)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
    }

    // MARK: Map

    private struct Mark: Identifiable {
        let id: String
        let name: String
        let coordinate: Coordinate
        let role: StopRole
        let progress: StopProgress
        let color: Color
        /// The vehicle at this stop ("bus", "train"...), for VoiceOver (R392).
        var noun = "train"
    }

    private func start(of leg: JourneyLeg) -> Coordinate? {
        if let lat = leg.fromLat, let lon = leg.fromLon, lat != 0 { return Coordinate(latitude: lat, longitude: lon) }
        return leg.coordinates.first
    }

    private func end(of leg: JourneyLeg) -> Coordinate? {
        if let lat = leg.toLat, let lon = leg.toLon, lat != 0 { return Coordinate(latitude: lat, longitude: lon) }
        return leg.coordinates.last
    }

    private func progressState(_ state: TrainProgress.CallState) -> StopProgress {
        switch state {
        case .passed: return .passed
        case .here: return .here
        case .next: return .next
        case .ahead: return .ahead
        }
    }

    /// One mark per stop; a change station shared by two legs is one mark.
    private func marks(_ progress: TrainProgress, _ style: LCStyle) -> [Mark] {
        var marks: [Mark] = []
        var byKey: [String: Int] = [:]
        let legs = progress.legs
        // When the route ends in a walk that has a placeable marker, the last transit stop is an
        // alight/change point — the walk endpoint owns the destination role. When the walk has no
        // marker (older broker, no coordinates), the last transit stop keeps .destination.
        let routeEndsInWalk = route.legs.last.map {
            $0.isWalking && $0.walkMarkerCoordinate != nil && !($0.to ?? "").isEmpty
        } ?? false
        for (l, leg) in legs.enumerated() {
            let color = lineColor(route.legs[leg.legIndex], style)
            for (i, call) in leg.calls.enumerated() {
                guard let coordinate = call.coordinate else { continue }
                let isFirst = l == 0 && i == 0
                let isLast = l == legs.count - 1 && i == leg.calls.count - 1
                let role: StopRole = isFirst ? .origin : (isLast && !routeEndsInWalk ? .destination : (i == 0 || i == leg.calls.count - 1 ? .change : .intermediate))
                let state = progressState(progress.state(legIndex: leg.legIndex, call: i))
                let key = TripPlan.placeKey(call.name)
                if let existing = byKey[key] {
                    // Second visit to a change station: keep the livelier state.
                    let old = marks[existing]
                    let merged: StopProgress = (state == .here || state == .next) ? state : old.progress
                    marks[existing] = Mark(id: old.id, name: old.name, coordinate: old.coordinate,
                                           role: old.role == .intermediate ? .change : old.role, progress: merged, color: old.color, noun: old.noun)
                    continue
                }
                byKey[key] = marks.count
                marks.append(Mark(id: "\(leg.legIndex)-\(i)", name: call.name, coordinate: coordinate, role: role, progress: state, color: color, noun: leg.vehicle))
            }
        }
        // Change 351 (J8): mark walk leg destinations that are not already covered by a transit stop.
        // Failure mode: walkMarkerCoordinate nil (absent/zero toLat/toLon, older broker) → guard skips silently.
        for (index, leg) in route.legs.enumerated() where leg.isWalking {
            guard let coord = leg.walkMarkerCoordinate,
                  let name = leg.to, !name.isEmpty else { continue }
            let key = TripPlan.placeKey(name)
            guard byKey[key] == nil else { continue }
            let role: StopRole = route.walkHasTransitFollowing(at: index) ? .change : .destination
            byKey[key] = marks.count
            marks.append(Mark(id: "walk-\(index)-dest", name: name, coordinate: coord,
                              role: role, progress: .ahead, color: Color(UIColor.systemBlue), noun: "walk"))
        }
        return marks
    }

    /// 0: the stop the train is at or heading to (always named);
    /// then the trip's ends, changes, stops ahead, stops behind.
    private func bubblePriority(_ mark: Mark) -> Int {
        if mark.progress == .here || mark.progress == .next { return 0 }
        switch mark.role {
        case .origin, .destination, .mine: return 1
        case .change: return 2
        case .intermediate: return mark.progress == .passed ? 4 : 3
        }
    }

    /// The trip on MapKit's own view (Change 57): one line per leg that is
    /// never rebuilt as the train moves, the train moved every frame.
    private func journeyMap(_ style: LCStyle, _ progress: TrainProgress) -> some View {
        let stopMarks = marks(progress, style)
        let position = progress.position
        let vehicleAt = position.flatMap { p in motion.paths[p.legIndex]?.point(at: p.chainage) }
        let transit = progress.legs
        let lastTransit = transit.last?.legIndex
        // On final approach or arrived: the last stop draws the eye.
        let attention = progress.phase == .finalApproach || progress.phase == .arrived
        let mapLegs: [JourneyMapLeg] = route.legs.enumerated().compactMap { index, leg in
            if leg.isWalking {
                guard leg.coordinates.count > 1 else { return nil }
                return JourneyMapLeg(index: index, walking: true, coordinates: leg.coordinates.map(\.cl), cumulative: [], start: 0, end: 0,
                                     finalStart: 0, color: .systemBlue, done: false, isFinal: false, vehicleSymbol: "", vehicleNoun: "")
            }
            guard let timed = transit.first(where: { $0.legIndex == index }), let path = motion.paths[index], path.isUsable else { return nil }
            let calls = timed.calls
            let start = calls.first?.chainage ?? 0, end = calls.last?.chainage ?? path.length
            let isFinal = index == lastTransit
            let done = position.map { index < $0.legIndex }
                ?? (progress.state(legIndex: index, call: max(calls.count - 1, 0)) == .passed)
            let symbol = ModeBadge.forMode(leg.mode ?? "").symbol
            return JourneyMapLeg(index: index, walking: false, coordinates: path.coordinates.map(\.cl), cumulative: path.cumulative,
                                 start: start, end: end,
                                 finalStart: isFinal && calls.count > 1 ? calls[calls.count - 2].chainage : end,
                                 color: UIColor(lineColor(leg, style)), done: done, isFinal: isFinal,
                                 vehicleSymbol: leg.mode == "bus" ? "bus.doubledecker.fill" : (symbol == "mappin" ? "tram.fill" : symbol),
                                 vehicleNoun: timed.vehicle)
        }
        let lastMark = stopMarks.last { $0.role == .destination }?.id
        let all = mapLegs.flatMap(\.coordinates) + stopMarks.map(\.coordinate.cl)
        // Travelled track: the route tracker's dark grey (Change 50, JB 18:31).
        let passedGrey = style.isDark ? Color(hex: "#8A9099") : Color(hex: "#4A4F57")
        return GeometryReader { geo in
            let sides = bubbleSides(stopMarks, size: geo.size, vehicle: vehicleAt)
            let ids = Dictionary(uniqueKeysWithValues: stopMarks.enumerated().map { ($1.id, $0) })
            let trackerMarks: [TrackerStopMark] = stopMarks.map { mark in
                TrackerStopMark(id: ids[mark.id] ?? 0, coordinate: mark.coordinate.cl, name: mark.name, role: mark.role,
                                progress: mark.progress, showBubble: sides[mark.id] != nil, bubbleBelow: sides[mark.id] == .below,
                                attention: attention && mark.id == lastMark, lastStop: mark.id == lastMark,
                                lineColor: UIColor(mark.color), noun: mark.noun)
            }
            JourneyTrackerMap(legs: mapLegs, motion: motion, stops: trackerMarks,
                              passedColor: UIColor(passedGrey),
                              casingColor: style.isDark ? UIColor(Color(hex: "#1C1C1E")) : .white,
                              finalColor: UIColor(Color(hex: "#FF3B30")),
                              isDark: style.isDark,
                              initialFocus: all,
                              onRegionChange: { region in
                                  if mapRegion.map({ abs($0.span.longitudeDelta - region.span.longitudeDelta) > 1e-6
                                      || abs($0.center.latitude - region.center.latitude) > 1e-6
                                      || abs($0.center.longitude - region.center.longitude) > 1e-6 }) ?? true {
                                      mapRegion = region
                                  }
                              })
        }
    }

    /// Which stop names to draw, and on which side of the dot: every stop
    /// (Settings > Route map labels > All stops) or only the start, the
    /// finish and the stop the train is at or heading to.
    private func bubbleSides(_ marks: [Mark], size: CGSize, vehicle: Coordinate?) -> [String: BubbleDeclutter.Side] {
        let items = marks.map { BubbleDeclutter.Item(id: $0.id, coordinate: $0.coordinate, text: $0.name, priority: bubblePriority($0)) }
        if settings.routeLabelsAllStops {
            return BubbleDeclutter.placeAll(items, region: mapRegion, size: size, avoiding: vehicle.map { [$0] } ?? [])
        }
        let keep = Set(marks.filter { $0.role == .origin || $0.role == .destination || $0.progress == .here || $0.progress == .next }.map(\.id))
        return BubbleDeclutter.placeAll(items.filter { keep.contains($0.id) }, region: mapRegion, size: size,
                                        avoiding: vehicle.map { [$0] } ?? [])
    }

    /// Northern line and National Rail are near-black - invisible on the
    /// dark map. Resolved from TransitPalette now rather than the
    /// broker's own (sometimes near-invisible) `leg.color`.
    private func lineColor(_ leg: JourneyLeg, _ style: LCStyle) -> Color {
        let hex = TransitPalette.identityHex(line: leg.lineName?.isEmpty == false ? leg.lineName! : leg.label, mode: leg.mode)
        if style.isDark, TransitPalette.luminance(hex) < 0.08 { return Color(hex: "#E8E6DF") }
        return Color(hex: hex)
    }

    // MARK: Panel

    private func panel(_ style: LCStyle, _ progress: TrainProgress) -> some View {
        let finalCall = progress.legs.last?.calls.last
        let liveArrival = finalCall.flatMap { $0.actual ?? ($0.exact && transitLegs.count == 1 ? $0.time : nil) }
        let arrive = liveArrival.map(DepartureFormatting.clockTime(from:)) ?? clock(route.arrivalTime) ?? "-"
        let arrived = finalCall?.actual != nil
        let board = progress.legs.first?.calls.first.map { DepartureFormatting.clockTime(from: $0.actual ?? $0.time) } ?? "-"
        let platform = departure.map { PlatformFormatting.cleanPlatform($0.platform) } ?? ""
        let heading = departure?.direction ?? ""
        return VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(style.tokens.divider).frame(width: 36, height: 5).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(arrived ? "ARRIVED" : "ARRIVE") \(lcDisplayName(trip.destination.name).uppercased())")
                    .font(style.f(13, .semibold)).kerning(0.6).foregroundColor(style.tokens.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text((isApproximate && liveArrival == nil ? "~" : "") + arrive)
                        .font(style.f(36, .bold)).foregroundColor(style.tokens.ink).monospacedDigit()
                        .fixedSize()
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(["Departs \(board)", heading, platform.isEmpty ? "" : (departure?.pointLabel(platform, .short) ?? "")].filter { !$0.isEmpty }.joined(separator: " · "))
                        Text("\(route.durationMinutes) min · \(route.transferNote)")
                    }
                    .font(style.f(14)).foregroundColor(style.tokens.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 0) {
                ForEach(Array(route.legs.enumerated()), id: \.offset) { index, leg in
                    if leg.isWalking {
                        walkRow(leg, style)
                    } else {
                        legRows(leg, legIndex: index, progress, style)
                    }
                }
            }
            if isApproximate {
                Text("Times after the first change are estimated from this \(boardedVehicle)'s departure.")
                    .font(style.f(12)).foregroundColor(style.tokens.muted)
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 28)
    }

    private func rowDivider(_ style: LCStyle) -> some View {
        Divider().overlay(style.tokens.divider)
    }

    private func walkRow(_ leg: JourneyLeg, _ style: LCStyle) -> some View {
        // Change 351 (J8): name the destination and show the computed direction.
        let label = leg.walkLegLabel()
        let spoken = leg.walkLegSpokenLabel()
        return VStack(spacing: 0) {
            rowDivider(style)
            HStack(spacing: 12) {
                Image(systemName: "figure.walk").font(.system(size: 13)).foregroundColor(style.tokens.muted).frame(width: 14)
                Text(label)
                    .font(style.f(14)).foregroundColor(style.tokens.muted)
                    .accessibilityLabel(spoken)
                Spacer()
                if let dir = leg.inferredDirection {
                    // Computed direction (not a TfL sign): italic abbreviation + rotated needle (direction rule).
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(dir.abbreviation).italic()
                        HeadingArrow(CompassPoint8(dir))
                    }
                    .font(style.f(12)).foregroundColor(style.tokens.muted)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("heading \(dir.rawValue), worked out by the app")
                }
            }
            .frame(height: 34)
        }
    }

    @ViewBuilder
    private func legRows(_ leg: JourneyLeg, legIndex: Int, _ progress: TrainProgress, _ style: LCStyle) -> some View {
        let color = lineColor(leg, style)
        if let timed = progress.legs.first(where: { $0.legIndex == legIndex }) {
            ForEach(Array(timed.calls.enumerated()), id: \.offset) { i, call in
                let state = progress.state(legIndex: legIndex, call: i)
                let isEnd = i == 0 || i == timed.calls.count - 1
                rowDivider(style)
                HStack(spacing: 12) {
                    Group {
                        if isEnd {
                            Circle().fill(state == .passed ? style.tokens.muted : color).frame(width: 12, height: 12)
                        } else {
                            Circle().stroke(state == .passed ? style.tokens.muted : color, lineWidth: 2).frame(width: 8, height: 8)
                        }
                    }
                    .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.name)
                            .font(style.f(15, isEnd || state == .here || state == .next ? .bold : .regular))
                            .foregroundColor(state == .passed ? style.tokens.muted : style.tokens.ink)
                            .lineLimit(1)
                        if i == 0 {
                            Text(towards(leg, legIndex: legIndex)).font(style.f(12)).foregroundColor(style.tokens.muted).lineLimit(1)
                        }
                        if state == .here {
                            Text(i == 0 && legIndex == boardLegIndex && progress.now < call.time
                                 ? "\(VehicleWord.capitalised(timed.vehicle)) is at the \(VehicleWord.boardingPlace(timed.vehicle))"
                                 : "\(VehicleWord.capitalised(timed.vehicle)) is here")
                                .font(style.f(12, .bold)).foregroundColor(style.warn)
                        } else if state == .next {
                            Text("Next stop · \(timed.vehicle) on its way").font(style.f(12, .bold)).foregroundColor(style.warn)
                        }
                    }
                    Spacer()
                    timeLabel(call, state: state, isEnd: isEnd, style)
                }
                .padding(.horizontal, 6)
                .frame(minHeight: i == 0 ? 46 : 38)
                .background(state == .here || state == .next ? style.highlightRow : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// A stop already called at shows when the train actually got there,
    /// with no estimate mark; until then, the live or estimated time.
    @ViewBuilder
    private func timeLabel(_ call: TrainProgress.Call, state: TrainProgress.CallState, isEnd: Bool, _ style: LCStyle) -> some View {
        if state == .passed || (state == .here && call.actual != nil) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                if let actual = call.actual {
                    Text(DepartureFormatting.clockTime(from: actual)).font(style.f(15, isEnd ? .bold : .regular)).monospacedDigit()
                }
            }
            .foregroundColor(style.tokens.muted)
            .accessibilityLabel(call.actual.map { "Called at \(DepartureFormatting.clockTime(from: $0))" } ?? "Passed")
        } else {
            Text((call.exact ? "" : "~") + DepartureFormatting.clockTime(from: call.time))
                .font(style.f(15, isEnd ? .bold : .regular))
                .foregroundColor(isEnd ? style.tokens.ink : style.tokens.muted)
                .monospacedDigit()
        }
    }

    /// "Southeastern · towards Slade Green · 5 stops". For the train you
    /// board, "towards" is that train's own destination from the board;
    /// TfL's leg lists every terminus the line can run to, and the first
    /// of those (Cannon Street) is not necessarily this train's.
    private func towards(_ leg: JourneyLeg, legIndex: Int) -> String {
        let stopCount = leg.stops?.count ?? 0
        var parts = [leg.label]
        if legIndex == boardLegIndex, let destination = departure?.destination, !destination.isEmpty {
            parts.append("towards \(lcDisplayName(destination))")
        } else if let direction = bestDirection(leg), !direction.isEmpty {
            parts.append("towards \(lcDisplayName(direction))")
        }
        if stopCount > 0 { parts.append(stopCount == 1 ? "1 stop" : "\(stopCount) stops") }
        return parts.joined(separator: " · ")
    }

    /// Of the termini TfL lists for a leg, the one the leg itself ends at
    /// if it is a terminus; otherwise the first.
    private func bestDirection(_ leg: JourneyLeg) -> String? {
        let directions = leg.directions ?? []
        if let end = leg.to.map(TripPlan.placeKey),
           let match = directions.first(where: { TripPlan.placeKey($0) == end }) { return match }
        return directions.first
    }
}


// MARK: - Tracker map pieces (2026-10-07)
//
// Shared by JourneyView and LineTimelineView: the name bubble on every
// stop, the rule that decides which bubbles fit at the current zoom, and
// the vehicle marker whose halo says what the train is doing.

/// What a stop is to this trip; decides its dot and bubble styling.
enum StopRole { case origin, change, destination, mine, intermediate }

/// Where the vehicle is relative to one stop.
enum StopProgress { case passed, here, next, ahead }

/// A station dot with its name in a bubble above it.
struct StopMarkView: View {
    let name: String
    let role: StopRole
    let progress: StopProgress
    let lineColor: Color
    let showBubble: Bool
    let dark: Bool
    /// Placed under the dot instead of above it, to clear a neighbour.
    var bubbleBelow = false
    /// The last stop while the vehicle is on its final approach (or there):
    /// a red halo radiates from it to draw the eye (JB, 2026-10-11 17:54).
    var attention = false
    /// The last stop of the line: its bubble has a black outline whatever
    /// its role (JB, 2026-10-11 17:54).
    var lastStop = false
    /// What is at the stop: "train", "bus"... (R392; never a hard-coded "train").
    var noun = "train"

    static let bubbleHeight: CGFloat = 22

    /// With the vehicle sitting on this stop, its name rides above the
    /// vehicle marker instead of under it.
    private var gap: CGFloat { progress == .here ? 26 : 4 }

    var body: some View {
        VStack(spacing: gap) {
            if showBubble && !bubbleBelow { bubble.transition(.opacity) }
            dot.background { if attention { AttentionHalo() } }
            if showBubble && bubbleBelow { bubble.transition(.opacity) }
        }
        // Keep the dot - not the bubble - on the coordinate.
        .offset(y: showBubble ? (bubbleBelow ? 1 : -1) * (Self.bubbleHeight + gap) / 2 : 0)
        .animation(.easeInOut(duration: 0.2), value: showBubble)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private var isKey: Bool { role != .intermediate }
    private var isLive: Bool { progress == .here || progress == .next }
    private var passedGrey: Color { Color(hex: "#9AA0A8") }

    private var bubbleFill: Color {
        switch role {
        case .origin, .mine: return Color(hex: "#14171C")
        case .destination: return lineColor
        default: return dark ? Color(hex: "#2C2C2E") : .white
        }
    }

    /// The last stop's bubble has a black outline (JB, 2026-10-11 17:54);
    /// the stop the vehicle is at or heading to has the orange one.
    private var bubbleStroke: Color {
        if role == .destination || lastStop { return .black }
        return isLive ? Color(hex: "#FF9A4D") : Color.black.opacity(dark ? 0 : 0.06)
    }

    private var bubbleStrokeWidth: CGFloat {
        role == .destination || lastStop ? 1.5 : (isLive ? 1.5 : 0.5)
    }

    private var bubbleText: Color {
        switch role {
        case .origin, .mine, .destination: return .white
        default:
            if progress == .passed { return dark ? Color(hex: "#8E8E93") : Color(hex: "#7A808A") }
            return dark ? .white : Color(hex: "#1D232B")
        }
    }

    private var bubble: some View {
        HStack(spacing: 4) {
            if role == .destination {
                Image(systemName: "flag.checkered").font(.system(size: 9, weight: .bold))
            } else if progress == .passed && role == .intermediate {
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy))
            }
            Text(name)
                .font(.system(size: isKey ? 12 : 11, weight: isKey || isLive ? .bold : .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(bubbleText)
        .padding(.horizontal, 8)
        .frame(height: Self.bubbleHeight)
        .background(Capsule().fill(bubbleFill))
        .overlay(Capsule().stroke(bubbleStroke, lineWidth: bubbleStrokeWidth))
        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
        .fixedSize()
    }

    @ViewBuilder
    private var dot: some View {
        switch role {
        case .origin, .mine:
            Circle().fill(Color(hex: "#14171C")).frame(width: 14, height: 14)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
        case .destination:
            Circle().fill(lineColor).frame(width: 16, height: 16)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
        case .change:
            Circle().fill(.white).frame(width: 13, height: 13)
                .overlay(Circle().stroke(progress == .passed ? passedGrey : lineColor, lineWidth: 3))
        case .intermediate:
            Circle().fill(progress == .here ? Color(hex: "#FF9A4D") : .white).frame(width: 10, height: 10)
                .overlay(Circle().stroke(progress == .passed ? passedGrey : lineColor, lineWidth: 2.5))
        }
    }

    private var accessibility: String {
        switch progress {
        case .passed: return "\(name), passed"
        case .here: return "\(name), the \(noun) is here"
        case .next: return "\(name), next stop"
        case .ahead: return name
        }
    }
}

/// Picks which stop bubbles to draw at the current zoom: most important
/// first, and any bubble that would overlap one already placed waits
/// until the map is zoomed in far enough to fit it (as Apple Maps does
/// with its own labels).
enum BubbleDeclutter {
    enum Side { case above, below }

    /// "All stops" mode: every bubble is drawn; each goes above its dot
    /// unless that overlaps one already placed and below is clear.
    static func placeAll(_ items: [Item], region: MKCoordinateRegion?, size: CGSize,
                         avoiding obstacles: [Coordinate] = []) -> [String: Side] {
        guard let region, size.width > 0, size.height > 0 else {
            return Dictionary(uniqueKeysWithValues: items.map { ($0.id, Side.above) })
        }
        let west = region.center.longitude - region.span.longitudeDelta / 2
        let top = mercatorY(region.center.latitude + region.span.latitudeDelta / 2)
        let bottom = mercatorY(region.center.latitude - region.span.latitudeDelta / 2)
        func project(_ c: Coordinate) -> CGPoint {
            CGPoint(x: (c.longitude - west) / max(region.span.longitudeDelta, 1e-9) * size.width,
                    y: (top - mercatorY(c.latitude)) / max(top - bottom, 1e-9) * size.height)
        }
        var placed: [CGRect] = obstacles.map { let p = project($0); return CGRect(x: p.x - 22, y: p.y - 18, width: 44, height: 36) }
        var result: [String: Side] = [:]
        let ordered = items.enumerated().sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        for (_, item) in ordered {
            let p = project(item.coordinate)
            let width = CGFloat(item.text.count) * 6.4 + 22
            let above = CGRect(x: p.x - width / 2, y: p.y - 9 - StopMarkView.bubbleHeight, width: width, height: StopMarkView.bubbleHeight).insetBy(dx: -2, dy: -1)
            let below = CGRect(x: p.x - width / 2, y: p.y + 9, width: width, height: StopMarkView.bubbleHeight).insetBy(dx: -2, dy: -1)
            if placed.contains(where: { $0.intersects(above) }) && !placed.contains(where: { $0.intersects(below) }) {
                result[item.id] = .below
                placed.append(below)
            } else {
                result[item.id] = .above
                placed.append(above)
            }
        }
        return result
    }

    struct Item {
        let id: String
        let coordinate: Coordinate
        let text: String
        /// 0 = always shown; higher = dropped first.
        let priority: Int
    }

    private static func mercatorY(_ lat: Double) -> Double {
        let r = lat * .pi / 180
        return log(tan(.pi / 4 + r / 2))
    }

    static func visible(_ items: [Item], region: MKCoordinateRegion?, size: CGSize,
                        avoiding obstacles: [Coordinate] = [], labelsBelow: Bool = false) -> Set<String> {
        guard let region, size.width > 0, size.height > 0 else {
            return Set(items.filter { $0.priority == 0 }.map(\.id))
        }
        let west = region.center.longitude - region.span.longitudeDelta / 2
        let top = mercatorY(region.center.latitude + region.span.latitudeDelta / 2)
        let bottom = mercatorY(region.center.latitude - region.span.latitudeDelta / 2)
        guard region.span.longitudeDelta > 0, top != bottom else { return [] }

        func project(_ c: Coordinate) -> CGPoint {
            CGPoint(x: (c.longitude - west) / region.span.longitudeDelta * size.width,
                    y: (top - mercatorY(c.latitude)) / (top - bottom) * size.height)
        }
        // The vehicle marker is kept clear of every bubble but the
        // stop it is at or heading to.
        var placed: [CGRect] = obstacles.map { c in
            let p = project(c)
            // Stations map: the selected station's callout sits above it.
            return labelsBelow ? CGRect(x: p.x - 85, y: p.y - 80, width: 170, height: 84)
                               : CGRect(x: p.x - 22, y: p.y - 18, width: 44, height: 36)
        }
        var shown = Set<String>()
        let ordered = items.enumerated().sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        for (_, item) in ordered {
            let point = project(item.coordinate)
            let x = point.x, y = point.y
            guard x > -40, x < size.width + 40, y > -10, y < size.height + 40 else { continue }
            let rect: CGRect
            if labelsBelow {
                // A station marker (glyph plate above the point) with its
                // name underneath, up to two lines of ~96 pt.
                let width = min(CGFloat(item.text.count) * 6.2, 96)
                rect = CGRect(x: x - max(width, 30) / 2, y: y - 30, width: max(width, 30), height: 30 + (item.text.count > 15 ? 30 : 16))
            } else {
                let width = CGFloat(item.text.count) * 6.4 + 22
                rect = CGRect(x: x - width / 2, y: y - 9 - StopMarkView.bubbleHeight,
                              width: width, height: StopMarkView.bubbleHeight).insetBy(dx: -3, dy: -2)
            }
            if item.priority > 0, placed.contains(where: { $0.intersects(rect) }) { continue }
            placed.append(rect)
            shown.insert(item.id)
        }
        return shown
    }
}

/// Red rings radiating from the last stop (JB, 2026-10-11 17:54: "a
/// radiating red halo to draw attention to it").
struct AttentionHalo: View {
    private let red = Color(hex: "#FF3B30")

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(red.opacity(0.18)).frame(width: 30, height: 30)
                ForEach(0..<3, id: \.self) { ring in
                    let p = (t / 2.0 + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(red.opacity(0.7 * (1 - p)), lineWidth: 2.5)
                        .frame(width: 22, height: 22)
                        .scaleEffect(1 + 1.6 * p)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct VehicleMarker: View {
    let symbol: String
    let lineColor: Color
    let phase: VehiclePhase
    /// Direction of travel on screen, degrees clockwise from up; nil
    /// when unknown.
    var heading: Double? = nil
    /// R167: the nose on the route ahead (from `HeadingNose.placement`); nil keeps the fixed nose on `heading`.
    var nose: HeadingNose.Placement? = nil
    /// Inverted colours (line-coloured plate, white glyph) on the final
    /// approach to the last stop (JB, 2026-10-11 17:54).
    var inverted = false
    /// Change 160 (R121): the rider is on board and their GPS is within ~30 m of the glyph: a soft blue halo round it
    /// stands in for the blue dot, and VoiceOver says "You're on this bus".
    var riderHalo = false
    /// "bus" / "train", for VoiceOver.
    var noun = "train"

    private let blue = Color(hex: "#0A84FF")
    private let orange = Color(hex: "#FF9A4D")
    private let red = Color(hex: "#FF5A5F")
    private let period: Double = 1.8

    /// Side-on train glyphs point right; flip them when travelling left.
    private var mirrored: Bool {
        guard let heading, symbol.hasPrefix("train.side") else { return false }
        return sin(heading * .pi / 180) < -0.05
    }

    var body: some View {
        ZStack {
            if riderHalo { RiderHaloView() }
            halo
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(inverted ? lineColor : .white)
                .frame(width: 30, height: 24)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(inverted ? .white : lineColor, lineWidth: 3))
                .shadow(color: .black.opacity(0.3), radius: 2.5, y: 1.5)
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(inverted ? .white : Color(hex: "#14171C"))
                .scaleEffect(x: mirrored ? -1 : 1, y: 1)
            // The nose (Change 160, R130, JB's option 3): a white chevron on a small dark disc at the glyph's leading
            // edge, turned to the heading. It reads on the red line, grey trail, parks and the dark map, where the
            // old small red arrowhead vanished on the red route line. Clear of the plate, so the glyph stays whole.
            // R167: at the default zoom it sits on the route ahead and turns with it, not straight on past a bend.
            if let nose {
                HeadingNoseView(rotation: nose.rotation, centre: nose.centre)
            } else if let heading, let rotation = HeadingNose.rotation(bearing: heading, cameraHeading: 0) {
                HeadingNoseView(rotation: rotation)
            }
        }
        .frame(width: 76, height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    /// What VoiceOver says for the glyph (the nose is decorative).
    var label: String {
        if let onIt = RiderMarker.spokenLabel(riderHalo ? .halo : .dot, noun: noun) { return onIt }
        let n = noun.lowercased()
        switch phase {
        case .moving: return "Your \(n), moving"
        case .finalApproach: return "Your \(n), approaching your last stop. Get ready to leave the \(n)"
        case .stopped: return "Your \(n), stopped at a \(n == "bus" ? "stop" : "station")"
        case .departing: return "Your \(n), at the departure stop"
        case .arrived: return "Your \(n), at your last stop"
        }
    }

    private func ripples(_ color: Color, disc: Color) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    let p = (t / period + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(color.opacity(0.6 * (1 - p)), lineWidth: 2.5)
                        .frame(width: 40, height: 40)
                        .scaleEffect(1 + 0.85 * p)
                }
                Circle().fill(disc).frame(width: 40, height: 40)
            }
        }
    }

    @ViewBuilder
    private var halo: some View {
        switch phase {
        case .moving, .finalApproach:
            Circle().fill(orange.opacity(0.3)).frame(width: 44, height: 44)
        case .stopped:
            ripples(orange, disc: orange.opacity(0.3))
        case .departing:
            ripples(blue, disc: blue).shadow(color: blue.opacity(0.5), radius: 6)
        case .arrived:
            ripples(red, disc: red.opacity(0.35))
        }
    }
}

/// Change 160 (R121): the rider on board, drawn as a soft halo round the glyph instead of a blue dot over it.
/// Concentric fading system location blue, from under the plate out to nothing at 46 pt: no hard edge. Static, so
/// nothing moves with Reduce Motion on (or off).
struct RiderHaloView: View {
    var body: some View {
        let blue = Color(uiColor: .systemBlue)
        let inner = RiderMarker.haloInnerRadius / RiderMarker.haloOuterRadius
        Circle()
            .fill(RadialGradient(stops: [
                .init(color: blue.opacity(0.30), location: 0),
                .init(color: blue.opacity(0.24), location: inner),
                .init(color: blue.opacity(0.10), location: (inner + 1) / 2),
                .init(color: blue.opacity(0), location: 1),
            ], center: .center, startRadius: 0, endRadius: RiderMarker.haloOuterRadius))
            .frame(width: RiderMarker.haloOuterRadius * 2, height: RiderMarker.haloOuterRadius * 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Change 160 (R130): the direction-of-travel nose. Near-black disc, white border, white chevron (round caps),
/// turned to `rotation` (degrees clockwise from screen-up) and set at the glyph's leading edge, or at `centre` on the
/// route ahead (R167). Sizes from `HeadingNose` (R167: 75% of R130's).
struct HeadingNoseView: View {
    let rotation: Double
    var centre: RouteOffset.PlanarPoint? = nil

    var body: some View {
        let c = centre ?? HeadingNose.centre(rotation: rotation) ?? RouteOffset.PlanarPoint(x: 0, y: -HeadingNose.distance)
        ZStack {
            Circle().fill(Color(hex: "#111316"))
            Circle().strokeBorder(Color.white, lineWidth: HeadingNose.borderWidth)
            NoseChevron()
                .stroke(Color.white, style: StrokeStyle(lineWidth: HeadingNose.chevronStroke, lineCap: .round, lineJoin: .round))
                .frame(width: HeadingNose.chevronWidth, height: HeadingNose.chevronHeight)
                .offset(y: -0.5 * HeadingNose.scale)
        }
        .frame(width: HeadingNose.discDiameter, height: HeadingNose.discDiameter)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
        .rotationEffect(.degrees(rotation))
        .offset(x: c.x, y: c.y)
        .accessibilityHidden(true)
    }
}

/// An upward chevron (^) filling its frame.
struct NoseChevron: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

enum MapFollow {
    /// True once `point` is more than `margin` (fraction of the span)
    /// from the centre of `region`.
    static func needsPan(_ point: Coordinate, in region: MKCoordinateRegion, margin: Double = 0.35) -> Bool {
        let dLat = abs(point.latitude - region.center.latitude) / max(region.span.latitudeDelta, 1e-9)
        let dLon = abs(point.longitude - region.center.longitude) / max(region.span.longitudeDelta, 1e-9)
        return dLat > margin || dLon > margin
    }
}
