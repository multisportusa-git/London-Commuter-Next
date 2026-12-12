@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 266 (K18, phone check PC2 19 Oct): before boarding the new trip screen showed the boarding stop alone, with no
// stop further along the route (the 486 from Nadine Street, the Piccadilly from Green Park). The engine already fetched
// the line's sequence and the run's own calls; the one output dropped them until the rider was on board. Standing rule:
// a bus or rail route is built from the data there is, and a stop past TfL's 20-30 minute horizon is not "doesn't go
// there". Before boarding the stops are the route, not the rider's progress: all `upcoming`, no "Next".

@MainActor
private func preBoard(leg: TripPlanLeg = T.busLeg(), sequence: FetchResult<LineSequence>? = nil,
                      calls: [VehicleCall]? = nil, rows: [Departure] = []) async -> Rig {
    let rig = Rig(now: T.t0)
    let clock = rig.clock
    let seq = sequence
    rig.provider.sequence = { _, _ in seq ?? .fresh(T.busSequence, asOf: clock.now) }
    if let calls { rig.provider.vehicle = { _, _ in .fresh(calls, asOf: clock.now) } }
    rig.provider.arrivals = { _ in .fresh(rows, asOf: clock.now) }
    rig.session.start(TripStartRequest(plan: T.plan([leg])))
    await rig.at(T.t0)
    return rig
}

@Suite("K18: the route before boarding (Change 266)")
@MainActor
struct TripPreBoardRouteK18Tests {
    @Test func aMatchedBusShowsItsRouteFromTheBoardingStopToTheAlightingStop() async throws {
        // The 486 is two stops away from S1 (board) and runs to S6; the rider gets off at S5.
        let rig = await preBoard(calls: T.busCalls(from: 0, first: T.at(3)))
        let now = try #require(rig.session.current)
        #expect(!now.phase.isRiding, "still before boarding: \(now.phase)")
        let stops = try #require(now.progress?.stops, "the route is shown before boarding")
        #expect(stops.map(\.id) == ["S1", "S2", "S3", "S4", "S5"], "boarding to alighting, nothing before the boarding stop")
        #expect(stops.first?.isBoarding == true && stops.last?.isAlighting == true)
        #expect(stops.allSatisfy { $0.status == .upcoming }, "nothing places the rider before boarding: \(stops.map(\.status))")
        #expect(stops.allSatisfy { $0.time?.basis == .live }, "the bus's own predicted times")
    }

    @Test func stopsPastTheHorizonAreShownWithoutATime() async throws {
        // TfL predicts the bus only as far as S2; S3-S5 come from the line's sequence (tfl-horizon-varies).
        let rig = await preBoard(calls: T.busCalls(from: 0, first: T.at(3), through: 2))
        let stops = try #require(rig.session.current?.progress?.stops)
        #expect(stops.map(\.id) == ["S1", "S2", "S3", "S4", "S5"], "a far stop is not dropped")
        #expect(stops.prefix(2).allSatisfy { $0.time != nil })
        #expect(stops.suffix(3).allSatisfy { $0.time == nil }, "never a made-up time")
    }

    @Test func beforeTheRunIsMatchedTheLineGivesTheRoute() async throws {
        // A planned trip with no vehicle yet (no run, an empty board): the line's sequence alone.
        let rig = await preBoard(leg: T.busLeg(run: nil))
        let now = try #require(rig.session.current)
        #expect(now.phase.isPreBoard)
        let stops = try #require(now.progress?.stops, "the line's sequence gives the route")
        #expect(stops.map(\.id) == ["S1", "S2", "S3", "S4", "S5"])
        #expect(stops.allSatisfy { $0.status == .upcoming && $0.time == nil })
        #expect(stops.first?.isBoarding == true && stops.last?.isAlighting == true)
    }

    @Test func withNeitherALineNorCallsThereIsNoListAndNoCrash() async throws {
        let rig = await preBoard(leg: T.busLeg(run: nil), sequence: .refused(Reason("unscripted")))
        let now = try #require(rig.session.current)
        #expect(now.progress == nil, "nothing to build the route from: no list, never a guessed one")
    }

    @Test func theScreenHasTheRowsButNoNextAndCountsTheRide() async throws {
        let rig = await preBoard(calls: T.busCalls(from: 0, first: T.at(3)))
        let screen = TripScreenModel.make(rig.session.current)
        #expect(screen.progress.map(\.id) == ["S1", "S2", "S3", "S4", "S5"])
        #expect(screen.slots.contains(.tripProgress))
        #expect(screen.nextStop == nil, "no \"Next:\" before boarding")
        #expect(screen.progress.allSatisfy { $0.status == .upcoming }, "no rider's dot: nothing is current or next")
        if let left = screen.eta?.stopsLeft {
            #expect(left.text().contains("4"), "S2-S5 is a ride of 4 stops (the boarding stop is not one): \(left.text())")
        }
    }

    @Test func onBoardIsUnchanged() async throws {
        let r = await MapRig.onBus()
        let stops = try #require(r.session.current?.progress?.stops)
        #expect(stops.contains { $0.status == .passed || $0.status == .next || $0.status == .current }, "on board the rider's place is shown")
        #expect(TripScreenModel.make(r.session.current).nextStop != nil)
    }

    // MARK: Fixtures (cycle 1 contract rule 7: the Theme Lab and the renders draw what the engine gives)

    @Test(arguments: [TripFixture.planned, .walking, .atStop, .boarding, .didYouBoard])
    func preBoardFixturesCarryTheRoute(_ f: TripFixture) throws {
        let m = TripFixtures.make(f)
        let stops = try #require(m.progress?.stops, "\(f.rawValue)")
        #expect(stops.count == 7 && stops.first?.isBoarding == true && stops.last?.isAlighting == true)
        #expect(stops.allSatisfy { $0.status == .upcoming }, "\(f.rawValue)")
        #expect(stops.contains { $0.time == nil }, "\(f.rawValue): past the horizon, no time")
        let screen = TripScreenModel.make(m)
        #expect(screen.nextStop == nil && screen.slots.contains(.tripProgress), "\(f.rawValue)")
    }

    @Test(arguments: [TripFixture.loading, .offlineNoData, .refused])
    func fixturesWithNothingAnsweredHaveNoRoute(_ f: TripFixture) {
        #expect(TripFixtures.make(f).progress == nil, "\(f.rawValue)")
    }
}
