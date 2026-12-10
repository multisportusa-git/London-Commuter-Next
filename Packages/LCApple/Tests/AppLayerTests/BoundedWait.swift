@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation

/// Waits while `condition` holds: until the store answers, however slow the machine (KN, 21 Oct). There is no clock here: a
/// 10 s deadline gave up on loaded runners while the store, starved of the main actor, had not yet run (train/20 job 22426).
/// A real hang is ended by the calling suite's `.timeLimit` (5 min: single Near me tests took up to 71 s on that runner), which
/// cancels the test; every suite that waits here carries one.
@MainActor
func boundedWait(while condition: @MainActor () -> Bool) async {
    while condition(), !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// Waits for the first status after the lookup that is not idle or loading; the caller's `#expect` says which it wanted. A failed
/// fetch shows `.failed` before its one retry, so a caller scripting failures waits for the outcome it expects instead.
@MainActor
func waitForLookup(_ store: NearMeStore) async {
    await boundedWait { store.status == .idle || store.status == .loading }
}
