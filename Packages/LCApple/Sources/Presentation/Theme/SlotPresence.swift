import Application
import Domain
import SwiftUI

// Slot presence (brief section 3 item 6, ADR-032): a merged arrangement (Line's strip draws tripProgress,
// tripNextStop and tripETA as one piece) can't be judged from a PNG alone, so each slot view and each field view says
// what it is through a preference. The host's slot views report their `SlotID`; a renderer that prints fields
// reports each `SlotField`. Theme Lab and the tests collect the set; completeness.json records each slot by name.

/// One thing a screen drew.
public enum SlotPresence: Hashable, Sendable {
    case slot(SlotID)
    case field(SlotField)

    /// "slot:boardHeader" / "field:station" (completeness.json).
    public var name: String {
        switch self {
        case .slot(let s): "slot:" + s.rawValue
        case .field(let f): "field:" + f.rawValue
        }
    }
}

/// The set of slots and fields drawn below a view.
public struct SlotPresenceKey: PreferenceKey {
    public static let defaultValue: Set<SlotPresence> = []
    public static func reduce(value: inout Set<SlotPresence>, nextValue: () -> Set<SlotPresence>) {
        value.formUnion(nextValue())
    }
}

extension View {
    /// This view draws `slot` (the hosts tag every slot view they build).
    public func reportsSlot(_ slot: SlotID) -> some View {
        transformPreference(SlotPresenceKey.self) { $0.insert(.slot(slot)) }
    }

    /// This view draws every one of `slots` (the Chassis accessible layout, which draws every slot as text).
    public func reportsSlots(_ slots: [SlotID]) -> some View {
        transformPreference(SlotPresenceKey.self) { $0.formUnion(slots.map(SlotPresence.slot)) }
    }

    /// This view draws `field` (a template renderer's field views).
    public func reportsField(_ field: SlotField) -> some View {
        transformPreference(SlotPresenceKey.self) { $0.insert(.field(field)) }
    }

    /// This view draws every one of `fields` (a board row's second line, one text of several).
    public func reportsFields(_ fields: [SlotField]) -> some View {
        transformPreference(SlotPresenceKey.self) { $0.formUnion(fields.map(SlotPresence.field)) }
    }

    /// Theme Lab and tests: collects what was drawn below into `recorder` as the view is drawn (works inside
    /// `ImageRenderer`, which never delivers `onPreferenceChange`).
    public func recordingSlotPresence(into recorder: SlotPresenceRecorder) -> some View {
        backgroundPreferenceValue(SlotPresenceKey.self) { value in
            let _ = recorder.record(value)
            Color.clear
        }
    }
}

/// What a render reported (Theme Lab, tests). Main-actor: views write it while drawing.
@MainActor
public final class SlotPresenceRecorder {
    public private(set) var reported: Set<SlotPresence> = []

    public init() {}

    public func record(_ value: Set<SlotPresence>) { reported.formUnion(value) }

    /// The slots reported, by id.
    public var slots: Set<SlotID> {
        Set(reported.compactMap { if case .slot(let s) = $0 { s } else { nil } })
    }
}

// MARK: The type role a field is drawn in (Change 266, JB's K18 sign-off)

/// The type role each field below a view is drawn in, for the template-level rules about emphasis a PNG can't prove
/// (Change 266: at the stop the rider matches the line, the destination and the stop letter, so the stop letter is drawn
/// in the destination's own role, never as small secondary text). Only the fields a rule names report their role.
public struct FieldRoleKey: PreferenceKey {
    public static let defaultValue: [SlotField: TypeRole] = [:]
    public static func reduce(value: inout [SlotField: TypeRole], nextValue: () -> [SlotField: TypeRole]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

extension View {
    /// Draws this view in `role` and says so: `field` is drawn in `role`.
    public func role(_ r: TypeRole, reporting field: SlotField) -> some View {
        role(r).transformPreference(FieldRoleKey.self) { $0[field] = $0[field] ?? r }
    }

    /// Tests: collects the reported roles below into `recorder` as the view is drawn (works inside `ImageRenderer`).
    public func recordingFieldRoles(into recorder: FieldRoleRecorder) -> some View {
        backgroundPreferenceValue(FieldRoleKey.self) { value in
            let _ = recorder.record(value)
            Color.clear
        }
    }
}

/// The field roles a render reported (tests). Main-actor: views write it while drawing.
@MainActor
public final class FieldRoleRecorder {
    public private(set) var roles: [SlotField: TypeRole] = [:]

    public init() {}

    public func record(_ value: [SlotField: TypeRole]) { roles.merge(value) { first, _ in first } }
}

/// The template-level rule (Change 266, JB 19 Oct): the boarding point ("Stop M", "Platform 3") is drawn in the same
/// role as the destination it sits under, in every template and theme.
public enum TripVehicleEmphasis {
    /// The role of the destination (front display) and of the boarding point.
    public static func destinationRole(_ tokens: ThemeTokens) -> TypeRole { tokens.type.title }
}

// MARK: The lock gate for every Chassis screen (brief section 3 item 5)

/// While the app is locked nothing but scrolling and the lock responds (CLAUDE.md "Lock"). The trip screen already
/// disables its actions (`TripActionGate`); the board, platform and find hosts do the same here, for whatever skin or
/// renderer draws their controls: the context's `send` drops every intent, the content (inside the scroll container,
/// never the container itself) is disabled, so VoiceOver reads it as dimmed and says it is locked, and pull to
/// refresh does nothing. Unlocked, every piece is exactly what it was before.
public enum ChassisLockGate {
    /// `send`, or (locked) a send that drops every intent.
    public static func send(_ send: @escaping (Intent) -> Void, lock: AppLockState) -> (Intent) -> Void {
        TripActionGate.isEnabled(lock) ? send : { _ in }
    }

    /// The slot context a host hands its skins and renderer.
    public static func context(tokens: ThemeTokens, send: @escaping (Intent) -> Void, lock: AppLockState) -> SlotContext {
        SlotContext(tokens: tokens, send: self.send(send, lock: lock))
    }

    /// The inert hint VoiceOver adds while locked; nil unlocked.
    public static func hint(_ lock: AppLockState) -> String? {
        TripActionGate.isEnabled(lock) ? nil : Phrase(.lockInertHint).text(.spoken)
    }

    /// Pull to refresh: runs `refresh` only while unlocked.
    public static func refresh(_ refresh: @escaping @Sendable () async -> Void, lock: AppLockState) -> @Sendable () async -> Void {
        if TripActionGate.isEnabled(lock) { return refresh }
        return { @Sendable in }
    }
}

/// Disables the content and adds the inert hint while locked. The same modifiers are applied locked or not, so a lock
/// change never swaps the content's identity (search focus, VoiceOver focus and a skin's @State survive it). Where the
/// system offers it (iOS 18, macOS 15), the hint is switched off rather than set to "" while unlocked, so a skin's own
/// hints are never overridden; on iOS 17 it is the empty hint, as `TripActionButton` does (TripText.swift).
struct ChassisLockGateModifier: ViewModifier {
    let lock: AppLockState

    func body(content: Content) -> some View {
        let locked = !TripActionGate.isEnabled(lock)
        let hint = Phrase(.lockInertHint).text(.spoken)
        let gated = content.disabled(locked)
        // `#available` is fixed for the process, so this branch never changes with the lock.
        if #available(iOS 18, macOS 15, *) {
            gated.accessibilityHint(Text(hint), isEnabled: locked)
        } else {
            gated.accessibilityHint(locked ? hint : "")
        }
    }
}

extension View {
    /// The host's lock gate over its content (inside the scroll container, so scrolling still works).
    func chassisLockGated(_ lock: AppLockState) -> some View { modifier(ChassisLockGateModifier(lock: lock)) }
}
