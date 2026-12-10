import Application
import Domain
import SwiftUI

// G4 (JB, 20 Oct 21:5x: "of course it gets its own tap control to lock, how else would you use the feature we designed"):
// the new layer's own control to ENGAGE the app lock. Before, only the legacy `LockButton` could lock, so the new Board
// and the trip screen had no way in. The Chassis draws it (every template and theme gets it; the theme gives only the
// colour), in a bar pinned above whatever the template arranges, so it never narrows a header title. It sends
// `.toggleLock`, which the root only ever turns into a lock (R136): a tap never unlocks, and while locked the control is
// inert. Unlocking stays the cover badge's one-second hold (CLAUDE.md "Lock").

/// The screens that carry the lock control (G4 7B, JB 21 Oct: Board, Platform, trip and Commute; KU, JB 21 Oct 10:1x "the lock
/// works EVERYWHERE": Stations and Settings too, which reverses 7B's "never Near me"); each has its own accessibility id (the
/// click-through taps by id).
public enum LockControlScreen: String, CaseIterable, Sendable {
    case board, platform, trip, commute, stations, settings

    /// Lowercase and dot-separated, as the KD registry's ids (`board.platform-back`).
    public var accessibilityID: String {
        switch self {
        case .board: A11yID.boardLock
        case .platform: A11yID.boardPlatformLock
        case .trip: A11yID.tripLock
        case .commute: A11yID.commuteLock
        case .stations: A11yID.stationsLock
        case .settings: A11yID.settingsLock
        }
    }
}

/// The lock control: the legacy LockButton's glyphs (an open padlock unlocked, a closed one locked), 36 pt square (Q1: smaller, so it shares the header row with the banner).
public struct ChassisLockControl: View {
    let screen: LockControlScreen
    let tint: Color?
    let send: (Intent) -> Void
    @Environment(\.appLock) private var lock
    @Environment(\.chassisShowsLockControl) private var showsLockControl

    /// `tint`: the theme's control tint (`ThemeTokens.controlTint`); nil takes the tint of the view above (`.tint`).
    public init(_ screen: LockControlScreen, tint: Color? = nil, send: @escaping (Intent) -> Void) {
        self.screen = screen
        self.tint = tint
        self.send = send
    }

    public var body: some View {
        if showsLockControl { control }
    }

    private var control: some View {
        Button { _ = Self.tap(lock: lock, send: send) } label: {
            Image(systemName: Self.symbol(lock))
                .font(.subheadline.weight(.semibold))
                .imageScale(.medium)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(TintShapeStyle()))
        // The glyph grows with the text up to the first accessibility size; past it the bar would crowd the screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(Self.label(lock))
        .a11yID(screen.accessibilityID)
        .chassisLockGated(lock)
        .reportsLockControl(screen)
    }

    /// The tap: engages the lock (`.toggleLock`; the root only ever locks on it). While locked it sends nothing, so a
    /// pocket tap can never unlock. Returns whether an intent was sent.
    @discardableResult
    public static func tap(lock: AppLockState, send: (Intent) -> Void) -> Bool {
        guard TripActionGate.isEnabled(lock) else { return false }
        send(.toggleLock)
        return true
    }

    /// The legacy LockButton's glyphs.
    public static func symbol(_ lock: AppLockState) -> String { lock.isLocked ? "lock.fill" : "lock.open.fill" }

    /// What VoiceOver says: the legacy LockButton's words, "Lock screen", or "Screen locked" while locked (G4 7C, JB 21 Oct).
    public static func label(_ lock: AppLockState) -> String {
        Phrase(lock.isLocked ? .lockScreenLocked : .lockLockScreen).text(.spoken)
    }
}

/// The bar a Chassis host pins above its content: the banner (day, date, place, weather) at the leading edge, the lock
/// control at the trailing edge. The banner gives way (wraps, then scales) before the lock does.
struct ChassisLockBar: View {
    let screen: LockControlScreen
    let tint: Color?
    let send: (Intent) -> Void
    @Environment(\.chassisShowsLockControl) private var showsLockControl
    @Environment(\.chassisBackAction) private var backAction

    init(_ screen: LockControlScreen, tint: Color?, send: @escaping (Intent) -> Void) {
        self.screen = screen
        self.tint = tint
        self.send = send
    }

    var body: some View {
        if showsLockControl {
            HStack(spacing: Space.s) {
                if let backAction {
                    Button { backAction() } label: {
                        Image(systemName: "chevron.backward").font(.body.weight(.semibold)).frame(width: 36, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to the last screen")
                }
                ChassisBanner(tint: tint)
                Spacer(minLength: 0)
                ChassisLockControl(screen, tint: tint, send: send)
                    .layoutPriority(1)
            }
            .padding(.horizontal, Space.s)
        }
    }
}

// MARK: Presence (tests)

private struct LockControlPresenceKey: PreferenceKey {
    static let defaultValue: Set<LockControlScreen> = []
    static func reduce(value: inout Set<LockControlScreen>, nextValue: () -> Set<LockControlScreen>) { value.formUnion(nextValue()) }
}

extension View {
    func reportsLockControl(_ screen: LockControlScreen) -> some View { preference(key: LockControlPresenceKey.self, value: [screen]) }

    /// Tests: collects the lock controls drawn below into `recorder` (works inside `ImageRenderer`).
    public func recordingLockControls(into recorder: LockControlRecorder) -> some View {
        backgroundPreferenceValue(LockControlPresenceKey.self) { value in
            let _ = recorder.record(value)
            Color.clear
        }
    }
}

/// The lock controls a render drew (tests). Main-actor: views write it while drawing.
@MainActor
public final class LockControlRecorder {
    public private(set) var screens: Set<LockControlScreen> = []

    public init() {}

    func record(_ value: Set<LockControlScreen>) -> Bool {
        screens.formUnion(value)
        return true
    }
}
