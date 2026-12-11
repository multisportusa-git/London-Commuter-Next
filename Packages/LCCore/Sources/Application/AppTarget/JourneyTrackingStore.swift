import Domain
import Foundation
import Observation

/// The planned journey's tracker (Change 57, as the route tracker since Change 50; Change 100, 101; J1): which line each
/// leg is drawn on, the timetable's calls on it, the smooth motion between the screen's once-a-second ticks, the ride
/// recorder's estimates, the track fetched for a leg sent as chords, and whether the rider is at the station. The screen
/// draws `tick()`'s progress and the map steps `frame()` every display frame. Made once per screen by `ScreenStores`.
@Observable
@MainActor
public final class JourneyTrackingStore {
    /// J1: within this of the first ride's boarding place, the rider is asked whether to start.
    public static let atStationMetres: Double = 500
    /// The ride recorder gets the tracker's working this often (Change 100, F5).
    public static let estimateEvery: TimeInterval = 5
    /// A bus's top speed for the motion, m/s (a train's: `TrainProgress.maxSpeed`).
    public static let busMaxSpeed: Double = 16

    public let route: JourneyRoute
    /// A TfL line's own track for a leg on it, by leg index (Change 57). Observed: a track that arrives redraws the screen.
    public private(set) var fetchedTracks: [Int: [Coordinate]] = [:]
    /// The latest progress the screen was drawn from.
    @ObservationIgnored public private(set) var progress: TrainProgress?
    /// The leg the train was on at the last tick.
    @ObservationIgnored public private(set) var activeLeg: Int?
    /// Each transit leg's line, by leg index (for the map's frame loop).
    @ObservationIgnored public private(set) var paths: [Int: RoutePath] = [:]
    @ObservationIgnored private var driver = MotionDriver(maxSpeed: TrainProgress.maxSpeed)
    /// Lines already built, by leg index, with the input they came from.
    @ObservationIgnored private var geometries: [Int: (signature: GeometrySignature, geometry: RouteGeometry)] = [:]
    /// What a leg's line was built from: the values compared whole, not a `Hasher` of them (seeded per run; v3.3 FC3).
    private struct GeometrySignature: Equatable { let count: Int, stops: Int, trackShape: Bool, samples: [Double] }
    /// When the ride recorder last got an estimate (wall clock).
    @ObservationIgnored private var lastEstimateLog = Date.distantPast
    @ObservationIgnored private let tracks: JourneyTracks
    @ObservationIgnored private let recorder: RideRecorder
    /// The wall clock.
    @ObservationIgnored private let now: () -> Date
    /// DEBUG `-qaTrainOffset`: the journey is tracked as if it were this much later (0 otherwise).
    @ObservationIgnored private let offset: TimeInterval
    /// DEBUG `[LC-VERIFY]` lines; the screen writes them (a diagnostic is not Application's to write).
    @ObservationIgnored private let verify: (String) -> Void

    public init(route: JourneyRoute, tracks: JourneyTracks, recorder: RideRecorder, offset: TimeInterval = 0,
                verify: @escaping (String) -> Void = { _ in }, now: @escaping () -> Date) {
        self.route = route; self.tracks = tracks; self.recorder = recorder; self.offset = offset; self.verify = verify
        self.now = now
    }

    /// Where the drawn train is on its leg's line.
    public var chainage: Double? { driver.chainage }
    /// The motion's top speed for the vehicle being tracked.
    public var maxSpeed: Double { driver.motion.maxSpeed }

    /// The journey's clock: the wall clock, moved by the DEBUG offset (the map's frames run on it).
    public var trackingNow: Date { now().addingTimeInterval(offset) }

    /// Every display frame: steps the motion; the drawn chainage.
    @discardableResult
    public func frame() -> Double? { driver.frame(at: trackingNow) }

    // MARK: Once a second

    /// Once a second (Change 57, as the route tracker since Change 50): the times become the motion's target, and the
    /// screen is drawn from where the smoothly moving train actually is, so the list, the headline and the map agree with
    /// the marker.
    @discardableResult
    public func tick() -> TrainProgress {
        let wall = now()
        let at = wall.addingTimeInterval(offset)
        let legs = timedLegs
        let evidence = TrainProgress(legs: legs, now: at, liveLocation: nil)
        let active = evidence.activeLeg
        if active?.legIndex != activeLeg {
            // A different train (or none): start again, placed at the evidence.
            activeLeg = active?.legIndex
            let bus = active.map { route.legs[$0.legIndex].mode == "bus" } ?? false
            driver = MotionDriver(maxSpeed: bus ? Self.busMaxSpeed : TrainProgress.maxSpeed)
        }
        driver.update(evidence.target, at: at)
        let shown = driver.chainage.map {
            TrainProgress(legs: legs, now: at, liveLocation: nil, drawn: $0)
        } ?? evidence
        progress = shown
        // The ride recorder gets the rail tracker's working too: the 13 Oct Thameslink recording had only GPS, so its
        // overshoot left no evidence (Change 100, F5).
        if recorder.isRecording, wall.timeIntervalSince(lastEstimateLog) >= Self.estimateEvery {
            lastEstimateLog = wall
            recorder.log("railEstimate", Self.estimateRow(shown, evidence: evidence, active: active))
        }
        #if DEBUG
        if Int(at.timeIntervalSince1970) % 5 == 0, let p = shown.position, let v = shown.vehicle {
            let t = evidence.target
            verify("[LC-VERIFY] journey track leg=\(p.legIndex) call=\(v.index)/\((active?.calls.count ?? 1) - 1) drawn=\(Int(p.chainage)) target=\(t.map { Int($0.chainage) } ?? -1) upper=\(t.map { Int($0.upper) } ?? -1) speed=\(t.map { String(format: "%.1f", $0.speed) } ?? "-") phase=\(shown.phase.map { "\($0)" } ?? "nil") \(shown.headline)")
        }
        #endif
        return shown
    }

    /// The ride log's "railEstimate" row (a contract: the replay tools read these keys).
    private static func estimateRow(_ shown: TrainProgress, evidence: TrainProgress, active: TrainProgress.Leg?) -> [String: Any] {
        let iso = Clock.iso8601()
        var row: [String: Any] = ["source": "Timetable", "headline": shown.headline]
        if let p = shown.position { row["s"] = p.chainage; row["leg"] = p.legIndex }
        if let v = shown.vehicle { row["call"] = v.index }
        if let t = evidence.target { row["target"] = t.chainage; row["upper"] = t.upper; row["speed"] = t.speed }
        if let calls = active?.calls {
            row["calls"] = calls.map { call -> [String: Any] in
                var c: [String: Any] = ["name": call.name, "s": call.chainage, "left": call.left, "time": iso.string(from: call.time)]
                if let a = call.actual { c["actual"] = iso.string(from: a) }
                return c
            }
        }
        return row
    }

    // MARK: The track

    /// Fetches a line's own track for each leg sent as chords (Change 57, 100), and keeps the train where it was relative
    /// to its stations on the new line.
    public func loadTracks() async {
        for (index, leg) in route.legs.enumerated() where !leg.isWalking && fetchedTracks[index] == nil {
            let name = leg.lineName?.isEmpty == false ? leg.lineName! : leg.label
            let points = stations(leg).points
            // Already on the shipped track, or the planner's own path is dense enough to be the track: nothing to fetch.
            guard tracks.shipped(leg, points: points) == nil,
                  RailTrack.isChords(leg.coordinates, stops: points.count) else { continue }
            guard let piece = await tracks.fetched(leg, points: points) else {
                #if DEBUG
                verify("[LC-VERIFY] journey leg \(index) no track for \(name) (planner points=\(leg.coordinates.count))")
                #endif
                continue
            }
            // Same place relative to the stations on the new line: no jump.
            let old = geometries[index].map { TrainProgress.callChainage($0.geometry) }
            fetchedTracks[index] = piece
            let new = TrainProgress.callChainage(geometry(index, leg))
            if activeLeg == index, let old {
                driver.remap(oldStops: old, newStops: new)
                driver.update(nil, at: trackingNow)
            }
            recorder.log("geometry", ["leg": index, "line": name, "source": "planner-track", "points": piece.count,
                                      "plannerPoints": leg.coordinates.count])
        }
    }

    private func stopCoordinate(_ leg: JourneyLeg, _ index: Int) -> Coordinate? {
        guard let coords = leg.stopCoords, coords.indices.contains(index), coords[index].count == 2,
              coords[index][0] != 0 || coords[index][1] != 0 else { return nil }
        return Coordinate(latitude: coords[index][0], longitude: coords[index][1])
    }

    private func start(of leg: JourneyLeg) -> Coordinate? {
        if let lat = leg.fromLat, let lon = leg.fromLon, lat != 0 { return Coordinate(latitude: lat, longitude: lon) }
        return leg.coordinates.first
    }

    private func end(of leg: JourneyLeg) -> Coordinate? {
        if let lat = leg.toLat, let lon = leg.toLon, lat != 0 { return Coordinate(latitude: lat, longitude: lon) }
        return leg.coordinates.last
    }

    /// The stations of a leg, boarding to alighting, and where each is.
    private func stations(_ leg: JourneyLeg) -> (names: [String], points: [Coordinate?]) {
        let stops = leg.stops ?? []
        let names = [leg.from ?? ""] + (stops.isEmpty ? [leg.to ?? ""] : stops)
        var points: [Coordinate?] = [start(of: leg)]
        points += stops.isEmpty ? [end(of: leg)] : stops.indices.map { stopCoordinate(leg, $0) }
        if points[points.count - 1] == nil { points[points.count - 1] = end(of: leg) }
        return (names, points)
    }

    /// A transit leg's line and its stations' places on it (Change 57): a TfL line's own track when it has arrived, else
    /// the planner's path, with National Rail's station-to-station chords rounded into curves. Built once per input.
    private func geometry(_ index: Int, _ leg: JourneyLeg) -> RouteGeometry {
        let points = stations(leg).points
        // The planner's own path is the track when it is denser than the calls (DLR London City Airport-Woolwich Arsenal:
        // 92 points for 2 stops); TfL's line shape is only the stations, so it is used only when the planner sent no more
        // than chords (Change 100). Rail: London's track, shipped with the app, when it covers every stretch of the leg
        // (Change 101); else the planner's own path when it is track, else the track fetched for it (Change 100).
        let network = tracks.shipped(leg, points: points)
        let detailed = network != nil || !RailTrack.isChords(leg.coordinates, stops: points.count)
        let track = network ?? (detailed ? nil : fetchedTracks[index])
        let line = track ?? leg.coordinates
        let signature = GeometrySignature(
            count: line.count, stops: points.count, trackShape: track != nil || detailed,
            samples: [line.first, line.last, line.count > 2 ? line[line.count / 2] : nil].compactMap({ $0 }).flatMap { [$0.latitude, $0.longitude] })
        if let cached = geometries[index], cached.signature == signature { return cached.geometry }
        let built = RouteGeometry.build(line: line, stops: points, trackShape: track != nil || detailed)
        geometries[index] = (signature, built)
        paths[index] = built.path
        #if DEBUG
        verify("[LC-VERIFY] journey leg \(index) line source=\(built.source.rawValue) planner=\(leg.coordinates.count) drawn=\(built.path.coordinates.count) stations=\(points.count) length=\(Int(built.path.length))m")
        #endif
        return built
    }

    /// Every transit leg as an ordered list of calls, each with a time and a place on the leg's line. Boarding and
    /// alighting times are TfL's; calls in between are spaced evenly and shown as estimates.
    private var timedLegs: [TrainProgress.Leg] {
        var result: [TrainProgress.Leg] = []
        var cursor = DepartureFormatting.date(fromISO8601: route.departureTime)
        for (index, leg) in route.legs.enumerated() {
            let minutes = Double(leg.durationMinutes ?? 0)
            let start = leg.departureTime.flatMap(DepartureFormatting.date(fromISO8601:)) ?? cursor
            let end = leg.arrivalTime.flatMap(DepartureFormatting.date(fromISO8601:))
                ?? start?.addingTimeInterval(minutes * 60)
            cursor = end
            guard !leg.isWalking, let start, let end, end > start else { continue }

            let (names, points) = stations(leg)
            let geo = geometry(index, leg)
            let chainage = TrainProgress.callChainage(geo)
            let count = names.count

            let step = end.timeIntervalSince(start) / Double(max(1, count - 1))
            var calls: [TrainProgress.Call] = []
            for (i, name) in names.enumerated() {
                var time = start.addingTimeInterval(step * Double(i))
                if let previous = calls.last, time < previous.time { time = previous.time }
                let snapped = geo.snapped.indices.contains(i) ? geo.snapped[i] : nil
                calls.append(TrainProgress.Call(name: lcDisplayName(name), time: time, exact: i == 0 || i == count - 1, actual: nil,
                                                departure: nil, left: false,
                                                coordinate: snapped ?? points[i], chainage: chainage.indices.contains(i) ? chainage[i] : 0))
            }
            result.append(TrainProgress.Leg(legIndex: index, calls: calls, isLive: false, vehicle: VehicleWord.word(forMode: leg.mode)))
        }
        return result
    }

    // MARK: J1

    /// J1: the rider's fix is within `atStationMetres` of the first ride's boarding place ("Looks like you're at the
    /// station?"). No usable fix, or no ride: false.
    public func atBoarding(_ location: RiderLocation) -> Bool {
        guard let leg = route.legs.first(where: { !$0.isWalking }), let lat = leg.fromLat, let lon = leg.fromLon,
              let fix = location.directionFix(now: now()) else { return false }
        let boarding = Coordinate(latitude: lat, longitude: lon)
        guard boarding.isUsablePlace else { return false }
        return RoutePath.metres(fix.coordinate, boarding) < Self.atStationMetres
    }
}
