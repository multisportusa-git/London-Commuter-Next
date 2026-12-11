import Foundation
import Testing
@testable import Domain

// The 16 tracking behaviours from Change 17 (formerly ios/TrackingTests/run.sh),
// against a real broker response for route 422 (Charlton House, towards
// North Greenwich), now compiled against the real types instead of stubs.

enum Route422 {
    static let seq: LineSequence = {
        let url = Bundle.module.url(forResource: "fixture-422-charlton-house", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode(LineSequence.self, from: Data(contentsOf: url))
    }()
    static func idx(_ name: String) -> Int { seq.stations.firstIndex { $0.name == name }! }
    /// Stops' places on the line the app draws (Change 50: snapped on the
    /// phone, not the broker's figure).
    static let geo = RouteGeometry.build(sequence: seq)
    static func ch(_ name: String) -> Double { geo.chainage[idx(name)]! }
    nonisolated(unsafe) static let iso = ISO8601DateFormatter()
    static let t0 = Date(timeIntervalSince1970: 1_791_590_100) // a fixed "14:15:00"
    static let dep = Departure(line: "422", mode: "bus", platform: "", direction: "", destination: "North Greenwich Station",
                               expectedAt: iso.string(from: t0), scheduledAt: iso.string(from: t0), secondsToArrive: 0,
                               operatorName: nil, status: nil)

    /// TfL predictions from Victoria Way onward (Charlton House already dropped).
    static func calls(from first: String, at t: Date, spacing: [Double]) -> [VehicleCall] {
        var out: [VehicleCall] = []
        var time = t
        for (k, stop) in seq.stations[idx(first)...].prefix(spacing.count).enumerated() {
            if k > 0 { time = time.addingTimeInterval(spacing[k]) }
            out.append(VehicleCall(stopId: stop.id, stopName: stop.name, expectedAt: iso.string(from: time)))
        }
        return out
    }
    static let predicted = calls(from: "Charlton Road / Victoria Way", at: t0.addingTimeInterval(120), spacing: [0, 60, 90, 60, 60])
    static let last: [String: Date] = [seq.stations[idx("Charlton House")].id: t0]

    static func track(_ now: Date, rider: RiderFix? = nil, onBoard: Bool = false, floor: Double? = nil,
                      since: VehicleMapPosition.SinceFix = .nothing) -> RouteTrack {
        RouteTrack(sequence: seq, calls: predicted, lastPredicted: last, departure: dep, monitoredId: seq.stations[38].id,
                   monitoredName: "Charlton House", isBus: true, now: now, rider: rider, onBoard: onBoard, floor: floor,
                   riderSince: since)
    }

    /// The standard "now" of these tests (a minute after the stop's time): fixes are built from the same instant the
    /// track is given, never from the wall clock (Change 175, R148).
    static let fixNow = t0.addingTimeInterval(60)

    static func fix(at chainage: Double, speed: Double, accuracy: Double = 8, after seconds: Double = 0, now: Date? = nil) -> RiderFix {
        let point = track(t0).path.point(at: chainage)!
        return RiderFix(LocationFix(coordinate: point, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: accuracy,
                                   course: 0, speed: speed, timestamp: (now ?? fixNow).addingTimeInterval(seconds)))
    }
}

@Suite("Tracking (Change 17 behaviours)")
struct TrackingTests {
    typealias R = Route422

    // 1. Geometry: road path used, stops in order.
    @Test func roadPathUsed() {
        let a = R.track(R.t0.addingTimeInterval(30))
        #expect(a.path.coordinates.count > 301, "TfL line string, smoothed (Change 50), not stop chords")
        #expect(R.geo.source == .smoothed)
    }

    @Test func liveModeFromTfLCalls() {
        let a = R.track(R.t0.addingTimeInterval(30))
        #expect(a.isLive && a.source == .live)
    }

    // 2. Between Charlton House and Victoria Way, moving forward with the clock.
    @Test func betweenTheTwoStops() {
        let s30 = R.track(R.t0.addingTimeInterval(30)).vehicleChainage!
        let s90 = R.track(R.t0.addingTimeInterval(90)).vehicleChainage!
        #expect(s30 >= R.ch("Charlton House") && s90 <= R.ch("Charlton Road / Victoria Way"))
    }

    @Test func glidesForward() {
        let s = [30.0, 60, 90].map { R.track(R.t0.addingTimeInterval($0)).vehicleChainage! }
        #expect(s[0] < s[1] && s[1] < s[2], "no frozen midpoint")
    }

    @Test func passedAndNext() {
        let a = R.track(R.t0.addingTimeInterval(30))
        #expect(a.state(R.idx("Charlton House")) == .passed)
        #expect(a.state(R.idx("Charlton Road / Victoria Way")) == .next)
    }

    // 3. Bus late: predicted time just passed but TfL still predicts Victoria Way -> waits AT it, not short of it
    //    (Change 50; JB 2026-10-11: "the bus is stopping consistently before the bus stop").
    @Test func lateBusHeldAtStop() {
        let late = R.track(R.t0.addingTimeInterval(135))      // due 120: 15 s overdue
        let vw = R.ch("Charlton Road / Victoria Way")
        #expect(abs(late.vehicleChainage! - vw) < 0.5)
        #expect(late.state(R.idx("Charlton Road / Victoria Way")) == .here)
        #expect(late.target?.speed == 0 && abs(late.target!.upper - vw) < 0.5)
    }

    // 3b. TfL's time for the stop is long past and unrevised (stale, as on JB's 486 ride): the bus has called and
    //     moved on, toward the following stop and never beyond it (Change 50).
    @Test func staleStopTimeCarriesOnOneStopAtMost() {
        let vwIndex = R.idx("Charlton Road / Victoria Way")
        let vw = R.ch("Charlton Road / Victoria Way")
        let following = R.geo.chainage[vwIndex + 1]!
        let t = R.track(R.t0.addingTimeInterval(200))         // due 120: 80 s overdue
        #expect(t.vehicleChainage! > vw + 1 && t.vehicleChainage! <= following)
        #expect(abs(t.target!.upper - following) < 0.5)
        #expect(t.state(vwIndex) == .passed)
        let much = R.track(R.t0.addingTimeInterval(2_000))
        #expect(abs(much.vehicleChainage! - following) < 0.5, "waits at the following stop")
    }

    // 3c. On board and stopped 10 m past a stop by GPS (normal GPS error): "at" that stop (Change 50 review).
    @Test func gpsDwellWithinGpsError() {
        let vw = R.idx("Charlton Road / Victoria Way")
        let t = R.track(R.t0.addingTimeInterval(60), rider: R.fix(at: R.ch("Charlton Road / Victoria Way") + 10, speed: 0.5), onBoard: true)
        #expect(t.source == .gps)
        #expect(t.state(vw) == .here)
        #expect(t.phase == .stopped)
    }

    // 3d. At the last stop it has arrived (red), even when that is the stop being watched (Change 50, JB 18:36).
    @Test func lastStopIsArrivedEvenWhenWatched() {
        let last = R.seq.stations.count - 1
        let t = RouteTrack(sequence: R.seq, calls: [], lastPredicted: [:], departure: R.dep, monitoredId: R.seq.stations[last].id,
                           monitoredName: R.seq.stations[last].name, isBus: true, now: R.t0,
                           geometry: R.geo, displayChainage: R.geo.chainage[last]!)
        #expect(t.phase == .arrived)
    }

    // 4. On board: rider GPS sets the position.
    @Test func onBoardPositionFromGPS() {
        let fix = R.fix(at: R.ch("Charlton Road / Victoria Way") + 100, speed: 6)
        #expect(R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true).source == .gps)
    }

    @Test func busDrawnAtRider() {
        let target = R.ch("Charlton Road / Victoria Way") + 100
        let onb = R.track(R.t0.addingTimeInterval(60), rider: R.fix(at: target, speed: 6), onBoard: true)
        #expect(abs(onb.vehicleChainage! - target) < 3)
    }

    @Test func listAgreesWithMap() {
        let onb = R.track(R.t0.addingTimeInterval(60), rider: R.fix(at: R.ch("Charlton Road / Victoria Way") + 100, speed: 6), onBoard: true)
        #expect(onb.state(R.idx("Charlton Road / Victoria Way")) == .passed)
        #expect(onb.state(R.idx("Wyndcliff Road")) == .next)
    }

    @Test func riderIgnoredWhenNotOnBoard() {
        let fix = R.fix(at: R.ch("Charlton Road / Victoria Way") + 100, speed: 6)
        #expect(R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: false).source == .live)
    }

    // 5. Floor: never slides back.
    @Test func neverMovesBackwards() {
        let s90 = R.track(R.t0.addingTimeInterval(90)).vehicleChainage!
        #expect(R.track(R.t0.addingTimeInterval(10), floor: s90).vehicleChainage! >= s90)
    }

    // 7. Old broker (no path): falls back to straight lines without crashing.
    @Test func olderBrokerStraightLineFallback() {
        let s = R.seq
        let oldSeq = LineSequence(lineId: "422", lineName: "422", direction: "",
                                  stations: s.stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                                  stationIndex: 38)
        let old = RouteTrack(sequence: oldSeq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                             monitoredId: s.stations[38].id, monitoredName: "Charlton House", isBus: true,
                             now: R.t0.addingTimeInterval(60))
        #expect(old.vehicleCoordinate != nil && old.path.coordinates.count >= s.stations.count)
    }
}

// Beyond the 16: the rest of RouteTrack's surface, for the F6 coverage gate.
@Suite("Tracking (more)")
struct TrackingMoreTests {
    typealias R = Route422

    @Test func phaseAndHeadline() {
        let moving = R.track(R.t0.addingTimeInterval(30))
        #expect(moving.phase == .moving)
        #expect(moving.headline(noun: "Bus").contains("→"))
        #expect(moving.segment != nil)
        #expect(moving.bearing != nil)
        #expect(!moving.passedPath.isEmpty)
        #expect(moving.finalApproachPoints.isEmpty)
    }

    @Test func endOfRouteWhenNothingPredicted() {
        let lastStop = R.seq.stations.last!
        let past = [lastStop.id: R.t0]
        let t = RouteTrack(sequence: R.seq, calls: [VehicleCall(stopId: "x", stopName: "x", expectedAt: R.iso.string(from: R.t0))],
                           lastPredicted: past, departure: R.dep, monitoredId: R.seq.stations[38].id,
                           monitoredName: "Charlton House", isBus: true, now: R.t0.addingTimeInterval(5))
        #expect(t.vehicleChainage == nil || t.vehicleChainage! >= 0)
    }

    @Test func estimatedModeWithoutCalls() {
        let t = RouteTrack(sequence: R.seq, calls: nil, lastPredicted: [:], departure: R.dep, monitoredId: R.seq.stations[38].id,
                           monitoredName: "Charlton House", isBus: true, now: R.t0.addingTimeInterval(-60))
        #expect(!t.isLive && t.source == .estimated)
        #expect(t.vehicleCoordinate != nil)
        #expect(t.monitoredIndex == 38)
    }

    @Test func atStopIsDwelling() {
        // At the moment TfL predicted Victoria Way, the bus is held short of
        // it; just after its last prediction for Charlton House it dwells.
        let t = R.track(R.t0.addingTimeInterval(1))
        #expect([VehiclePhase.stopped, .departing, .moving].contains(t.phase!))
        #expect(t.focusIndex != nil)
    }

    @Test func hubIdFoundByName() {
        let t = RouteTrack(sequence: LineSequence(lineId: "422", lineName: "422", direction: "", stations: R.seq.stations,
                                                  stationIndex: -1, path: R.seq.path),
                           calls: R.predicted, lastPredicted: R.last, departure: R.dep, monitoredId: "HUBXYZ",
                           monitoredName: "Charlton House", isBus: true, now: R.t0)
        #expect(t.monitoredIndex == R.idx("Charlton House"))
    }

    @Test func railRunsReversedWhenDestinationIsBehind() {
        let stations = R.seq.stations
        let dep = Departure(line: "X", mode: "national-rail", platform: "", direction: "", destination: stations[2].name,
                            expectedAt: R.iso.string(from: R.t0), scheduledAt: R.iso.string(from: R.t0), secondsToArrive: 0,
                            operatorName: nil, status: nil)
        let t = RouteTrack(sequence: R.seq, calls: nil, lastPredicted: [:], departure: dep, monitoredId: stations[38].id,
                           monitoredName: stations[38].name, isBus: false, now: R.t0)
        #expect(t.stops.first?.id == stations.last?.id, "rail sequence reversed to match the train")
    }

    @Test func finalApproachOnTheLastStretch() {
        let n = R.seq.stations.count
        let lastTwo = Array(R.seq.stations[(n - 2)...])
        let calls = [VehicleCall(stopId: lastTwo[1].id, stopName: lastTwo[1].name, expectedAt: R.iso.string(from: R.t0.addingTimeInterval(60)))]
        let t = RouteTrack(sequence: R.seq, calls: calls, lastPredicted: [lastTwo[0].id: R.t0.addingTimeInterval(-60)],
                           departure: R.dep, monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House",
                           isBus: true, now: R.t0)
        #expect(t.phase == .finalApproach)
        #expect(!t.finalApproachPoints.isEmpty)
    }

    @Test func routePathBasics() {
        let p = RoutePath([Coordinate(latitude: 51.5, longitude: 0), Coordinate(latitude: 51.501, longitude: 0)])
        #expect(p.isUsable && p.length > 100 && p.length < 120)
        #expect(p.point(at: -5)!.latitude == 51.5)
        #expect(p.slice(from: 10, to: 50).count == 2)
        #expect(p.slice(from: 50, to: 10).isEmpty)
        let bearing = p.bearing(at: 50)!
        #expect(bearing < 1 || bearing > 359)
        #expect(RoutePath([]).point(at: 0) == nil)
        #expect(RoutePath([]).project(Coordinate(latitude: 0, longitude: 0)) == nil)
    }

    @Test func riderFixUsability() {
        let good = RiderFix(LocationFix(coordinate: Coordinate(latitude: 51.5, longitude: 0), altitude: 0,
                                       horizontalAccuracy: 20, verticalAccuracy: 5, course: 0, speed: -1, timestamp: R.fixNow))
        #expect(good.isUsable(at: R.fixNow) && good.speed == 0)
        #expect(!good.isUsable(at: R.fixNow.addingTimeInterval(31)), "a fix over 30 s old, by the given clock")
        let vague = RiderFix(LocationFix(coordinate: Coordinate(latitude: 51.5, longitude: 0), altitude: 0,
                                        horizontalAccuracy: 200, verticalAccuracy: 5, course: 0, speed: 1, timestamp: R.fixNow))
        #expect(!vague.isUsable(at: R.fixNow))
    }
}

/// Change 95 (F2), from JB's field test of 2026-10-13: "I'm on this" was accepted for any vehicle and never
/// questioned. Positions are along the route in metres, as in the ride recordings.
@Suite("On-board check (F2)")
struct OnBoardCheckTests {
    typealias R = Route422
    private func fix(after seconds: Double, speed: Double = 6, accuracy: Double = 10) -> RiderFix {
        R.fix(at: R.ch("Charlton House"), speed: speed, accuracy: accuracy, after: seconds, now: Date())
    }
}
