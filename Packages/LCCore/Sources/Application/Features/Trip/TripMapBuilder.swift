import Domain
import Foundation

// ADR-033 PR 1: the trip's map, worked out. Beside `TripNowBuilder`: the same engine state and time give the same
// `TripMapModel`. It calls the field-tested Core map rules UNCHANGED, with the inputs the legacy tracker screen gives them
// (`LineTimelineView.makeTrack`): `RouteTrack` (which runs `VehicleMapPosition.place`, `StopPassRule`, `AlightResolver`),
// `RiderMarker`, `RouteGeometry`. Two tracks run side by side until the list moves onto the rider-aware track (a later
// decision for JB); so the vehicle is never drawn past the list: it is held at the first stop the list has not passed
// (R120's lesson).
//
// Robustness: nothing here can trap or draw a wrong answer as right. A route of one point or none, a point that is not a
// place (NaN, infinity, (0, 0)), a rule that returns nil, a list that disagrees with the line, a clock moved back: each
// gives less on the map (no line, no glyph, no dot, no status), never a made-up value. Every index is checked before use.

/// A leg's drawn line (the Core type; named here so `?` after it is not read as `try?` by the F2 contract check).
typealias LegLine = RouteGeometry

/// What the geometry was built from: a new key (another leg, another line answer) rebuilds it, nothing else does.
struct TripMapGeometryKey: Equatable, Sendable {
    let legID: String
    let lineID: String
    let stationCount: Int
    let pathCount: Int?
    let firstStationID: String?
    let lastStationID: String?
    let isBus: Bool
    /// Every station id and place and every path point: a line re-fetched with the same ends but another middle is another
    /// key (a stale line would put the stops on the wrong road). The values themselves, not a `Hasher` of them: a hash
    /// is seeded per run and may collide (v3.3 FC3).
    let content: Content
    struct Content: Equatable, Sendable {
        let stationIDs: [String]
        let places: [Double?]
        let path: [[Double]]?
    }
}

enum TripMapBuilder {
    /// Defect V (JB 26 Oct): an answer older than this makes the coming vehicle STALE: it stays on the map, greyed, said.
    static let comingMaxDataAge: TimeInterval = TripMapModel.Vehicle.staleAfter
    /// A coming vehicle this far past the boarding stop (metres) has passed it: still drawn, flagged.
    static let comingPastStop: Double = TripMapModel.Vehicle.passedStopBy

    /// Everything the map is worked out from, as plain values (so the rules run without a session or a network).
    struct Input {
        var tripID: String
        var legIndex: Int
        var leg: TripPlanLeg
        var phase: LegPhase
        var sequence: LineSequence
        var geometry: LegLine?
        /// The vehicle's smoothed calls (nil: none, as for a rail or held ride, or after a resume) and every stop's last
        /// prediction.
        var calls: [VehicleCall]?
        var lastPredicted: [String: Date]
        /// Defect V: when the last fresh answer with the vehicle's calls was fetched (the age of what a coming vehicle rests on).
        var callsAsOf: Date? = nil
        /// London's rail network (Device loads it; nil draws chords).
        let network: RailNetwork?
        /// Defect V: the rider's answer to the past-your-stop pop-up (nil: not asked or not answered).
        var coming: ComingVehicleChoice? = nil
        /// The run's time at the boarding stop: what an estimate counts from.
        var departure: Date?
        /// The list's own stops (`NowModel.progress.stops`); empty when the list shows none.
        var listStops: [TripProgressStop]
        var rider: RiderContext
        var freshness: TripFreshness
        var now: Date
        /// The legacy screen's `bestRiderFix` (the newest fix when it is good for the vehicle, else the last good one) and
        /// what has happened since it (`VehicleMapPosition.since`); nil/`.nothing` use `rider.fix` as the fix.
        var bestFix: RiderFix? = nil
        var since: VehicleMapPosition.SinceFix = .nothing
        /// The halo keeps its 30/40 m hysteresis (R121) from the last map's style.
        var previousRiderStyle: RiderMarker.Style = .dot
        /// K82B: the line was made from the leg's own stops (no line fetched): a chord through them is a guess, so no vehicle is placed on it.
        var fromLegStops = false
    }

    /// Phases in which the map is drawn: not once the leg is over (the trip screen has nothing to place).
    static func showsMap(_ phase: LegPhase) -> Bool {
        switch phase {
        case .planned, .walking, .atStop, .boarding, .onBoard, .approaching, .interchange: true
        case .arrived, .ended, .abandoned, .unknown: false
        }
    }

    /// A road vehicle: the tracker's own predicate (`VehicleRunTracker.isBus`), so the map and the list use one set of rules.
    static func isBus(_ leg: TripPlanLeg) -> Bool { leg.mode == .bus || leg.mode == .replacementBus }

    static func key(leg: TripPlanLeg, sequence: LineSequence) -> TripMapGeometryKey {
        TripMapGeometryKey(legID: leg.id, lineID: sequence.lineId, stationCount: sequence.stations.count,
                           pathCount: sequence.path?.count, firstStationID: sequence.stations.first?.id,
                           lastStationID: sequence.stations.last?.id, isBus: isBus(leg), content: content(sequence))
    }

    static func content(_ sequence: LineSequence) -> TripMapGeometryKey.Content {
        .init(stationIDs: sequence.stations.map(\.id), places: sequence.stations.flatMap { [$0.lat, $0.lon] }, path: sequence.path)
    }

    /// The line and each stop's place on it, once per leg. Rail is drawn on London's shipped track when it covers every
    /// stretch, as the legacy screen does (`LineTimelineView.railGeometry`); a bus on the smoothed TfL line (road
    /// refinement stays in the app target until a later PR puts it behind a protocol). No path at all: chords.
    static func geometry(for sequence: LineSequence, isBus: Bool, network: RailNetwork?) -> RouteGeometry {
        if !isBus, let network {
            let run = network.track(ids: sequence.stations.map(\.id), coordinates: sequence.stations.map(\.coordinate))
            if run.onTrack == run.stretches, run.stretches > 0, run.path.count > 1 {
                return RouteGeometry.build(sequence: sequence, refined: run.path, refinedSource: .networkTrack)
            }
        }
        return RouteGeometry.build(sequence: sequence)
    }

    /// Where a line's shape comes from, for `Sourced`: the TfL path and the shipped track are reference data; chords are
    /// the app's own guess through the stops.
    static func source(of geometry: RouteGeometry.Source) -> Source {
        switch geometry {
        case .chords: .estimated
        case .road, .smoothed, .tflLine, .railCurves, .plannerTrack, .networkTrack: .timetable
        }
    }

    /// K82B (M0-P8-T-2): the leg's own stops as a line, for a leg with no TfL line to ask (National Rail).
    /// A National Rail leg has no TfL line to fetch (`TripEngine.needs`), so its map is made from what the plan knows: the
    /// boarding stop and, when the app knows it, the alighting stop, each only with a real place. The shipped rail track
    /// (`geometry(for:isBus:)`) draws the line between them when it covers it, else a chord; with the boarding stop alone
    /// the map shows that stop, the rider and no line (never a made-up one). No place for the boarding stop: nil.
    static func legSequence(_ leg: TripPlanLeg) -> LineSequence? {
        func station(_ s: StopRef) -> LineStation? {
            guard !s.id.isEmpty, let lat = s.latitude, let lon = s.longitude, GeoPoint(Coordinate(latitude: lat, longitude: lon)) != nil
            else { return nil }
            return LineStation(id: s.id, name: s.name, lat: lat, lon: lon)
        }
        guard let board = station(leg.board) else { return nil }
        let alight = leg.alight.flatMap(station).flatMap { $0.id == board.id ? nil : $0 }
        let stations = [board] + (alight.map { [$0] } ?? [])
        return LineSequence(lineId: leg.line?.id ?? "", lineName: leg.line?.name ?? "", direction: leg.towards ?? "",
                            stations: stations, stationIndex: 0)
    }

    /// Defect V (V6): a National Rail train's run as a line. Darwin names its calls by station code with times and no places; each is
    /// placed on London's shipped rail network, and the line runs through them in the train's order, starting at the stop the train
    /// last called at (`called`: so the train is drawn on its way to the next stop, never at it, and a train upstream of the boarding
    /// stop has stops to be between). nil without the network, without the stop it was last seen at (a train not seen anywhere has
    /// no place to start from: no glyph, never a guess), without the boarding stop among the calls, or with fewer than two placed
    /// stops: the leg's own stops then draw the map, as before.
    static func railRunSequence(_ leg: TripPlanLeg, calls: [VehicleCall], called: VehicleCall?, network: RailNetwork?) -> LineSequence? {
        guard leg.mode == .nationalRail, let called, !calls.isEmpty, let network else { return nil }
        var stations: [LineStation] = []
        for c in [called] + calls where !stations.contains(where: { $0.id == c.stopId }) {
            guard let i = network.station(id: c.stopId, coordinate: nil) else {
                if c.stopId == called.stopId { return nil }
                continue
            }
            let at = network.stations[i].coordinate
            guard GeoPoint(at) != nil else { if c.stopId == called.stopId { return nil }; continue }
            stations.append(LineStation(id: c.stopId, name: c.stopName, lat: at.latitude, lon: at.longitude))
        }
        guard stations.count >= 2, stations.first?.id == called.stopId,
              let board = stations.firstIndex(where: { $0.id.caseInsensitiveCompare(leg.board.id) == .orderedSame }) else { return nil }
        return LineSequence(lineId: leg.line?.id ?? "", lineName: leg.line?.name ?? "", direction: leg.towards ?? "",
                            stations: stations, stationIndex: board)
    }

    static func make(_ i: Input) -> TripMapModel? {
        let leg = i.leg
        guard showsMap(i.phase), leg.mode != .walking, !i.sequence.stations.isEmpty else { return nil }
        let isBus = Self.isBus(leg)
        let onBoard = i.phase.isRiding
        let now = i.now

        // The geometry: the one given if it was built for this list of stations (a stale cache is rebuilt, as RouteTrack
        // does), else built here.
        let geo = i.geometry.flatMap { $0.chainage.count == i.sequence.stations.count ? $0 : nil }
            ?? Self.geometry(for: i.sequence, isBus: isBus, network: i.network)

        // The rider: a fix counts only when location is fully allowed (the legacy `isAuthorized`); an approximate one is
        // never used to place anything.
        let fix = i.rider.status == .authorized ? (i.bestFix ?? i.rider.fix) : nil

        // The run's front display: the leg's `towards` when it names a stop on the line, else the alighting stop, so a
        // sequence that runs against the leg is turned round (RouteTrack decides the way from this when it has fewer than
        // two timed calls: every pre-board phase, a resume, a held ride).
        let names = Set(i.sequence.stations.map { TripPlan.placeKey($0.name) })
        let destination = leg.towards.flatMap { names.contains(TripPlan.placeKey($0)) ? $0 : nil } ?? leg.alight?.name ?? leg.towards ?? ""

        let boarding = Station(id: leg.board.id, name: leg.board.name, lat: leg.board.latitude, lon: leg.board.longitude)
        let hints = leg.alight.map { alight in
            [AlightCandidate(source: .tripLeg, line: leg.line?.name, from: boarding,
                             to: Station(id: alight.id, name: alight.name, lat: alight.latitude, lon: alight.longitude))]
        } ?? []
        let departure = Departure(line: leg.line?.name ?? "", mode: leg.mode.rawValue, platform: "", direction: "",
                                  destination: destination,
                                  expectedAt: i.departure.flatMap { $0.isFiniteInstant ? VehicleRunTracker.iso($0) : nil } ?? "",
                                  scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
        // T2 (JB 27 Oct): a National Rail (or tube) leg with no line to fetch is drawn as a straight chord between its
        // own stops (`legSequence`). A rider on the real track is far from that guess as a matter of course, so the
        // rider's GPS still places the glyph (as "your position"); see `VehicleMapPosition.place(looseRoute:)`.
        let looseRoute = i.fromLegStops && geo.source == .chords
        let track = RouteTrack(sequence: i.sequence, calls: i.calls, lastPredicted: i.lastPredicted, departure: departure,
                               monitoredId: leg.board.id, monitoredName: leg.board.name, isBus: isBus, now: now,
                               rider: fix, onBoard: onBoard, geometry: geo, riderSince: i.since, alight: hints,
                               looseRoute: looseRoute)

        let count = track.stops.count
        let monitored = track.monitoredIndex
        let monitoredValid = monitored >= 0 && monitored < count

        // The list is anchored where the tracker anchored it: at the FIRST occurrence of the boarding id (a loop line
        // repeats ids), or, for a list of the run's calls alone (a boarding id the line does not name, a hub), at its first
        // call. Rows are then paired by position from there and checked by id: a row that does not agree with the line's
        // stop at its place is no row (no status), never a guess.
        var anchor: Int?
        if count > 0, let first = i.listStops.first {
            if first.isBoarding {
                anchor = track.stops.firstIndex { $0.id == first.id }
            } else {
                let from = monitoredValid ? monitored : 0
                anchor = (from..<count).first { track.stops[$0].id == first.id }
            }
        }
        var row: [Int: TripProgressStop] = [:]
        if let anchor {
            for (k, r) in i.listStops.enumerated() {
                let index = anchor + k
                if track.stops.indices.contains(index), track.stops[index].id == r.id { row[index] = r }
            }
        }

        // The leg's stops: from the boarding stop (where the list starts) to the alighting stop (the resolver's, else the
        // list's own alighting row), else the end of the line. A boarding stop the line does not name leaves the whole line.
        var lo = monitoredValid ? monitored : 0
        if let anchor, i.listStops.first?.isBoarding == true { lo = anchor }
        lo = min(max(lo, 0), max(count - 1, 0))
        let listAlight = row.filter { $0.key >= lo && $0.value.isAlighting }.keys.max()
        let alightIndex: Int? = [track.alightIndex.flatMap { $0 > lo && $0 < count ? $0 : nil }, listAlight].compactMap { $0 }.first
        let hi = max(lo, min(alightIndex ?? (count - 1), count - 1))

        func chainage(_ index: Int) -> Double? {
            guard track.chainage.indices.contains(index), track.chainage[index].isFinite else { return nil }
            return track.chainage[index]
        }

        var stops: [TripMapModel.Stop] = []
        if count > 0 {
            for index in lo...hi {
                let s = track.stops[index]
                let snapped = track.snappedStops.indices.contains(index) ? track.snappedStops[index] : nil
                guard let point = (snapped ?? s.coordinate).flatMap(GeoPoint.init) else { continue }
                stops.append(TripMapModel.Stop(
                    position: index - lo, stopID: s.id, name: s.name, point: Sourced(point, source: .timetable, asOf: now),
                    chainage: chainage(index), isBoarding: index == lo && (index == monitored || i.listStops.first?.isBoarding == true),
                    isAlighting: index == alightIndex, status: row[index]?.status))
            }
        }

        // The line: the part of the road between the leg's first and last stop; else a line through its stops (chords);
        // else nothing. One point or none is no line.
        var routePoints: [GeoPoint] = []
        var geometrySource = geo.source
        if track.path.isUsable, count > 0, let start = chainage(lo), let end = chainage(hi), end > start {
            routePoints = track.path.slice(from: start, to: end).compactMap(GeoPoint.init)
        }
        if routePoints.count < 2 {
            routePoints = stops.map(\.point.value)
            if routePoints.count >= 2 { geometrySource = .chords }
        }
        let route: Sourced<[GeoPoint]>? = routePoints.count >= 2
            ? Sourced(routePoints, source: Self.source(of: geometrySource), asOf: now) : nil

        // Defect V (JB 26 Oct): the route is the whole run, origination to end point (the trip lies inside it). Only a road line
        // makes one: chords between the trip's stops are never stretched into a run.
        var run: Sourced<[GeoPoint]>?
        if route != nil, geometrySource != .chords, track.path.isUsable, count > 1, let from = chainage(0), let to = chainage(count - 1), to > from {
            let points = track.path.slice(from: from, to: to).compactMap(GeoPoint.init)
            if points.count >= 2 { run = Sourced(points, source: Self.source(of: geometrySource), asOf: now) }
        }
        // The run's stops outside the trip (before boarding, after alighting): drawn on the run's line, never on the list.
        var runStops: [TripMapModel.Stop] = []
        if run != nil, count > 0 {
            for index in 0..<count where index < lo || index > hi {
                let s = track.stops[index]
                let snapped = track.snappedStops.indices.contains(index) ? track.snappedStops[index] : nil
                guard let point = (snapped ?? s.coordinate).flatMap(GeoPoint.init) else { continue }
                runStops.append(TripMapModel.Stop(position: index - lo, stopID: s.id, name: s.name,
                                                  point: Sourced(point, source: .timetable, asOf: now), chainage: chainage(index),
                                                  isBoarding: false, isAlighting: false, status: nil))
            }
        }

        // The vehicle: only while the rider is on it, and only on a line that is drawn (no line, no glyph). Never past the
        // list: held at the first stop the list has not passed, and what it glides to is held there too (a fresh fix's lead
        // would otherwise carry it past that stop until the next poll).
        // K82B/T2: a leg drawn as a chord through its own stops is a guess, so no TfL-timed (interpolated) glyph is placed
        // on it — but the rider's own GPS is not a guess, so on board it still places the glyph there (JB 27 Oct: the
        // Southeastern and District legs tracked the rider but drew no glyph). Pre-board (#510) is untouched: its coming
        // glyph below keeps the original chord guard.
        var vehicle: TripMapModel.Vehicle?
        if onBoard, route != nil, track.path.isUsable, let placed = track.vehicleChainage, placed.isFinite,
           track.basis != .interpolated || !(i.fromLegStops && geometrySource == .chords) {
            var s = placed
            var held = false
            let limit: Double? = (lo...hi).lazy.compactMap { index -> Double? in
                guard let status = row[index]?.status, status == .current || status == .next || status == .upcoming else { return nil }
                return chainage(index)
            }.first
            var target = track.target ?? MotionTarget(chainage: s, speed: 0, upper: s)
            if let limit {
                if s > limit { s = limit; held = true }
                let upper = min(target.upper, limit), at = min(target.chainage, limit)
                target = MotionTarget(chainage: at, speed: at >= upper ? 0 : target.speed, upper: upper,
                                      responseTime: target.responseTime)
            }
            if let point = track.path.point(at: s).flatMap(GeoPoint.init) {
                let fixTime = track.riderFixAge.map { now.addingTimeInterval(-$0) } ?? now
                let source: Source, asOf: Date
                switch track.basis {
                case .riderGPS, .riderHeld: source = .fromYourGPS; asOf = fixTime
                case .tunnelCarry: source = .estimated; asOf = fixTime
                case .interpolated: source = .estimated; asOf = now
                }
                vehicle = TripMapModel.Vehicle(point: point, heading: track.path.bearing(at: s), chainage: s, target: target,
                                               basis: track.basis, source: source, asOf: asOf, fixAge: track.riderFixAge,
                                               heldAtList: held)
            }
        }

        // Defect V (JB 26 Oct 2026): v1 showed the vehicle coming to the stop in real time. Before boarding the glyph is
        // TfL's estimate for the rider's own run (its live calls, never a timetable guess), from where it is to the boarding
        // stop, with the age of the data it rests on; the line it still has to run is `approach`. Never exact, never
        // without live calls. JB: old data (over 180 s) does NOT drop it (stale: greyed, said, still tracking) and nor does
        // a vehicle past the boarding stop (flagged: the screen asks continue / next / stop).
        var approach: Sourced<[GeoPoint]>?
        if !onBoard, vehicle == nil, i.coming != .stopShowing, route != nil, !(i.fromLegStops && geometrySource == .chords), track.path.isUsable,
           track.isLive, track.basis == .interpolated, let placed = track.vehicleChainage, placed.isFinite,
           let start = chainage(lo), let dataAt = Self.comingDataTime(i.callsAsOf, now: now) {
            let passedStop = placed > start + Self.comingPastStop
            let stale = now.timeIntervalSince(dataAt) > Self.comingMaxDataAge
            // Not yet at the stop: held no later than it. Past it: where the estimate puts it (the run goes on).
            let s = passedStop ? max(placed, 0) : min(max(placed, 0), start)
            if let point = track.path.point(at: s).flatMap(GeoPoint.init) {
                var target = track.target ?? MotionTarget(chainage: s, speed: 0, upper: s)
                if !passedStop {
                    let upper = min(target.upper, start), at = min(target.chainage, start)
                    target = MotionTarget(chainage: at, speed: at >= upper ? 0 : target.speed, upper: upper, responseTime: target.responseTime)
                }
                vehicle = TripMapModel.Vehicle(point: point, heading: track.path.bearing(at: s), chainage: s, target: target,
                                               basis: .interpolated, source: .estimated, asOf: now, fixAge: nil, heldAtList: false,
                                               dataAsOf: dataAt, isStale: stale, passedBoardingStop: passedStop,
                                               promptDismissed: i.coming == .continueTracking)
                if !passedStop {
                    let line = track.path.slice(from: s, to: start).compactMap(GeoPoint.init)
                    if line.count >= 2 { approach = Sourced(line, source: Self.source(of: geometrySource), asOf: now) }
                }
            }
        }

        // The rider's dot, or the one reason it is absent.
        var rider: TripMapModel.Rider?
        var absence: RiderAbsence?
        switch i.rider.status {
        case .notDetermined: absence = .notAsked
        case .denied: absence = .denied
        case .restricted: absence = .restricted
        case .reducedAccuracy: absence = .approximateOnly
        case .authorized:
            switch i.rider.quality {
            case .usable, .coarse:
                if let f = i.rider.fix, let point = GeoPoint(f.coordinate), f.accuracy.isFinite, f.accuracy > 0, f.timestamp.isFiniteInstant {
                    let style = RiderMarker.style(onBoard: onBoard, rider: f.coordinate, accuracy: f.accuracy,
                                                  age: now.timeIntervalSince(f.timestamp), vehicle: vehicle?.point.coordinate,
                                                  previous: i.previousRiderStyle)
                    rider = TripMapModel.Rider(point: point, accuracy: f.accuracy, asOf: f.timestamp, style: style)
                } else {
                    absence = .noFix
                }
            case .stale: absence = .stale
            case .invalid, .none: absence = .noFix
            }
        }

        // Framing: on board, what is still ahead (from the first stop the list has not passed) with the vehicle and the
        // rider; before boarding, the whole leg and the rider. The camera follows the vehicle, and the rider on board.
        var focus: [GeoPoint] = stops.filter { onBoard ? $0.status != .passed : true }.map(\.point.value)
        if focus.isEmpty { focus = stops.map(\.point.value) }
        focus.append(contentsOf: [vehicle?.point, rider?.point].compactMap { $0 })
        // The camera follows the vehicle the rider is on; before boarding it stays on the fitted leg (which holds the coming
        // vehicle), so the glyph's approach does not drag the map away from the stop and the rider.
        let follow = [onBoard ? vehicle?.point : nil, onBoard ? rider?.point : nil].compactMap { $0 }

        // Where the drawn line begins on the track's scale (the map's glyph glide and split read the model's chainages from it, never
        // by projecting a point: a run that retraces a road would be read on its first pass). Chords are not on the track scale.
        var pathOrigin: Double?
        if geometrySource != .chords, route != nil {
            if run != nil { pathOrigin = chainage(0) } else if approach != nil { pathOrigin = vehicle?.chainage } else { pathOrigin = chainage(lo) }
        }

        return TripMapModel(
            tripID: i.tripID, legIndex: i.legIndex, legID: leg.id, phase: i.phase, line: leg.line, mode: leg.mode,
            route: route, geometry: route == nil ? nil : geometrySource, stops: stops, vehicle: vehicle, rider: rider,
            riderAbsence: absence, framing: GeoRegion.enclosing(focus), followPoints: follow, asOf: now, freshness: i.freshness,
            reversed: track.reversed, isLive: track.isLive, approach: approach, run: run, runStops: runStops, pathOrigin: pathOrigin)
    }

    /// Defect V: when the answer a coming vehicle rests on was true: the time the vehicle's calls were last fetched fresh (the
    /// board's freshness says nothing of them). nil for no answer or an unreadable time; a time in the future (a clock moved
    /// back) is taken as now. How old it is makes the glyph stale; it never removes it.
    static func comingDataTime(_ callsAsOf: Date?, now: Date) -> Date? {
        guard let at = callsAsOf, at.isFiniteInstant, now.isFiniteInstant else { return nil }
        return min(at, now)
    }
}

extension TripEngine {
    /// The line the map is drawn from: the fetched one, else (National Rail, which has none to fetch) the leg's own stops.
    var mapSequence: LineSequence? {
        guard hasLeg else { return nil }
        return live.sequence ?? railRunSequence ?? (leg.mode == .nationalRail ? TripMapBuilder.legSequence(leg) : nil)
    }

    /// Defect V (V6): a National Rail train's run from its Darwin calls, when they place; see `TripMapBuilder.railRunSequence`.
    var railRunSequence: LineSequence? {
        guard hasLeg, live.sequence == nil else { return nil }
        let evidence = live.tracker.mapEvidence
        return TripMapBuilder.railRunSequence(leg, calls: evidence.calls, called: evidence.called, network: live.railNetwork)
    }

    /// The key of the geometry the current leg's line would be built from; nil until the line has been fetched.
    func mapGeometryKey() -> TripMapGeometryKey? {
        guard hasLeg, let seq = mapSequence else { return nil }
        return TripMapBuilder.key(leg: leg, sequence: seq)
    }

    func buildMapGeometry() -> LegLine? {
        guard hasLeg, let seq = mapSequence else { return nil }
        return TripMapBuilder.geometry(for: seq, isBus: TripMapBuilder.isBus(leg), network: live.railNetwork)
    }

    /// The trip's map for this moment. nil when there is nothing to place: no leg, the trip over, or the leg's line not
    /// fetched yet (a resumed trip shows its screen without the map until the line loads). `geometry` is the leg's, built
    /// once (`buildMapGeometry`); with none it is built here. `bestFix` and `since` are the rider evidence the session
    /// keeps (`TripSession`); `previousRiderStyle` keeps the halo's hysteresis.
    func mapModel(now: Date, rider: RiderContext? = nil, geometry: LegLine? = nil, bestFix: RiderFix? = nil,
                  since: VehicleMapPosition.SinceFix = .nothing, previousRiderStyle: RiderMarker.Style = .dot,
                  coming: ComingVehicleChoice? = nil) -> TripMapModel? {
        guard hasLeg, !isFinished, let sequence = mapSequence else { return nil }
        let evidence = live.tracker.mapEvidence
        let phase = phase
        // A National Rail train's calls are fed to the map only through its run line: without one (not seen anywhere, not placed)
        // they would put the train between the leg's own two stops by the alighting stop's time (review finding 3).
        let useCalls = leg.mode != .nationalRail || railRunSequence != nil
        return TripMapBuilder.make(TripMapBuilder.Input(
            tripID: plan.id, legIndex: legIndex, leg: leg, phase: phase, sequence: sequence, geometry: geometry,
            calls: evidence.calls.isEmpty || !useCalls ? nil : evidence.calls, lastPredicted: useCalls ? evidence.lastPredicted : [:],
            callsAsOf: useCalls ? evidence.callsAsOf : nil, network: live.railNetwork, coming: coming,
            departure: memory.departure ?? leg.plannedDeparture,
            // The same stops `model(now:)` gives `progress`: one answer on the list and the map.
            listStops: shownStops(now: now) ?? [],
            rider: rider ?? .none(now), freshness: freshness, now: now, bestFix: bestFix, since: since,
            previousRiderStyle: previousRiderStyle, fromLegStops: live.sequence == nil && railRunSequence == nil))
    }
}
