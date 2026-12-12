@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 TripSnapshot: saved on every phase change, every 30 s on board and when live state changes (Change 146); resumed after a kill; a corrupt, newer,
// closed or expired file is discarded, never shown; it lives in Application Support.

@Suite("TripSession: snapshot, resume, expiry")
@MainActor
struct TripSnapshotSessionTests {
    func onBoardRig(store: MemoryStore = MemoryStore(), location: FakeLocation = FakeLocation(status: .denied)) -> Rig {
        let rig = Rig(location: location, store: store)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            return .fresh(t < T.at(7) ? T.busCalls(from: 3, first: T.at(2)) : T.busCalls(from: 5, first: T.at(8)), asOf: t)
        }
        return rig
    }

    @Test func saveKillAndResumeMidLeg() async throws {
        let store = MemoryStore()
        let first = onBoardRig(store: store)
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await first.at(T.t0)
        let saved = try #require(store.snapshot)
        #expect(saved.memory(for: "leg-bus")?.phase == .onBoard && saved.memory(for: "leg-bus")?.run?.vehicle == "YX61DPF")
        #expect(saved.lastNow?.phase == .onBoard)

        // The app is killed; a new process starts with the same file.
        let second = onBoardRig(store: store)
        second.clock.set(T.at(6))
        await second.session.resumeIfNeeded()
        let resumed = try #require(second.session.current)
        #expect(resumed.phase == .onBoard && resumed.vehicle?.run?.vehicle == "YX61DPF")
        #expect(resumed.freshness.kind == .stale && resumed.freshness.reasonCode == "resumed", "drawn with its age until the first poll")
        #expect(second.location.starts == 1)
        await second.at(T.at(7.5))
        #expect(second.phase == .approaching, "the resumed leg carries on")
        #expect(second.session.current?.freshness.kind == .live)
    }

    @Test func aCorruptFileIsDiscarded() async {
        let store = MemoryStore(Data("{\"version\":1,\"plan\":{\"id\":\"x\",\"legs\":[{\"id\":".utf8))
        let rig = Rig(store: store)
        await rig.session.resumeIfNeeded()
        #expect(rig.session.current == nil && store.contents == nil && store.deletes == 1)
        #expect(rig.location.starts == 0 && !rig.session.isPolling)
    }

    @Test func aFileFromANewerBuildIsDiscarded() async throws {
        let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0, legs: [LegMemory(legID: "leg-bus", phase: .onBoard)])
        let encoded = try #require(snap.encoded())
        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["version"] = 99
        let store = MemoryStore(try JSONSerialization.data(withJSONObject: json))
        let rig = Rig(store: store)
        await rig.session.resumeIfNeeded()
        #expect(rig.session.current == nil && store.contents == nil)
    }

    @Test func aTripMissingALegIsDiscardedNotResumed() async throws {
        let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0, legs: [])
        let encoded = try #require(snap.encoded())
        var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var plan = try #require(json["plan"] as? [String: Any])
        plan["legs"] = [["id": "broken"]]
        json["plan"] = plan
        let store = MemoryStore(try JSONSerialization.data(withJSONObject: json))
        let rig = Rig(store: store)
        await rig.session.resumeIfNeeded()
        #expect(rig.session.current == nil && store.contents == nil)
    }

    @Test func aGhostTripExpiresFifteenMinutesAfterArrival() async throws {
        func arrived(_ now: Date) async -> (Rig, MemoryStore) {
            let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0,
                                    legs: [LegMemory(legID: "leg-bus", phase: .arrived, alightedAt: T.t0)], arrivedAt: T.t0)
            let store = MemoryStore(snap.encoded())
            let rig = Rig(now: now, store: store)
            await rig.session.resumeIfNeeded()
            return (rig, store)
        }
        let (late, lateStore) = await arrived(T.at(16))
        #expect(late.session.current == nil && lateStore.contents == nil)
        let (soon, soonStore) = await arrived(T.at(10))
        #expect(soon.session.current?.phase == .arrived && soonStore.contents != nil)
        #expect(soon.location.starts == 0, "a finished trip starts no location")
        // While running, the arrived trip clears itself at arrival + 15 min.
        await soon.at(T.at(16))
        #expect(soon.session.current == nil && soonStore.contents == nil)
    }

    @Test func anUnfinishedTripLongPastItsArrivalIsAGhost() async {
        let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg(arrival: T.at(20))]), legIndex: 0,
                                legs: [LegMemory(legID: "leg-bus", phase: .onBoard)])
        #expect(TripEngine.isExpired(snap, now: T.at(36)))
        #expect(!TripEngine.isExpired(snap, now: T.at(30)))
        // No arrival known (legacy start): three hours after the last save, plus the expiry.
        let unknown = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg(alight: false, arrival: nil)]), legIndex: 0,
                                   legs: [LegMemory(legID: "leg-bus", phase: .onBoard)])
        #expect(!TripEngine.isExpired(unknown, now: T.at(120)))
        #expect(TripEngine.isExpired(unknown, now: T.at(196)))
        // The clock moved back since the save: not expired, and nothing negative.
        #expect(!TripEngine.isExpired(snap, now: T.at(-60)))
    }

    @Test func savedOnEveryPhaseChangeAndEvery30sOnBoard() async {
        let loc = FakeLocation(status: .authorized)
        let rig = onBoardRig(location: loc)
        let clock = rig.clock
        rig.provider.arrivals = { _ in .fresh([T.row(line: "486", mode: .bus, at: T.at(2), vehicle: "YX61DPF")], asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            return .fresh(t < T.at(2.5) ? T.busCalls(from: 0, first: T.at(0)) : T.busCalls(from: 2, first: T.at(3)), asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: 0, departure: T.at(2))])))
        #expect(rig.store.saves == 1, "on start")
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.at(1.5))
        await rig.at(T.t0)
        #expect(rig.store.saves == 2, "the first live answer is written at once, with no phase change (R81, R83)")
        await rig.at(T.t0.addingTimeInterval(1))
        #expect(rig.store.saves == 2, "no change, no write")
        await rig.at(T.at(1.5))
        #expect(rig.phase == .boarding && rig.store.saves == 3)
        await rig.at(T.at(2.6))
        #expect(rig.phase == .onBoard && rig.store.saves == 4)
        await rig.at(T.at(2.8))
        #expect(rig.store.saves == 4)
        await rig.at(T.at(3.2))
        #expect(rig.store.saves == 5, "30 s on board")
        rig.session.send(.requestClose)
        #expect(rig.store.saves == 6, "a rider action")
    }

    @Test func startingANewTripReplacesTheOldOneAndItsFile() async throws {
        let rig = onBoardRig()
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)], id: "A"), alreadyOnBoard: true))
        await rig.at(T.t0)
        rig.session.start(TripStartRequest(plan: T.plan([Rail.leg()], id: "B")))
        #expect(rig.store.deletes >= 1)
        #expect(rig.store.snapshot?.plan.id == "B" && rig.session.current?.tripID == "B")
        #expect(rig.phase == .planned)
    }

    @Test func aClosedTripIsDeletedAndStopsPolling() async {
        let rig = onBoardRig()
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        rig.session.send(.requestClose)
        #expect(rig.session.pill?.isConfirmingClose == true)
        rig.session.send(.cancelClose)
        #expect(rig.session.pill?.isConfirmingClose == false && rig.session.isActive)
        rig.session.userClosed()
        #expect(rig.session.current == nil && !rig.session.isActive && rig.session.pill == nil, "gone from every surface")
        #expect(rig.store.contents == nil, "a closed trip never resumes")
        #expect(rig.location.stops == 1)
        let calls = rig.provider.log.count
        await rig.at(T.at(1))
        #expect(rig.provider.log.count == calls)
    }

    @Test func theFileLivesInApplicationSupportNeverDocuments() throws {
        let store = try #require(FileTripSnapshotStore.standard())
        #expect(store.url.path.contains("/Application Support/"))
        #expect(!store.url.path.contains("/Documents/"), "Documents/Rides is how the lead sees JB tracking")
    }

    @Test func theFileStoreWritesReadsAndDeletes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pra3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileTripSnapshotStore(url: dir.appendingPathComponent("Trip/trip-snapshot.json"))
        #expect(store.load() == nil)
        #expect(store.save(Data("one".utf8)))
        #expect(store.save(Data("two".utf8)))
        #expect(store.load() == Data("two".utf8))
        store.delete()
        #expect(store.load() == nil)
        store.delete()
    }
}
