import Application
import Domain
import SwiftUI

// FLOW-3 (flow audit, 27 Oct 2026): the themed pre-board preview the Commute tab's "Track" opens, in the chosen Look,
// in place of the legacy un-themed `LineTimelineView` (now reached only with Labs `newTrip` off, through
// `onTrackUnavailable`). It draws the same `TripScreen` the running trip uses, so the rider sees one visual language
// across the whole boarding — not two unrelated screens. It starts nothing (T1 / #536): the trip's polls, GPS and
// ride recording begin only when the rider taps "I'm on this", which the host hands to `TripBridge.imOnThis`.
//
// Placement (D4, a JB design choice) is left as it was: the Commute tab pushes this as a navigation destination, as it
// pushed `LineTimelineView` before. The start affordance (D1) is the seam: today it is "I'm on this", exactly as the
// legacy preview offered; a later D1 decision changes only this screen.

/// The themed pre-board preview. The look is inherited from the Commute tab's `.liveLook()` (same window and
/// navigation stack), so no look is injected here. The trip is drawn from a pure `TripPreview.nowModel` (no session).
public struct TripPreviewScreen: View {
    let target: TripPreviewTarget
    let now: @MainActor () -> Date
    /// The one router for the lock control (the lock is every rider's, R136); the app wires it to `TripRoot.send`.
    let send: @MainActor (Intent) -> Void
    /// "I'm on this": the host starts the trip through the bridge and leaves the preview.
    let onImOnThis: @MainActor (TripPreviewTarget) -> Void
    /// Back / chevron-down: leave the preview, having started nothing.
    let onBack: @MainActor () -> Void
    @Environment(\.appLock) private var lock

    public init(target: TripPreviewTarget, now: @escaping @MainActor () -> Date = { Date() },
                send: @escaping @MainActor (Intent) -> Void, onImOnThis: @escaping @MainActor (TripPreviewTarget) -> Void,
                onBack: @escaping @MainActor () -> Void) {
        self.target = target
        self.now = now
        self.send = send
        self.onImOnThis = onImOnThis
        self.onBack = onBack
    }

    public var body: some View { content }

    private var model: TripScreenModel {
        // showsActions false: a preview offers no live-session controls (no End, Undo, proposal answers); it draws its
        // own "I'm on this" below.
        TripScreenModel.make(TripPreview.nowModel(target, now: now()), showsActions: false)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Label(CopyKey.actionBack.text(.full), systemImage: "chevron.down").foregroundStyle(.tint)
                }
                .chassisControlTint()
                .disabled(lock.isLocked)
                .accessibilityLabel(CopyKey.actionBack.text(.spoken))
                .a11yID(A11yID.tripBack)
                Spacer()
                // G4 / R136: the one lock, on every screen, in the theme's control tint; while locked it is inert.
                ChassisLockControl(.trip, send: { intent in WiredTripScreen.deliver(intent, to: send) })
                    .chassisControlTint()
                    .padding(.vertical, -8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            TripScreen(model: model, send: { _ in })
            Divider()
            Button {
                guard !lock.isLocked else { return }
                onImOnThis(target)
            } label: {
                Text(CopyKey.tripActionImOn.text(.full))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .chassisControlTint()
            .disabled(lock.isLocked)
            .accessibilityLabel(CopyKey.tripActionImOn.text(.spoken))
            .a11yID(A11yID.tripAction("im-on"))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background { Rectangle().fill(.background).ignoresSafeArea() }
    }
}
