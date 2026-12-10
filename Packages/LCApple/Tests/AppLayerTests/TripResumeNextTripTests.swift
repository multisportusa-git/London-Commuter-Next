@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 188 (R182, P1, gate criterion 2). JB's phone, build 0d6e845+, -labs newBoard,newTrip: a 486 trip started 00:02:58
// on the new trip screen ("I'm on it anyway": no alighting stop), the bus finished ~00:16, the app relaunched at 00:08
// without the trip and was reinstalled at 02:28. At 02:35 the resumed trip said "On board · 486 towards North Greenwich",
// every stop passed, freshness LIVE (`.qa/tonight-2026-10-15/phone-install1-0d6e845/trip-snapshot-0235.json`). The bus
// (YX61DSE) was out on a later 486 trip: back towards North Greenwich through stops BEFORE the rider's boarding stop.
// After a relaunch, `VehicleRunTracker.seed` kept neither where the run was nor that it had been coming the leg's way, so
// the registration's next trip was taken for this run (fresh, never empty: Live, never ended); and with every stop passed
// it had no "last call time" either, so the run could never be long past.

/// The test route with its far end named as the leg's `towards`, so a leg with no alighting stop knows its way (as the
/// real 486 does: North Greenwich is on the line).
private let route = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                 stations: T.busStops.enumerated().map { i, s in
                                     LineStation(id: s.id, name: i == 6 ? "North Greenwich" : s.name, lat: s.lat, lon: s.lon)
                                 }, stationIndex: 1)

/// "I'm on it anyway" on the 486 at Stop 1: no alighting stop (rule 8).
private func leg() -> TripPlanLeg { T.busLeg(walk: nil, alight: false, departure: T.at(-1), arrival: nil) }

/// On board since T-1, the bus 2 min from Stop 2, its trip ending at Stop 6 (North Greenwich) at T+9.
@MainActor
private func ride() async throws -> BrokerRig {
    let r = BrokerRig()
    try r.sequence("486", route)
    try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
    r.session.start(TripStartRequest(plan: T.plan([leg()]), alreadyOnBoard: true))
    await r.at(T.t0)
    await r.at(T.at(0.5))
    return r
}

/// The same bus on its next trip the same way, hours later: from Stop 0, so its first calls are behind the rider's
/// boarding stop (Stop 1).
private func nextTrip(at t: Date) -> [VehicleCall] { T.busCalls(from: 0, first: t) }

@Suite("R182: a resumed bus trip never takes the bus's next trip for this run")
@MainActor
struct TripResumeNextTripTests {
    @Test func aResumeHoursLaterIsNeverLiveOnTheBussNextTripAndEnds() async throws {
        let first = try await ride()
        #expect(first.now?.phase == .onBoard)
        let r = BrokerRig(now: T.at(150), store: MemoryStore(first.store.contents))
        try r.sequence("486", route)
        try r.vehicle("YX61DPF", nextTrip(at: T.at(151)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(150))
        #expect(r.now?.freshness.kind != .live, "the bus's next trip drawn as this ride, live: \(String(describing: r.now?.freshness))")
        for s in [150.5, 151, 151.5] { await r.at(T.at(s)) }
        #expect(r.now?.phase == .ended, "still on board on the bus's next trip: \(String(describing: r.now?.phase))")
    }

    /// The snapshot's shape at 02:35: every stop passed, the last one included. The run is over: the leg ends at once,
    /// unconfirmed (no arrival time claimed), never following the registration on.
    @Test func aResumedRunThatHadPassedEveryStopEndsAtOnceUnconfirmed() async throws {
        let first = try await ride()
        var snap = try #require(first.store.snapshot)
        let stops = try #require(snap.lastNow?.progress?.stops)
        #expect(stops.count >= 5)
        snap.lastNow?.progress?.stops = stops.map { s in
            var s = s
            s.status = .passed
            s.time = nil
            return s
        }
        let r = BrokerRig(now: T.at(150), store: MemoryStore(try #require(snap.encoded())))
        try r.sequence("486", route)
        try r.vehicle("YX61DPF", nextTrip(at: T.at(151)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(150))
        #expect(r.now?.phase == .ended, "a run past its last stop resumed as on board: \(String(describing: r.now?.phase))")
        let memory = try #require(r.store.snapshot?.memory(for: "leg-bus"))
        #expect(memory.ended == .unconfirmed)
        #expect(memory.alightedAt == nil, "an arrival nobody saw was claimed")
        #expect(r.now?.freshness.kind != .live)
    }

    /// Guard (no relaunch): after the run's terminus, the same bus's next trip is already never this run.
    @Test func withoutARelaunchTheNextTripIsNeverThisRun() async throws {
        let r = try await ride()
        try r.vehicle("YX61DPF", nextTrip(at: T.at(16)))
        for s in [15.0, 15.5, 16, 16.5] { await r.at(T.at(s)) }
        #expect(r.now?.phase == .ended || r.now?.freshness.kind != .live,
                "the next trip taken for this run: \(String(describing: r.now?.phase)) \(String(describing: r.now?.freshness))")
    }

    /// Review (C) 1, guard: after a mid-ride resume TfL's alternating cache can list the stop just passed first (R132), one
    /// behind where the run was, then the calls ahead. That stale neighbour is left out; the run is followed, live.
    @Test func aResumeWhoseFirstCallIsTheStopJustPassedStillFollowsTheBus() async throws {
        let first = try await ride()
        let r = BrokerRig(now: T.at(2), store: MemoryStore(first.store.contents))
        try r.sequence("486", route)
        try r.vehicle("YX61DPF", [T.call("S1", "Stop 1", T.at(1.9))] + T.busCalls(from: 2, first: T.at(2.5)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(2))
        #expect(r.now?.phase == .onBoard)
        #expect(r.now?.freshness.kind == .live, "a resumed ride lost its own bus: \(String(describing: r.now?.freshness))")
    }

    /// Review (C) 2: a line whose direction the leg can't say (`towards` names no station on it): the run's way comes
    /// from the stops the rider last saw, so the bus's next trip behind them is still never this run.
    @Test func withNoLegDirectionAResumeStillRejectsTheNextTrip() async throws {
        let first = BrokerRig()
        try first.sequence("486", T.busSequence)                                       // no "North Greenwich" on it
        try first.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        first.session.start(TripStartRequest(plan: T.plan([leg()]), alreadyOnBoard: true))
        await first.at(T.t0)
        await first.at(T.at(0.5))
        let r = BrokerRig(now: T.at(150), store: MemoryStore(first.store.contents))
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", nextTrip(at: T.at(151)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(150))
        #expect(r.now?.freshness.kind != .live, "the next trip taken for this ride: \(String(describing: r.now?.freshness))")
    }

    /// Guard: a resume mid-ride still follows the bus on this trip, live.
    @Test func aResumeMidRideStillFollowsTheBus() async throws {
        let first = try await ride()
        let r = BrokerRig(now: T.at(2), store: MemoryStore(first.store.contents))
        try r.sequence("486", route)
        try r.vehicle("YX61DPF", T.busCalls(from: 3, first: T.at(2.5)))
        await r.session.resumeIfNeeded()
        await r.at(T.at(2))
        #expect(r.now?.phase == .onBoard)
        #expect(r.now?.freshness.kind == .live, "a resumed ride lost its own bus: \(String(describing: r.now?.freshness))")
        let next = r.now?.progress?.stops.first { $0.status == .next }
        #expect(next?.id == "S3")
    }
}
