#if canImport(WatchConnectivity)
import Application
import Foundation
import WatchConnectivity

// LC Next (PREP watch rehearsal, 10 Dec): the WatchConnectivity half of v4 LondonCommuterWatch/WatchConnectivityClient.swift,
// as a Device adapter. It owns the WCSession delegate and nothing else: every callback hops to the main actor and hands
// the context to `WatchHomeModel` (Application), which holds the rules. The phone side is AppDevice's
// `PhoneConnectivityManager` + Application's `WatchRelay`; the message keys are theirs.
@MainActor
public final class WatchSessionAdapter: NSObject, WCSessionDelegate {
    /// Where contexts go (set by the shell once the model exists).
    public var onContext: (@MainActor ([String: Any]) -> Void)?

    public override init() { super.init() }

    /// Activates the default session (v4: in the client's init).
    public func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// The port `WatchHomeModel` uses.
    public var link: WatchPorts.Link {
        WatchPorts.Link(
            isActivated: { WCSession.isSupported() && WCSession.default.activationState == .activated },
            isReachable: { WCSession.default.isReachable },
            receivedContext: { WCSession.default.receivedApplicationContext },
            send: { message, reply, failure in
                // WatchConnectivity calls back on a background queue; the dictionaries are plist values (the wire
                // contract with WatchRelay), carried across the hop as such.
                let replyBox = UncheckedBox(reply)
                let failureBox = UncheckedBox(failure)
                WCSession.default.sendMessage(message, replyHandler: { r in
                    let rBox = UncheckedBox(r)
                    Task { @MainActor in replyBox.value(rBox.value) }
                }, errorHandler: { error in
                    let errorBox = UncheckedBox(error)   // the error as it came: Application words it (v3.3 FD1)
                    Task { @MainActor in failureBox.value(errorBox.value) }
                })
            })
    }

    nonisolated public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        // Whatever the phone last delivered is waiting in `receivedApplicationContext`: use it right away.
        guard activationState == .activated else { return }
        let context = UncheckedBox(session.receivedApplicationContext)
        guard !context.value.isEmpty else { return }
        Task { @MainActor in self.onContext?(context.value) }
    }

    /// The phone pushes its latest board, trip and journeys here (WatchRelay.pushApplicationContext); watchOS can deliver
    /// it while the app is not open, which is also what keeps the complication fresh.
    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let context = UncheckedBox(applicationContext)
        Task { @MainActor in self.onContext?(context.value) }
    }
}

/// Carries a plist dictionary or a main-actor callback across WatchConnectivity's queue hop. Only ever unwrapped on the
/// main actor.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
#endif
