import Foundation
import Testing
@testable import Domain

/// Change 100 (F5), from JB's field test of 2026-10-13: the DLR estimate "left" London City Airport before the
/// train arrived, lost the train after its last estimated time, ignored on-board GPS 117-285 m from the line drawn
/// through the stations (arrival shown 3 minutes late) and had nothing to go on in the Thames tunnel. (The
/// Thameslink overshoot is the rail tracker re-planning on every return to the app, fixed in LineTimelineView.)
@Suite("Tracker accuracy (F5)")
struct TrackerAccuracyTests {
    typealias R = Route422

    private func estimate(at now: Date, rider: RiderFix? = nil, onBoard: Bool = false, isBus: Bool = true,
                          since: VehicleMapPosition.SinceFix = .nothing) -> RouteTrack {
        RouteTrack(sequence: R.seq, calls: nil, lastPredicted: [:], departure: R.dep, monitoredId: R.seq.stations[38].id,
                   monitoredName: "Charlton House", isBus: isBus, now: now, rider: rider, onBoard: onBoard, riderSince: since)
    }

    /// A fix `metres` to the side of the line at `chainage`, `age` seconds old.
    private func fix(beside chainage: Double, metres: Double, age: TimeInterval, accuracy: Double = 15) -> RiderFix {
        let path = R.track(R.t0).path
        let on = path.point(at: chainage)!
        let bearing = ((path.bearing(at: chainage) ?? 0) + 90) * .pi / 180
        let lat = on.latitude + metres * cos(bearing) / 111_320
        let lon = on.longitude + metres * sin(bearing) / (111_320 * cos(on.latitude * .pi / 180))
        return RiderFix(LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0,
                                   horizontalAccuracy: accuracy, verticalAccuracy: accuracy, course: 0, speed: -1,
                                   timestamp: R.t0.addingTimeInterval(-age)))    // the estimates here run at R.t0
    }

    @Test func estimateWaitsAtYourStopUntilItIsDue() {
        let t = estimate(at: R.t0.addingTimeInterval(-20))
        let mine = t.chainage[t.monitoredIndex]
        #expect((t.target?.upper ?? .infinity) <= mine + 0.5, "never past your stop before its due time")
        #expect((t.vehicleChainage ?? .infinity) <= mine + 0.5)
        let after = estimate(at: R.t0.addingTimeInterval(30))
        #expect((after.target?.upper ?? 0) > mine, "once due, it may move on")
    }

    @Test func estimateEndsAtTheLastStopRatherThanVanishing() {
        let stopsAfter = Double(R.seq.stations.count - 1 - 38)
        let t = estimate(at: R.t0.addingTimeInterval(stopsAfter * 80 + 60))
        #expect(t.vehicleChainage != nil && t.vehicleChainage == t.chainage.last)
    }

    @Test func railRiderFurtherFromTheDrawnLineStillPlacesTheTrain() {
        let c = R.ch("Charlton House") - 600
        let rider = fix(beside: c, metres: 200, age: 0)
        let rail = RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                              monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: false,
                              now: R.t0, rider: rider, onBoard: true)
        #expect(rail.source == .gps, "200 m off a line drawn through the stations: still the train you are on")
        let bus = RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                             monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: true,
                             now: R.t0, rider: rider, onBoard: true)
        #expect(bus.source != .gps, "200 m off a road is not on the bus")
    }

    // Change 160 (R120): the carry is for a train in a tunnel (only vague fixes since the last good one). A bus with
    // no newer fix is standing still and is held at the fix; a bus whose GPS turned vague falls back to TfL.
    @Test func inATunnelTheLastGoodFixCarriesTheVehicleOn() {
        let c = R.ch("Charlton House") - 1_500
        let nextStop = R.track(R.t0).chainage.first { $0 > c + RouteTrack.atStopMetres } ?? .infinity
        let carried = estimate(at: R.t0, rider: fix(beside: c, metres: 10, age: 40), onBoard: true, isBus: false, since: .onlyVague)
        #expect(carried.source == .gps)
        #expect((carried.vehicleChainage ?? 0) > c + 100, "40 s on at a usual pace")
        #expect((carried.vehicleChainage ?? .infinity) <= nextStop + 0.5, "never past the next stop without a fix")
        let tooOld = estimate(at: R.t0, rider: fix(beside: c, metres: 10, age: RouteTrack.tunnelCarry + 10), onBoard: true,
                              isBus: false, since: .onlyVague)
        #expect(tooOld.source != .gps, "after three minutes the estimate takes over again")
        let bus = estimate(at: R.t0, rider: fix(beside: c, metres: 10, age: 40), onBoard: true, since: .onlyVague)
        #expect(bus.source != .gps, "a bus is not carried on by the clock (R120)")
        let held = estimate(at: R.t0, rider: fix(beside: c, metres: 10, age: 40), onBoard: true)
        #expect(held.basis == .riderHeld && abs((held.vehicleChainage ?? 0) - c) < 3, "no newer fix: held where the rider is")
    }

    // Review of Change 100.

    @Test func noTimesMeansNoVehicleNotOneAtTheEnd() {
        let blank = Departure(line: "422", mode: "bus", platform: "", direction: "", destination: "North Greenwich Station",
                              expectedAt: "", scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
        let t = RouteTrack(sequence: R.seq, calls: nil, lastPredicted: [:], departure: blank, monitoredId: R.seq.stations[38].id,
                           monitoredName: "Charlton House", isBus: true, now: R.t0)
        #expect(t.vehicleChainage == nil)
    }

    @Test func aFreshVagueFixOfAStandingTrainKeepsItStill() {
        let c = R.ch("Charlton House") - 1_500
        var standing = fix(beside: c, metres: 10, age: 1, accuracy: 85)
        standing = RiderFix(LocationFix(coordinate: standing.coordinate, altitude: 0, horizontalAccuracy: 85, verticalAccuracy: 85,
                                       course: 0, speed: 0, timestamp: R.t0.addingTimeInterval(-1)))
        let t = estimate(at: R.t0, rider: standing, onBoard: true, isBus: false)       // an 85 m fix places a train, not a bus
        #expect(t.source == .gps && (t.target?.speed ?? 1) == 0)
        #expect(abs((t.vehicleChainage ?? 0) - c) < 30)
    }

    @Test func aStationaryLastFixIsNotCarriedOn() {
        let c = R.ch("Charlton House") - 1_500
        let still = RiderFix(LocationFix(coordinate: fix(beside: c, metres: 5, age: 0).coordinate, altitude: 0, horizontalAccuracy: 15,
                                        verticalAccuracy: 15, course: 0, speed: 0, timestamp: R.t0.addingTimeInterval(-60)))
        let t = estimate(at: R.t0, rider: still, onBoard: true)
        #expect(abs((t.vehicleChainage ?? 0) - c) < 30, "measured standing still at the last fix: stays there")
    }

    @Test func autoOnBoardSurvivesAVagueFixAndRailChords() {
        let a = R.track(R.t0)
        var det = OnBoardDetector()
        let base = R.ch("Charlton House") - 2_000
        for k in 0..<8 {
            let f = R.fix(at: base + Double(k) * 18, speed: 6, accuracy: 10, after: Double(k) * 3, now: Date())
            det.update(rider: f, onPath: a.path.project(f.coordinate), vehicleChainage: base + Double(k) * 18, offRouteLimit: 400, now: Date())
        }
        #expect(det.mode == .auto)
        let tunnel = R.fix(at: base + 200, speed: 0, accuracy: 2_000, after: 30, now: Date())
        det.update(rider: tunnel, onPath: (chainage: base + 900, offset: 1_400), vehicleChainage: base + 300, offRouteLimit: 400, now: Date())
        #expect(det.mode == .auto, "a 2 km fix in a tunnel says nothing")
        det.update(rider: R.fix(at: base + 300, speed: 6, accuracy: 10, after: 36, now: Date()), onPath: (chainage: base + 300, offset: 250),
                   vehicleChainage: base + 320, offRouteLimit: 400, now: Date())
        #expect(det.mode == .auto, "250 m off a rail line drawn through the stations")
        det.update(rider: R.fix(at: base + 300, speed: 6, accuracy: 10, after: 40, now: Date()), onPath: (chainage: base + 300, offset: 450),
                   vehicleChainage: base + 320, offRouteLimit: 400, now: Date())
        #expect(det.mode == .notOnBoard)
    }
}
