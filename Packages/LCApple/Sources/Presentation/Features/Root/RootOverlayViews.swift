import Application
import Domain
import SwiftUI

// Cycle 1, PR-C: what the overlay window draws. Neutral system chrome (it is the composition root, not a theme);
// every word is a copy key. The overlay window (OverlayWindow.swift) decides which touches reach it
// (OverlayHitPolicy); the views report their frames so it knows where they are.

// MARK: Frames the window needs

/// Where the overlay's own controls are, in window coordinates, so the window can pass every other touch through.
@MainActor
final class OverlayRegions {
    var interactive: [CGRect] = []
    var lockBadge: CGRect?
}

private struct InteractiveFramesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private struct LockBadgeFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}

/// R37: the On board pill's own frame (window coordinates), so the root can reserve its space at the top of the app.
private struct PillFrameKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}

extension View {
    /// `.global` is the overlay window's own coordinate space (it is a full-screen window with no superview), which is
    /// the screen's: the same space the host window's safe area and layout are in.
    fileprivate func reportsPillFrame() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: PillFrameKey.self, value: proxy.frame(in: .global))
        })
    }

    fileprivate func reportsInteractiveFrame() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: InteractiveFramesKey.self, value: [proxy.frame(in: .global)])
        })
    }

    fileprivate func reportsLockBadgeFrame() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: LockBadgeFrameKey.self, value: proxy.frame(in: .global))
        })
    }
}

// MARK: The overlay

struct RootOverlayContent: View {
    let root: TripRoot
    let regions: OverlayRegions
    let screen: TripScreenFactory?

    var body: some View {
        // R136: the cover and its badge follow the lock whatever Labs `newTrip` says; the pill, the trip screen and the
        // replacement question stay behind the flag.
        let locked = root.showsLockCover
        ZStack {
            if root.isOn {
                // While locked only the badge is reachable by VoiceOver (with its unlock action).
                Group {
                    if root.showsTripScreen {
                        TripScreenHost(root: root, locked: locked, screen: screen)
                            .reportsInteractiveFrame()
                    } else if root.isPillShowing {
                        // The Chassis tick (the footer's own clock): the pill's age counts up with the footer's.
                        ChassisTick { date in
                            if let pill = root.pillPresentation(at: date) { OnBoardPillView(root: root, pill: pill) }
                        }
                        .padding(.top, 4)
                        .padding(.horizontal, 12)
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    if root.pendingStart != nil {
                        ReplacementQuestion(root: root)
                            .reportsInteractiveFrame()
                    } else if root.startFailed {
                        StartFailedMessage(root: root)
                            .reportsInteractiveFrame()
                    }
                }
                .accessibilityHidden(locked)
            }
            if locked {
                LockCoverView(lock: root.lock)
            }
        }
        .appLock(root.environmentLock)
        .onPreferenceChange(InteractiveFramesKey.self) { regions.interactive = $0 }
        .onPreferenceChange(LockBadgeFrameKey.self) { regions.lockBadge = $0 }
        // R37: nil as soon as the pill leaves the tree, so the reserved space goes with it.
        .onPreferenceChange(PillFrameKey.self) { root.pillMeasured($0) }
        .onChange(of: locked) { was, now in
            if was && !now { AccessibilityNotification.Announcement(CopyKey.lockUnlocked.text(.spoken)).post() }
        }
    }
}

// MARK: The On board pill

struct OnBoardPillView: View {
    let root: TripRoot
    let pill: OnBoardPillPresentation
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let confirm = pill.confirm {
                HStack(spacing: 8) {
                    Text(confirm.prompt)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .accessibilityLabel(confirm.spokenPrompt)
                    Spacer(minLength: 4)
                    Button(confirm.endLabel) { root.send(.trip(.confirmClose)) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .a11yID(A11yID.pillConfirmEnd)
                    Button(confirm.keepLabel) { root.send(.trip(.cancelClose)) }
                        .buttonStyle(.bordered)
                        .a11yID(A11yID.pillKeep)
                }
                .font(.subheadline)
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
            } else {
                HStack(spacing: 0) {
                    Button { root.send(.trip(.openTrip)) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            // R265: drawn from its runs, so the worked-out bound is italic with its needle (a sign is regular, alone).
                            TripSentence(pill.titleLine, .full, textStyle: .subheadline, weight: .semibold)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            // R77: why the trip isn't live, with the age of the last good answer (the footer's own words).
                            if let state = pill.stateLine {
                                // R94 (Change 157): system orange was 2.0:1 on the light material.
                                Text(state).font(.caption.weight(.medium)).foregroundStyle(ChassisSystemText.warning(scheme)).lineLimit(2)  // R290: the age is not cut
                            }
                            if let handover = pill.handoverTitle {
                                Text(handover).font(.caption).foregroundStyle(ChassisSystemText.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 14).padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pill.accessibilityLabel)
                    .accessibilityHint(pill.hint)
                    .a11yID(A11yID.pillOpen)
                    Button { root.send(.trip(.requestClose)) } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pill.closeLabel)
                    .a11yID(A11yID.pillClose)
                }
            }
        }
        .frame(minHeight: 44)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().strokeBorder(.secondary.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .reportsInteractiveFrame()
        .reportsPillFrame()
    }
}

// MARK: "End this trip?" before a running trip is replaced

struct ReplacementQuestion: View {
    let root: TripRoot

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(CopyKey.tripPillCloseConfirm.text(.full))
                    .font(.headline)
                    .accessibilityLabel(CopyKey.tripPillCloseConfirm.text(.spoken))
                HStack(spacing: 10) {
                    Button(CopyKey.tripActionEnd.text(.full)) { root.confirmReplacement() }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .a11yID(A11yID.replaceEnd)
                    Button(CopyKey.tripActionKeep.text(.full)) { root.keepCurrentTrip() }
                        .buttonStyle(.bordered)
                        .a11yID(A11yID.replaceKeep)
                }
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
            .padding(32)
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// L2: a tap that could not start a trip is never silent.
struct StartFailedMessage: View {
    let root: TripRoot

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(CopyKey.tripStartFailed.text(.full))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel(CopyKey.tripStartFailed.text(.spoken))
                Button(CopyKey.tripStartFailedOK.text(.full)) { root.dismissStartFailed() }
                    .buttonStyle(.borderedProminent)
                    .a11yID(A11yID.startFailedOK)
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
            .padding(32)
            .accessibilityAddTraits(.isModal)
        }
    }
}

// MARK: The trip screen's host (placeholder until PR-B's screen is plugged in)

struct TripScreenHost: View {
    let root: TripRoot
    let locked: Bool
    let screen: TripScreenFactory?

    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            if let factory = screen {
                factory(root.session?.current, { _ = root.send($0) }, { root.closeTripScreen() })
            } else {
                placeholder
            }
        }
        // However the screen goes away before boarding, a trip started from a new-Board row stops (R89).
        .onDisappear { root.riderLeftTrip() }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { root.closeTripScreen() } label: {
                    Label(CopyKey.actionBack.text(.full), systemImage: "chevron.down")
                }
                .disabled(locked)
                .a11yID(A11yID.overlayTripBack)
                Spacer()
                Text(CopyKey.tripTitle.text(.full)).font(.headline)
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let now = root.session?.current {
                        Text(now.instruction.text(.full)).font(.title3.weight(.semibold))
                            .accessibilityLabel(now.instruction.text(.spoken))
                        if let then = now.then {
                            Text(then.text(.full)).font(.subheadline).foregroundStyle(.secondary)
                                .accessibilityLabel(then.text(.spoken))
                        }
                    } else {
                        Text(CopyKey.tripNoTrip.text(.full)).font(.title3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
    }
}

// MARK: The locked cover

/// The tint and the lock. Everything but the badge is non-interactive in SwiftUI: the window's hit policy lets
/// scrolling through to what is underneath and swallows the rest, so the cover needs no hit target of its own.
public struct LockCoverView: View {
    let lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    public init(lock: AppLock) { self.lock = lock }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.05).ignoresSafeArea().allowsHitTesting(false)
            badge.padding(.top, 8).padding(.trailing, 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        // A hold never outlives the app being in front.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { lock.holdEnded() }
        }
    }

    private var badge: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 3)
                Circle().trim(from: 0, to: lock.isHolding ? 1 : 0)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(lock.isHolding ? .linear(duration: HoldToUnlock.duration) : .easeOut(duration: 0.15), value: lock.isHolding)
                Image(systemName: "lock.fill").font(.title3)
            }
            .frame(width: 56, height: 56)
            Text(CopyKey.lockLocked.text(.full)).font(.caption.weight(.semibold))
            Text(CopyKey.lockHoldToUnlock.text(.full)).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
        .contentShape(Rectangle())
        // The system long press calls `perform` only after a full second held and never after a cancellation, so
        // `perform` unlocks outright; `onPressingChanged` only draws (and stops drawing) the ring.
        .onLongPressGesture(minimumDuration: HoldToUnlock.duration, maximumDistance: 60) {
            lock.holdRecognized()
        } onPressingChanged: { pressing in
            if pressing { lock.holdBegan() } else { lock.holdEnded() }
        }
        .reportsLockBadgeFrame()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CopyKey.lockLocked.text(.spoken))
        .accessibilityHint(CopyKey.lockHoldToUnlock.text(.spoken))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(CopyKey.lockUnlockAction.text(.full))) { lock.voiceOverUnlock() }
        .a11yID(A11yID.lockUnlock)
    }
}
