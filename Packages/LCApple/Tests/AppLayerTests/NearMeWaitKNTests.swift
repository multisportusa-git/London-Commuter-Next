@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// Lane KN (21 Oct): the Near me suites (N8, N9, 252b) failed on a loaded runner with "load ended as .loading" (train/20 job
// 22426, KJ3 job 22391): their wait gave up after 10 s of wall clock while the store, starved of the main actor, had not yet
// run. The store has no deadline; the wait did. A wait for the store ends when the store answers, never because a clock ran
// out; the suite's .timeLimit ends a real hang.

@Suite("KN: a wait for the Near me store ends when the store answers, not when a clock runs out", .timeLimit(.minutes(5)))
@MainActor
struct NearMeWaitKNTests {
    /// The machine stalls past the wait's own deadline before the store can answer: the store's answer is let through only
    /// once the wait has run longer than its deadline, the way a starved runner delivers it. Deterministic: before the
    /// deadline the answer is held; after it, the store cannot have run yet when the wait next decides.
    @Test func aStoreSlowerThanTheWaitsDeadlineIsStillWaitedFor() async {
        let provider = NearMeProvider()
        let gate = Gate()
        provider.handler = { call in
            while !gate.isOpen, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return .success(call.types == "bus" ? [] : [NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        }
        let defaults = UserDefaults(suiteName: "kn.\(UUID().uuidString)")!
        let store = NearMeStore(provider: provider, find: FindBoardStore(provider: provider, favourites: [], search: nil, now: { Date() }),
                                cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                                timing: NearMeStoreTests.timing, now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(NearMeStoreTests.here))
        let start = ContinuousClock.now
        await boundedWait {
            if ContinuousClock.now - start > .milliseconds(100) { gate.open() }
            return store.status == .idle || store.status == .loading
        }
        #expect(store.status == .loaded, "the wait ended as \(store.status): it gave up on a slow store instead of waiting for it")
        #expect(store.nearby.map(\.id) == ["CTN"])
    }

    /// No deadline does not mean a hang: a cancelled test (its .timeLimit) ends the wait.
    @Test func aCancelledWaitEnds() async {
        let waiting = Task { @MainActor in await boundedWait { true } }
        waiting.cancel()
        await waiting.value
        #expect(waiting.isCancelled)
    }
}
