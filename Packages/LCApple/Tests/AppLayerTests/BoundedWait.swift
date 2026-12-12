@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation

/// Waits while `condition` holds: until the store answers, however slow the machine (KN, 21 Oct). There is no clock here: a
/// 10 s deadline gave up on loaded runners while the store, starved of the main actor, had not yet run (train/20 job 22426).
/// Event-driven since 12 Dec 2026 (`waitUntil`): nothing looks again on a timer. A real hang is ended by the suite's `.endsAHang`.
@MainActor
func boundedWait(while condition: @MainActor () -> Bool) async {
    await waitUntil { !condition() }
}

/// Waits for the first status after the lookup that is not idle or loading; the caller's `#expect` says which it wanted. A failed
/// fetch shows `.failed` before its one retry, so a caller scripting failures waits for the outcome it expects instead.
@MainActor
func waitForLookup(_ store: NearMeStore) async {
    await boundedWait { store.status == .idle || store.status == .loading }
}
