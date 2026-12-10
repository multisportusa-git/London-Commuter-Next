import Domain
import Presentation
import Application
import LookFeature
import CoreLocation
import MapKit
import SwiftUI

// Drill-down screen reached by tapping a board row's route/destination:
// a vertical timeline of the line's stations, with the monitored station
// picked out as a larger bubble carrying the next-arrival detail, and an
// approximate "train is around here" indicator. Backed by the broker's
// `/v1/lines/{id}/sequence` endpoint. New feature, 2026-10-04.
struct LineTimelineView: View {
    let station: Station
    let departure: Departure
    /// Change 163 (R108, R124): what the app knows of where the rider gets off (the one-off trip, the commute, the
    /// planned journey). Resolved against this run's stops in CommuterCore (`AlightResolver`); empty: unknown.
    var alightHints: [AlightCandidate] = []

    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    /// Cycle 1 PR-C: Labs `newTrip` hands "I'm on this" to the new trip session and closes this tracker.
    @Environment(\.tripBridge) private var tripBridge
    /// Wiring PR (Change 120): while a trip session runs this tracker starts no GPS, ride recording or polls of its
    /// own (the session does); it shows the route read-only under "Trip in progress · Open". Off: today's tracker.
    @Environment(\.tripRoot) private var tripRoot
    @Environment(\.dismiss) private var dismiss
    @State private var sequence: LineSequence?
    @State private var calls: [VehicleCall]?
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// National Rail has no TfL route sequence, so its tracker is built
    /// from the Journey Planner instead: this station to the train's
    /// destination, on that operator.
    @State private var railTrip: Trip?
    @State private var railRoute: JourneyRoute?
    /// Last TfL prediction seen at each stop (by stop id). Once the
    /// vehicle has called somewhere TfL stops predicting it there, and
    /// this is the time it got in.
    @State private var lastPredicted: [String: Date] = [:]
    /// Holds each stop's predicted time steady between fetches, so a minute flip or a few seconds of revision
    /// doesn't pull the drawn vehicle back (R12).
    @State private var predictionSmoother: PredictionSmoother?
    @State private var mapRegion: MKCoordinateRegion?
    /// The road line and each stop's place on it (Change 50): TfL's line
    /// smoothed at first, Apple's road once it has been worked out.
    @State private var geometry: RouteGeometry?
    /// Smooth motion between TfL's updates, stepped by the map every frame.
    @StateObject private var motion = TrackerMotion()
    /// Continuous GPS while this screen is open (Change 17).
    /// Made once per view (as `@StateObject` did): the model is `@Observable`, the holder only keeps it.
    @StateObject private var tripLocationHolder = OnceHolder { AppAmbient.makeContinuousLocation() }
    private var tripLocation: ContinuousLocation { tripLocationHolder.value }
    private var recorder: RideRecorder { AppAmbient.recorder }  // @Observable: reads in body are tracked
    @State private var onBoard = OnBoardDetector()
    @State private var lastEstimateLog = Date.distantPast
    @State private var recorderStoppedByHand = false
    /// "I'm on this" tapped while the vehicle is this far away (F2).
    @State private var refusedGap: Double?
    /// The last fix good enough to place the vehicle (Change 100, F5; Change 160: 50 m for a bus, 100 m for rail).
    /// In a tunnel the newest fixes are 400-2000 m vague, and a train is carried on from this.
    @State private var lastGoodFix: LocationFix?
    /// Fixed start for the 1-second tick, so a redraw doesn't restart it.
    @State private var tickStart = AppAmbient.now()
    /// On screen (between onAppear and onDisappear): a trip ending while this tracker is hidden doesn't restart it.
    @State private var isVisible = false
    /// Change 163: at / got off at the rider's stop (CommuterCore `AlightWatch`).
    @State private var alightWatch = AlightWatch()

    private var isBus: Bool { departure.mode == "bus" }
    /// No double tracking: a trip session is running (Labs `newTrip` on). Always false with the flag off.
    private var tripRunning: Bool { tripRoot?.suppressesLegacyTracking == true }
    private var vehicleNoun: String { isBus ? "Bus" : "Train" }

    /// Every TfL line has a route sequence - buses included, keyed by
    /// their route number. Only National Rail operators have none.
    private var lineID: String? {
        if let id = LineColors.tflLineID(for: departure.line) { return id }
        return isBus ? departure.line.lowercased() : nil
    }

    private var lineColor: Color {
        Color(hex: TransitPalette.identityHex(line: departure.line, mode: departure.mode))
    }

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        Group {
            if isLoading {
                ProgressView().tint(style.tokens.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lineID == nil, let railTrip, let railRoute {
                JourneyView(trip: railTrip, route: railRoute, departure: departure, plan: TripPlan(routes: [railRoute]), showsTripRow: false)
            } else if lineID == nil {
                message(errorMessage ?? "Couldn't work out the route for this \(departure.line) service to \(lcDisplayName(departure.destination)).", style)
            } else if let errorMessage {
                VStack(spacing: 12) {
                    message(errorMessage, style)
                    Button("Retry") { Task { await load() } }
                        .font(style.f(15, .bold)).foregroundColor(style.tokens.accent)
                }
            } else if let sequence, !sequence.stations.isEmpty {
                TimelineView(.periodic(from: tickStart, by: 1)) { context in
                    // The real clock, not the timeline entry's date: a redraw
                    // between ticks (a map pan, new TfL data, a GPS fix) would
                    // otherwise step the motion's clock backwards and the next
                    // tick would move the bus a second's worth in one frame
                    // (Change 58, the fix Change 57 made in JourneyView).
                    let track = tick(sequence, at: Self.trackingNow(AppAmbient.now()))
                    tracker(track, style)
                        .onChange(of: context.date) {
                            logEstimate(track)
                        }
                }
            } else {
                message("No route data for this stop on \(departure.line).", style)
            }
        }
        .tripInProgressInset()
        .background(style.tokens.background.ignoresSafeArea())
        .navigationTitle(isBus ? "Route \(departure.line)" : departure.line)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 8) {
                    recorderMenu(style)
                    LockButton(activeColor: style.tokens.accent, inactiveColor: style.tokens.muted)
                }
            }
        }
        .alert("Not this \(vehicleNoun.lowercased())?", isPresented: Binding(get: { refusedGap != nil }, set: { if !$0 { refusedGap = nil } })) {
            Button("I'm on it anyway") {
                if handOverToTripSession() { refusedGap = nil; return }
                onBoard.confirm()
                recorder.log("onBoard", ["mode": "confirmed", "by": "rider-override", "gap": Int(refusedGap ?? 0)])
                refusedGap = nil
            }
            Button("Cancel", role: .cancel) { refusedGap = nil }
        } message: {
            Text("This \(vehicleNoun.lowercased()) is \(Self.distanceText(refusedGap ?? 0)) from you. The one at your stop is probably an earlier \(vehicleNoun.lowercased()): go back and pick it from the board.")
        }
        .onAppear {
            isVisible = true
            if !tripRunning { startTracking() }
        }
        .onDisappear {
            isVisible = false
            stopTracking()
        }
        // Change 160 review: no background updates, so a fix from before the app went away is no evidence of where
        // the rider is once it is back (it was held as "not moving" minutes later).
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { tripLocation.appWentToBackground() }
            if phase == .active { tripLocation.appBecameActive() }
        }
        // A trip session started or ended while this screen is open: hand GPS and recording over, or take them back.
        // Live data from before the trip is dropped, never left to age on screen as if live (read-only, no polls).
        .onChange(of: tripRunning) { _, running in
            if running {
                // Its own GPS goes; a ride recording stays (the trip's owner, `TripRideRecording`, holds it).
                stopTracking()
                calls = nil
                predictionSmoother = nil
                lastPredicted = [:]
            } else if isVisible {
                startTracking()
            }
        }
        // Only when a new fix arrives. (An onReceive on `$location` here
        // re-subscribed on every redraw, replayed the last fix and wrote
        // state, which redrew again: the screen froze once the route had
        // loaded. Found on the phone 2026-10-10 04:03.)
        .onChange(of: tripLocation.location) { _, location in
            riderFixArrived(location)
        }
        .task(id: sequence?.lineId) {
            await refineLine()
        }
        .task(id: "\(scenePhase == .active)|\(tripRunning)") {
            await pollVehicleCalls()
        }
    }

    /// v4's `.task` body, unchanged (split out so the compiler can check it).
    private func refineLine() async {
        guard let sequence, let base = geometry, base.source != .road, base.source != .plannerTrack,
              base.source != .networkTrack else { return }
        // Buses: the road, from Apple Maps. Rail (tube, DLR, Overground,
        // Elizabeth line, tram): the track, from TfL's Journey Planner
        // (Change 100; TfL's own line shape is only the stations).
        let line: [Coordinate]?
        if isBus {
            line = await AppAmbient.refineRoad(sequence, base)
        } else {
            line = await Self.plannerTrack(for: sequence, line: departure.line, mode: departure.mode)
        }
        guard let line, !Task.isCancelled else { return }
        let refined = RouteGeometry.build(sequence: sequence, refined: line, refinedSource: isBus ? .road : .plannerTrack)
        // Same place relative to the stops on the new line: no jump.
        // Both sides in the track's own orientation and stop list.
        if let current = motion.track {
            let now = Self.trackingNow(AppAmbient.now())
            let next = RouteTrack(sequence: sequence, calls: calls, lastPredicted: lastPredicted, departure: departure,
                                  monitoredId: station.id, monitoredName: station.name, isBus: isBus, now: now,
                                  geometry: refined, alight: alightHints)
            if next.reversed == current.reversed {
                motion.driver.remap(oldStops: current.chainage, newStops: next.chainage)
                motion.driver.update(nil, at: now)                // no stepping toward an old-line target
                motion.track = next
            } else {
                motion.driver.reset()
            }
        }
        geometry = refined
        recorder.log("geometry", ["source": refined.source.rawValue, "points": refined.path.coordinates.count])
    }

    /// The tracker's own polls while it is on screen (v4's `.task` body, unchanged).
    private func pollVehicleCalls() async {
        guard scenePhase == .active else { return }
        // Rail has no sequence: load its plan once only. Reloading on
        // every return to the app could pick another train and reset the
        // drawn one (field test 2026-10-13: it reversed at Westcombe
        // Park, Change 100).
        if sequence == nil && railRoute == nil { await load() }
        // A trip session polls this run: the route stays, read-only, without polls of its own.
        guard !tripRunning else { return }
        while !Task.isCancelled {
            if let vehicleId = departure.vehicleId, !vehicleId.isEmpty {
                if let raw = await AppAmbient.broker.fetchVehicleCalls(vehicleId: vehicleId, line: departure.line) {
                    var smoother = predictionSmoother ?? PredictionSmoother(mode: departure.mode, policy: .motion)
                    let fetched = smoother.ingest(raw, vehicle: vehicleId)
                    predictionSmoother = smoother
                    calls = fetched
                    recorder.logCalls(raw)
                    for call in fetched {
                        if let date = DepartureFormatting.date(fromISO8601: call.expectedAt) { lastPredicted[call.stopId] = date }
                    }
                    #if DEBUG
                    print("[LC-VERIFY] vehicle calls OK vehicle=\(vehicleId) count=\(fetched.count)")
                    #endif
                }
            }
            try? await Task.sleep(nanoseconds: 15_000_000_000)
        }
    }

    /// v4's handler for a new rider fix, unchanged (split out so the compiler can check it).
    private func riderFixArrived(_ location: LocationFix?) {
        // A trip session is tracking: no on-board detection here (never two answers to "am I on it?").
        guard !tripRunning else { return }
        if let location, isGoodFix(location) { lastGoodFix = location }
        guard let location, let sequence else { return }
        let fix = RiderFix(location)
        let track = makeTrack(sequence, now: Self.trackingNow(AppAmbient.now()), useRider: false)
        noteAlight(sequence, tfl: track, fix: fix)
        var detector = onBoard
        detector.update(rider: fix, onPath: track.path.project(fix.coordinate), vehicleChainage: track.vehicleChainage,
                        vehicleIsLive: track.isLive, reversed: track.reversed, offRouteLimit: isBus ? 120 : 400, now: AppAmbient.now())
        guard detector != onBoard else { return }
        let changedMode = detector.mode != onBoard.mode
        let changedDoubt = detector.doubt != onBoard.doubt
        onBoard = detector
        if changedMode { recorder.log("onBoard", ["mode": "\(detector.mode)", "by": "auto"]) }
        if changedDoubt, let doubt = detector.doubt { recorder.log("onBoardDoubt", ["doubt": "\(doubt)"]) }
    }

    private static func trackingNow(_ date: Date) -> Date {
        #if DEBUG
        if let offset = AppAmbient.launch.double(.qaTrainOffset) {
            return date.addingTimeInterval(offset)
        }
        #endif
        return date
    }

    private func message(_ text: String, _ style: LCStyle) -> some View {
        Text(text).font(style.f(15)).foregroundColor(style.tokens.muted)
            .multilineTextAlignment(.center).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Tracker

    private func tracker(_ track: RouteTrack, _ style: LCStyle) -> some View {
        VStack(spacing: 0) {
            trackMap(track, style)
                .frame(height: 260)
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 6) {
                        Image(systemName: isBus ? "bus.doubledecker.fill" : "tram.fill").font(.system(size: 11, weight: .bold))
                        Text(track.headline(noun: vehicleNoun)).font(style.f(12, .bold)).lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Capsule().fill(isBus ? Color(hex: "#B91C1C") : Color(hex: "#14171C")))
                    .padding(.trailing, 10).padding(.bottom, 30)
                }
                .overlay(alignment: .topLeading) { if !isBus { RailTrackCredit() } }
                .overlay(alignment: .topTrailing) {
                    // Change 160 (R131): the map was moved by hand, so it stopped following the bus; this resumes.
                    if motion.showsRecentre {
                        Button { motion.recentre() } label: {
                            Label("Re-centre", systemImage: "location.fill")
                                .font(style.f(13, .bold))
                                .foregroundColor(style.tokens.ink)
                                .padding(.horizontal, 12).frame(minHeight: 34)
                                .background(Capsule().fill(style.tokens.surface))
                                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                        }
                        .accessibilityHint("Follows the \(vehicleNoun.lowercased()) on the map again")
                        .disabled(settings.isLocked)                    // lock: scrolling and the lock only
                        .padding(10)
                    }
                }
            VStack(alignment: .leading, spacing: 8) {
                // Fixed header: which bus, where its position comes from, and
                // the on-board control. Kept out of the scrolling list, which
                // auto-scrolls to the bus and used to hide it (Change 17).
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(style.tokens.divider).frame(width: 36, height: 5).frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        IdentityChip(line: departure.line, mode: departure.mode, style: style)
                        VStack(alignment: .leading, spacing: 1) {
                            // R168 (Change 183): TfL's sign word alone (regular), else the worked-out bound in italics
                            // with its needle; the view the new screens use, never "[WB]".
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("towards \(lcDisplayName(departure.destination))")
                                if let direction = headerDirection(track) {
                                    Text("·").accessibilityHidden(true)
                                    // The direction keeps its width; a long destination shrinks first.
                                    TripDirectionText(TripDirectionModel(direction)).legacyBoundFace(style, 16, .bold).layoutPriority(1)
                                }
                            }
                            .font(style.f(16, .bold)).foregroundColor(style.tokens.ink).lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityElement(children: .combine)
                            if let where_ = boardingPlace {
                                Text(where_).font(style.f(12, .semibold)).foregroundColor(style.tokens.ink).lineLimit(1)
                            }
                            Text(sourceLine(track))
                                .font(style.f(12)).foregroundColor(style.tokens.muted).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    // Change 163 review: "On board" never shows beside "You got off at X" ("I'm still on" brings it back).
                    if !alightWatch.gotOff { onBoardRow(track, style) }
                    alightBanner(track, style)
                }
                .padding(.horizontal, 16).padding(.top, 10)
                Divider().overlay(style.tokens.divider)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(track.stops.enumerated()), id: \.offset) { index, stop in
                                stopRow(track, index, stop, style).id(index)
                            }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 28)
                    }
                    .onAppear {
                        if let focus = track.focusIndex, focus > 1 { proxy.scrollTo(focus - 1, anchor: .top) }
                    }
                    // Follow the bus to each new stop, unless you've touched
                    // the list or map in the last 20 seconds.
                    .onChange(of: track.focusIndex) { _, focus in
                        guard let focus, focus > 1, AppAmbient.now().timeIntervalSince(motion.lastTouch) > 20 else { return }
                        withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(focus - 1, anchor: .top) }
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in motion.lastTouch = AppAmbient.now() })
                }
            }
            .background(style.tokens.surface)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20))
            .shadow(color: .black.opacity(0.12), radius: 8, y: -4)
            .padding(.top, -20)
        }
    }

    /// Near-black identities (National Rail, Overground mono fallback)
    /// vanish against the dark map tile, so lighten them there — the
    /// same correction `JourneyView.lineColor` uses.
    private func mapLineColor(_ style: LCStyle) -> Color {
        let hex = TransitPalette.identityHex(line: departure.line, mode: departure.mode)
        if style.isDark, TransitPalette.luminance(hex) < 0.08 { return Color(hex: "#E8E6DF") }
        return Color(hex: hex)
    }

    private func role(_ track: RouteTrack, _ index: Int) -> StopRole {
        if index == track.monitoredIndex { return .mine }
        if index == track.stops.count - 1 { return .destination }
        return .intermediate
    }

    private func stopProgress(_ state: RouteTrack.StopState) -> StopProgress {
        switch state {
        case .passed: return .passed
        case .here: return .here
        case .next: return .next
        case .ahead: return .ahead
        }
    }

    private func trackMap(_ track: RouteTrack, _ style: LCStyle) -> some View {
        let color = mapLineColor(style)
        // The travelled trail: dark grey, so it doesn't blend with the
        // map's light grey roads (JB, 2026-10-11 18:31). On the dark map,
        // where roads are dark, a mid grey stands out instead.
        let passedGrey = style.isDark ? Color(hex: "#8A9099") : Color(hex: "#4A4F57")
        // Frame the stretch that matters: from the vehicle to your stop.
        let focus = track.focusCoordinates.isEmpty ? track.routeLine : track.focusCoordinates
        let lastIndex = track.stops.count - 1
        let attention = track.phase == .finalApproach || track.phase == .arrived
        // Stops are drawn where they sit on the line the bus moves along
        // (Change 50), so a bus at a stop is on its dot.
        func place(_ index: Int) -> Coordinate? {
            (track.snappedStops.indices.contains(index) ? track.snappedStops[index] : nil) ?? track.stops[index].coordinate
        }
        let items: [BubbleDeclutter.Item] = track.stops.indices.compactMap { index in
            guard let coordinate = place(index) else { return nil }
            let state = track.state(index)
            let priority: Int
            if state == .here || state == .next { priority = 0 }
            else if index == track.monitoredIndex { priority = 1 }
            else if index == lastIndex { priority = 2 }
            else if state == .passed { priority = 4 }
            else { priority = 3 }
            return BubbleDeclutter.Item(id: "\(index)", coordinate: coordinate, text: lcDisplayName(track.stops[index].name), priority: priority)
        }
        return GeometryReader { geo in
            let keep: Set<String> = settings.routeLabelsAllStops ? Set(items.map(\.id)) : Set(track.stops.indices.filter { index in
                let state = track.state(index)
                return index == 0 || index == lastIndex || index == track.monitoredIndex || state == .here || state == .next
            }.map { "\($0)" })
            let sides = BubbleDeclutter.placeAll(items.filter { keep.contains($0.id) }, region: mapRegion, size: geo.size,
                                                 avoiding: track.vehicleCoordinate.map { [$0] } ?? [])
            let marks: [TrackerStopMark] = track.stops.indices.compactMap { index in
                guard let coordinate = place(index) else { return nil }
                return TrackerStopMark(id: index, coordinate: coordinate.cl, name: lcDisplayName(track.stops[index].name),
                                       role: role(track, index), progress: stopProgress(track.state(index)),
                                       showBubble: sides["\(index)"] != nil, bubbleBelow: sides["\(index)"] == .below,
                                       attention: attention && index == lastIndex, lastStop: index == lastIndex)
            }
            RouteTrackerMap(track: track, motion: motion, stops: marks,
                            lineColor: UIColor(color), passedColor: UIColor(passedGrey),
                            casingColor: style.isDark ? UIColor(Color(hex: "#1C1C1E")) : .white,
                            isDark: style.isDark,
                            vehicleSymbol: isBus ? "bus.doubledecker.fill" : (ModeBadge.forMode(departure.mode).symbol == "mappin" ? "tram.fill" : ModeBadge.forMode(departure.mode).symbol),
                            vehicleLineColor: color,
                            riderOnBoard: onBoard.isOnBoard && !tripRunning,
                            rider: tripLocation.location,
                            vehicleNoun: vehicleNoun,
                            initialFocus: focus.map(\.cl),
                            onRegionChange: { region in
                                // Once the map comes to rest: the bubble layout follows it.
                                if mapRegion.map({ abs($0.span.longitudeDelta - region.span.longitudeDelta) > 1e-6
                                    || abs($0.center.latitude - region.center.latitude) > 1e-6
                                    || abs($0.center.longitude - region.center.longitude) > 1e-6 }) ?? true {
                                    mapRegion = region
                                }
                            })
        }
    }


    private func stopRow(_ track: RouteTrack, _ index: Int, _ stop: LineStation, _ style: LCStyle) -> some View {
        let state = track.state(index)
        let mine = index == track.monitoredIndex
        let alight = index == track.alightIndex
        let note = AlightWatch.note(state, isBoarding: mine, isAlight: alight, onBoard: onBoard.isOnBoard && !alightWatch.gotOff)
        let color = mapLineColor(style)
        let highlight = state == .here || state == .next
        return VStack(spacing: 0) {
            if index > 0 { Divider().overlay(style.tokens.divider) }
            HStack(spacing: 12) {
                Group {
                    if mine || (alight && state != .passed) {
                        Circle().fill(style.tokens.ink).frame(width: 14, height: 14)
                    } else {
                        Circle().stroke(state == .passed ? style.tokens.muted : color, lineWidth: 2).frame(width: 9, height: 9)
                    }
                }
                .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(lcDisplayName(stop.name))
                        .font(style.f(15, mine || alight || highlight ? .bold : .regular))
                        .foregroundColor(state == .passed ? style.tokens.muted : style.tokens.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if let note {
                        Text(stopNoteText(note)).font(style.f(12, .bold))
                            .foregroundColor(note == .yourStop || note == .getOffHere ? style.tokens.accent : style.warn)
                    }
                }
                Spacer(minLength: 4)
                if let time = track.times[index], state != .passed {
                    Text((track.exact[index] ? "" : "~") + DepartureFormatting.clockTime(from: time))
                        .font(style.f(15, mine ? .bold : .regular))
                        .foregroundColor(mine ? style.tokens.ink : style.tokens.muted).monospacedDigit()
                } else if state == .passed, track.source == .estimated {
                    // Change 160 (R120): the clock alone never ticks a stop. With no live data and no GPS the stops
                    // behind the drawn bus are an estimate: their estimated time, marked, and no tick.
                    if let time = track.times[index] {
                        Text("~" + DepartureFormatting.clockTime(from: time))
                            .font(style.f(15)).foregroundColor(style.tokens.muted).monospacedDigit()
                            .accessibilityLabel("Estimated, about \(DepartureFormatting.clockTime(from: time))")
                    }
                } else if state == .passed {
                    // Called at: the time it actually got in, from TfL's
                    // last prediction before it arrived; no estimate mark.
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                        if let actual = lastPredicted[stop.id], actual <= AppAmbient.now() {
                            Text(DepartureFormatting.clockTime(from: actual)).font(style.f(15)).monospacedDigit()
                        }
                    }
                    .foregroundColor(style.tokens.muted)
                    .accessibilityLabel(lastPredicted[stop.id].map { "Called at \(DepartureFormatting.clockTime(from: $0))" } ?? "Passed")
                }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: mine || highlight ? 46 : 38)
            .background(highlight ? style.highlightRow : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
    }

    /// Change 163: the words under a stop's name. "You get off here" is the trip screen's own alighting marker.
    private func stopNoteText(_ note: AlightWatch.StopNote) -> String {
        switch note {
        case .vehicleHere: return "\(vehicleNoun) is here"
        case .vehicleHereGetOff: return "\(vehicleNoun) is here · \(CopyKey.tripMarkerAlight.text())"
        case .nextOnItsWay: return "Next stop · \(vehicleNoun.lowercased()) on its way"
        case .nextGetOff: return "Next stop · \(CopyKey.tripMarkerAlight.text())"
        case .yourStop: return "Your stop"
        case .getOffHere: return CopyKey.tripMarkerAlight.text()
        }
    }

    @MainActor
    private func load() async {
        guard let lineID else {
            await loadRail()
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            sequence = try await AppAmbient.broker.fetchLineSequence(lineId: lineID, stationId: station.id, towards: lcDisplayName(departure.destination))
            if let sequence {
                geometry = Self.railGeometry(sequence, isBus: isBus) ?? RouteGeometry.build(sequence: sequence)
                logSequence(sequence)
            }
            #if DEBUG
            print("[LC-VERIFY] sequence OK line=\(lineID) stops=\(sequence?.stations.count ?? 0) index=\(sequence?.stationIndex ?? -9)")
            #endif
        } catch let error as BrokerError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = "Unknown error: \(error.localizedDescription)"
        }
        isLoading = false
    }
}

extension LineTimelineView {
    /// Finds the train's destination, asks the Journey Planner for this
    /// station to there, and keeps the answer that actually uses this
    /// operator (preferring a direct one).
    @MainActor
    fileprivate func loadRail() async {
        let name = lcDisplayName(departure.destination)
        let key = TripPlan.placeKey(departure.destination)
        let found = (try? await AppAmbient.broker.searchStations(query: name)) ?? []
        guard let destination = found.first(where: { TripPlan.placeKey($0.name) == key && StationSearchCleanup.isNationalRailCRS($0.id) })
                ?? found.first(where: { TripPlan.placeKey($0.name) == key })
                ?? found.first else { return }
        guard let routes = try? await AppAmbient.broker.fetchJourneyRoutes(from: station.id, to: destination.id, modes: "rail"),
              !routes.isEmpty else { return }
        let line = TripPlan.lineKey(departure.line)
        func usesOperator(_ route: JourneyRoute) -> Bool {
            route.legs.first(where: { !$0.isWalking }).map { TripPlan.lineKey($0.lineName ?? $0.label) == line } ?? false
        }
        func changes(_ route: JourneyRoute) -> Int { route.legs.filter { !$0.isWalking }.count }
        guard let best = routes.filter(usesOperator).min(by: { changes($0) < changes($1) })
                ?? routes.min(by: { changes($0) < changes($1) }) else { return }
        railRoute = best
        railTrip = Trip(origin: station, destination: destination, direction: nil, reason: "")
        #if DEBUG
        print("[LC-VERIFY] rail tracker OK to=\(destination.id) legs=\(best.legs.count)")
        #endif
    }
}

// MARK: - Change 17: position, on board, recorder

extension LineTimelineView {
    /// The track for a moment. `useRider: false` gives the TfL-only
    /// position (what on-board detection compares the rider against).
    fileprivate func makeTrack(_ sequence: LineSequence, now: Date, useRider: Bool = true, displayChainage: Double? = nil) -> RouteTrack {
        RouteTrack(sequence: sequence, calls: calls, lastPredicted: lastPredicted, departure: departure,
                   monitoredId: station.id, monitoredName: station.name, isBus: isBus, now: now,
                   rider: useRider && !alightWatch.gotOff ? bestRiderFix.map(RiderFix.init) : nil,
                   onBoard: useRider && onBoard.isOnBoard && !alightWatch.gotOff,
                   geometry: geometry, displayChainage: displayChainage,
                   riderSince: VehicleMapPosition.since(latest: tripLocation.location?.timestamp, good: bestRiderFix?.timestamp,
                                                        failedAt: tripLocation.lastFailure, trackingSince: tripLocation.activeSince),
                   alight: alightHints)
    }

    /// Once a second (Change 50): the evidence (TfL's rules, or the rider's
    /// GPS) becomes the motion's target, and the screen is drawn from where
    /// the smoothly moving bus actually is, so the list, the headline and
    /// the map agree with the marker.
    fileprivate func tick(_ sequence: LineSequence, at now: Date) -> RouteTrack {
        let evidence = makeTrack(sequence, now: now)
        // A train can go faster than a bus (review, Change 50).
        let maxSpeed = isBus ? 16.0 : 40.0
        if motion.driver.motion.maxSpeed != maxSpeed { motion.driver = MotionDriver(maxSpeed: maxSpeed) }
        // The opening estimate (from the time due at your stop) giving way
        // to TfL's live figures the first time: place the bus, don't glide
        // it there. (A later blip back to the estimate and on to live again
        // glides: placing then could jump it backwards.)
        if !motion.hadLive, evidence.source == .live {
            motion.hadLive = true
            motion.driver.reset()
        }
        // The direction flipped (rail): positions are measured from the
        // other end now, so start again rather than glide across the line.
        if let was = motion.reversed, was != evidence.reversed { motion.driver.reset() }
        // On board, the vehicle is where you are (F2; Change 160, R120): placed there when the GPS takes over, and
        // whenever the drawn one has run more than 15 m ahead of you (it never glides backwards) or fallen far behind.
        // The GPS giving way to TfL's figures well behind: placed there rather than frozen (review, Change 100).
        if VehicleMapPosition.mustSnap(drawn: motion.driver.chainage, target: evidence.target, basis: evidence.basis,
                                       previous: motion.basis) {
            motion.driver.reset()
        }
        motion.basis = evidence.basis
        motion.reversed = evidence.reversed
        motion.clockOffset = Self.trackingNow(AppAmbient.now()).timeIntervalSince(AppAmbient.now())
        motion.source = evidence.source
        motion.driver.update(evidence.target, at: now)
        let shown = motion.driver.chainage.map { makeTrack(sequence, now: now, displayChainage: $0) } ?? evidence
        motion.track = shown
        return shown
    }

    /// Which source placed the vehicle, said plainly (Change 160, R120: "from your GPS" only when it is).
    fileprivate func sourceLine(_ track: RouteTrack) -> String { track.sourceLine(noun: vehicleNoun) }

    /// Good enough to place this vehicle with (Change 160: 50 m for a bus, 100 m for rail).
    fileprivate func isGoodFix(_ location: LocationFix) -> Bool {
        location.horizontalAccuracy > 0 && location.horizontalAccuracy <= VehicleMapPosition.goodAccuracy(isBus: isBus)
    }

    /// A rail line drawn on London's track, shipped with the app (Change 101):
    /// every stretch between its stations from the network. Nil for a bus, or
    /// when the network covers none of it (then the planner is asked).
    fileprivate static func railGeometry(_ sequence: LineSequence, isBus: Bool) -> RouteGeometry? {
        guard !isBus, let network = AppAmbient.railNetwork else { return nil }
        let run = network.track(ids: sequence.stations.map(\.id), coordinates: sequence.stations.map(\.coordinate))
        #if DEBUG
        print("[LC-VERIFY] rail network line=\(sequence.lineId) on track \(run.onTrack)/\(run.stretches) points=\(run.path.count)")
        #endif
        guard run.onTrack == run.stretches, run.stretches > 0, run.path.count > 1 else { return nil }
        return RouteGeometry.build(sequence: sequence, refined: run.path, refinedSource: .networkTrack)
    }

    /// A rail branch's own track (Change 100): one Journey Planner query from
    /// its first station to its last on this line. Kept for the session.
    @MainActor private static var trackCache: [String: [Coordinate]] = [:]

    @MainActor fileprivate static func plannerTrack(for sequence: LineSequence, line: String, mode: String) async -> [Coordinate]? {
        guard let first = sequence.stations.first, let last = sequence.stations.last, first.id != last.id else { return nil }
        let key = "\(sequence.lineId)|\(first.id)|\(last.id)"
        if let cached = trackCache[key] { return cached }
        guard let routes = try? await AppAmbient.broker.fetchJourneyRoutes(from: first.id, to: last.id,
                                                                             modes: RailTrack.plannerMode(mode)) else { return nil }
        let track = RailTrack.pick(routes: routes, lineId: sequence.lineId, lineName: line,
                                   stations: sequence.stations.map(\.coordinate))
        #if DEBUG
        print("[LC-VERIFY] rail track line=\(sequence.lineId) routes=\(routes.count) points=\(track?.count ?? 0)")
        #endif
        if let track { trackCache[key] = track }
        return track
    }

    /// The newest fix when it is good, else the last one that was (Change 160: a vague fix is no evidence, and with
    /// location turned off or denied there is none at all).
    fileprivate var bestRiderFix: LocationFix? {
        guard tripLocation.isAuthorized else { return nil }
        if let latest = tripLocation.location, isGoodFix(latest) { return latest }
        return lastGoodFix
    }

    /// Every destination carries its direction (standing rule; field test 2026-10-13, the Jubilee page had none). R168
    /// (Change 183), the Change 124 form: TfL's sign word ("Westbound") alone, else the bound worked out to the rider's
    /// own stop when known, else to the end of the line (Change 163, R128). nil: nothing true to say.
    fileprivate func headerDirection(_ track: RouteTrack) -> DirectionLabel? {
        DirectionLabel.legacy(sign: departure.direction, workedOut: track.workedOutBound)
    }

    /// "Stop M at Nadine Street" / "Platform 2 at North Greenwich".
    fileprivate var boardingPlace: String? {
        let platform = PlatformFormatting.cleanPlatform(departure.platform)
        guard !platform.isEmpty else { return nil }
        // Change 131: by the row's own mode (a tram or replacement bus is a stop too), not `isBus`.
        let point = departure.pointLabel(platform)
        guard point != "\u{2014}" else { return nil }  // a replacement bus on "BUS": no stop letter to show
        return "\(point) at \(lcDisplayName(station.name))"
    }

    /// F2: you said you're on it, but your GPS disagrees.
    fileprivate func doubtBanner(_ doubt: OnBoardDetector.Doubt, _ style: LCStyle) -> some View {
        let noun = vehicleNoun.lowercased()
        let text: String
        switch doubt {
        case .farFromVehicle(let metres):
            text = "This \(noun) is \(Self.distanceText(Double(metres))) from you. You may be on a different one."
        case .goingTheOtherWay:
            text = "You're moving the other way along this route. You may be on a \(noun) in the opposite direction."
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(style.warn)
                Text(text).font(style.f(13, .semibold)).foregroundColor(style.tokens.ink).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                Button("Not on this \(noun)") {
                    onBoard.decline()
                    recorder.log("onBoard", ["mode": "declined", "by": "rider-doubt"])
                }
                Button("I'm on it") {
                    onBoard.dismissDoubt(now: AppAmbient.now())
                    recorder.log("onBoardDoubt", ["doubt": "dismissed"])
                }
            }
            .font(style.f(13, .bold)).foregroundColor(style.tokens.accent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(style.warn.opacity(0.12)))
    }

    static func distanceText(_ metres: Double) -> String {
        metres >= 1000 ? String(format: "%.1f km", metres / 1000) : "\(Int((metres / 10).rounded()) * 10) m"
    }

    /// "I'm on this bus" / "On board · Not on this bus". Detection is
    /// automatic; the rider can always confirm or undo it by hand.
    @ViewBuilder
    fileprivate func onBoardRow(_ track: RouteTrack, _ style: LCStyle) -> some View {
        let symbol = isBus ? "bus.doubledecker.fill" : "tram.fill"
        if let doubt = onBoard.doubt, onBoard.isOnBoard {
            doubtBanner(doubt, style)
        }
        HStack(spacing: 10) {
            if onBoard.isOnBoard {
                Image(systemName: "checkmark.circle.fill").foregroundColor(style.tokens.accent)
                Text(onBoard.mode == .auto ? "On board · detected from your GPS" : "On board")
                    .font(style.f(13, .bold)).foregroundColor(style.tokens.ink).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Button("Not on this \(vehicleNoun.lowercased())") {
                    onBoard.decline()
                    recorder.log("onBoard", ["mode": "declined", "by": "rider"])
                }
                .font(style.f(13, .bold)).foregroundColor(style.tokens.accent)
            } else {
                Button {
                    // F2: not a vehicle kilometres away (field test 2026-10-13).
                    if let sequence {
                        let track = makeTrack(sequence, now: Self.trackingNow(AppAmbient.now()), useRider: false)
                        let fix = tripLocation.location.map(RiderFix.init)
                        if let gap = OnBoardDetector.refusal(rider: fix, onPath: fix.flatMap { track.path.project($0.coordinate) },
                                                             vehicleChainage: track.vehicleChainage, isLive: track.isLive,
                                                             offRoute: isBus ? 250 : 400,
                                                             dueIn: DepartureFormatting.date(fromISO8601: departure.expectedAt)?.timeIntervalSinceNow, now: AppAmbient.now()) {
                            refusedGap = gap
                            recorder.log("onBoardRefused", ["gap": Int(gap)])
                            return
                        }
                    }
                    if handOverToTripSession() { return }
                    onBoard.confirm()
                    recorder.log("onBoard", ["mode": "confirmed", "by": "rider"])
                } label: {
                    Label("I'm on this \(vehicleNoun.lowercased())", systemImage: symbol)
                        .font(style.f(14, .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(Capsule().fill(Color(hex: TransitPalette.identityHex(line: departure.line, mode: departure.mode))))
                }
                .accessibilityHint("Uses your location to show exactly where the \(vehicleNoun.lowercased()) is")
                Spacer(minLength: 4)
                if tripLocation.location == nil {
                    Text("Waiting for location").font(style.f(12)).foregroundColor(style.tokens.muted)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// Change 163 (R124): one fix, read against the rider's stop. Got off only on evidence (`AlightWatch`: walking pace,
    /// the bus's road or TfL's "left behind", the phone's uptime); logged once.
    private func noteAlight(_ sequence: LineSequence, tfl: RouteTrack, fix: RiderFix) {
        guard tfl.alightIndex != nil, !alightWatch.gotOff else { return }
        var watch = alightWatch
        watch.update(shown: makeTrack(sequence, now: Self.trackingNow(AppAmbient.now()), useRider: true), tfl: tfl, rider: fix,
                     onBoard: onBoard.isOnBoard, isBus: isBus, now: AppAmbient.now(), uptime: UIUptime.seconds)
        guard watch != alightWatch else { return }
        alightWatch = watch
        if watch.gotOff, let a = tfl.alightIndex, tfl.stops.indices.contains(a) {
            recorder.log("alighted", ["stop": tfl.stops[a].id, "by": "gps"])
        }
    }

    /// Change 163 (R124): "You get off here", then, on evidence only, "You got off at X" with
    /// "I'm still on" (undoes it: the rider's GPS places the bus again) and "End trip". Locked: neither responds (CLAUDE.md
    /// lock rule). VoiceOver reads the spoken wording; the icon is not read.
    @ViewBuilder
    fileprivate func alightBanner(_ track: RouteTrack, _ style: LCStyle) -> some View {
        let status = alightWatch.status(track, onBoard: onBoard.isOnBoard)
        // JB (15 Oct 16:0x): the "Get off next stop · X" approach banner waits for the new trip screen; the stop list's
        // "You get off here" marker still shows it here.
        if status != .none, status != .approaching, let a = track.alightIndex, track.stops.indices.contains(a) {
            let name = lcDisplayName(track.stops[a].name)
            let (shown, spoken): (String, String) = switch status {
            case .gotOff:
                (CopyKey.tripGotOffAt.text(.full, ["stop": name]), CopyKey.tripGotOffAt.text(.spoken, ["stop": name]))
            default:
                ("\(CopyKey.tripMarkerAlight.text()) · \(name)", "\(CopyKey.tripMarkerAlight.text(.spoken)), \(name)")
            }
            HStack(spacing: 10) {
                Image(systemName: status == .gotOff ? "checkmark.circle.fill" : "figure.walk").foregroundColor(style.warn)
                    .accessibilityHidden(true)
                Text(shown)
                    .font(style.f(13, .bold)).foregroundColor(style.tokens.ink).lineLimit(2).minimumScaleFactor(0.8)
                    .accessibilityLabel(spoken)
                Spacer(minLength: 4)
                if status == .gotOff {
                    Button(CopyKey.tripActionStillOn.text()) {
                        guard !settings.isLocked else { return }
                        alightWatch.stillOn()
                        recorder.log("alighted", ["undone": "rider"])
                    }
                    .font(style.f(13, .bold)).foregroundColor(style.tokens.accent)
                    .accessibilityLabel(CopyKey.tripActionStillOn.text(.spoken))
                    .disabled(settings.isLocked)
                    Button(CopyKey.tripActionEnd.text()) {
                        guard !settings.isLocked else { return }
                        recorder.log("tripEnded", ["by": "rider", "after": "alighted"])
                        stopTracking()
                        dismiss()
                    }
                    .font(style.f(13, .bold)).foregroundColor(style.tokens.accent)
                    .accessibilityLabel(CopyKey.tripActionEnd.text(.spoken))
                    .disabled(settings.isLocked)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(style.highlightRow))
            .accessibilityElement(children: .contain)
        }
    }

    /// Cycle 1 PR-C. With Labs `newTrip` on (and a session wired) the rider's "I'm on this" starts the new trip
    /// already on board and this legacy tracker closes: leaving the screen stops its polls, GPS and ride recording
    /// (`onDisappear`), so nothing is tracked twice. The F2 refusal above has already run. False: today's behaviour.
    private func handOverToTripSession() -> Bool {
        guard let tripBridge, tripBridge.isAvailable else { return false }
        // Change 163 (R108): the rider's stop on this run, when known, goes with them.
        let alight = sequence.flatMap { seq -> StopRef? in
            let track = makeTrack(seq, now: Self.trackingNow(AppAmbient.now()), useRider: false)
            guard let a = track.alightIndex, track.stops.indices.contains(a) else { return nil }
            let stop = track.stops[a]
            return TripBridge.stopRef(Station(id: stop.id, name: stop.name, lat: stop.lat, lon: stop.lon), mode: departure.wireMode)
        }
        let outcome = tripBridge.imOnThis(station: station, departure: departure, lineID: lineID, alight: alight)
        guard outcome.replacesLegacy else { return false }
        if outcome.closesLegacyScreen { dismiss() }
        return true
    }

    /// GPS and the ride recorder while this screen is open (Change 17), as before the wiring PR.
    private func startTracking() {
        tripLocation.onFix = { fix in
            // RR2: never into a trip's file (the trip's owner writes that one).
            if AppAmbient.recorder.isRecording, !AppAmbient.recorder.heldByTrip { AppAmbient.recorder.logFix(fix) }
        }
        tripLocation.start()
        // RR2: a trip that has just ended may still hold its file (this handler can run before the app's). Ask its owner:
        // it answers "start now", or runs `handBack` once its file is closed, so the order of the two handlers never matters.
        if AppAmbient.recorder.autoStart, !recorderStoppedByHand,
           AppAmbient.tripRecording.legacyRecordingRequested(handBack: { startRecording() }) {
            startRecording()
        }
    }

    /// Its own GPS always stops; the ride recording only when no trip holds it (RR: a trip's ride is the trip owner's,
    /// and it must survive this screen closing when "I'm on this" hands over).
    private func stopTracking() {
        tripLocation.stop()
        tripLocation.onFix = nil
        if !tripRunning { recorder.stop() }
        AppAmbient.tripRecording.legacyWithdrawn()
    }

    fileprivate func recorderMenu(_ style: LCStyle) -> some View {
        Menu {
            if recorder.isRecording {
                Button {
                    if tripRunning {
                        AppAmbient.tripRecording.manualStop()
                    } else {
                        recorder.stop()
                    }
                    recorderStoppedByHand = true
                } label: { Label("Stop recording this ride", systemImage: "stop.circle") }
            } else {
                Button {
                    if tripRunning {
                        // RR: a trip is tracked by the trip session; its ride is recorded by the trip's owner.
                        AppAmbient.tripRecording.manualStart(meta: TripRideRecordingPolicy.meta(for: tripRoot?.session?.current))
                    } else {
                        startRecording()
                    }
                } label: { Label("Record this ride", systemImage: "record.circle") }
            }
            Toggle(isOn: Binding(get: { AppAmbient.recorder.autoStart }, set: { AppAmbient.recorder.autoStart = $0 })) {
                Label("Record tracked rides automatically", systemImage: "arrow.triangle.2.circlepath")
            }
            if let file = recorder.lastFile.flatMap(AppAmbient.rideFileURL) {
                ShareLink(item: file) { Label("Share ride file", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Image(systemName: recorder.isRecording ? "record.circle.fill" : "record.circle")
                .font(.system(size: 15))
                .foregroundColor(recorder.isRecording ? .red : style.tokens.muted)
                .frame(width: 32, height: 32)
        }
        .accessibilityLabel(recorder.isRecording ? "Ride recorder, recording" : "Ride recorder, off")
    }

    fileprivate func startRecording() {
        recorder.start(meta: ["line": departure.line, "mode": departure.mode, "vehicleId": departure.vehicleId ?? "",
                              "stationId": station.id, "stationName": station.name,
                              "destination": departure.destination, "expectedAt": departure.expectedAt])
        recorderStoppedByHand = false
        if let sequence { logSequence(sequence) }
    }

    /// The route as the tracker sees it, so a recorded ride can be replayed.
    fileprivate func logSequence(_ sequence: LineSequence) {
        guard recorder.isRecording else { return }
        recorder.log("sequence", [
            "lineId": sequence.lineId, "direction": sequence.direction, "stationIndex": sequence.stationIndex,
            "stations": sequence.stations.map { stop -> [String: Any] in
                var row: [String: Any] = ["id": stop.id, "name": stop.name]
                if let lat = stop.lat, let lon = stop.lon { row["lat"] = lat; row["lon"] = lon }
                if let c = stop.chainage { row["chainage"] = c }
                return row
            },
            "path": sequence.path ?? [],
        ])
    }

    /// Every 5 seconds: where the app drew the vehicle, and where the rider is.
    fileprivate func logEstimate(_ track: RouteTrack) {
        guard recorder.isRecording, AppAmbient.now().timeIntervalSince(lastEstimateLog) >= 5 else { return }
        lastEstimateLog = AppAmbient.now()
        var row: [String: Any] = ["source": track.source.rawValue, "basis": track.basis.rawValue, "onBoard": "\(onBoard.mode)",
                                  "headline": track.headline(noun: vehicleNoun)]
        if let s = track.vehicleChainage { row["s"] = (s * 10).rounded() / 10 }
        if let c = track.vehicleCoordinate { row["lat"] = c.latitude; row["lon"] = c.longitude }
        if let fix = tripLocation.location {
            row["riderAcc"] = fix.horizontalAccuracy
            if let p = track.path.project(fix.coordinate) {
                row["riderS"] = (p.chainage * 10).rounded() / 10
                row["riderOffset"] = (p.offset * 10).rounded() / 10
            }
        }
        recorder.log("estimate", row)
    }
}

#Preview {
    NavigationView {
        LineTimelineView(
            station: Station(id: "940GZZLUEUS", name: "Euston"),
            departure: Departure(line: "Northern", mode: "tube", platform: "1", direction: "Northbound",
                                  destination: "Edgware", expectedAt: ISO8601DateFormatter().string(from: AppAmbient.now().addingTimeInterval(200)),
                                  scheduledAt: ISO8601DateFormatter().string(from: AppAmbient.now().addingTimeInterval(200)),
                                  secondsToArrive: 200, operatorName: nil, status: nil)
        )
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
    }
}

/// The rail track on the trackers is OpenStreetMap data (Change 101): ODbL
/// asks for the credit where it is shown. Also listed in Settings, Data sources.
struct RailTrackCredit: View {
    var body: some View {
        Text("Track © OpenStreetMap contributors")
            .font(.system(size: 9, weight: .medium))
            .foregroundColor(.black.opacity(0.75))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
            .padding(6)
            .accessibilityLabel("Rail track from OpenStreetMap contributors")
    }
}
