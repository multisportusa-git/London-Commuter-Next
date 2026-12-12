@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// R152 (L0 phase 3, lane D). Before boarding, the departure's own basis was `.live` whenever the boarding row was in
// hand, even when the screen's freshness said stale or offline: "live" under a stale banner (bus96, 15 Oct: departure
// live while the vehicle's last answer was 140 s old). It is the last good estimate, carried, until a fresh answer.

@MainActor
@Suite struct TripPreBoardStaleBasisR152Tests {
    func rig() throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(8), platform: "M", vehicle: "YX61DPF")])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)])))
        return r
    }

    @Test func aFreshAnswerBeforeBoardingIsLive() async throws {
        let r = try rig()
        await r.at(T.t0)
        #expect(r.now?.freshness.kind == .live)
        #expect(r.now?.vehicle?.departs?.basis == .live)
    }

    /// F1: a 502 after a good answer: the last estimate is kept, as carried, never live.
    @Test func aStaleAnswerBeforeBoardingIsNotDrawnAsLive() async throws {
        let r = try rig()
        await r.at(T.t0)
        r.faults.fault = .status502
        await r.at(T.at(1))
        let m = try #require(r.now)
        #expect(m.freshness.kind == .stale, "precondition")
        #expect(m.vehicle?.departs?.basis != .live, "stale screen, live departure: \(String(describing: m.vehicle?.departs?.basis))")
        #expect(m.vehicle?.departs?.basis == .carried)
        #expect(m.vehicle?.departs?.best == T.at(8), "the last good estimate is kept")
    }

    /// F2: offline after a good answer.
    @Test func anOfflineAnswerBeforeBoardingIsNotDrawnAsLive() async throws {
        let r = try rig()
        await r.at(T.t0)
        r.faults.fault = .offline
        await r.at(T.at(2))
        let m = try #require(r.now)
        #expect(m.freshness.kind == .offline, "precondition")
        #expect(m.vehicle?.departs?.basis == .carried)
    }

    /// F3: back in a fresh answer: live again.
    @Test func aFreshAnswerAfterAStaleOneIsLiveAgain() async throws {
        let r = try rig()
        await r.at(T.t0)
        r.faults.fault = .status502
        await r.at(T.at(1))
        r.faults.fault = nil
        await r.at(T.at(1.5))
        #expect(r.now?.freshness.kind == .live)
        #expect(r.now?.vehicle?.departs?.basis == .live)
    }

    /// F4: the model asked for later than the last answer (no poll since) never calls a 2-minute-old answer live.
    @Test func aModelOlderThanTwoMinutesSinceTheAnswerIsNotLive() async throws {
        let r = try rig()
        await r.at(T.t0)
        let e = try #require(r.session.engine)
        let m = e.model(now: T.at(2.5))
        #expect(m.vehicle?.departs?.basis != .live, "answer 150 s old: \(String(describing: m.vehicle?.departs?.basis))")
    }
}
