@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// R310 (Change 207, P1; gate B→C replay sweep 16 Oct, `.qa/coordinator/replay-sweep-2026-10-16/`): every Elizabeth line
// ride through the central section (26 of 26) said "This train now ends at Canary Wharf" / "…at Whitechapel" (alert) for
// most of the ride, at the stop, boarding and on board, until "Get off next" at the rider's stop. TfL lists Whitechapel
// under two ids in one answer (`910GWCHAPEL` + `910GWCHAPXR`, the pair's order swapping), Liverpool Street and Paddington
// too, and only one is on the line's sequence: `VehicleRunTracker.cut` ended the calls at the other one, and two answers
// ending at the same stop made a short-working. The same rule fired on 21 tube and bus legs (1-10 episodes each) where the
// calls are cut at an order break (Bakerloo's Queen's Park and Kilburn Park swapped, a bus's neighbours listed out of
// order) while TfL's answer still lists the rider's stop.
// The legs below are the recordings themselves (`Fixtures/replay-r310/`, from the sweep's corpus); the guards build a real
// short-working from the same recording by cutting its calls after Whitechapel.

@MainActor
@Suite struct TripR310CurtailTests {
    static let dir = ReplayCorpus.committed.deletingLastPathComponent().appendingPathComponent("replay-r310")

    nonisolated static let elizabethLegs = [
        "celiz-0722__elizabeth.json",                // Woolwich → Liverpool Street (eastern branch into the core)
        "morning-extra__eliz17__elizabeth.json",     // Liverpool Street → Woolwich (out of the core)
        "morning-extra__eliz14__elizabeth.json",     // Heathrow T2&3 → Paddington (western branch into the core)
        "g030__elizabeth.json",                      // Maryland → Paddington (Shenfield branch, through the core)
        "morning-extra__eliz08__elizabeth.json",     // Romford → Liverpool Street (main-line ids on the sequence)
        "g048__elizabeth.json",                      // Canary Wharf → Acton Main Line (Farringdon listed twice in a row)
    ]
    nonisolated static let orderBreakLegs = [
        "morning-max__mm1-bakerloo-in__bakerloo.json", // Bakerloo: neighbours listed out of order (10 episodes)
        "night__nb034__149.json",                      // 149 bus: London Bridge stops off the sequence (3 episodes)
    ]

    static func leg(_ name: String) throws -> ReplayFixture.Leg {
        try #require(TripReplaySweepTests.load(dir.appendingPathComponent(name)), "fixture \(name)")
    }

    struct Seen {
        var result: ReplayResult
        /// Ticks whose trip said the run now ends early (an issue or the main instruction), with the stop it named.
        var curtailed: [(t: Date, stop: String)] = []
        /// Of those, the ticks when the vehicle's own fresh answer (≤ 60 s old) still listed the rider's stop.
        var curtailedWhileListed: [(t: Date, stop: String)] = []
        /// Ticks whose fresh answer opens with one id listed twice (g092's Barking), and whether the rider's stop then
        /// showed a live time.
        var headPair: [(t: Date, alightLive: Bool)] = []
    }

    static func play(_ leg: ReplayFixture.Leg, file: String) async -> Seen {
        var curtailed: [(t: Date, stop: String)] = []
        var whileListed: [(t: Date, stop: String)] = []
        var headPair: [(t: Date, alightLive: Bool)] = []
        let result = await ReplayPlayer.play(leg, file: file) { tick in
            let m = tick.model
            if let p = tick.poll, !p.synthetic, tick.t.timeIntervalSince(p.t) <= 60, p.calls.count > 2,
               p.calls[0].stopId == p.calls[1].stopId, p.calls.contains(where: { $0.stopId == leg.alight }) {
                headPair.append((tick.t, m.legArrival?.basis == .live))
            }
            let stop: String? = m.issues.first(where: { $0.kind == .curtailed }).map { $0.message.args.stop ?? "" }
                ?? ([.curtailed, .curtailedNoNext].contains(m.instruction.kind) ? m.instruction.args.stop ?? "" : nil)
            guard let stop else { return }
            curtailed.append((tick.t, stop))
            if let p = tick.poll, !p.synthetic, tick.t.timeIntervalSince(p.t) <= 60, p.calls.contains(where: { $0.stopId == leg.alight }) {
                whileListed.append((tick.t, stop))
            }
        }
        return Seen(result: result, curtailed: curtailed, curtailedWhileListed: whileListed, headPair: headPair)
    }

    /// The same recording with every poll from `from` (to `until`) cut after the last stop whose id contains `endAfter`
    /// (both of TfL's ids for it kept): a real short-working. With no recorded arrival, nothing is synthesised after it.
    /// `then`: calls added after the cut (the run's next trip). `restoredAs`: from `until`, a call with the first id is
    /// listed under the second instead, and the second id's own calls are left out (the stop under TfL's other id only).
    static func shortWorked(_ leg: ReplayFixture.Leg, endAfter: String, from: Date, until: Date? = nil,
                            destination: String?? = .none, then: [ReplayFixture.Call] = [],
                            restoredAs: (from: ReplayFixture.Call, to: ReplayFixture.Call)? = nil) -> ReplayFixture.Leg {
        let polls = leg.polls.map { p -> ReplayFixture.Poll in
            guard let t = ReplayCorpus.date(p.t), t >= from else { return p }
            if let until, t >= until {
                guard let r = restoredAs else { return p }
                return ReplayFixture.Poll(t: p.t, calls: p.calls.compactMap { c in
                    if c.stopId == r.to.stopId { return nil }
                    return c.stopId == r.from.stopId ? ReplayFixture.Call(stopId: r.to.stopId, stopName: r.to.stopName, expectedAt: c.expectedAt) : c
                })
            }
            guard let end = p.calls.lastIndex(where: { $0.stopId.contains(endAfter) }) else { return p }
            return ReplayFixture.Poll(t: p.t, calls: Array(p.calls[...end]) + then)
        }
        return ReplayFixture.Leg(name: leg.name, mode: leg.mode, lineId: leg.lineId, lineName: leg.lineName, board: leg.board,
                                 alight: leg.alight, due: leg.due, arrived: until == nil ? nil : leg.arrived, boarded: leg.boarded,
                                 vehicle: leg.vehicle, destination: destination ?? leg.destination, platform: leg.platform,
                                 source: leg.source, stations: leg.stations, polls: polls)
    }

    // MARK: The recorded legs (red before the fix)

    @Test(arguments: elizabethLegs)
    func aCentralSectionElizabethRideNeverSaysTheTrainNowEndsEarly(_ file: String) async throws {
        let leg = try Self.leg(file)
        let seen = await Self.play(leg, file: file)
        #expect(seen.curtailed.isEmpty,
                "\(file): 'now ends at' on \(seen.curtailed.count) ticks, first \(seen.curtailed.first.map { "\(T.iso($0.t)) \($0.stop)" } ?? "")")
        // eliz08's line sequence is the main line's (Stratford → Liverpool Street `910GLIVST`) while the train runs through
        // the tunnel (Whitechapel, `910GLIVSTLL`): its times stay timetable until the sequence matches the train (follow-up).
        if file != "morning-extra__eliz08__elizabeth.json" {
            #expect(!seen.result.violations.contains("timetable-while-live"), "\(file): \(seen.result.details)")
        }
        if leg.arrived != nil {
            let d = try #require(seen.result.arrivedDeltaSeconds, "\(file): no arrival")
            #expect(abs(d) <= 60, "\(file): arrived \(d) s from the recording")
        }
    }

    @Test(arguments: orderBreakLegs)
    func aRideWhoseCallsAreCutAtAnOrderBreakNeverSaysTheRunNowEndsEarly(_ file: String) async throws {
        let leg = try Self.leg(file)
        let seen = await Self.play(leg, file: file)
        #expect(seen.curtailed.isEmpty,
                "\(file): 'now ends at' on \(seen.curtailed.count) ticks, first \(seen.curtailed.first.map { "\(T.iso($0.t)) \($0.stop)" } ?? "")")
    }

    /// g092 (District, from West Ham): TfL listed Barking twice at the head of the list (22:20 and 22:21) with Monument
    /// after it; then, from 22:22:43 to the end of the recording, Barking alone. Never "now ends at" while Monument is
    /// listed; the end at Barking, TfL's own answer, may alert after that, and names Barking.
    @Test func aStationListedTwiceInARowIsNoShortWorkingWhileTheRidersStopIsListed() async throws {
        let file = "g092__district.json"
        let leg = try Self.leg(file)
        let seen = await Self.play(leg, file: file)
        #expect(seen.curtailedWhileListed.isEmpty, "\(seen.curtailedWhileListed.map { "\(T.iso($0.t)) \($0.stop)" })")
        let dropped = try #require(leg.polls.first { p in !p.calls.contains { $0.stopId == leg.alight } }.flatMap { ReplayCorpus.date($0.t) })
        #expect(seen.curtailed.allSatisfy { $0.t >= dropped && $0.stop.hasPrefix("Barking") },
                "\(seen.curtailed.prefix(3).map { "\(T.iso($0.t)) \($0.stop)" })")
        // Re-review S: the pair at the head of the list is one call (the leg goes the way of the stops after it), so the
        // trip reads the whole answer: the leg's arrival at Monument is live, never cut to Barking alone.
        #expect(!seen.headPair.isEmpty, "precondition: answers opening with Barking twice")
        #expect(seen.headPair.allSatisfy { $0.alightLive }, "\(seen.headPair.map { "\(T.iso($0.t)) \($0.alightLive)" })")
    }

    // MARK: One station, one id

    @Test func tfLsTwoIdsForOneStationAreOneCall() throws {
        let leg = try Self.leg("celiz-0722__elizabeth.json")
        let seq = LineSequence(lineId: "elizabeth", lineName: "Elizabeth line", direction: "",
                               stations: leg.stations.map { LineStation(id: $0.id, name: $0.name) }, stationIndex: 1)
        func c(_ id: String, _ name: String, _ m: Int) -> VehicleCall { T.call("910G" + id, name, T.at(Double(m))) }
        // 06:23:11 in the recording: the pair swapped, and Liverpool Street under both ids.
        let answer = [c("WOLWXR", "Woolwich", 4), c("CUSTMHS", "Custom House Rail Station", 8), c("CANWHRF", "Canary Wharf", 12),
                      c("WCHAPXR", "Whitechapel", 16), c("WCHAPEL", "Whitechapel Rail Station", 16),
                      c("LIVST", "Liverpool Street Rail Station", 19), c("LIVSTLL", "Liverpool Street", 19), c("FRNDXR", "Farringdon", 21)]
        let one = VehicleRunTracker.sameStationIds(answer, sequence: seq, keep: ["910GWOLWXR", "910GLIVSTLL"])
        #expect(one.map(\.stopId) == ["910GWOLWXR", "910GCUSTMHS", "910GCANWHRF", "910GWCHAPXR", "910GLIVSTLL", "910GFRNDXR"])
        // The other order (06:22:10): the id off the sequence first takes the sequence's id and name.
        let swapped = [answer[2], answer[4], answer[3], answer[6]]
        let two = VehicleRunTracker.sameStationIds(swapped, sequence: seq, keep: [])
        #expect(two.map(\.stopId) == ["910GCANWHRF", "910GWCHAPXR", "910GLIVSTLL"])
        #expect(two[1].stopName == "Whitechapel")
        // The leg's own stop id is never renamed, even off the sequence (a plan that names the main-line Liverpool Street).
        let kept = VehicleRunTracker.sameStationIds([answer[5], answer[6]], sequence: seq, keep: ["910GLIVST"])
        #expect(kept.map(\.stopId) == ["910GLIVST", "910GLIVSTLL"])
        // A station listed twice apart (the train passing again) is left for `cut` to end the trip at.
        let again = VehicleRunTracker.sameStationIds([answer[3], answer[5], answer[4]], sequence: seq, keep: [])
        #expect(again.map(\.stopId) == ["910GWCHAPXR", "910GLIVSTLL", "910GWCHAPXR"])
        // One id twice in a row (g048: Farringdon at 19:45 twice), passing through, is one call, the first kept; the stop
        // before it is found past a call off the sequence, the one after it under TfL's other id.
        let tcr = c("TOTCTRD", "Tottenham Court Road", 24)
        let twice = VehicleRunTracker.sameStationIds([answer[6], answer[7], c("FRNDXR", "Farringdon", 22), tcr], sequence: seq, keep: [])
        #expect(twice.map(\.stopId) == ["910GLIVSTLL", "910GFRNDXR", "910GTOTCTRD"])
        #expect(twice[1].expectedAt == answer[7].expectedAt, "the first kept")
        let tcrOtherId = c("TOTCTRDX", "Tottenham Court Road", 24)
        let pastOther = [answer[6], c("ZZZOTHER", "Elsewhere", 20), answer[7], c("FRNDXR", "Farringdon", 22), tcrOtherId]
        #expect(VehicleRunTracker.sameStationIds(pastOther, sequence: seq, keep: []).map(\.stopId)
                == ["910GLIVSTLL", "910GZZZOTHER", "910GFRNDXR", "910GTOTCTRD"])
        // Far apart in time it is left (a turn round).
        let turn = VehicleRunTracker.sameStationIds([answer[6], answer[7], c("FRNDXR", "Farringdon", 30), tcr], sequence: seq, keep: [])
        #expect(turn.count == 4)
        // A turn round (g006: Aldgate at 15:55 and 15:56, Liverpool Street either side) stays as TfL listed it.
        let roundTrip = [answer[6], answer[7], c("FRNDXR", "Farringdon", 22), c("LIVSTLL", "Liverpool Street", 24)]
        #expect(VehicleRunTracker.sameStationIds(roundTrip, sequence: seq, keep: []).count == 4)
        // At the head of the list (g092's Barking): one call when the next stop lies the leg's way (westbound here, +1);
        // kept when it lies the other way (a train reversing at Farringdon) or no way is known.
        let head = [answer[7], c("FRNDXR", "Farringdon", 22), tcr]
        #expect(VehicleRunTracker.sameStationIds(head, sequence: seq, keep: [], way: 1).map(\.stopId) == ["910GFRNDXR", "910GTOTCTRD"])
        let reversing = [answer[7], c("FRNDXR", "Farringdon", 22), answer[6]]
        #expect(VehicleRunTracker.sameStationIds(reversing, sequence: seq, keep: [], way: 1).count == 3)
        #expect(VehicleRunTracker.sameStationIds(head, sequence: seq, keep: []).count == 3)
    }

    // MARK: Guards: a real short-working still alerts, and clears when the rider's stop is predicted again

    /// The 06:22 Woolwich train, on board from 06:27, now ending at Whitechapel from 06:29 (TfL's calls stop there, both of
    /// its ids listed). Its front display said Heathrow Terminal 4, beyond Liverpool Street: four answers in a row.
    @Test func aRealShortWorkingInTheCoreStillAlertsAndNamesItsEnd() async throws {
        let base = try Self.leg("celiz-0722__elizabeth.json")
        let from = try #require(ReplayCorpus.date("2026-10-16T06:29:00Z"))
        let leg = Self.shortWorked(base, endAfter: "WCHAP", from: from)
        let seen = await Self.play(leg, file: "celiz-0722 short-worked")
        let first = try #require(seen.curtailed.first, "a real short-working must alert")
        #expect(first.t >= from, "nothing before TfL's calls end early: \(T.iso(first.t))")
        #expect(seen.curtailed.allSatisfy { $0.stop == "Whitechapel" }, "\(seen.curtailed.map(\.stop))")
        let shortPolls = leg.polls.compactMap { ReplayCorpus.date($0.t) }.filter { $0 >= from }.sorted()
        #expect(first.t > shortPolls[2] && first.t <= shortPolls[3], "by the fourth agreeing answer, never the third (the display said beyond the rider's stop)")
        #expect(seen.result.arrivedDeltaSeconds == nil, "never arrived at Liverpool Street")
    }

    /// Guard: the same with no front display known: two agreeing answers, as before (R223, Change 199).
    @Test func withNoDestinationKnownTwoAgreeingAnswersAreAShortWorking() async throws {
        let base = try Self.leg("celiz-0722__elizabeth.json")
        let from = try #require(ReplayCorpus.date("2026-10-16T06:29:00Z"))
        let leg = Self.shortWorked(base, endAfter: "WCHAP", from: from, destination: .some(nil))
        let seen = await Self.play(leg, file: "celiz-0722 short-worked, no display")
        let first = try #require(seen.curtailed.first, "a real short-working must alert")
        let shortPolls = leg.polls.compactMap { ReplayCorpus.date($0.t) }.filter { $0 >= from }.sorted()
        #expect(first.t > shortPolls[0] && first.t <= shortPolls[1], "by the second agreeing answer")
    }

    /// Change 199 (R223) kept: TfL's calls end at Whitechapel for four minutes, then list Liverpool Street again: the alert
    /// goes on the next answer, and the ride arrives as recorded.
    @Test func aShortWorkingClearsWhenTheRidersStopIsPredictedAgain() async throws {
        let base = try Self.leg("celiz-0722__elizabeth.json")
        let from = try #require(ReplayCorpus.date("2026-10-16T06:29:00Z"))
        let until = try #require(ReplayCorpus.date("2026-10-16T06:33:00Z"))
        let leg = Self.shortWorked(base, endAfter: "WCHAP", from: from, until: until)
        let seen = await Self.play(leg, file: "celiz-0722 short-worked then restored")
        #expect(!seen.curtailed.isEmpty, "precondition: the short answers alert")
        let after = leg.polls.compactMap { ReplayCorpus.date($0.t) }.filter { $0 >= until }.sorted()
        #expect(seen.curtailed.allSatisfy { $0.t < after[0] }, "cleared on the first answer listing Liverpool Street: \(seen.curtailed.map { T.iso($0.t) })")
        let d = try #require(seen.result.arrivedDeltaSeconds, "arrived")
        #expect(abs(d) <= 60)
    }

    /// The same, when TfL lists Liverpool Street again under its other id only (`910GLIVST`): one station, so it clears.
    @Test func aShortWorkingClearsWhenTheRidersStopIsPredictedUnderItsOtherId() async throws {
        let base = try Self.leg("celiz-0722__elizabeth.json")
        let from = try #require(ReplayCorpus.date("2026-10-16T06:29:00Z"))
        let until = try #require(ReplayCorpus.date("2026-10-16T06:33:00Z"))
        let liv = ReplayFixture.Call(stopId: "910GLIVSTLL", stopName: "Liverpool Street", expectedAt: "")
        let livMainLine = ReplayFixture.Call(stopId: "910GLIVST", stopName: "Liverpool Street Rail Station", expectedAt: "")
        let leg = Self.shortWorked(base, endAfter: "WCHAP", from: from, until: until, restoredAs: (liv, livMainLine))
        let seen = await Self.play(leg, file: "celiz-0722 short-worked then restored as 910GLIVST")
        #expect(!seen.curtailed.isEmpty, "precondition: the short answers alert")
        let after = leg.polls.compactMap { ReplayCorpus.date($0.t) }.filter { $0 >= until }.sorted()
        #expect(seen.curtailed.allSatisfy { $0.t < after[0] }, "cleared on the first answer listing 910GLIVST: \(seen.curtailed.map { T.iso($0.t) })")
    }

    /// Review (Change 207) S2: the rider's stop listed only on the run's NEXT trip (after a stop it lists twice, as round a
    /// loop) is not this trip calling there: the short-working still alerts.
    @Test func theRidersStopOnTheRunsNextTripDoesNotHideAShortWorking() async throws {
        let base = try Self.leg("celiz-0722__elizabeth.json")
        let from = try #require(ReplayCorpus.date("2026-10-16T06:29:00Z"))
        let next = [ReplayFixture.Call(stopId: "910GCANWHRF", stopName: "Canary Wharf", expectedAt: "2026-10-16T07:05:00Z"),
                    ReplayFixture.Call(stopId: "910GWCHAPXR", stopName: "Whitechapel", expectedAt: "2026-10-16T07:09:00Z"),
                    ReplayFixture.Call(stopId: "910GLIVSTLL", stopName: "Liverpool Street", expectedAt: "2026-10-16T07:12:00Z")]
        let leg = Self.shortWorked(base, endAfter: "WCHAP", from: from, then: next)
        let seen = await Self.play(leg, file: "celiz-0722 short-worked, next trip listed")
        #expect(!seen.curtailed.isEmpty, "a short-working with the stop only on the next trip must alert")
        #expect(seen.curtailed.allSatisfy { $0.stop == "Whitechapel" }, "\(seen.curtailed.map(\.stop))")
    }
}
