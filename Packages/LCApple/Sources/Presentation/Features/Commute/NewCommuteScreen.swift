import Application
import Domain
import SwiftUI

/// The new Commute tab (Labs `newCommute`, Change 237), in the active template and theme. The app swaps it in as the
/// Commute tab's contents (never nested inside the legacy CommuteView). It polls only while `isActive` (the app in
/// front), from the store's one loop.
public struct NewCommuteScreen: View {
    let store: CommuteTabStore
    let isActive: Bool
    @Environment(\.tripRoot) private var root

    public init(store: CommuteTabStore, isActive: Bool) {
        self.store = store
        self.isActive = isActive
    }

    public var body: some View {
        let send: (Intent) -> Void = { [store, root] intent in _ = Self.route(intent, root: root, commute: { store.send($0) }) }
        CommuteScreenView(model: store.model, send: send, refresh: { [store] in await store.refresh() })
            .task(id: isActive) {
                guard isActive else { return }
                await store.run()
            }
    }
}

extension NewCommuteScreen {
    /// Where the Commute screen's intents go (G4 7B): the lock control's `.toggleLock` to the root's one router (the lock is
    /// the app's: `CommuteTabStore` drops it), everything else to the commute store. With no root it goes nowhere.
    @discardableResult
    @MainActor static func route(_ intent: Intent, root: TripRoot?, commute: (Intent) -> Void) -> Bool {
        guard intent == .toggleLock else {
            commute(intent)
            return false
        }
        return root?.send(.toggleLock) ?? false
    }
}
