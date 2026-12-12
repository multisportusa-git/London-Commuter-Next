import Application
import SwiftUI

// Cycle 1, PR-C: how the screens reach the composition root. Set once, at the app entry (`.tripRoot(_:)`); absent (nil)
// everywhere else.

private struct TripRootKey: EnvironmentKey {
    static let defaultValue: TripRoot? = nil
}

private struct TripBridgeKey: EnvironmentKey {
    static let defaultValue: TripBridge? = nil
}

extension EnvironmentValues {
    public var tripRoot: TripRoot? {
        get { self[TripRootKey.self] }
        set { self[TripRootKey.self] = newValue }
    }

    /// What "Track" and "I'm on this" start a trip through. Nil: no root, nothing to start.
    public var tripBridge: TripBridge? {
        get { self[TripBridgeKey.self] }
        set { self[TripBridgeKey.self] = newValue }
    }
}

private struct TripRootModifier: ViewModifier {
    let root: TripRoot

    func body(content: Content) -> some View {
        content
            .environment(\.tripRoot, root)
            .environment(\.tripBridge, root.bridge)
            .appLock(root.environmentLock)
    }
}

extension View {
    /// The app entry puts the trip root in the environment: the trip bridge, and `\.appLock` for
    /// every screen below (so they disable their own actions while locked).
    public func tripRoot(_ root: TripRoot) -> some View {
        modifier(TripRootModifier(root: root))
    }
}
