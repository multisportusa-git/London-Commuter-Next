@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 176 (R151, P1 regression from Change 163): the Circle line's sequence lists "Edgware Road (Circle Line)" twice
// (index 9 and 36). A train boarded at Aldgate (18) towards Edgware Road has its towards name on both sides; the sign
// "Eastbound" says nothing at Aldgate (both neighbours are well off east), and the nearer-name guess picked the wrong
// way (9 back is nearer than 36 forward). The rider's stop (St James's Park, 27) was then "behind" and dropped, the run's
// forward calls read as "heading the other way", and the trip never left "boarding" and never arrived.

@Suite("Change 176: a loop line's towards name on both sides keeps the rider's stop (R151)")
@MainActor
struct TripCircleAlightLoopTests {
    static let fixture = ReplayCorpus.committed.appendingPathComponent("g080__circle.json")
    static let towards = "Edgware Road (Circle Line) Underground Station"

    static func leg() throws -> ReplayFixture.Leg { try #require(TripReplaySweepTests.load(fixture)) }

    /// The Circle's 37 stations, as the replay fixture recorded them.
    static func sequence(_ leg: ReplayFixture.Leg) -> LineSequence {
        let stations = leg.stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }
        return LineSequence(lineId: "circle", lineName: "Circle", direction: "", stations: stations,
                            stationIndex: stations.firstIndex { $0.id == "940GZZLUALD" } ?? 0)
    }

    /// The Aldgate board's row for train 216.
    nonisolated static func row(_ t: Date) -> Departure {
        T.row(line: "Circle", mode: .tube, at: t, platform: "Eastbound - Platform 1", direction: "Eastbound",
              destination: "Edgware Road (Circle Line) Underground Station", vehicle: "216")
    }

    /// Train 216's calls from station `k` to the end of the run (Edgware Road, 36), one every 2 minutes from `first`.
    static func calls(_ leg: ReplayFixture.Leg, from k: Int, first: Date) -> [VehicleCall] {
        (k..<leg.stations.count).map { i in
            T.call(leg.stations[i].id, leg.stations[i].name, first.addingTimeInterval(Double(i - k) * 120))
        }
    }

    /// "Track this train" from the Aldgate board with St James's Park as the rider's stop; the rider waits at the platform
    /// to +2 min. TfL keeps Aldgate "due" (30 s away) until the train has left, as on 14 Oct (g080), so the board row's
    /// own time never says it left; only the run's calls can. `glitch`: the platform poll at +0.5 lists Victoria (28) a
    /// second before St James's Park (27), as TfL did at 21:53:52 in g080.
    static func atThePlatform(glitch: Bool = false) async throws -> (Rig, CallsBox, ReplayFixture.Leg) {
        let leg = try Self.leg()
        let seq = Self.sequence(leg)
        let ald = try #require(leg.stations.first { $0.id == "940GZZLUALD" })
        let sjp = try #require(leg.stations.first { $0.id == "940GZZLUSJP" })
        let board = Station(id: ald.id, name: ald.name, lat: ald.lat, lon: ald.lon)
        let calls = CallsBox()
        let location = FakeLocation(status: .authorized)
        let rig = Rig(now: T.t0, location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        rig.provider.arrivals = { id in
            let rows = calls.calls.filter { $0.stopId == id }.compactMap { c in ReplayCorpus.date(c.expectedAt).map(Self.row) }
            return .fresh(rows, asOf: clock.now)
        }
        let plan = TripBridge.plan(station: board, departure: Self.row(T.at(2)), lineID: "circle", origin: .legacyTrack, now: T.t0,
                                   id: "c176", alight: StopRef(id: sjp.id, name: sjp.name, latitude: sjp.lat, longitude: sjp.lon))
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: false))
        for m in stride(from: 0.0, through: 2.0, by: 0.5) {
            var list = Self.calls(leg, from: 18, first: T.at(m).addingTimeInterval(30))
            if glitch, m == 0.5, let s = list.firstIndex(where: { $0.stopId == sjp.id }), list.indices.contains(s + 1),
               let at = ReplayCorpus.date(list[s].expectedAt) {
                let vic = list[s + 1]
                list[s + 1] = list[s]
                list[s] = VehicleCall(stopId: vic.stopId, stopName: vic.stopName, expectedAt: T.iso(at.addingTimeInterval(-1)))
            }
            calls.calls = list
            location.put(ald.lat ?? 0, ald.lon ?? 0, at: T.at(m))
            await rig.at(T.at(m))
        }
        return (rig, calls, leg)
    }

    @Test func aCircleTrainBoardedAtAldgateKeepsStJamessParkAndGoesOnBoard() async throws {
        let (rig, calls, leg) = try await Self.atThePlatform()
        #expect(rig.session.engine?.plan.legs[0].alight?.id == "940GZZLUSJP",
                "St James's Park is ahead of a train to Edgware Road via Tower Hill: kept")
        #expect(rig.session.current?.leg.alight?.id == "940GZZLUSJP")
        // Before the fix the run was read backwards: its last call (Edgware Road, 36) shares its id with index 9, so it
        // looked like a stop "beyond" Aldgate the other way and the trip said "on board" while the train stood at the
        // platform (a wrong answer shown as right).
        #expect(rig.phase?.isPreBoard == true, "still at the platform: \(String(describing: rig.phase))")

        // The train has called at Aldgate: Tower Hill (19) next. The run's own calls say it left, before the board row's
        // absence could (two fresh boards without it, 90 s past its time): ticks at +2.5 and +3 only.
        calls.calls = Self.calls(leg, from: 19, first: T.at(4))
        for m in [2.5, 3.0] { await rig.at(T.at(m)) }
        #expect(rig.session.engine?.live.reading?.leftBoarding == true, "the forward calls are the leg's way")
        #expect(rig.phase == .onBoard, "\(String(describing: rig.phase))")
        #expect(rig.session.current?.leg.alight?.id == "940GZZLUSJP")
    }

    /// Change 176 review of g080 once it boards: TfL listed Victoria a second before St James's Park while the train was
    /// still at Barbican (21:53:52). The calls cut at that order break ended "beyond" the rider's stop, so the stop read as
    /// passed before boarding; the trip said "arrived" on its first poll on board, 13 minutes before the train got there.
    /// A stop beyond the boarding stop is never passed while the run has not left the boarding stop.
    @Test func anOutOfOrderCallAtThePlatformNeverPassesTheRidersStop() async throws {
        let (rig, calls, leg) = try await Self.atThePlatform(glitch: true)
        #expect(rig.session.engine?.live.reading?.alightReached == false, "the train has not left Aldgate")
        #expect(rig.phase?.isPreBoard == true, "\(String(describing: rig.phase))")
        calls.calls = Self.calls(leg, from: 19, first: T.at(4))
        for m in [2.5, 3.0, 3.5] { await rig.at(T.at(m)) }
        #expect(rig.phase == .onBoard, "on board, nowhere near St James's Park: \(String(describing: rig.phase))")
        #expect(rig.session.engine?.arrivedAt == nil)
    }

    /// Guard: only a loop line's name on both sides counts as a guess; a line that lists its end once (and an Aldgate
    /// leg with its stop known) never does, so Change 163's order check is unchanged there
    /// (`aWestboundRowNeverTakesAnEastboundCommuteStop`).
    @Test func onlyATowardsNameOnBothSidesIsAGuess() throws {
        let leg = try Self.leg()
        let seq = Self.sequence(leg)
        var circle = TripPlanLeg(id: "c", mode: .tube, line: LineRef(id: "circle", name: "Circle"),
                                 board: StopRef(id: "940GZZLUALD", name: "Aldgate Underground Station"), alight: nil,
                                 towards: Self.towards)
        #expect(VehicleRunTracker.wayIsNearerNameGuess(circle, sequence: seq, sign: "Eastbound"))
        circle.alight = StopRef(id: "940GZZLUSJP", name: "St. James's Park Underground Station")
        #expect(!VehicleRunTracker.wayIsNearerNameGuess(circle, sequence: seq, sign: "Eastbound"))
        var bus = T.busLeg(alight: false)
        bus.towards = "Stop 6"
        #expect(!VehicleRunTracker.wayIsNearerNameGuess(bus, sequence: T.busSequence))
    }

    /// The recorded g080 leg (tube 216, Aldgate to St James's Park) arrives through the replay player.
    @Test func theRecordedCircleLegArrives() async throws {
        let leg = try Self.leg()
        let result = await ReplayPlayer.play(leg, file: "g080__circle.json")
        #expect(!result.violations.contains("no-arrival"), "\(result.details)")
        #expect(result.phases.contains("arrived"), "\(result.phases)")
        #expect(abs(result.arrivedDeltaSeconds ?? .infinity) <= 120, "\(String(describing: result.arrivedDeltaSeconds))")
    }
}
