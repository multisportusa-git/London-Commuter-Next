@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L0 phase 3, lane D.
// R281: `TripSession.end()` only deleted the snapshot, and the file store swallows a failed delete: a trip the rider closed
// came back at the next launch. A closed snapshot is saved first, so a failed delete still leaves a file that is discarded.
// R282: a trip started under QA launch arguments resumed in the next ordinary launch as JB's own. A QA run has its own file.

/// A store whose delete never works (a file that cannot be removed).
private final class StubbornStore: TripSnapshotStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private var _deleteAttempts = 0
    var contents: Data? { lock.withLock { data } }
    var deleteAttempts: Int { lock.withLock { _deleteAttempts } }
    func load() -> Data? { lock.withLock { data } }
    func save(_ d: Data) -> Bool { lock.withLock { data = d }; return true }
    func delete() { lock.withLock { _deleteAttempts += 1 } }
}

@Suite("A closed trip stays closed; a QA trip stays out of JB's file (R281, R282)")
@MainActor
struct TripSnapshotEndAndQaR281R282Tests {
    func session(_ store: any TripSnapshotStoring, provider: ScriptedProvider = ScriptedProvider()) -> (TripSession, TripTestClock) {
        let clock = TripTestClock(T.t0)
        let s = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: store, autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        return (s, clock)
    }

    /// F1: ended, with a delete that fails: the next launch finds a closed trip and discards it.
    @Test func aTripEndedWithAFailedDeleteIsNotResumed() async {
        let store = StubbornStore()
        let (first, _) = session(store)
        first.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await first.tick()
        #expect(store.contents != nil, "precondition: a snapshot is on disk")
        first.end()
        #expect(store.deleteAttempts >= 1)
        let (second, _) = session(store)
        await second.resumeIfNeeded()
        #expect(second.current == nil, "the trip the rider closed came back")
        #expect(!second.isActive)
    }

    /// F2: a delete that works leaves nothing, as before.
    @Test func aNormalEndLeavesNoFile() async {
        let store = MemoryStore()
        let (s, _) = session(store)
        s.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await s.tick()
        s.end()
        #expect(store.contents == nil)
    }

    /// F3: ending with no trip is harmless and writes nothing.
    @Test func endingWithNoTripWritesNothing() {
        let store = MemoryStore()
        let (s, _) = session(store)
        s.end()
        #expect(store.contents == nil && store.saves == 0)
    }

    /// F4 (R282): a QA run's snapshot file is not the rider's.
    @Test func aQARunHasItsOwnSnapshotFile() throws {
        let normal = try #require(FileTripSnapshotStore.standard())
        let qa = try #require(FileTripSnapshotStore.standard(qa: true))
        #expect(normal.url.lastPathComponent == "trip-snapshot.json")
        #expect(qa.url != normal.url)
        #expect(qa.url.lastPathComponent == "trip-snapshot-qa.json")
        #expect(qa.url.deletingLastPathComponent() == normal.url.deletingLastPathComponent())
    }

    /// The composition is in AppServices (not unit-built here): checked in the source.
    @Test func theAppPicksTheQAFileForAQARun() throws {
        let source = try SourceTree.read("AppServices.swift")
        #expect(source.contains("FileTripSnapshotStore.standard(qa: DebugLaunch.current.isQASession)"))
    }
}
