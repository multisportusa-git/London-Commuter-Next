@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// ADR-033 PR 2, the session side of the map host: `refreshMap(at:)` (R324), the placing token (R325), the location failure
// time (R321), and `TripMapFeed`, the adapter the Chassis host reads. Each was checked red (mutations in the PR description).

@Suite("ADR-033 PR 2: the trip session feeds the map host")
@MainActor
struct TripMapFeedTests {
    private static let onRoute = (lat: 51.4845, lon: 0.03)

    // MARK: R324: the map steps every tick, and the rider is judged at the tick

    @Test func refreshingTheMapJudgesTheRiderAtTheTickNotAtThePoll() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(Self.onRoute.lat, Self.onRoute.lon, accuracy: 10, at: T.t0.addingTimeInterval(-2))
        let r = await MapRig.onBus(location: location, startAt: T.t0.addingTimeInterval(-60))
        let polled = try #require(r.map)
        #expect(polled.vehicle?.basis == .riderGPS, "a fix two seconds old places the glyph")
        let generated = r.session.current?.generatedAt
        // Forty seconds on, no poll yet (they back off to a minute): the host's tick refreshes the map.
        let tick = T.t0.addingTimeInterval(40)
        r.session.refreshMap(at: tick)
        let refreshed = try #require(r.map)
        #expect(refreshed.asOf == tick, "worked out as of the tick")
        #expect(refreshed.vehicle?.basis == .riderHeld && (refreshed.vehicle?.fixAge ?? 0) > 30, "the fix is held, with its age said")
        #expect(r.session.current?.generatedAt == generated, "the list did not move: only the map stepped")
    }

    @Test func refreshingDoesNothingWhileNoScreenPlacesAMapOrThereIsNoTrip() async {
        let r = await MapRig.onBus(place: false)
        r.session.refreshMap(at: T.t0.addingTimeInterval(5))
        #expect(r.map == nil, "no screen places a map: nothing worked out, today's battery use unchanged")
        let none = Rig().session
        none.beginPlacingMap()
        none.refreshMap(at: T.t0)
        #expect(none.currentMap == nil)
        r.session.beginPlacingMap()
        r.session.refreshMap(at: Date(timeIntervalSinceReferenceDate: Double.nan))
        #expect(r.map != nil, "a time that is not a number changes nothing")
    }

    // MARK: R325: the token

    @Test func aTokenPlacesTheMapAndOneStrayReleaseCannotSwitchOffAnotherScreens() async {
        let r = await MapRig.onBus(place: false)
        let a = r.session.placeMap(), b = r.session.placeMap()
        #expect(r.map != nil)
        a.release(); a.release(); a.release()
        #expect(r.map != nil, "b still places the map")
        b.release()
        #expect(r.map == nil)
    }

    @Test func aDroppedTokenStopsPlacing() async {
        let r = await MapRig.onBus(place: false)
        do { _ = r.session.placeMap() }
        for _ in 0..<200 where r.map != nil { await Task.yield() }
        #expect(r.map == nil, "a screen that goes away without ending its placement cannot leave the map on")
    }

    // MARK: R321: the location failure time and the return to the front

    @Test func aLocationFailureAfterTheGoodFixHoldsABusOnlyBrieflyThenTfLTakesOver() async throws {
        func basis(failedAt: Date?) async throws -> VehicleMapPosition.Basis? {
            let location = FakeLocation(status: .authorized)
            location.put(Self.onRoute.lat, Self.onRoute.lon, accuracy: 10, at: T.t0.addingTimeInterval(-100))
            location.lastFailure = failedAt
            let r = await MapRig.onBus(location: location, startAt: T.t0.addingTimeInterval(-200))
            return r.map?.vehicle?.basis
        }
        #expect(try await basis(failedAt: nil) == .riderHeld, "nothing new while the GPS runs: held up to 180 s")
        #expect(try await basis(failedAt: T.t0.addingTimeInterval(-50)) == .interpolated, "no signal since the fix: a bus is held 30 s, not 180")
    }

    @Test func comingBackToTheFrontEndsTheTrustInAnOldFix() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(Self.onRoute.lat, Self.onRoute.lon, accuracy: 10, at: T.t0.addingTimeInterval(-20))
        let r = await MapRig.onBus(location: location, startAt: T.t0.addingTimeInterval(-60))
        let feed = TripMapFeed(session: r.session)
        #expect(feed.map?.vehicle?.basis == .riderHeld)
        feed.noteForeground()
        feed.refreshMap(at: T.t0.addingTimeInterval(1))
        #expect(feed.map?.vehicle?.basis == .interpolated, "a fix from before the app came back is no evidence once it is not fresh")
    }

    // MARK: The adapter

    @Test func theFeedIsTheSessionAsTheHostSeesIt() async {
        let r = await MapRig.onBus(place: false)
        let feed = TripMapFeed(session: r.session)
        #expect(feed.map == nil)
        let token = feed.beginPlacing()
        #expect(feed.map != nil && feed.map == r.session.currentMap)
        token.release()
        #expect(feed.map == nil)
    }

    @Test func sessionsWithNoMapKeepTheDefaults() {
        let fixture = FixtureTripSession()
        let feed = TripMapFeed(session: fixture)
        let token = feed.beginPlacing()
        feed.refreshMap(at: T.t0)
        feed.noteForeground()
        #expect(feed.map == nil)
        token.release()
    }
}
