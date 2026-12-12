@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Lane KN (21 Oct): the Near me suites (N8, N9, 252b) failed on a loaded runner with "load ended as .loading" (train/20 job
// 22426, KJ3 job 22391): their wait gave up after 10 s of wall clock while the store, starved of the main actor, had not yet
// run. The store has no deadline; the wait did. A wait for the store ends when the store answers, never because a clock ran
// out; the suite's .endsAHang ends a real hang.

@Suite("KN: a wait for the Near me store ends when the store answers, not when a clock runs out", .endsAHang)
@MainActor
struct NearMeWaitKNTests {
    /// The store's answer is held until the wait has looked, found nothing and gone to sleep: a wait that gives up instead of
    /// waiting for the store ends here as `.loading`. (Until 12 Dec 2026 the hold was 100 ms of wall clock.)
    @Test func aStoreSlowerThanTheWaitsDeadlineIsStillWaitedFor() async {
        let provider = NearMeProvider()
        let gate = Gate()
        provider.handler = { call in
            await gate.wait()
            return .success(call.types == "bus" ? [] : [NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        }
        let defaults = UserDefaults(suiteName: "kn.\(UUID().uuidString)")!
        let store = NearMeStore(provider: provider, find: FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() }),
                                cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                                timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(NearMeStoreTests.here))
        var looks = 0
        await boundedWait {
            looks += 1
            // The test's main actor is free again only once the wait is asleep, so this opens the gate then.
            if looks == 1 { Task { @MainActor in gate.open() } }
            return store.status == .idle || store.status == .loading
        }
        #expect(store.status == .loaded, "the wait ended as \(store.status): it gave up on a slow store instead of waiting for it")
        #expect(store.nearby.map(\.id) == ["CTN"])
    }

    /// No deadline does not mean a hang: a cancelled test (its .endsAHang) ends the wait.
    @Test func aCancelledWaitEnds() async {
        let waiting = Task { @MainActor in await boundedWait { true } }
        waiting.cancel()
        await waiting.value
        #expect(waiting.isCancelled)
    }
}
