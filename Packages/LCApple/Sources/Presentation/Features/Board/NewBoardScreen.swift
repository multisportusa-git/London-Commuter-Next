import Application
import Domain
import SwiftUI

/// The new Station Board (Labs: new Board), in the active theme. The Router
/// swaps it in as the contents of the existing Board tab; it never nests
/// inside the legacy board (AR4). A platform opened from the Platforms tab
/// replaces the board until closed.
public struct NewBoardScreen: View {
    let store: BoardStore
    @Environment(\.tripRoot) private var root

    public init(store: BoardStore) {
        self.store = store
    }

    public var body: some View {
        let send: (Intent) -> Void = { [store, root] intent in _ = Self.route(intent, root: root, board: { store.send($0) }) }
        Group {
            if let platform = store.platformModel {
                PlatformScreen(model: platform, board: store.model, send: send, refresh: { [store] in await store.refresh() })
            } else {
                BoardScreen(model: store.model, send: send, refresh: { [store] in await store.refresh() })
            }
        }
        .task { store.start() }
    }
}

extension NewBoardScreen {
    /// Where the board's intents go (G4): the lock control's `.toggleLock` to the root's one router (the lock is the app's,
    /// not the board's: `BoardStore` has no lock), everything else to the board. With no root (a board shown outside the
    /// app) the lock intent goes nowhere. Returns whether the root acted on it.
    @discardableResult
    @MainActor static func route(_ intent: Intent, root: TripRoot?, board: (Intent) -> Void) -> Bool {
        guard intent == .toggleLock else {
            board(intent)
            return false
        }
        return root?.send(.toggleLock) ?? false
    }
}

/// Find a board, in the active theme.
public struct FindBoardSheet: View {
    let store: FindBoardStore

    public init(store: FindBoardStore) {
        self.store = store
    }

    public var body: some View {
        FindBoardScreen(model: store.model, send: { store.send($0) })
    }
}
