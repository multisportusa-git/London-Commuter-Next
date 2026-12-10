@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KJ3 (J13 P2-T-1, P2-T-2). P2-T-1: the Undo after "I'm on" could not be reached on the phone: a Commute-row trip reads the
// phone's own GPS (no fix indoors), so it never offers "I'm on", and `-qaBoardLat/-qaBoardLon` did not feed it. DEBUG only:
// those two launch arguments now also place the rider for the trip. P2-T-2: a bus due within the minute reads "Due" on
// the trip as on the Commute list, never "in 0 min".

@MainActor
@Suite("KJ3 P2-T-1: -qaBoardLat/-qaBoardLon place the rider for the trip")
struct QAPositionUndoKJ3Tests {
    static func launch(_ args: [String]) -> DebugLaunch { DebugLaunch(arguments: args) }

    @Test func theBoardPositionArgsBuildAFixThatNeverAgesAndPassesTheGate() throws {
        let t0 = try #require(ISO8601DateFormatter().date(from: "2030-01-07T08:00:00Z"))
        let clock = Clock(fixed: t0)
        let source = try #require(AppServices.qaPositionLocationSource(
            launch: Self.launch(["-qaBoardLat", "51.4801", "-qaBoardLon", "0.0301"]), clock: clock))
        source.start()
        let fix = try #require(source.latest)
        #expect(fix.coordinate.latitude == 51.4801 && fix.coordinate.longitude == 0.0301)
        #expect(RiderFixGate.assess(fix, status: source.status, now: t0) == .usable)
        // A QA hold: the rider stays put; the fix is never stale however long the check takes.
        let later = t0.addingTimeInterval(3600)
        let held = try #require(AppServices.qaPositionLocationSource(
            launch: Self.launch(["-qaBoardLat", "51.4801", "-qaBoardLon", "0.0301"]), clock: Clock(fixed: later)))
        held.start()
        #expect(RiderFixGate.assess(held.latest, status: held.status, now: later) == .usable)
    }

    @Test func oneCoordinateOrANonNumberGivesNoSourceSoTheRealGpsIsUsed() {
        #expect(AppServices.qaPositionLocationSource(launch: Self.launch([])) == nil)
        #expect(AppServices.qaPositionLocationSource(launch: Self.launch(["-qaBoardLat", "51.48"])) == nil)
        #expect(AppServices.qaPositionLocationSource(launch: Self.launch(["-qaBoardLon", "0.03"])) == nil)
        #expect(AppServices.qaPositionLocationSource(launch: Self.launch(["-qaBoardLat", "x", "-qaBoardLon", "0.03"])) == nil)
    }

    @Test func aRecordedRideStillWinsOverTheBoardPosition() throws {
        let src = try SourceTree.read("AppServices.swift")
        let trip = try #require(src.range(of: "private func defaultTrip()"))
        let ride = try #require(src.range(of: "replayLocationSource(launch: .current, clock: clock)", range: trip.upperBound..<src.endIndex))
        let position = try #require(src.range(of: "qaPositionLocationSource(launch: .current, clock: clock)", range: trip.upperBound..<src.endIndex))
        #expect(ride.lowerBound < position.lowerBound, "-qaRider is read first; the position only when there is no ride")
        let line = src[src.lineRange(for: position)]
        #expect(line.contains("if replayed == nil"), "the position is a fallback, never over a ride")
        let head = src[..<position.lowerBound]
        let opened = head.range(of: "#if DEBUG", options: .backwards)
        let closed = head.range(of: "#endif", options: .backwards)
        #expect(opened != nil && (closed == nil || closed!.lowerBound < opened!.lowerBound),
                "DEBUG only: a release build reads the phone's GPS")
    }

    /// The seam: the rider placed at the boarding stop gets "I'm on", says it, and Undo is then offered and works.
    @Test func atTheStopImOnThenUndoIsOffered() async throws {
        let replay = ReplayTransport([])
        func record<V: Encodable>(_ path: String, _ v: V) throws { replay.record(.init(path: path, body: try JSONEncoder().encode(v))) }
        try record("v1/lines/486/sequence", T.busSequence)
        try record("v1/stations/S1/arrivals", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try record("v1/vehicles/YX61DPF/calls", T.busCalls(from: 0, first: T.at(6)))
        let clock = TripTestClock(T.t0)
        let stop = T.busStops[1]
        let location = try #require(AppServices.qaPositionLocationSource(
            launch: Self.launch(["-qaBoardLat", "\(stop.lat)", "-qaBoardLon", "\(stop.lon)"]), clock: Clock(fixed: T.t0)))
        let provider = BrokerProvider(endpoint: BrokerEndpoint(baseURL: URL(string: "https://broker.test")!, apiKeyHeader: "X-Test", apiKey: "test"),
                                      transport: replay, now: { clock.now })
        let session = TripSession(provider: provider, now: { clock.now }, location: location, store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await session.tick()
        #expect(session.current?.phase == .atStop, "the position args put the rider at the stop")
        #expect(session.current?.canUndo == false)
        session.confirmBoarded()
        await session.tick()
        #expect(session.current?.canUndo == true, "after I'm on the Undo is offered")
        session.undo()
        await session.tick()
        #expect(session.current?.phase == .atStop)
    }
}

@MainActor
@Suite("KJ3 P2-T-2: a bus due within the minute says Due on the trip, as on the list")
struct TripDueWordingKJ3Tests {
    private func line(minutes: Int) -> TripLine {
        TripLine(.waitAt, TripLineArgs(minutes: minutes, point: "M", pointKind: .stopLetter, line: "486"))
    }

    @Test func zeroMinutesSaysDueInEveryVariant() {
        let l = line(minutes: 0)
        #expect(l.text(.full) == "486 Due · Stop M")
        #expect(l.text(.short) == "486 · Due")
        #expect(l.text(.spoken) == "The 486 is due at Stop M")
        for v in [CopyVariant.full, .short, .spoken] { #expect(!l.text(v).contains("0 min") && !l.text(v).contains("0 minutes")) }
        #expect(l.isComplete)
    }

    @Test func otherMinutesAreUnchanged() {
        #expect(line(minutes: 4).text(.full) == "486 in 4 min · Stop M")
        #expect(line(minutes: 1).text(.full) == "486 in 1 min · Stop M")
        #expect(line(minutes: 4).text(.short) == "486 · 4 min")
    }

    @Test func theTripNeverSaysInZeroMinForADepartureUnderAMinute() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(0.5), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(0.5)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        await r.at(T.t0)
        let text = r.text ?? ""
        #expect(!text.contains("in 0 min"), "got \(text)")
    }
}
