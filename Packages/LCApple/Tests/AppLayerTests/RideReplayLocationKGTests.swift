@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KG (D1): `-qaRider <ride.jsonl>` feeds a recorded ride's GPS to the trip, and `-replay` feeds it recorded broker answers.

@MainActor
@Suite("KG ride replay location (-qaRider) and a trip under -replay")
struct RideReplayLocationKGTests {
    static func gps(_ lat: Double, _ lon: Double, _ time: String, acc: Double = 5) -> String {
        #"{"type":"gps","lat":\#(lat),"lon":\#(lon),"acc":\#(acc),"speed":-1,"course":-1,"fixTime":"\#(time)","t":"\#(time)"}"#
    }

    static func rideFile(_ lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kg-ride-\(UUID().uuidString).jsonl")
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return url
    }

    @Test func parseKeepsGpsRowsInTimeOrderAndSkipsTheRest() {
        let text = [#"{"type":"start","stationId":"WWA"}"#,
                    Self.gps(51.49, 0.06, "2026-10-15T21:48:25.000Z"),
                    "not json",
                    #"{"type":"gps","lat":"x","lon":0.03,"fixTime":"2026-10-15T21:48:30Z"}"#,
                    Self.gps(51.48, 0.03, "2026-10-15T21:47:55.224Z"),
                    #"{"type":"stop"}"#].joined(separator: "\n")
        let fixes = RideReplayLocationSource.parse(Data(text.utf8))
        #expect(fixes.map(\.latitude) == [51.48, 51.49])
        #expect(abs((fixes.last?.offset ?? 0) - 29.776) < 0.001)
        #expect(RideReplayLocationSource.parse(Data()).isEmpty)
    }

    @Test func fixesPlayFromTrackingStartAtRecordedSpacingAndPassTheGate() throws {
        let clock = TripTestClock(T.t0)
        let source = RideReplayLocationSource(rideFile: try Self.rideFile([Self.gps(51.48, 0.03, "2026-10-15T21:00:00Z"),
                                                                        Self.gps(51.483, 0.03, "2026-10-15T21:01:00Z")]),
                                              now: { clock.now })
        #expect(source.latest == nil, "nothing before the trip tracks")
        clock.advance(600)
        source.start()
        let first = try #require(source.latest)
        #expect(first.coordinate.latitude == 51.48 && first.timestamp == clock.now)
        #expect(RiderFixGate.assess(first, status: source.status, now: clock.now) == .usable)
        clock.advance(59)
        #expect(source.latest?.coordinate.latitude == 51.48)
        clock.advance(1)
        #expect(source.latest?.coordinate.latitude == 51.483)
        source.stop(); source.start()
        #expect(source.latest?.coordinate.latitude == 51.483, "a restart keeps the ride's place")
        clock.advance(60)
        #expect(RiderFixGate.assess(source.latest, status: source.status, now: clock.now) == .stale, "after the last row the ride is over")
    }

    @Test func qaRiderBuildsTheReplaySourceAndAMissingFileGivesNoFixes() throws {
        let file = try Self.rideFile([Self.gps(51.48, 0.03, "2026-10-15T21:00:00Z")])
        let built = try #require(AppServices.replayLocationSource(launch: DebugLaunch(arguments: ["-qaRider", file.path]), documents: nil))
        #expect(built.fixes.count == 1)
        let relative = try #require(AppServices.replayLocationSource(launch: DebugLaunch(arguments: ["-qaRider", file.lastPathComponent]),
                                                                     documents: file.deletingLastPathComponent()))
        #expect(relative.fixes.count == 1)
        let missing = try #require(AppServices.replayLocationSource(launch: DebugLaunch(arguments: ["-qaRider", "/no/such.jsonl"]), documents: nil))
        missing.start()
        #expect(missing.fixes.isEmpty && missing.latest == nil, "never the phone's real GPS under -qaRider")
        #expect(AppServices.replayLocationSource(launch: DebugLaunch(arguments: []), documents: nil) == nil)
    }

    /// The whole seam: broker answers from a `-replay` corpus, GPS from a `-qaRider` ride; the rider is at the stop, then on board.
    @Test func aRecordedRideAndCorpusDriveAtStopThenOnBoard() async throws {
        func file<V: Encodable>(_ path: String, _ v: V) throws -> String {
            let body = try JSONEncoder().encode(v)
            return #"{"path": "\#(path)", "body": "# + String(decoding: body, as: UTF8.self) + "}"
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kg-trip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files: [String: String] = [
            "seq.json": try file("/v1/lines/486/sequence", T.busSequence),
            "arr.json": try file("/v1/stations/S1/arrivals", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF"),
                                                               T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")]),
            "veh.json": try file("/v1/vehicles/YX61DPF/calls", T.busCalls(from: 0, first: T.at(6))),
        ]
        for (name, text) in files { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }
        let replay = try #require(AppTransport.make(launch: DebugLaunch(arguments: ["-replay", dir.path]), documents: nil) as? ReplayTransport)
        let clock = TripTestClock(T.t0)
        // At the stop, then on the bus about 170 m up the road a minute after it left (under `missedRadius`, 300 m: a fix
        // further out at the first tick after the bus left would read as a rider who missed it).
        let ride = try Self.rideFile([Self.gps(T.busStops[1].lat, T.busStops[1].lon, "2026-10-15T21:00:00Z"),
                                      Self.gps(T.busStops[1].lat + 0.0015, T.busStops[1].lon, "2026-10-15T21:09:00Z")])
        let location = RideReplayLocationSource(rideFile: ride, now: { clock.now })
        let provider = BrokerProvider(endpoint: BrokerEndpoint(baseURL: URL(string: "https://broker.test")!, apiKeyHeader: "X-Test", apiKey: "test"),
                                      transport: replay, now: { clock.now })
        let session = TripSession(provider: provider, now: { clock.now }, location: location, store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await session.tick()
        #expect(session.current?.phase == .atStop, "the ride's first fix is at the stop")
        replay.record(.init(path: "/v1/stations/S1/arrivals", body: try JSONEncoder().encode([T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")])))
        replay.record(.init(path: "/v1/vehicles/YX61DPF/calls", body: try JSONEncoder().encode(T.busCalls(from: 2, first: T.at(10)))))
        clock.set(T.at(9))
        #expect(location.latest?.coordinate.latitude == T.busStops[1].lat + 0.0015, "the minute-9 row is the one the tick reads")
        #expect(RiderFixGate.assess(location.latest, status: location.status, now: clock.now) == .usable)
        await session.tick()
        #expect(session.current?.phase == .onBoard)
        #expect(!replay.requests.isEmpty)
    }
}

// KG review (REVIEW-KG.md findings 1, 2): ride fixes are stamped on the trip's own clock (`-now`, `-qaHour`), and a ride
// is paced by when the recorder logged each row (`t`), so a cached first fix (an old `fixTime`) reads as old, not as a
// start hours before the ride.
@MainActor
@Suite("KG review: -qaRider clock and pacing")
struct RideReplayLocationKGReviewTests {
    static func row(_ lat: Double, fixTime: String?, t: String?) -> String {
        var fields = [#""type":"gps""#, #""lat":\#(lat)"#, #""lon":0.03"#, #""acc":5"#, #""speed":-1"#]
        if let fixTime { fields.append(#""fixTime":"\#(fixTime)""#) }
        if let t { fields.append(#""t":"\#(t)""#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    @Test func fixesAreStampedOnTheTripClockUnderNow() throws {
        let file = try RideReplayLocationKGTests.rideFile([RideReplayLocationKGTests.gps(51.48, 0.03, "2026-10-15T21:00:00Z")])
        let pinned = try #require(ISO8601DateFormatter().date(from: "2030-01-07T08:00:00Z"))
        let source = try #require(AppServices.replayLocationSource(launch: DebugLaunch(arguments: ["-qaRider", file.path]), documents: nil,
                                                                   clock: Clock(fixed: pinned)))
        source.start()
        let fix = try #require(source.latest)
        #expect(fix.timestamp == pinned, "the trip's clock, not the phone's")
        #expect(RiderFixGate.assess(fix, status: source.status, now: pinned) == .usable)
    }

    @Test func theAppBuildsTheTripAndTheRideOnOneClock() throws {
        let src = try SourceTree.read("AppServices.swift")
        let trip = try #require(src.components(separatedBy: "private func defaultTrip()").dropFirst().first?.components(separatedBy: "\n    }\n").first)
        #expect(trip.contains("let clock = Clock.live"))
        #expect(trip.contains("replayLocationSource(launch: .current, clock: clock)"))
        #expect(trip.contains("TripSession(provider: tripProvider, clock: clock,"))
    }

    @Test func aCachedFirstFixReadsAsOldAndTheRideKeepsItsPace() throws {
        let file = try RideReplayLocationKGTests.rideFile([
            Self.row(51.480, fixTime: "2026-10-15T19:00:00Z", t: "2026-10-15T21:00:00Z"),   // iOS's cached fix, two hours old
            Self.row(51.481, fixTime: "2026-10-15T21:00:04Z", t: "2026-10-15T21:00:05Z"),
            Self.row(51.482, fixTime: nil, t: "2026-10-15T21:00:10Z"),
        ])
        let clock = TripTestClock(T.t0)
        let source = RideReplayLocationSource(rideFile: file, now: { clock.now })
        source.start()
        let cached = try #require(source.latest)
        #expect(cached.coordinate.latitude == 51.480 && cached.timestamp == T.t0.addingTimeInterval(-7200))
        #expect(RiderFixGate.assess(cached, status: source.status, now: clock.now) == .stale)
        clock.advance(5)
        let fresh = try #require(source.latest)
        #expect(fresh.coordinate.latitude == 51.481 && fresh.timestamp == T.t0.addingTimeInterval(4))
        #expect(RiderFixGate.assess(fresh, status: source.status, now: clock.now) == .usable)
        clock.advance(5)
        #expect(source.latest?.coordinate.latitude == 51.482 && source.latest?.timestamp == T.t0.addingTimeInterval(10),
                "a row without fixTime is stamped at its log time")
    }
}
