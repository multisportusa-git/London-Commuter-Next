import Foundation
import Testing
@testable import Domain

// Ledger R16 (P0, robustness audit 14 Oct, section P0-2): the tracking engines had no guard against a
// non-finite number. None is reachable today (JSON can't carry NaN and every division is guarded), but one
// that got in turned into a drawn bus stuck at -infinity, a NaN coordinate for the map, or a trap in `Int()`
// that kills the app. Every public geometry, time and motion function is now total: a degenerate input gives a
// defined finite value or nil, never NaN, and nothing converts a Double to an Int without a guard.
//
// Each test below failed on the code before the fix (the traps by crashing the test process, which is how a
// phone would have died).

private let london = Coordinate(latitude: 51.5, longitude: -0.05)
private func at(_ east: Double, _ north: Double = 0) -> Coordinate {
    // About `east` metres east and `north` metres north of `london`.
    Coordinate(latitude: 51.5 + north / 111_132, longitude: -0.05 + east / 69_300)
}
private let bad = [Double.nan, .infinity, -.infinity]

@Suite("NaN and infinity firewall (R16)")
struct NaNFirewallTests {
    // MARK: The safe Int

    @Test func safeIntNeverTraps() {
        #expect(Int(safe: .nan) == 0)
        #expect(Int(safe: 12.9) == 12)
        #expect(Int(safe: -12.9) == -12)
        #expect(Int(safe: .infinity) == Int.safeLimit)
        #expect(Int(safe: -.infinity) == -Int.safeLimit)
        #expect(Int(safe: 3e9) == Int.safeLimit, "clamped inside a 32-bit Int (the Watch)")
        #expect(Int.safeLimit <= Int(Int32.max))
        #expect(Int(safe: 1e300) > 0 && Int(safe: -1e300) < 0)
    }

    // MARK: VehicleMotion

    @Test func firstNonFiniteTargetIsIgnoredAndNextGoodOneStillPlaces() {
        for value in bad {
            var m = VehicleMotion()
            let t0 = Date(timeIntervalSince1970: 1_791_590_100)
            m.step(to: t0, target: MotionTarget(chainage: value, speed: 5, upper: 1_000))
            #expect(m.chainage == nil, "a bad first target (\(value)) places nothing")
            m.step(to: t0.addingTimeInterval(1), target: MotionTarget(chainage: 120, speed: 5, upper: 1_000))
            let s = m.chainage
            #expect(s != nil && s!.isFinite && abs(s! - 120) < 1, "the next good target places it (\(value)): \(String(describing: s))")
        }
    }

    @Test func nonFiniteTargetMidRideKeepsTheLastGoodPosition() {
        for value in bad {
            var m = VehicleMotion()
            let t0 = Date(timeIntervalSince1970: 1_791_590_100)
            for k in 0..<10 { m.step(to: t0.addingTimeInterval(Double(k)), target: MotionTarget(chainage: 100 + 5 * Double(k), speed: 5, upper: 1_000)) }
            let before = m.chainage!
            m.step(to: t0.addingTimeInterval(10), target: MotionTarget(chainage: value, speed: 5, upper: 1_000))
            m.step(to: t0.addingTimeInterval(11), target: MotionTarget(chainage: 150, speed: 5, upper: value))
            m.step(to: t0.addingTimeInterval(20), target: MotionTarget(chainage: value, speed: value, upper: value))
            #expect(m.chainage!.isFinite && m.chainage! >= before, "\(value): kept \(before), now \(m.chainage!)")
            #expect(m.speed.isFinite)
            m.step(to: t0.addingTimeInterval(21), target: MotionTarget(chainage: 300, speed: 5, upper: 1_000))
            #expect(m.chainage!.isFinite && m.chainage! >= before, "recovers on the next good target (\(value))")
        }
    }

    @Test func nonFiniteSpeedAndResponseTimeAreHarmless() {
        var m = VehicleMotion()
        let t0 = Date(timeIntervalSince1970: 1_791_590_100)
        for (k, v) in bad.enumerated() {
            m.step(to: t0.addingTimeInterval(Double(k)), target: MotionTarget(chainage: 100, speed: v, upper: 1_000, responseTime: v))
        }
        #expect(m.chainage!.isFinite && m.speed.isFinite)
    }

    @Test func aNonFiniteClockIsIgnoredAndTimeRunningBackwardsNeverMovesItBack() {
        var m = VehicleMotion()
        let t0 = Date(timeIntervalSince1970: 1_791_590_100)
        for k in 0..<5 { m.step(to: t0.addingTimeInterval(Double(k)), target: MotionTarget(chainage: 100 + 10 * Double(k), speed: 10, upper: 1_000)) }
        let before = m.chainage!
        m.step(to: Date(timeIntervalSinceReferenceDate: .nan), target: MotionTarget(chainage: 500, speed: 10, upper: 1_000))
        m.step(to: t0.addingTimeInterval(-3_600), target: MotionTarget(chainage: 10, speed: 10, upper: 1_000))
        m.step(to: t0.addingTimeInterval(6), target: MotionTarget(chainage: 160, speed: 10, upper: 1_000))
        #expect(m.chainage!.isFinite && m.chainage! >= before, "a bad clock neither sticks it nor sends it back")
    }

    @Test func driverSurvivesBadEvidence() {
        var d = MotionDriver()
        let t0 = Date(timeIntervalSince1970: 1_791_590_100)
        d.update(MotionTarget(chainage: .nan, speed: 5, upper: 1_000), at: t0)
        #expect(d.frame(at: t0) == nil)
        d.update(MotionTarget(chainage: 200, speed: 5, upper: 1_000), at: t0.addingTimeInterval(1))
        let s = d.frame(at: t0.addingTimeInterval(1))
        #expect(s != nil && s!.isFinite)
    }

    @Test func remapWithNonFiniteStopsKeepsTheOldPlace() {
        var m = VehicleMotion()
        m.step(to: Date(timeIntervalSince1970: 1_791_590_100), target: MotionTarget(chainage: 150, speed: 0, upper: 1_000))
        m.remap(oldStops: [0, 100, 200], newStops: [0, .nan, 220])
        #expect(m.chainage!.isFinite)
        m.remap(oldStops: [0, .infinity, 200], newStops: [0, 110, 220])
        #expect(m.chainage!.isFinite)
    }

    // MARK: RoutePath

    @Test func pointAtANonFiniteChainageIsNeverNaN() {
        let path = RoutePath([at(0), at(100), at(200)])
        #expect(path.point(at: .nan) == nil, "NaN used to give a NaN coordinate for the map")
        for value in [Double.infinity, -.infinity] {
            let p = path.point(at: value)
            #expect(p != nil && p!.latitude.isFinite && p!.longitude.isFinite)
        }
    }

    @Test func bearingAtANonFiniteChainageIsNil() {
        let path = RoutePath([at(0), at(100), at(200)])
        #expect(path.bearing(at: .nan) == nil)
        for value in [Double.infinity, -.infinity] { #expect(path.bearing(at: value)?.isFinite ?? true) }
        #expect(path.slice(from: .nan, to: 100).isEmpty && path.slice(from: 0, to: .nan).isEmpty)
        #expect(path.slice(from: 0, to: .infinity).allSatisfy { $0.latitude.isFinite })
    }

    @Test func pathDropsPointsThatAreNotPlaces() {
        let nan = Coordinate(latitude: .nan, longitude: -0.05)
        let inf = Coordinate(latitude: 51.5, longitude: .infinity)
        let nowhere = Coordinate(latitude: 0, longitude: 0)
        let outOfRange = Coordinate(latitude: 91, longitude: 0)
        let path = RoutePath([at(0), nan, at(100), nowhere, inf, outOfRange, at(200)])
        #expect(path.coordinates.count == 3)
        #expect(path.cumulative.allSatisfy { $0.isFinite })
        #expect(path.length > 150 && path.length < 250, "no 5,707 km chord to (0, 0): \(path.length)")
        #expect(path.point(at: 100)!.latitude.isFinite)
    }

    @Test func projectingANonFinitePlaceIsNil() {
        let path = RoutePath([at(0), at(100), at(200)])
        let nan = Coordinate(latitude: .nan, longitude: .nan)
        #expect(path.project(nan) == nil, "used to return an offset of +infinity")
        #expect(path.project(nan, from: 0, acceptWithin: 30) == nil)
        #expect(path.project(at(50), from: .nan, acceptWithin: 30) == nil)
        let ok = path.project(at(50, 3))
        #expect(ok != nil && ok!.chainage.isFinite && ok!.offset.isFinite)
    }

    @Test func degenerateGeometryGivesDefinedValues() {
        // Identical points, a zero-length segment, one point, none.
        let same = RoutePath([at(0), at(0), at(0)])
        #expect(!same.isUsable && same.length == 0)
        #expect(same.point(at: 5) != nil && same.bearing(at: 5) == nil && same.project(at(1)) == nil)
        #expect(RoutePath([at(0)]).project(at(1)) == nil)
        #expect(RoutePath([]).point(at: 5) == nil && RoutePath([]).bearing(at: 5) == nil)
        let twice = RoutePath([at(0), at(100), at(100), at(200)])
        #expect(twice.cumulative.allSatisfy { $0.isFinite } && twice.point(at: 100)!.latitude.isFinite)
    }

    @Test func smoothingDropsPointsThatAreNotPlaces() {
        let nan = Coordinate(latitude: .nan, longitude: -0.05)
        let line = [at(0), at(100), nan, at(200, 100), at(300, 100)]
        #expect(RouteSmoothing.dedupe(line).allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite })
        let rounded = RouteSmoothing.rounded(line, spacing: 2)
        #expect(!rounded.isEmpty && rounded.allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite })
        // A spacing of zero, infinity or NaN used to give an infinite count, which traps in Int().
        for spacing in [0.0, .infinity, .nan] {
            #expect(RouteSmoothing.rounded([at(0), at(100), at(100, 100)], spacing: spacing).allSatisfy { $0.latitude.isFinite })
        }
    }

    @Test func headingIsAlwaysFinite() {
        #expect(Heading.bearing(london, at(0, 100)) < 1 || Heading.bearing(london, at(0, 100)) > 359)
        #expect(Heading.bearing(london, london) == 0)
        for value in bad {
            let broken = Coordinate(latitude: value, longitude: value)
            #expect(Heading.bearing(broken, london).isFinite && Heading.bearing(london, broken).isFinite)
        }
    }

    @Test func cardinalDirectionOfANonFinitePlaceIsNil() {
        let broken = Coordinate(latitude: .nan, longitude: .nan)
        // NaN used to fall through the switch to "north".
        #expect(CardinalDirection.between(london, broken) == nil && CardinalDirection.between(broken, london) == nil)
        #expect(CardinalDirection.between(london, at(0, 500)) == .north)
    }

    // MARK: OnBoardDetector

    /// A rider on board, good fixes for a minute, against a vehicle whose chainage is `vehicle`.
    private func ride(vehicle: Double) -> OnBoardDetector {
        var det = OnBoardDetector()
        det.confirm()
        let base = Date()
        for k in 0...60 {
            let fix = RiderFix(LocationFix(coordinate: london, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8, course: 0, speed: 8,
                                          timestamp: base.addingTimeInterval(Double(k))))
            det.update(rider: fix, onPath: (chainage: 500 + 8 * Double(k), offset: 5), vehicleChainage: vehicle, now: base.addingTimeInterval(Double(k)))
        }
        return det
    }

    @Test func aVehicleAtInfinityDoesNotTrapTheDetector() {
        // Int(gap) with gap = infinity: "Fatal error: Double cannot be converted to Int" (audit, reproduced).
        for value in [-Double.infinity, .infinity, .nan] {
            let det = ride(vehicle: value)
            #expect(det.isOnBoard, "\(value): no distance to judge by, so no doubt and still on board")
            #expect(det.doubt == nil)
        }
    }

    @Test func aVehicleAbsurdlyFarAwayDoesNotTrapTheDetector() {
        let det = ride(vehicle: 1e30)
        if case .farFromVehicle(let metres)? = det.doubt { #expect(metres > 0) } else { Issue.record("expected a far-from-vehicle doubt") }
    }

    @Test func refusalIgnoresAVehicleThatCannotBeChecked() {
        let fix = RiderFix(LocationFix(coordinate: london, altitude: 0, horizontalAccuracy: 8, verticalAccuracy: 8, course: 0, speed: 8, timestamp: Date()))
        for value in bad {
            #expect(OnBoardDetector.refusal(rider: fix, onPath: (chainage: 100, offset: 5), vehicleChainage: value, isLive: true, now: fix.timestamp) == nil)
            #expect(OnBoardDetector.refusal(rider: fix, onPath: (chainage: value, offset: 5), vehicleChainage: 100, isLive: true, now: fix.timestamp) == nil)
        }
    }

    @Test func aFixThatIsNotAPlaceIsNotUsable() {
        let broken = RiderFix(LocationFix(coordinate: Coordinate(latitude: .nan, longitude: .nan), altitude: 0,
                                         horizontalAccuracy: 8, verticalAccuracy: 8, course: 0, speed: 8, timestamp: Date()))
        #expect(!broken.isUsable(at: Date()))
    }

    // MARK: RouteTrack

    /// Five stops on a straight east-west line, 400 m apart.
    private static func sequence(_ count: Int, stationIndex: Int = 0) -> LineSequence {
        let stations = (0..<count).map { i in
            LineStation(id: "S\(i)", name: "Stop \(i)", lat: 51.5, lon: -0.05 + 400.0 * Double(i) / 69_300)
        }
        return LineSequence(lineId: "x", lineName: "x", direction: "", stations: stations, stationIndex: stationIndex)
    }

    private static let t0 = Date(timeIntervalSince1970: 1_791_590_100)
    private static func track(_ seq: LineSequence, geometry: RouteGeometry? = nil, monitored: String = "S0", callAt: [Int], now: Date = t0.addingTimeInterval(30)) -> RouteTrack {
        let iso = ISO8601DateFormatter()
        let calls = callAt.map { VehicleCall(stopId: seq.stations[$0].id, stopName: seq.stations[$0].name,
                                             expectedAt: iso.string(from: t0.addingTimeInterval(Double($0) * 90))) }
        let dep = Departure(line: "x", mode: "bus", platform: "", direction: "", destination: "Stop 4", expectedAt: iso.string(from: t0),
                            scheduledAt: iso.string(from: t0), secondsToArrive: 0, operatorName: nil, status: nil)
        return RouteTrack(sequence: seq, calls: calls, lastPredicted: [:], departure: dep, monitoredId: monitored, monitoredName: "Stop 0",
                          isBus: true, now: now, geometry: geometry)
    }

    @Test func aGeometryBuiltForAnotherStationListIsRebuilt() {
        // C2: geometry for 3 stops, a sequence of 5 with a call at stop 4: chainage[4] was out of range.
        let short = Self.sequence(3), long = Self.sequence(5)
        let track = Self.track(long, geometry: RouteGeometry.build(sequence: short), callAt: [3, 4])
        #expect(track.chainage.count == long.stations.count)
        #expect(track.target != nil && track.target!.chainage.isFinite)
        #expect(track.vehicleChainage?.isFinite ?? false)
    }

    @Test func aStationIndexOutOfRangeFallsBackToTheMonitoredStop() {
        // C3: stationIndex 99 on a 5-stop sequence: focusCoordinates sliced stops[0...99].
        let seq = Self.sequence(5, stationIndex: 99)
        let track = Self.track(seq, monitored: "S3", callAt: [1, 2, 3, 4])
        #expect(track.monitoredIndex == 3)
        #expect(track.focusCoordinates.count <= 6)
        _ = track.headline(noun: "Bus")
        for i in seq.stations.indices { _ = track.state(i) }
        let negative = Self.track(Self.sequence(5, stationIndex: -7), monitored: "S2", callAt: [1, 2, 3])
        #expect(negative.monitoredIndex == 2)
    }

    @Test func aNonFiniteRiderFixDoesNotMoveTheVehicle() {
        let seq = Self.sequence(5)
        let iso = ISO8601DateFormatter()
        let calls = (1...4).map { VehicleCall(stopId: seq.stations[$0].id, stopName: seq.stations[$0].name, expectedAt: iso.string(from: Self.t0.addingTimeInterval(Double($0) * 90))) }
        let dep = Departure(line: "x", mode: "bus", platform: "", direction: "", destination: "Stop 4", expectedAt: iso.string(from: Self.t0),
                            scheduledAt: iso.string(from: Self.t0), secondsToArrive: 0, operatorName: nil, status: nil)
        for value in bad {
            let fix = RiderFix(LocationFix(coordinate: Coordinate(latitude: value, longitude: value), altitude: 0, horizontalAccuracy: 8,
                                          verticalAccuracy: 8, course: 0, speed: value, timestamp: Self.t0.addingTimeInterval(30)))
            let t = RouteTrack(sequence: seq, calls: calls, lastPredicted: [:], departure: dep, monitoredId: "S0", monitoredName: "Stop 0",
                               isBus: true, now: Self.t0.addingTimeInterval(30), rider: fix, onBoard: true)
            #expect(t.vehicleChainage?.isFinite ?? true)
            #expect(t.target.map { $0.chainage.isFinite && $0.speed.isFinite && $0.upper.isFinite } ?? true)
            #expect(t.source != .gps)
        }
    }

    // MARK: TrainProgress

    private static func progress(chainages: [Double], now: Date) -> TrainProgress {
        let calls = chainages.enumerated().map { i, s in
            TrainProgress.Call(name: "C\(i)", time: t0.addingTimeInterval(Double(i) * 120), exact: true, chainage: s)
        }
        return TrainProgress(legs: [.init(legIndex: 0, calls: calls, isLive: true)], now: now, liveLocation: nil)
    }

    @Test func aCallWithoutAFinitePlaceGivesNoTargetAndNoPosition() {
        for value in bad {
            let p = Self.progress(chainages: [0, value, 800], now: Self.t0.addingTimeInterval(130))
            #expect(p.target == nil || p.target!.chainage.isFinite)
            #expect(p.position == nil || p.position!.chainage.isFinite)
            _ = p.headline
        }
        let drawn = TrainProgress(legs: Self.progress(chainages: [0, 400, 800], now: Self.t0).legs, now: Self.t0.addingTimeInterval(130),
                                  liveLocation: nil, drawn: .nan)
        #expect(drawn.position!.chainage.isFinite, "a NaN drawn chainage falls back to the evidence")
    }

    @Test func trainProgressWithABadClockIsDefined() {
        let p = Self.progress(chainages: [0, 400, 800], now: Date(timeIntervalSinceReferenceDate: .nan))
        #expect(p.target == nil)
        _ = p.headline
        _ = p.phase
    }

    // MARK: RailNetwork

    @Test func railNetworkLookupOfANonFinitePlaceIsNil() throws {
        let network = try #require(RailNetwork.shared)
        // Int64(NaN) in the grid cell trapped.
        for value in bad {
            #expect(network.station(id: nil, coordinate: Coordinate(latitude: value, longitude: 0)) == nil)
            #expect(network.station(id: nil, coordinate: Coordinate(latitude: 51.5, longitude: value)) == nil)
        }
        #expect(network.station(id: nil, coordinate: Coordinate(latitude: 1e300, longitude: 0)) == nil)
        let run = network.track(ids: [nil, nil], coordinates: [Coordinate(latitude: .nan, longitude: .nan), london])
        #expect(run.path.allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite })
    }

    @Test func aCorruptPolylineCannotTrapTheDecoder() {
        // Each number is a step of about 4e18 (twelve continuation characters, then 7 << 60): adding two of
        // them overflowed Int and trapped.
        let huge = String(repeating: "____________F", count: 8)
        let points = RailNetwork.decode(huge)
        #expect(points.allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite && abs($0.latitude) <= 90 && abs($0.longitude) <= 180 })
    }
}
