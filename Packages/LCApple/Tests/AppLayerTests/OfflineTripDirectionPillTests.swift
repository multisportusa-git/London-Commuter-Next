@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 145, ledger R76 and R77 (JB's phone, night bus 486, 15 Oct 02:5x, `-qaFault offline` after a kill):
// R76 (P3): the trip header lost its worked-out bound ("NWB") and needle once the trip resumed offline, because the
//   direction was worked out from the line sequence, which a relaunched offline trip does not have. The direction
//   the rider saw is part of what the trip remembers.
// R77 (P2): the On board pill read "On board · 486 towards North Greenwich" with no sign it was offline or stale.
//   The pill now carries the trip screen footer's own state line (same words, same age) and VoiceOver says it too.

@Suite("R76/R77: an offline resumed trip keeps its direction and its pill says it is offline")
@MainActor
struct OfflineTripDirectionPillTests {
    /// The 486 with no signed direction in the plan (the bound is worked out from the line), on board, two fresh
    /// answers; then killed. Returns the store left behind.
    func ridden() async throws -> MemoryStore {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        var leg = T.busLeg(walk: nil, alight: false)
        leg.direction = nil
        leg.towards = "Stop 6"  // a stop of the line: the bound is worked out from the boarding stop to it
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        return MemoryStore(r.store.contents)
    }

    // MARK: R76

    @Test func theWorkedOutBoundIsThereOnlineBeforeTheKill() async throws {
        let store = try await ridden()
        let snap = try #require(store.snapshot?.lastNow)
        let header = TripScreenModel.make(snap).header
        #expect(header?.direction?.heading != nil && header?.direction?.headingPoint == .n, "online: \(String(describing: header?.direction))")
    }

    @Test func theDirectionSurvivesAResumeOffline() async throws {
        let store = try await ridden()
        let r = BrokerRig(now: T.at(2), store: store)
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        // Straight after the relaunch, before any poll: what the rider last saw.
        let resumed = try #require(r.now)
        #expect(TripScreenModel.make(resumed).header?.direction?.headingPoint == .n)
        // The first offline poll rebuilds the model with no line sequence: the bound must not go.
        await r.at(T.at(2.5))
        let m = try #require(r.now)
        #expect(m.freshness.kind == .offline)
        let direction = TripScreenModel.make(m).header?.direction
        #expect(direction?.heading != nil, "R76: the bound is gone offline: \(String(describing: direction))")
        #expect(direction?.headingPoint == .n, "R76: the needle is gone offline")
        // And it holds through a second offline poll and a second kill and relaunch.
        await r.at(T.at(3))
        #expect(TripScreenModel.make(r.now).header?.direction?.headingPoint == .n)
        let again = BrokerRig(now: T.at(4), store: MemoryStore(r.store.contents))
        again.faults.fault = .offline
        await again.session.resumeIfNeeded()
        await again.at(T.at(4.5))
        #expect(TripScreenModel.make(again.now).header?.direction?.headingPoint == .n, "lost on the second relaunch")
    }

    @Test func backOnlineTheBoundIsWorkedOutAgainFromTheLine() async throws {
        let store = try await ridden()
        let r = BrokerRig(now: T.at(2), store: store)
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 3, first: T.at(5)))
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        await r.at(T.at(2.5))
        r.faults.fault = nil
        // The line is asked for again two minutes after the failed ask.
        await r.at(T.at(5))
        #expect(r.now?.freshness.kind == .live)
        #expect(TripScreenModel.make(r.now).header?.direction?.headingPoint == .n)
    }

    // MARK: R70 (same family: a direction that only exists when the line's destination resolves)

    /// A bus whose destination names no station of the line ("Blackheath Village Or North Greenwich") and no alighting
    /// stop: the route is unresolved, but once on board the run's own calls say where it goes.
    @Test func anUnresolvedDestinationStillGivesTheBoundOnceTheCallsAreKnown() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        var leg = T.busLeg(walk: nil, alight: false)
        leg.direction = nil
        leg.towards = "Blackheath Village Or North Greenwich"
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        let direction = TripScreenModel.make(r.now).header?.direction
        #expect(direction?.headingPoint == .n, "R70: no bound for an unresolved destination: \(String(describing: direction))")
    }

    // MARK: Review of ce5fee4: what may replace or override a carried direction

    /// A southbound bus boarded at S5 whose destination names no station of the line.
    func southboundLeg() -> TripPlanLeg {
        var leg = T.busLeg(walk: nil, alight: false)
        leg.direction = nil
        leg.towards = "Elsewhere Or Somewhere"
        leg.run = .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: nil)
        leg.board = StopRef(id: "S5", name: "Stop 5", point: "M", pointKind: .stopLetter,
                            latitude: T.busStops[5].lat, longitude: T.busStops[5].lon)
        return leg
    }

    func southCalls(_ ids: [Int], from first: Date) -> [VehicleCall] {
        ids.enumerated().map { T.call("S\($0.element)", "Stop \($0.element)", first.addingTimeInterval(Double($0.offset) * 120)) }
    }

    /// Never the opposite way: with one call left the tracker guesses "up the line", which is not worked out and
    /// must not replace the (correct, southbound) direction the rider last saw.
    @Test func aGuessedWayOnOneCallNeverReplacesTheDirectionTheRiderSaw() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", southCalls([4, 3, 2, 1, 0], from: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([southboundLeg()]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        #expect(TripScreenModel.make(r.now).header?.direction?.headingPoint == .s, "southbound before the kill")

        let again = BrokerRig(now: T.at(2), store: MemoryStore(r.store.contents))
        try again.sequence("486", T.busSequence)
        try again.vehicle("YX61DPF", southCalls([4], from: T.at(2.5)))
        await again.session.resumeIfNeeded()
        await again.at(T.at(2.5))
        let heading = TripScreenModel.make(again.now).header?.direction?.headingPoint
        #expect(heading != .n, "R70/R76: a guessed way shown as worked out: \(String(describing: heading))")
        #expect(heading == .s, "the direction the rider saw is kept: \(String(describing: heading))")
    }

    /// A worked-out bound from the line wins over the carried one when they differ.
    @Test func aWorkedOutBoundThatDiffersFromTheCarriedOneWins() async throws {
        let store = try await ridden()
        var snap = try #require(store.snapshot)
        snap.lastNow?.leg.direction = DirectionLabel(sign: nil, heading: .s, basis: .endpoints, bearing: 180)
        var engine = TripEngine(resuming: snap)
        #expect(engine.displayDirection?.heading == .s, "carried before the line is known")
        var o = TripObservation(now: T.at(3))
        o.sequence = .fresh(T.busSequence, asOf: T.at(3))
        engine.ingest(o, rider: RiderContext(fix: nil, status: .denied, now: T.at(3)))
        #expect(engine.displayDirection?.heading == .n, "the line says north: \(String(describing: engine.displayDirection))")
    }

    /// A snapshot whose last model belongs to another leg (a handover in flight) carries nothing across.
    @Test func aLastModelFromAnotherLegIsNotCarried() async throws {
        let store = try await ridden()
        var snap = try #require(store.snapshot)
        snap.lastNow?.leg.direction = DirectionLabel(sign: nil, heading: .s, basis: .endpoints, bearing: 180)
        var second = T.busLeg(walk: nil, alight: false, id: "leg-bus-2")
        second.direction = nil
        second.towards = "Elsewhere Or Somewhere"
        snap.plan = T.plan([snap.plan.legs[0], second])
        snap.legIndex = 1
        snap.legs.append(LegMemory(legID: "leg-bus-2", phase: .interchange))
        let engine = TripEngine(resuming: snap)
        #expect(engine.displayDirection == nil || engine.displayDirection?.isEmpty == true,
                "leg 1's direction shown on leg 2: \(String(describing: engine.displayDirection))")
    }

    /// Back online with the board row naming a sign: the sign is shown alone (regular), the carried bound goes.
    @Test func aLiveSignOverridesTheCarriedBoundAndIsShownAlone() async throws {
        let r = BrokerRig()
        var leg = T.busLeg(walk: 60, alight: false, departure: T.at(6))
        leg.direction = nil
        leg.towards = "Stop 6"
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: false))
        // The start is saved (a phase change); a pre-board snapshot holds the bound the rider last saw.
        var snap = try #require(r.store.snapshot)
        snap.lastNow?.leg.direction = DirectionLabel(sign: nil, heading: .n, basis: .endpoints, bearing: 0)
        let again = BrokerRig(now: T.at(2), store: MemoryStore(snap.encoded()))
        again.faults.fault = .offline
        await again.session.resumeIfNeeded()
        await again.at(T.at(2.5))
        #expect(TripScreenModel.make(again.now).header?.direction?.headingPoint == .n, "carried offline")

        again.faults.fault = nil
        try again.sequence("486", T.busSequence)
        try again.arrivals("S1", [T.row(line: "486", mode: .bus, at: T.at(6), direction: "Westbound", destination: "Stop 6", vehicle: "YX61DPF")])
        await again.at(T.at(5))
        let direction = TripScreenModel.make(again.now).header?.direction
        #expect(direction?.sign != nil && direction?.heading == nil && direction?.headingPoint == nil,
                "the sign alone, no bound or needle: \(String(describing: direction))")
    }

    // MARK: R77

    @Test func theOfflinePillSaysOfflineWithTheAgeOfTheLastGoodAnswer() async throws {
        let store = try await ridden()
        let r = BrokerRig(now: T.at(2), store: store)
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        await r.at(T.at(2.5))
        let m = try #require(r.now)
        let pill = try #require(OnBoardPillPresentation.make(m, at: T.at(2.5)))
        #expect(pill.title.hasPrefix("On board") && pill.title.contains("Stop 6"))
        #expect(pill.stateLine == "Offline · last updated 08:05", "R77: pill state: \(pill.stateLine ?? "nil")")
        #expect(pill.stateLine == TripScreenModel.make(m).footerLine(now: T.at(2.5))?.text(), "the pill uses the footer's own words")
        #expect(pill.spokenState?.contains("offline") == true, "VoiceOver: \(pill.spokenState ?? "nil")")
        #expect(pill.accessibilityLabel.contains("offline"), "the spoken pill: \(pill.accessibilityLabel)")
        #expect(pill.accessibilityLabel.hasPrefix(pill.spokenTitle), "the title is still read first")
    }

    @Test func aStalePillCountsItsAge() throws {
        var now = TripFixtures.make(.onBoard)
        now.freshness = TripFreshness(kind: .stale, asOf: now.generatedAt.addingTimeInterval(-120))
        let pill = try #require(OnBoardPillPresentation.make(now, at: now.generatedAt))
        #expect(pill.stateLine == "Updated 2\u{00A0}min\u{00A0}ago", "stale pill: \(pill.stateLine ?? "nil")")
    }

    @Test func aLivePillHasNoStateLineAndNoExtraWords() throws {
        var now = TripFixtures.make(.onBoard)
        now.freshness = TripFreshness(kind: .live, asOf: now.generatedAt)
        let pill = try #require(OnBoardPillPresentation.make(now, at: now.generatedAt))
        #expect(pill.stateLine == nil && pill.spokenState == nil)
        #expect(pill.accessibilityLabel == pill.spokenTitle)
    }

    @Test func anOfflinePillWithNoAgeStillSaysOffline() throws {
        var now = TripFixtures.make(.onBoard)
        now.freshness = TripFreshness(kind: .offline, asOf: nil)
        let pill = try #require(OnBoardPillPresentation.make(now, at: now.generatedAt))
        #expect(pill.stateLine?.lowercased().contains("offline") == true, "no age: \(pill.stateLine ?? "nil")")
    }

    @Test func theHandoverStaysWithTheStateLine() throws {
        var now = TripFixtures.make(.handover)
        now.freshness = TripFreshness(kind: .offline, asOf: now.generatedAt)
        let pill = try #require(OnBoardPillPresentation.make(now, at: now.generatedAt))
        #expect(pill.handoverTitle != nil && pill.stateLine != nil)
        #expect(pill.accessibilityLabel.contains(pill.spokenHandover ?? "?") && pill.accessibilityLabel.contains("offline"))
    }
}
