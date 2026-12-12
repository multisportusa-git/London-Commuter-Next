@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// The planned journey's tracker (Change 57, 100, J1), which sat in `JourneyView` until 11 Dec 2026: the motion per mode,
// the shown progress, the ride recorder's estimates, the fetched track and the "at the station?" question. Every clock
// is the test's own; no test waits.

@MainActor
private final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

/// The ride files, as rows.
private final class Rides: RideFileSink {
    var lines: [[String: Any]] = []
    func open(name: String) -> String? { name }
    func append(_ line: Data) {
        if let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { lines.append(row) }
    }
    func close() {}
    func prune(protecting open: String?) {}
    var build: String { "test" }
    func rows(_ type: String) -> [[String: Any]] { lines.filter { $0["type"] as? String == type } }
}

private let board = C237.london("08:00")
private func trip(_ legs: [JourneyLeg]) -> JourneyRoute {
    JourneyRoute(durationMinutes: 30, departureTime: C237.stamp(board), arrivalTime: C237.stamp(board.addingTimeInterval(1800)),
                 legs: legs, transferNote: "")
}
/// Jubilee 08:00-08:10 as station-to-station chords (no planner path).
private var tube: JourneyLeg { C237.ride("Jubilee", "tube", C237.home, C237.work, at: board, minutes: 10) }
/// The 486 08:12-08:27.
private var bus: JourneyLeg { C237.ride("486", "bus", C237.work, C237.home, at: board.addingTimeInterval(720), minutes: 15) }
/// Charlton to Canary Wharf with a bend of up to about 110 m: longer than the chord, so a remap shows.
private let bentTrack: [[Double]] = (0...11).map { i in
    let f = Double(i) / 11
    let lat = C237.home.lat! + (C237.work.lat! - C237.home.lat!) * f + 0.001 * sin(f * .pi)
    let lon = C237.home.lon! + (C237.work.lon! - C237.home.lon!) * f
    return [lat, lon]
}

@MainActor
@Suite("Journey tracking store (Change 57, 100, J1)")
struct JourneyTrackingStoreTests {
    fileprivate let clock = TestClock(board.addingTimeInterval(300))
    fileprivate let rides = Rides()

    func recorder(recording: Bool) -> RideRecorder {
        let clock = clock
        let r = RideRecorder(sink: rides, store: MemoryKeyValueStore([:]), now: { clock.now })
        if recording { r.start(meta: [:]) }
        return r
    }
    func store(_ route: JourneyRoute, broker: ScriptedBroker = ScriptedBroker(), network: RailNetwork? = nil,
               recording: Bool = false, offset: TimeInterval = 0) -> JourneyTrackingStore {
        let clock = clock
        return JourneyTrackingStore(route: route, tracks: JourneyTracks(broker: broker, network: network),
                                    recorder: recorder(recording: recording), offset: offset, now: { clock.now })
    }
    /// One second of the screen: a frame, then the tick.
    func second(_ s: JourneyTrackingStore) -> TrainProgress {
        clock.advance(1)
        s.frame()
        return s.tick()
    }

    // MARK: The motion

    @Test func eachModeHasItsDriverAndANewLegStartsAgain() {
        let s = store(trip([tube, bus]))
        s.tick()
        #expect(s.activeLeg == 0 && s.maxSpeed == TrainProgress.maxSpeed, "a train: the rail tracker's top speed")
        _ = second(s)
        let onTube = s.chainage
        #expect(onTube != nil)
        _ = second(s)
        #expect(s.chainage != nil && s.chainage! >= onTube!, "the same leg keeps its motion")

        clock.now = board.addingTimeInterval(1200)  // 08:20, on the 486
        s.tick()
        #expect(s.activeLeg == 1 && s.maxSpeed == 16, "a bus: 16 m/s")
        #expect(s.chainage == nil, "a different vehicle starts again, placed at the evidence by the next frame")
        _ = second(s)
        #expect(s.chainage != nil)
    }

    @Test func theShownProgressIsWhereTheDriverIs() {
        let s = store(trip([tube]))
        let first = s.tick()
        #expect(first.drawn == nil && first.position != nil, "before the first frame: the times' own place")
        let shown = second(s)
        #expect(shown.drawn != nil && shown.drawn == s.chainage)
        #expect(shown.position?.chainage == s.chainage && s.progress?.drawn == s.chainage, "the map and the list agree")
    }

    @Test func aQAOffsetMovesTheTrackerNotTheRecordersClock() {
        let s = store(trip([tube]), recording: true, offset: 600)
        clock.now = board.addingTimeInterval(-300)  // 07:55 on the wall: 08:05 to the tracker
        #expect(s.tick().now == board.addingTimeInterval(300) && s.activeLeg == 0)
        #expect(rides.rows("railEstimate").first?["t"] as? String == "2026-10-15T06:55:00.000Z")
    }

    // MARK: The ride recorder

    @Test func theRecorderGetsOneEstimateEveryFiveSecondsWhileRecording() throws {
        let s = store(trip([tube]), recording: true)
        var shown: [TrainProgress] = [s.tick()]
        for _ in 1...11 { shown.append(second(s)) }
        let rows = rides.rows("railEstimate")
        #expect(rows.count == 3, "at 0, 5 and 10 s")
        #expect(rows.map { $0["t"] as? String } == ["2026-10-15T07:05:00.000Z", "2026-10-15T07:05:05.000Z", "2026-10-15T07:05:10.000Z"])
        let last = try #require(rows.last)
        #expect(last["source"] as? String == "Timetable" && last["headline"] as? String == shown[10].headline)
        #expect(last["leg"] as? Int == 0 && last["s"] as? Double == shown[10].position?.chainage && last["call"] as? Int == 0)
        #expect(last["target"] is Double && last["upper"] is Double && last["speed"] is Double)
        let calls = try #require(last["calls"] as? [[String: Any]])
        #expect(calls.map { $0["name"] as? String } == ["Charlton", "Canary Wharf"])
        #expect(calls.map { $0["time"] as? String } == ["2026-10-15T07:00:00Z", "2026-10-15T07:10:00Z"])
        #expect(calls.allSatisfy { $0["s"] is Double && $0["left"] as? Bool == false && $0["actual"] == nil })
    }

    @Test func notRecordingLogsNoEstimate() {
        let s = store(trip([tube]), recording: false)
        s.tick()
        for _ in 1...11 { _ = second(s) }
        #expect(rides.lines.isEmpty)
    }

    // MARK: The track

    @Test func aFetchedTrackReplacesTheChordsAndTheTrainKeepsItsPlace() async throws {
        let track = bentTrack
        let broker = ScriptedBroker(journeys: { _, _, _, _ in
            var leg = C237.ride("Jubilee", "tube", C237.home, C237.work, at: board, minutes: 10)
            leg.path = track
            return [JourneyRoute(durationMinutes: 10, departureTime: C237.stamp(board), arrivalTime: C237.stamp(board), legs: [leg],
                                 transferNote: "")]
        })
        let s = store(trip([tube]), broker: broker, recording: true)
        _ = s.tick()
        let before = second(s)
        let chord = try #require(s.paths[0]).length
        let oldStops = try #require(before.legs.first).calls.map(\.chainage)
        let old = try #require(s.chainage)

        await s.loadTracks()

        #expect(broker.asks == ["journey CTN 940GZZLUCYF tube - - -"])
        let fetched = try #require(s.fetchedTracks[0])
        #expect(try #require(s.paths[0]).length > chord + 1, "the leg is drawn on the fetched track")
        let moved = try #require(s.chainage)
        let after = s.tick()
        #expect(s.chainage == moved, "a tick sets the target; only a frame moves the train")
        let newStops = try #require(after.legs.first).calls.map(\.chainage)
        let was = (old - oldStops[0]) / (oldStops[1] - oldStops[0])
        let now = (moved - newStops[0]) / (newStops[1] - newStops[0])
        #expect(abs(was - now) < 1e-9, "no jump: the same place between its stations")
        #expect(newStops[1] - newStops[0] > oldStops[1] - oldStops[0] + 1)
        let geometry = rides.rows("geometry")
        #expect(geometry.count == 1)
        #expect(geometry.first?["leg"] as? Int == 0 && geometry.first?["line"] as? String == "Jubilee"
                && geometry.first?["source"] as? String == "planner-track" && geometry.first?["points"] as? Int == fetched.count
                && geometry.first?["plannerPoints"] as? Int == 0)

        await s.loadTracks()
        #expect(broker.asks.count == 1, "a leg's track is fetched once")
    }

    @Test func aDensePlannerPathOrTheShippedTrackFetchesNothing() async throws {
        var dense = tube
        dense.path = bentTrack
        let broker = ScriptedBroker()
        let planner = store(trip([dense]), broker: broker)
        await planner.loadTracks()
        planner.tick()
        #expect(broker.asks.isEmpty && planner.fetchedTracks.isEmpty)
        #expect(try #require(planner.paths[0]).length > RoutePath.metres(C237.home.coordinate!, C237.work.coordinate!) + 1,
                "drawn on the planner's own path")

        let rail = C237.ride("Southeastern", "national-rail", C237.home, C237.work, at: board, minutes: 10)
        let shipped = store(trip([rail]), broker: broker, network: Self.network)
        await shipped.loadTracks()
        shipped.tick()
        #expect(broker.asks.isEmpty && shipped.fetchedTracks.isEmpty)
        #expect(try #require(shipped.paths[0]).length > RoutePath.metres(C237.home.coordinate!, C237.work.coordinate!) + 1,
                "drawn on the shipped track")

        let walk = JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: 5, departureTime: C237.stamp(board))
        await store(trip([walk]), broker: broker).loadTracks()
        #expect(broker.asks.isEmpty, "a walk has no track to fetch")
    }

    // MARK: J1: "Looks like you're at the station?"

    @Test func theRiderIsAtTheStationWithin500mOfTheFirstRidesBoarding() {
        let walk = JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: 5, departureTime: C237.stamp(board))
        let s = store(trip([walk, tube]))
        func at(_ lat: Double, _ lon: Double) -> RiderLocation {
            RiderLocation(status: .authorizedWhenInUse, isPrecise: true,
                          location: LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: 10,
                                                verticalAccuracy: 10, course: -1, speed: 0, timestamp: clock.now), request: {})
        }
        let home = C237.home
        #expect(s.atBoarding(at(home.lat! + 0.004, home.lon!)), "about 445 m north of Charlton")
        #expect(!s.atBoarding(at(home.lat! + 0.005, home.lon!)), "about 556 m: not there")
        #expect(!s.atBoarding(RiderLocation(request: {})), "no fix: no question")
        #expect(!store(trip([walk])).atBoarding(at(home.lat!, home.lon!)), "no ride: no question")
    }

    // MARK: Fixtures

    /// The shipped network with one curving stretch, Charlton to Canary Wharf.
    static let network: RailNetwork = {
        func encode(_ path: [[Double]]) -> String {
            var out = "", plat = 0, plon = 0
            for p in path {
                let ilat = Int((p[0] * 1e5).rounded()), ilon = Int((p[1] * 1e5).rounded())
                for v0 in [ilat - plat, ilon - plon] {
                    var v = v0 < 0 ? ~(v0 << 1) : v0 << 1
                    while v >= 0x20 { out.append(Character(UnicodeScalar(UInt8((0x20 | (v & 0x1F)) + 63)))); v >>= 5 }
                    out.append(Character(UnicodeScalar(UInt8(v + 63))))
                }
                plat = ilat; plon = ilon
            }
            return out
        }
        let json: [String: Any] = [
            "stations": [["Charlton", C237.home.lat!, C237.home.lon!], ["Canary Wharf", C237.work.lat!, C237.work.lon!]],
            "stationIds": ["CTN", "940GZZLUCYF"],
            "segments": [[0, 1, encode(bentTrack)]],
        ]
        return RailNetwork(json: try! JSONSerialization.data(withJSONObject: json))!
    }()
}
