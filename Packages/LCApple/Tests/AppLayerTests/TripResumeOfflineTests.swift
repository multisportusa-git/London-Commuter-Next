@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R46 (Change 125, seen on JB's phone 14 Oct 18:06-18:08 and 18:30): the app killed and relaunched with
// `-qaFault offline` mid-leg resumed the trip (pill back, trip screen restored) but the trip screen showed no offline
// state and no age (the DLR: "Timetable", identical to online); on a 486 it said "Offline" but dropped every stop and
// time. Robustness rule: keep the last good answer WITH its age and say it is offline.
// Now a resumed trip keeps the stops the rider last saw (their times marked not live), and an offline answer after a
// relaunch (nothing in the cache) says "Offline · last updated HH:MM" with the snapshot's own time.

@Suite("R46: a resumed trip with no fresh answer shows its age and offline state")
@MainActor
struct TripResumeOfflineTests {
    /// The 486 with no alighting stop, on board, two fresh answers; then killed. Returns the store left behind.
    func ridden() async throws -> MemoryStore {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        #expect(r.store.snapshot?.lastNow?.progress?.stops.isEmpty == false)
        return MemoryStore(r.store.contents)
    }

    @Test func aResumedBusTripOfflineKeepsItsStopsWithTheirAge() async throws {
        let store = try await ridden()
        let before = try #require(store.snapshot?.lastNow?.progress?.stops)
        // Relaunched at 08:07 with `-qaFault offline`: nothing in the provider's cache.
        let r = BrokerRig(now: T.at(2), store: store)
        try r.sequence("486", T.busSequence)
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        let resumed = try #require(r.now)
        #expect(resumed.phase == .onBoard)
        let first = TripScreenModel.make(resumed).footerLine(now: T.at(2))?.text() ?? ""
        #expect(first.hasPrefix("Updated") && first.hasSuffix("ago"), "resumed, before any answer: \(first)")
        #expect(resumed.progress?.stops.compactMap(\.time).allSatisfy { $0.basis != .live } == true,
                "a resumed stop's time is drawn as live before any answer")
        await r.at(T.at(2.5))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard)
        #expect(m.progress?.stops.map(\.id) == before.map(\.id), "offline dropped the stops the rider last saw")
        #expect(m.progress?.stops.map(\.status) == before.map(\.status))
        #expect(m.progress?.stops.compactMap(\.time).allSatisfy { $0.basis != .live } == true)
        #expect(m.freshness.kind == .offline)
        #expect(m.freshness.asOf == T.at(0.5), "the age is the snapshot's last good answer")
        let screen = TripScreenModel.make(m)
        #expect(screen.footerLine(now: T.at(2.5))?.text() == "Offline · last updated 08:05")
        #expect(screen.progress.filter { $0.status != .passed }.allSatisfy { $0.honesty != nil })
    }

    /// Back online after the resume: live again, the stops from the new answer.
    @Test func backOnlineAfterTheResumeIsLiveAgain() async throws {
        let store = try await ridden()
        let r = BrokerRig(now: T.at(2), store: store)
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 3, first: T.at(3)))
        r.faults.fault = .offline
        await r.session.resumeIfNeeded()
        await r.at(T.at(2.5))
        r.faults.fault = nil
        await r.at(T.at(3))
        #expect(r.now?.freshness.kind == .live)
        #expect(r.now?.progress?.stops.first { $0.status == .next }?.id == "S3")
    }

    /// The DLR case (P4): a held ride resumed offline keeps its line onward, its passed stops, and says offline.
    @Test func aResumedDLRRideOfflineKeepsTheLineAndSaysOffline() async throws {
        let f = try #require(P4xFixture.shared)
        let store = MemoryStore()
        let online = Rig(now: f.at(40), store: store)
        let clock = online.clock
        let seq = f.sequence
        online.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        online.provider.arrivals = { id in .fresh(f.arrivals(id, at: clock.now), asOf: clock.now) }
        let station = Station(id: P4xFixture.westHam, name: "West Ham")
        let row = T.row(line: "DLR", mode: .dlr, at: f.at(109), platform: "3", destination: f.destination)
        online.session.start(TripStartRequest(plan: TripBridge.plan(station: station, departure: row, lineID: "dlr",
                                                                    origin: .legacyImOnThis, now: f.at(40), id: "p4"), alreadyOnBoard: true))
        var t = f.at(40)
        while t <= f.at(400) { await online.at(t); t = t.addingTimeInterval(15) }
        let before = try #require(store.snapshot?.lastNow?.progress?.stops)
        #expect(before.count == 8)

        let r = Rig(now: f.at(430), store: MemoryStore(store.contents))
        r.provider.sequence = { _, _ in .offline(lastGood: nil, since: nil) }
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.session.resumeIfNeeded()
        await r.at(f.at(445))
        let m = try #require(r.session.current)
        #expect(m.phase == .onBoard)
        #expect(m.progress?.stops.count == 8, "the line onward went: \(m.progress?.stops.map(\.name) ?? [])")
        let passedBefore = Set(before.filter { $0.status == .passed }.map(\.id))
        let passedNow = Set(m.progress?.stops.filter { $0.status == .passed }.map(\.id) ?? [])
        #expect(passedBefore.isSubset(of: passedNow), "the train was put back")
        let footer = TripScreenModel.make(m).footerLine(now: f.at(445))?.text() ?? ""
        #expect(footer.hasPrefix("Offline · last updated"), "footer: \(footer)")
    }
}
