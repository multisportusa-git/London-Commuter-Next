@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 181 (R162, JB's phone 15 Oct 22:48-22:59, Woolwich Arsenal → Cannon Street): the broker's Darwin service-details
// path is off, so a train's calls come from departure boards. When the boards of the stops ahead don't list the train
// but the boards of the stops it has left do, the broker answers with the passed calls ONLY (seen live on 15 Oct: one
// call). Legacy `JourneyView` then fell back to the planner for every stop ahead, so the arrival flapped 23:14 ↔ 23:16.
// On the new trip screen such an answer must never shrink the stops or drop the alighting stop's last Darwin time.

@Suite("Trip: a National Rail answer with only the passed calls (R162)")
@MainActor
struct TripRailPartialAnswerTests {
    /// On board the 08:00-ish Southeastern, 2 min late: the full answer puts Charlton at T+6 (planned T+4).
    func onBoard(alight: StopRef? = nil) async throws -> BrokerRig {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 120, departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        if let alight { leg.alight = alight }
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = T.at(4)
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    /// On board with no alighting stop (rule 8), after one full answer: Westcombe Park, the last call, due T+8.
    func noAlightOnBoard() async throws -> BrokerRig {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 120, departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.alight = nil
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = nil
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        return r
    }

    func query(_ r: BrokerRig, _ pathPart: String, _ name: String) -> String? {
        guard let url = r.replay.requests.compactMap(\.url).last(where: { $0.path.contains(pathPart) }) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value ?? ""
    }

    /// The broker's answer when only the `passed` boards found the train: the boarding stop, nothing after it.
    func passedOnly() -> [RailCall] { Array(Rail.calls(dep: T.at(-1), late: 120, departed: true).prefix(1)) }

    @Test func aPassedOnlyAnswerKeepsTheStopsAhead() async throws {
        let r = try await onBoard()
        let before = try #require(r.now?.progress?.stops)
        #expect(before.map(\.id) == ["WWA", "WWD", "CTN"], "the full answer: \(before.map(\.id))")

        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        let after = try #require(r.now?.progress?.stops)
        #expect(after.map(\.id) == before.map(\.id), "the stops ahead were dropped: \(after.map(\.id))")
        let charlton = try #require(after.first { $0.id == "CTN" })
        #expect(charlton.time?.best == T.at(6), "Charlton's last Darwin time was lost")
        #expect(charlton.time?.basis == .carried, "a time no answer gave now is drawn as live")
        #expect(charlton.status != .passed, "a stop ahead was ticked off by an answer that never named it")
    }

    @Test func aPassedOnlyAnswerKeepsTheArrivalNeverThePlan() async throws {
        let r = try await onBoard()
        #expect(r.now?.legArrival?.best == T.at(6))

        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        let arrival = try #require(r.now?.legArrival)
        #expect(arrival.best == T.at(6), "the arrival fell back to the plan (T+4): \(String(describing: arrival.best))")
        #expect(arrival.basis != .live, "an arrival this answer never gave is drawn as live")
        #expect(arrival.basis != .timetable)
    }

    /// Alighting stop unknown (rule 8): the leg ends when the run has called at its last stop. A passed-only answer's
    /// last call is the boarding stop, which the train has left: that is never the end of the run.
    @Test func aPassedOnlyAnswerNeverEndsALegWithNoAlightingStop() async throws {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 120, departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.alight = nil
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = nil
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(r.now?.phase == .onBoard)
        let before = try #require(r.now?.progress?.stops).map(\.id)

        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        #expect(r.now?.phase == .onBoard, "the leg ended at the stop the rider boarded at: \(String(describing: r.now?.phase))")
        #expect(r.now?.progress?.stops.map(\.id) == before)
    }

    /// Review 1 (B1): no alighting stop and answers that stay partial (a terminus board never lists a terminating train)
    /// or stop altogether (502): the leg ends unconfirmed, no arrival claimed, `partialRunEnd` after the last stop's time,
    /// never 3 h later (`maxUnknownLeg`).
    @Test func partialAnswersWithNoAlightingStopEndUnconfirmedAfterTheLastStop() async throws {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 120, departed: true))     // Westcombe Park, the last call: T+8
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.alight = nil
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = nil
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        await r.at(T.at(20))
        #expect(r.now?.phase == .onBoard, "ended before the last stop's time plus the bound")

        r.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Rail.rid)/calls", status: 502, json: "upstream"))
        await r.at(T.at(8 + RailRunTracker.partialRunEnd / 60 + 0.5))
        #expect(r.now?.phase == .ended, "still on board 10 min past the last stop: \(String(describing: r.now?.phase))")
        let memory = try #require(r.store.snapshot?.memory(for: "leg-rail"))
        #expect(memory.ended == .unconfirmed)
        #expect(memory.alightedAt == nil, "an arrival nobody saw was claimed")
    }

    /// Review 6: two partial answers in a row keep the stops (the carried tail is carried again), claiming no "next".
    @Test func twoPartialAnswersInARowKeepTheStopsWithoutANextClaim() async throws {
        let r = try await onBoard()
        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        await r.at(T.at(1))
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.map(\.id) == ["WWA", "WWD", "CTN"])
        #expect(stops.first { $0.id == "CTN" }?.time?.best == T.at(6))
        #expect(!stops.contains { $0.status == .next }, "a carried stop claims where the train is: \(stops.map(\.status))")
    }

    /// Review 3 and 6: the last answer said Charlton is late with no estimate ("Delayed"); a partial answer keeps that, carried.
    @Test func aPartialAnswerKeepsDelayedWithNoEstimate() async throws {
        let r = BrokerRig()
        var calls = Rail.calls(dep: T.at(-6), departed: true)
        calls[2].expectedArrival = nil                                                 // Charlton due T-1, no estimate
        calls[2].expectedDeparture = nil
        try r.rail(Rail.rid, calls)
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.plannedDeparture = T.at(-6)
        leg.plannedArrival = T.at(-1)
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(r.now?.legArrival?.isDelayedNoEstimate == true)

        try r.rail(Rail.rid, Array(calls.prefix(1)))
        await r.at(T.at(0.5))
        let arrival = try #require(r.now?.legArrival)
        #expect(arrival.isDelayedNoEstimate, "the partial answer lost 'Delayed'")
        #expect(arrival.basis != .live)
    }

    /// Review 6: a real full answer ending at the line's end, with its actual time there, still ends the leg (endOfRun).
    @Test func aFullAnswerThatReachedItsLastStopStillEndsTheRun() async throws {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.alight = nil
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = nil
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        let arrived = Rail.calls(dep: T.at(-1), departed: true).map { c in
            var c = c
            c.actualArrival = c.scheduledArrival
            if c.actualDeparture == nil, c.crs != "WCB" { c.actualDeparture = c.scheduledDeparture }
            return c
        }
        try r.rail(Rail.rid, arrived)
        await r.at(T.at(7))
        #expect(r.now?.phase == .ended)
        #expect(r.store.snapshot?.memory(for: "leg-rail")?.ended == .endOfRun)
    }

    /// Review 1 and 6: a partial answer is fresh, but what is shown is carried: the trip says so, as of the full answer.
    @Test func aPartialAnswerIsNeverLive() async throws {
        let r = try await onBoard()
        #expect(r.now?.freshness.kind == .live)
        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        let f = try #require(r.now?.freshness)
        #expect(f.kind != .live, "carried stops drawn under 'Live'")
        #expect(f.asOf == T.t0, "as of the last full answer: \(String(describing: f.asOf))")
    }

    /// Review 2: a partial answer is not live data on the run, so a rider seen at the next leg's stop is handed over.
    @Test func aPartialAnswerDoesNotHoldBackTheHandover() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 120, departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = T.at(4)
        r.session.start(TripStartRequest(plan: T.plan([leg, Handover.jubilee(planned: T.at(20))]), alreadyOnBoard: true))
        await r.at(T.t0)
        try r.rail(Rail.rid, passedOnly())
        loc.put(Handover.ngw.latitude ?? 0, Handover.ngw.longitude ?? 0, at: T.at(9))
        await r.at(T.at(9))
        #expect(r.now?.legIndex == 1, "held on the rail leg by an answer that never named its stops")
    }

    /// Live, 16 Oct 00:00-00:06 (23:59 Woolwich Arsenal → Charing Cross, polled like the trip engine): at every station
    /// change one answer lacked the stop just left, from the middle of the list (no longer on the boards ahead, not yet
    /// asked as passed). That stop is kept in its place, behind the train, never dropped for a poll.
    @Test func aStopMissingFromTheMiddleOfAnAnswerIsKeptInPlace() async throws {
        let r = try await onBoard()
        let gap = Rail.calls(dep: T.at(-1), late: 120, departed: true).filter { $0.crs != "WWD" }
        try r.rail(Rail.rid, gap)
        await r.at(T.at(1.5))
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.map(\.id) == ["WWA", "WWD", "CTN"], "a stop vanished for a poll: \(stops.map(\.id))")
        let wwd = try #require(stops.first { $0.id == "WWD" })
        #expect(wwd.time?.basis == .carried)
        // No later stop called at: no new claim. It stays the one "next" it was, Charlton waits behind it.
        #expect(wwd.status == .next, "a stop nobody said was called at was ticked off: \(wwd.status)")
        #expect(stops.filter { $0.status == .next }.count == 1, "two 'next' stops: \(stops.map(\.status))")
        #expect(r.now?.freshness.kind == .live, "the answer named the stops ahead and the arrival: still live")
    }

    /// The same gap once a later stop has been called at: the stop kept in place is behind the train, passed.
    @Test func aStopMissingFromTheMiddleIsPassedOnceALaterStopIsCalledAt() async throws {
        // Riding on to Westcombe Park, so Charlton being called at is not the end of the leg.
        let r = try await onBoard(alight: StopRef(id: "WCB", name: "Westcombe Park", pointKind: .platform))
        var gap = Rail.calls(dep: T.at(-1), late: 120, departed: true).filter { $0.crs != "WWD" }
        gap[1].actualArrival = gap[1].expectedArrival                                  // Charlton called at
        try r.rail(Rail.rid, gap)
        await r.at(T.at(6))
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.map(\.id) == ["WWA", "WWD", "CTN", "WCB"])
        #expect(stops.first { $0.id == "WWD" }?.status == .passed)
    }

    /// Delta review: the broker drops pass locations, so a call Darwin turns into a pass is missing from every answer
    /// after. The gap rule keeps a missing stop for one answer only: from the second answer that misses it, it is gone,
    /// and "get off next stop" (Charlton next, nothing called between) is said again.
    @Test func aStopMissingFromThreeAnswersInARowIsDropped() async throws {
        let r = try await onBoard()
        let gap = Rail.calls(dep: T.at(-1), late: 120, departed: true).filter { $0.crs != "WWD" }
        try r.rail(Rail.rid, gap)
        await r.at(T.at(1.5))
        #expect(r.now?.progress?.stops.map(\.id) == ["WWA", "WWD", "CTN"], "kept for the first answer")
        await r.at(T.at(2))
        await r.at(T.at(2.5))
        let stops = try #require(r.now?.progress?.stops)
        #expect(stops.map(\.id) == ["WWA", "CTN"], "a stop no answer names any more is kept for ever: \(stops.map(\.id))")
        #expect(r.now?.phase == .approaching, "'get off next stop' held back: \(String(describing: r.now?.phase))")
    }

    /// Review 2 (1): a 502 straight after a FULL answer (never a partial one) still runs out on a leg with no alighting stop.
    @Test func onlyFailuresAfterAFullAnswerStillEndUnconfirmed() async throws {
        let r = try await noAlightOnBoard()
        r.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Rail.rid)/calls", status: 502, json: "upstream"))
        await r.at(T.at(0.5))
        await r.at(T.at(20))
        #expect(r.now?.phase == .onBoard, "ended before the last stop's time plus the rail grace")
        await r.at(T.at(8 + RailRunTracker.partialRunEnd / 60 + 0.5))
        #expect(r.now?.phase == .ended, "502s after a full answer ran on: \(String(describing: r.now?.phase))")
        #expect(r.store.snapshot?.memory(for: "leg-rail")?.ended == .unconfirmed)
    }

    /// Review 2 (2): a train held 15 min outside a station, its answers partial, is still the rider's train: the board of
    /// the first stop not yet passed is still asked, whatever its carried time, and the trip is not ended.
    @Test func aTrainHeldPastItsCarriedTimesIsStillFollowed() async throws {
        let r = try await noAlightOnBoard()
        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))
        await r.at(T.at(23))                                                           // Westcombe Park was due T+8
        #expect(r.now?.phase == .onBoard, "the trip ended with the rider on the train")
        let asked = query(r, "/rail/services/", "stops") ?? ""
        #expect(asked.hasPrefix("Woolwich Dockyard"), "stopped asking where the train is: \(asked)")
    }

    /// Review 2 (3): a relaunched trip whose first answer is partial says it is as of the last full answer before the
    /// relaunch, never newer.
    @Test func aRestoredTripWithAPartialAnswerIsAsOfTheSnapshot() async throws {
        let first = try await onBoard()
        let r = BrokerRig(now: T.at(1), store: MemoryStore(first.store.contents))
        try r.rail(Rail.rid, passedOnly())
        await r.session.resumeIfNeeded()
        await r.at(T.at(1))
        let f = try #require(r.now?.freshness)
        #expect(f.kind != .live)
        #expect(f.asOf == T.t0, "carried stops dated after the relaunch: \(String(describing: f.asOf))")
    }

    @Test func aFullAnswerAfterAPartialOneIsLiveAgain() async throws {
        let r = try await onBoard()
        try r.rail(Rail.rid, passedOnly())
        await r.at(T.at(0.5))

        // Darwin again, now 3 min late.
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), late: 180, departed: true))
        await r.at(T.at(1))
        let charlton = try #require(r.now?.progress?.stops.first { $0.id == "CTN" })
        #expect(charlton.time?.basis == .live)
        #expect(charlton.time?.best == T.at(7))
        #expect(r.now?.legArrival?.best == T.at(7))
        #expect(r.now?.legArrival?.basis == .live)
    }
}
