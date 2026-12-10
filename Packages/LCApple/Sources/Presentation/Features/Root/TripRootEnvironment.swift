import Application
import SwiftUI

// Cycle 1, PR-C: how the legacy screens and the Chassis screens reach the composition root. Set once, at the app
// entry (`.tripRoot(_:)`); absent (nil) everywhere else, so a legacy screen shown without a root behaves as today.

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

    /// The legacy "Track" / "I'm on this" actions read this. Nil, or `isAvailable == false`: run the legacy code.
    public var tripBridge: TripBridge? {
        get { self[TripBridgeKey.self] }
        set { self[TripBridgeKey.self] = newValue }
    }
}

private struct TripRootModifier: ViewModifier {
    let root: TripRoot

    func body(content: Content) -> some View {
        // Environment values only: no branch around the content (newTrip off = today's view tree). The lock value is
        // always unlocked while the flag is off.
        content
            .environment(\.tripRoot, root)
            .environment(\.tripBridge, root.bridge)
            .appLock(root.environmentLock)
    }
}

extension View {
    /// The app entry puts the trip root in the environment: the bridge for the legacy buttons, and `\.appLock` for
    /// every screen below (so they disable their own actions while locked).
    public func tripRoot(_ root: TripRoot) -> some View {
        modifier(TripRootModifier(root: root))
    }
}
