@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// Defect V (JB 26 Oct 2026): v1's best feature was the vehicle's glyph moving along the route in real time. The v2 map put the
// glyph only on board; waiting for the bus, the rider saw the route and the stop but never the bus coming. The glyph now shows
// BEFORE boarding too, from TfL's live calls for the rider's own run: always `.estimated` (TfL gives times, not places), with
// the age of the data it rests on (`dataAsOf`) and the part of the line it still has to cover (`approach`). Never a made-up
// glyph: no live calls for the run, a vehicle already past the boarding stop, or old data gives none.
// The 486's stops S0..S6 are 333 m apart; the rider boards at S1 (08:13 plan, calls 2 min apart).

/// The 486's line with TfL's road shape (here: straight through the stops).
private let shapedBusSequence = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                              stations: T.busSequence.stations, stationIndex: 1,
                                              path: T.busStops.map { [$0.lat, $0.lon] })

@MainActor
private struct WaitRig {
    let rig: Rig
    let calls: CallsBox
    var map: TripMapModel? { rig.session.currentMap }

    /// Waiting at the boarding stop (S1) for the bus whose calls begin at `callsFrom` at `first`.
    static func waiting(callsFrom: Int, first: Date, sequence: LineSequence = T.busSequence, run: RunKey? = .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: "S6")) async -> WaitRig {
        let calls = CallsBox()
        calls.calls = T.busCalls(from: callsFrom, first: first)
        let rig = Rig(now: T.t0, location: FakeLocation(status: .denied))
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(sequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        rig.provider.arrivals = { _ in .fresh([MapRig.row], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(run: run)])))
        rig.session.beginPlacingMap()
        await rig.at(T.t0)
        return WaitRig(rig: rig, calls: calls)
    }
}

@Suite("Defect V: the live vehicle before boarding")
@MainActor
struct TripMapPreBoardVehicleTests {
    private func metres(_ a: GeoPoint, _ b: GeoPoint) -> Double { RoutePath.metres(a.coordinate, b.coordinate) }

    @Test func theBusComingIsOnTheMapBeforeBoarding() async throws {
        // 08:05: the bus calls at S0 at 08:06 and S1 (the rider's stop) at 08:08. At 08:07 it is between them.
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        #expect(!map.phase.isRiding)
        let v = try #require(map.vehicle, "the bus the rider waits for is drawn, not only the stop")
        let boarding = try #require(map.stops.first { $0.isBoarding })
        let s1 = try #require(boarding.chainage)
        #expect(v.chainage < s1 && v.chainage > s1 - 333, "between S0 and the boarding stop S1: \(v.chainage) vs \(s1)")
        #expect(v.basis == .interpolated && v.source == .estimated && v.fixAge == nil, "TfL gives times, not places")
        #expect(!v.heldAtList)
    }

    @Test func itsAgeIsSaidNeverPassedOffAsExactOrLive() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        let v = try #require(w.map?.vehicle)
        #expect(v.dataAsOf == T.at(2), "the answer it rests on is as of the last poll, not 'now' each second")
        // The model's time moves on every second; the data's does not.
        let later = try #require(w.rig.session.currentMap)
        #expect(later.asOf >= v.dataAsOf!)
    }

    @Test func theApproachIsTheLineFromTheBusToTheBoardingStop() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1), sequence: shapedBusSequence)
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        let v = try #require(map.vehicle)
        let approach = try #require(map.approach, "the line the bus still has to run to the rider's stop")
        let boarding = try #require(map.stops.first { $0.isBoarding })
        #expect(metres(try #require(approach.value.first), v.point) < 5, "starts at the glyph")
        #expect(metres(try #require(approach.value.last), boarding.point.value) < 5, "ends at the boarding stop")
        #expect(map.route?.value.first.map { metres($0, boarding.point.value) } ?? 0 < 5, "the leg's own route still starts at the boarding stop")
        #expect(map.stops.first?.isBoarding == true && map.stops.count == 5, "the stops are the leg's: boarding to alighting, none added")
    }

    @Test func theWholeRunIsOnTheMapOriginToTerminusAndTheTripLiesInsideIt() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1), sequence: shapedBusSequence)
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        let run = try #require(map.run, "JB 26 Oct: the route is the whole run, origination to end point")
        #expect(metres(try #require(run.value.first), GeoPoint(latitude: T.busStops[0].lat, longitude: T.busStops[0].lon)!) < 5, "starts at the run's first stop S0")
        #expect(metres(try #require(run.value.last), GeoPoint(latitude: T.busStops[6].lat, longitude: T.busStops[6].lon)!) < 5, "ends at S6")
        #expect(map.route?.value.first.map { metres($0, GeoPoint(latitude: T.busStops[1].lat, longitude: T.busStops[1].lon)!) } ?? 99 < 5, "the trip is still S1..S5")
        #expect(map.stops.first?.isBoarding == true && map.stops.count == 5)
    }

    @Test func theModelSaysWhereTheDrawnLineBeginsSoItsMetresAreNeverReadByProjection() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1), sequence: shapedBusSequence)
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        let run = try #require(map.run?.value)
        let origin = try #require(map.pathOrigin, "a road line has an origin on the track's scale")
        let path = RoutePath(run.map(\.coordinate))
        let v = try #require(map.vehicle)
        let projected = try #require(path.project(v.point.coordinate)).chainage
        #expect(abs((v.chainage - origin) - projected) < 5, "on a line that does not retrace, the model's metres and the projection agree")
        let boarding = try #require(map.stops.first { $0.isBoarding })
        let at = try #require(boarding.chainage)
        #expect(abs((at - origin) - (try #require(path.project(boarding.point.value.coordinate)).chainage)) < 5, "and so do the stops'")
    }

    @Test func theRunsOtherStopsAreOnTheMapOutsideTheTrip() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1), sequence: shapedBusSequence)
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        #expect(map.runStops.map(\.stopID) == [T.busStops[0].id, T.busStops[6].id], "S0 before the trip, S6 after it")
        #expect(map.runStops.map(\.position) == [-1, 5], "boarding-relative, never renumbered")
        #expect(map.runStops.allSatisfy { !$0.isBoarding && !$0.isAlighting })
        #expect(map.stops.count == 5, "the trip's own stops are unchanged")
    }

    // Review of #510: "show next approaching" never retargets to a run that has gone, nor the ride the rider is on.
    private func alt(_ minutes: Double) -> Departure {
        T.row(line: "486", mode: .bus, at: T.at(minutes), platform: "", destination: "North Greenwich", vehicle: "AB12CDE")
    }

    @Test func showNextSkipsRunsThatHaveGone() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        var e = try #require(w.rig.session.engine)
        e.listAlternativesForTests([alt(-30)])
        let gone = e.takeNextApproaching(now: T.at(2))
        #expect(!gone, "the only listed run left half an hour ago")
        e.listAlternativesForTests([alt(-30), alt(20)])
        let taken = e.takeNextApproaching(now: T.at(2))
        #expect(taken, "the first run still to come is taken")
    }

    @Test func showNextSkipsARunThatLeftMinutesAgoAndIsItselfPastTheStop() async throws {
        // Review of #510, finding 5: a run due 4 minutes ago is past the stop too; taking it brings the pop-up straight back.
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        var e = try #require(w.rig.session.engine)
        e.listAlternativesForTests([alt(-2), alt(8)])
        let taken = e.takeNextApproaching(now: T.at(2))
        #expect(taken)
        #expect(e.memory.departure == T.at(8), "the run still to come (due in 6 minutes), not the one due 4 minutes ago")
    }

    @Test func showNextNeverRetargetsTheRideTheRiderIsOn() async throws {
        let r = await MapRig.onBus()
        var e = try #require(r.session.engine)
        e.listAlternativesForTests([alt(20)])
        let moved = e.takeNextApproaching(now: T.t0)
        #expect(!moved, "on board: nothing to retarget")
    }

    @Test func stopShowingDoesNotLeakIntoTheNextTrip() async throws {
        // Review of #510: board-started trips all have the leg id "leg-1"; the answer belongs to the trip it was given on.
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        #expect(w.map?.vehicle != nil)
        w.rig.session.choosePassedStop(.stopShowing)
        await w.rig.at(T.at(2))
        #expect(w.map?.vehicle == nil, "stopped for this leg")
        w.rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(run: .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: "S6"))])))
        w.rig.session.beginPlacingMap()
        await w.rig.at(T.at(2))
        #expect(w.map?.vehicle != nil, "a new trip starts afresh: its coming vehicle is drawn")
    }

    @Test func iAmOnThisFromTheMapPutsTheRiderOnBoard() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        #expect(w.rig.session.current?.phase.isFinished == false && w.map?.phase.isRiding == false)
        TripMapFeed(session: w.rig.session).imOnThis()
        #expect(w.rig.session.current?.phase == .onBoard, "the same answer as the trip screen's I'm on this")
    }

    @Test func noRunLineMeansNoRunStops() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        let map = try #require(w.map)
        if map.run == nil { #expect(map.runStops.isEmpty, "stops are never drawn on a line that is not the run's") }
    }

    @Test func onBoardThereIsNoApproachAndTheGlyphIsAsBefore() async throws {
        let r = await MapRig.onBus()
        let map = try #require(r.map)
        #expect(map.approach == nil)
        #expect(map.vehicle != nil)
    }

    @Test func noLiveCallsForTheRunMeansNoGlyph() async throws {
        // TfL has no calls for the run from the start (an empty answer): nothing to place a bus by.
        let w = await WaitRig.waiting(callsFrom: 7, first: T.at(1))
        await w.rig.at(T.at(2))
        #expect(w.map?.vehicle == nil && w.map?.approach == nil, "nothing to rest it on: no glyph, never a guess")
        #expect(w.map?.route != nil, "the route is still there")
    }

    @Test func aBusAlreadyPastTheBoardingStopIsStillDrawnAndSaysSo() async throws {
        // JB 26 Oct: its next call is S3 at 08:06, so it has left S1. It stays on the map (flagged) so the rider can see it go.
        let w = await WaitRig.waiting(callsFrom: 3, first: T.at(1))
        let v = try #require(w.map?.vehicle, "past the stop is still drawn while the rider is on the map")
        let boarding = try #require(w.map?.stops.first { $0.isBoarding })
        #expect(v.passedBoardingStop && v.chainage > (boarding.chainage ?? 0) + 5)
        #expect(w.map?.approach == nil, "nothing left to approach")
        #expect(v.source == .estimated, "still never exact")
    }

    @Test func stopShowingHidesTheComingVehicleForTheLeg() async throws {
        let w = await WaitRig.waiting(callsFrom: 3, first: T.at(1))
        #expect(w.map?.vehicle?.passedBoardingStop == true)
        w.rig.session.choosePassedStop(.stopShowing)
        await w.rig.at(T.at(1.2))
        #expect(w.map?.vehicle == nil && w.map?.approach == nil, "JB 26 Oct: stop showing the vehicle")
        #expect(w.map?.route != nil, "the route stays")
    }

    @Test func continueTrackingKeepsTheVehicleAndAsksNoMore() async throws {
        let w = await WaitRig.waiting(callsFrom: 3, first: T.at(1))
        w.rig.session.choosePassedStop(.continueTracking)
        await w.rig.at(T.at(1.2))
        let v = try #require(w.map?.vehicle, "still tracked")
        #expect(v.passedBoardingStop && v.promptDismissed)
    }

    @Test func showNextWithNoOtherVehicleListedChangesNothingAndDoesNotCrash() async throws {
        let w = await WaitRig.waiting(callsFrom: 3, first: T.at(1))
        w.rig.session.choosePassedStop(.showNext)
        await w.rig.at(T.at(1.2))
        #expect(w.map != nil)
    }

    @Test func aBusComingIsNotFlaggedPastTheStopOrStale() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        let v = try #require(w.map?.vehicle)
        #expect(!v.passedBoardingStop && !v.isStale)
    }

    @Test func dataOlderThanThreeMinutesKeepsTheGlyphAsStale() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1))
        await w.rig.at(T.at(2))
        #expect(w.map?.vehicle?.isStale == false)
        // TfL stops answering; three and a half minutes on, the held answer is stale: the glyph stays, flagged, still an estimate.
        w.rig.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
        await w.rig.at(T.at(5.5))
        let v = try #require(w.map?.vehicle, "an old answer is not dropped (JB 26 Oct): it is greyed and said")
        #expect(v.isStale && v.source == .estimated)
        #expect(v.dataAsOf == T.at(2), "the age stays the age of the answer, not the model's time")
    }

    @Test func theAgeOfTheAnswerIsNeverFromTheFuture() {
        let now = T.at(10)
        #expect(TripMapBuilder.comingDataTime(T.at(8), now: now) == T.at(8), "a past answer keeps its own time")
        #expect(TripMapBuilder.comingDataTime(T.at(12), now: now) == now, "a clock moved back: the data time is clipped to now")
        #expect(TripMapBuilder.comingDataTime(nil, now: now) == nil)
        #expect(TripMapBuilder.comingDataTime(Date(timeIntervalSinceReferenceDate: .nan), now: now) == nil)
        #expect(TripMapBuilder.comingDataTime(T.at(8), now: Date(timeIntervalSinceReferenceDate: .infinity)) == nil)
    }

    @Test func sweepOfTimesNeverTrapsAndNeverDrawsOffTheLine() async throws {
        let w = await WaitRig.waiting(callsFrom: 0, first: T.at(1), sequence: shapedBusSequence)
        var drawn = 0
        for tenth in 0..<80 {
            await w.rig.at(T.at(Double(tenth) * 0.1))
            guard let map = w.map, let v = map.vehicle else { continue }
            drawn += 1
            #expect(v.chainage.isFinite && v.point.latitude.isFinite)
            #expect(map.approach != nil || v.chainage >= (map.stops.first?.chainage ?? 0) - 0.5)
        }
        #expect(drawn > 5, "the glyph was drawn while the bus came: \(drawn)")
    }
}
