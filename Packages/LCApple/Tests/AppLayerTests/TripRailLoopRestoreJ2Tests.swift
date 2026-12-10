@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// J2 (JB's phone, 27 Oct, Charlton → London Bridge on a Southeastern loop train, after "Tracking was interrupted while
// the app was closed"): the broker finds a train by asking the boards of the stops it has passed and the stops ahead.
// On a resume it handed back the boarding stop (Charlton 09:48) as a stale "passed" entry AHEAD of the service listed
// from its origin (London Cannon Street 08:36, London Bridge 08:39 …). Read as one list, the slice from the boarding
// stop spliced the EARLIER half of the run in, and — a circular service listing London Cannon Street and London Bridge
// at both ends — the list repeated endlessly (10:12 back to 08:36), surviving relaunch (B06b–B12b).
//
// A restored run keeps ONE run (the same service through the boarding stop), strictly ordered, no duplicates, finite.
// When the answer cannot be read as one ordered pass through the boarding stop, the last good answer is kept, drawn as
// carried and dated as of the snapshot (the leg says tracking was interrupted), never a spliced second run.
@Suite("Trip: a National Rail loop train restored after an interruption (J2)")
@MainActor
struct TripRailLoopRestoreJ2Tests {
    // The Dartford loop as one circular service from London Cannon Street: the boarding stop (Charlton) sits in the
    // second half, and London Cannon Street / London Bridge are each called at twice (both ends).
    static let loop: [(crs: String, name: String, min: Double)] = [
        ("CST", "London Cannon Street", 0), ("LBG", "London Bridge", 3), ("WWA", "Woolwich Arsenal", 50),
        ("WWD", "Woolwich Dockyard", 53), ("CTN", "Charlton", 72), ("WCB", "Westcombe Park", 74),
        ("MZH", "Maze Hill", 77), ("GNW", "Greenwich", 80), ("DEP", "Deptford", 83),
        ("LBG", "London Bridge", 90), ("CST", "London Cannon Street", 96),
    ]
    static let origin = T.at(-73)                                    // Charlton (min 72) is due T-1, just left.

    /// A rail call at `t`; `actual` once the train has called there. The first call of a service has no arrival.
    static func call(_ crs: String, _ name: String, _ t: Date, actual: Bool, origin: Bool, platform: String? = nil) -> RailCall {
        RailCall(name: name, crs: crs, platform: platform,
                 scheduledArrival: origin ? nil : T.iso(t), expectedArrival: origin ? nil : T.iso(t),
                 actualArrival: (actual && !origin) ? T.iso(t) : nil,
                 scheduledDeparture: T.iso(t), expectedDeparture: T.iso(t), actualDeparture: actual ? T.iso(t) : nil)
    }

    /// The whole loop as one clean answer, the train having called at everything up to and including Charlton.
    static func cleanLoop() -> [RailCall] {
        loop.enumerated().map { i, s in
            call(s.crs, s.name, origin.addingTimeInterval(s.min * 60), actual: i <= 4, origin: i == 0, platform: i == 4 ? "1" : nil)
        }
    }

    /// The broker's spliced restore answer: the boarding stop (Charlton) handed back first as a stale "passed" entry,
    /// then the service from its origin (no second Charlton on the ahead boards). The time steps backwards at the join.
    static func splicedRestore() -> [RailCall] {
        var out = [call("CTN", "Charlton", origin.addingTimeInterval(72 * 60), actual: true, origin: false, platform: "1")]
        out += loop.enumerated().filter { $0.offset != 4 }.map { _, s in
            call(s.crs, s.name, origin.addingTimeInterval(s.min * 60), actual: s.min <= 53, origin: s.crs == "CST" && s.min == 0)
        }
        return out
    }

    static func loopLeg(alight: Bool = true) -> TripPlanLeg {
        var leg = TripPlanLeg(id: "leg-rail", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
                              board: StopRef(id: "CTN", name: "Charlton", point: "1", pointKind: .platform),
                              alight: alight ? StopRef(id: "LBG", name: "London Bridge", pointKind: .platform) : nil,
                              direction: DirectionLabel(sign: "Westbound", heading: .w, basis: .signWord),
                              towards: "London Cannon Street", plannedDeparture: T.at(-1),
                              plannedArrival: alight ? T.at(14) : nil, walkSeconds: nil)
        leg.run = .rail(rid: Rail.rid)
        return leg
    }

    /// Phase 1 (app open, on board): one clean full answer gives the run from Charlton to London Bridge.
    func onBoardLive(alight: Bool = true) async throws -> BrokerRig {
        let r = BrokerRig()
        try r.rail(Rail.rid, Self.cleanLoop())
        r.session.start(TripStartRequest(plan: T.plan([Self.loopLeg(alight: alight)]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    @Test func theLiveRunIsCharltonToLondonBridgeOnly() async throws {
        let r = try await onBoardLive()
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.map(\.id) == ["CTN", "WCB", "MZH", "GNW", "DEP", "LBG"],
                "the run spliced in the earlier half: \(stops.map(\.id))")
        #expect(stops.first?.isBoarding == true)
    }

    // The headline defect: after a relaunch with the spliced answer, the list must stay the one run through Charlton,
    // never London Cannon Street 08:36 then the loop over again.
    @Test func aSplicedRestoreAnswerKeepsOneRunThroughTheBoardingStop() async throws {
        let first = try await onBoardLive()
        let good = try #require(first.now?.progress?.stops).map(\.id)
        #expect(good == ["CTN", "WCB", "MZH", "GNW", "DEP", "LBG"])

        let r = BrokerRig(now: T.at(4), store: MemoryStore(first.store.contents))
        try r.rail(Rail.rid, Self.splicedRestore())
        await r.session.resumeIfNeeded()
        await r.at(T.at(4))

        let stops = try #require(r.now?.progress?.stops)
        let ids = stops.map(\.id)
        #expect(ids == good, "a second run was spliced in after the interruption: \(ids)")
        #expect(!ids.contains("CST"), "London Cannon Street (the origin) was spliced in: \(ids)")
        #expect(Set(ids).count == ids.count, "a stop was listed twice (the loop came round again): \(ids)")
        let times = stops.compactMap { $0.time?.best }
        #expect(times == times.sorted(), "the calling list was out of order: \(times)")
        #expect(stops.count == ids.count)
    }

    // Robustness: a restored run that cannot be re-identified keeps the last good answer, drawn as carried (not "Live"),
    // dated as of the last full answer — the leg says tracking was interrupted.
    @Test func aSplicedRestoreAnswerIsNotShownAsLive() async throws {
        let first = try await onBoardLive()
        let r = BrokerRig(now: T.at(4), store: MemoryStore(first.store.contents))
        try r.rail(Rail.rid, Self.splicedRestore())
        await r.session.resumeIfNeeded()
        await r.at(T.at(4))
        let f = try #require(r.now?.freshness)
        #expect(f.kind != .live, "a spliced answer shown as Live")
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.allSatisfy { $0.time?.basis != .live }, "carried stops drawn as live: \(stops.map { $0.time?.basis })")
    }

    // The endless repeat: a leg with no alighting stop whose answer lists the whole service twice (a loop coming round
    // again) still renders ONE finite pass, no station twice.
    @Test func aDoubledLoopAnswerRendersOneFiniteRun() async throws {
        let r = BrokerRig()
        try r.rail(Rail.rid, Self.cleanLoop() + Self.cleanLoop())
        r.session.start(TripStartRequest(plan: T.plan([Self.loopLeg(alight: false)]), alreadyOnBoard: true))
        await r.at(T.t0)
        let stops = try #require(r.now?.progress?.stops)
        let ids = stops.map(\.id)
        #expect(Set(ids).count == ids.count, "the loop came round again in the list: \(ids)")
        #expect(ids.first == "CTN" && ids.contains("LBG"), "the run did not start at the boarding stop: \(ids)")
        #expect(ids.count <= Self.loop.count, "the list ran past one circuit: \(ids)")
    }
}
