import CoreGraphics
import Foundation

// Cycle 1, PR-C: the pure rules behind the lock cover (testable on the Mac; the UIKit that applies them is in
// OverlayWindow.swift and is device-only to verify).
//
// HOW THE LOCK WORKS. While locked, every app window carries a "shield" gesture recogniser (LockShield) that begins
// on touch-down, cancels touches in views and delays them, and recognises simultaneously with ONE kind of recogniser:
// the pan of a scroll view that only moves up and down (a page; R136, JB 15 Oct: "only two actions ... 1. scroll up or
// down (not on the map, only up and down on the page). 2. unlock"). So a page pans natively (momentum, bounce) while
// every tap, long press, swipe action, context menu, the back swipe, a chip row's or carousel's sideways pan and every
// map gesture dies. The overlay window therefore passes every touch through except the lock badge (and, when the
// overlay itself shows the trip screen or the "End this trip?" card, the whole screen, with the same shield on the
// overlay window so that screen scrolls but nothing else responds). This holds whatever Labs `newTrip` says.

public enum OverlayHit: Sendable, Equatable {
    /// The overlay's own SwiftUI content takes it.
    case interactive
    /// Falls through to the window below.
    case passThrough
}

public enum OverlayHitPolicy {
    public static func decide(isLocked: Bool, point: CGPoint, interactive: [CGRect], lockBadge: CGRect?,
                              overlayCoversScreen: Bool) -> OverlayHit {
        guard isLocked else {
            return interactive.contains { $0.contains(point) } ? .interactive : .passThrough
        }
        if let lockBadge, lockBadge.contains(point) { return .interactive }
        return overlayCoversScreen ? .interactive : .passThrough
    }
}

/// A scroll view's shape as the shield sees it when a pan starts (points, the scroll view's own bounds).
public struct LockScrollGeometry: Sendable, Equatable {
    public var contentSize: CGSize
    public var boundsSize: CGSize
    /// `adjustedContentInset.left + .right`.
    public var horizontalInsets: CGFloat
    /// `adjustedContentInset.top + .bottom`.
    public var verticalInsets: CGFloat
    /// The scroll view bounces sideways even when its content fits (a SwiftUI horizontal row does).
    public var alwaysBounceHorizontal: Bool
    /// The scroll view bounces up and down even when its content fits (a page does).
    public var alwaysBounceVertical: Bool

    public init(contentSize: CGSize, boundsSize: CGSize, horizontalInsets: CGFloat = 0, verticalInsets: CGFloat = 0,
                alwaysBounceHorizontal: Bool = false, alwaysBounceVertical: Bool = false) {
        self.contentSize = contentSize
        self.boundsSize = boundsSize
        self.horizontalInsets = horizontalInsets
        self.verticalInsets = verticalInsets
        self.alwaysBounceHorizontal = alwaysBounceHorizontal
        self.alwaysBounceVertical = alwaysBounceVertical
    }

    /// Half a point either way is layout rounding, not a scroll.
    static let slop: CGFloat = 1

    private var isReadable: Bool {
        [contentSize.width, contentSize.height, boundsSize.width, boundsSize.height, horizontalInsets, verticalInsets]
            .allSatisfy(\.isFinite)
    }

    /// A page: it can scroll up and down (its content is taller than it, or it bounces vertically) and it is not a row
    /// that bounces only sideways. A page that also overflows a little sideways (large Dynamic Type, landscape) is
    /// still a page: the shield then refuses only a pan that starts mostly sideways. Unreadable shape: not a page
    /// (blocked, never trusted).
    public var isPage: Bool {
        guard isReadable else { return false }
        if alwaysBounceHorizontal && !alwaysBounceVertical { return false }
        return alwaysBounceVertical || contentSize.height + verticalInsets > boundsSize.height + Self.slop
    }

    /// Only a row whose content really is wider than it and not taller (not one that merely bounces): the
    /// belt-and-braces switch-off of `isScrollEnabled` uses this narrower test, so a page is never switched off.
    public var isSidewaysOnlyRow: Bool {
        guard isReadable else { return false }
        return contentSize.width + horizontalInsets > boundsSize.width + Self.slop && contentSize.height <= boundsSize.height + Self.slop
    }
}

/// What the other recogniser is, for the shield's decision.
public enum LockGestureKind: Sendable, Equatable {
    /// A scroll view's own pan recogniser, with the scroll view's shape; `insideMap`: the scroll view is in a map;
    /// `translation`: how far the finger has moved when the pan wants to start (zero: not known yet).
    case scrollViewPan(LockScrollGeometry, insideMap: Bool, translation: CGPoint = .zero)
    /// Anything else: a tap, a long press, a scroll view's pinch, a map's pan / pinch / rotate / double tap / pitch,
    /// the back swipe, a swipe action, a context menu, a SwiftUI gesture.
    case other
}

/// The shield's delegate decisions, pure.
public enum LockShieldPolicy {
    /// The shield lets exactly one other recogniser run beside it: the pan of a page (a scroll view that scrolls up
    /// and down) that is not inside a map, and whose movement is not mostly sideways (R136). A chip row, a carousel,
    /// anything in a map and a sideways drag on a page wait for the shield, which never fails.
    public static func allowsSimultaneous(_ other: LockGestureKind) -> Bool {
        switch other {
        case .scrollViewPan(let geometry, let insideMap, let t):
            guard !insideMap, geometry.isPage else { return false }
            guard t.x.isFinite, t.y.isFinite else { return false }
            return abs(t.x) <= abs(t.y)   // zero (not known yet) counts as up and down
        case .other:
            return false
        }
    }

    /// Asked once, before the finger moves: everything but a page's pan must wait for the shield (which never fails,
    /// so it never runs). A page's pan doesn't wait; its sideways start is refused by `allowsSimultaneous`.
    public static func mustWaitForTheShield(_ other: LockGestureKind) -> Bool {
        switch other {
        case .scrollViewPan(let geometry, let insideMap, _): return insideMap || !geometry.isPage
        case .other: return true
        }
    }

    /// The shield ignores touches on the lock badge (the hold must reach it).
    public static func shouldReceive(touch: CGPoint, exclusion: CGRect?) -> Bool {
        guard let exclusion else { return true }
        return !exclusion.contains(touch)
    }
}

/// Remembers a flag's value from before the lock changed it, once, so unlock puts it back exactly (a sheet's
/// `isModalInPresentation`, a view's `accessibilityElementsHidden`). A key remembered twice keeps its first value.
public struct PriorValueLedger<Key: Hashable> {
    private var prior: [Key: Bool] = [:]

    public init() {}

    public var isEmpty: Bool { prior.isEmpty }

    public mutating func remember(_ key: Key, previous: Bool) {
        if prior[key] == nil { prior[key] = previous }
    }

    /// Everything to put back; the ledger is empty afterwards.
    public mutating func drain() -> [(key: Key, previous: Bool)] {
        defer { prior = [:] }
        return prior.map { (key: $0.key, previous: $0.value) }
    }
}

/// R136: everything the lock switches off on UIKit objects (a sheet's `isModalInPresentation`, a view hidden from
/// VoiceOver, every navigation controller's back swipe, the tab bar, every map's scroll / zoom / rotate / pitch, every
/// refresh control and its scroll view's bounce, a sideways row's scrolling), remembered per object and field the
/// first time it changes one, so unlock puts back exactly what was there; a control already off before locking is
/// never touched, and a field the app or SwiftUI changed during the lock keeps its newer value. A second pass
/// (touch-down, a sheet presented, a window shown, the sweep) re-applies the lock's value and keeps the first memory.
/// An object that went away meanwhile is skipped; a new object at a reused address is a new
/// memory. Testable on the Mac with any class; OverlayWindow.swift applies it to UIKit.
@MainActor
public final class LockRestoreLedger {
    public enum Field: Hashable, Sendable {
        case modalInPresentation, accessibilityHidden, backSwipe, contentBackSwipe, tabBar
        case mapScroll, mapZoom, mapRotate, mapPitch
        case refreshControl, bounces, sidewaysScroll
    }

    private struct Key: Hashable {
        let object: ObjectIdentifier
        let field: Field
    }

    private struct Entry {
        weak var object: AnyObject?
        let previous: Bool
        let locked: Bool
        let get: @MainActor (AnyObject) -> Bool?
        let put: @MainActor (AnyObject, Bool) -> Void
    }

    private var entries: [Key: Entry] = [:]

    public init() {}

    /// Nothing remembered that is still alive.
    public var isEmpty: Bool { entries.values.allSatisfy { $0.object == nil } }

    /// Sets `field` on `object` to `locked`, remembering what it held the first time. A field already in the locked
    /// state when first seen is not the lock's doing: it is left alone and never written on restore either (SwiftUI's
    /// own `interactionModes: []`, a control the app had already switched off).
    public func hold<T: AnyObject>(_ object: T, _ field: Field, locked: Bool,
                                   get: @escaping @MainActor (T) -> Bool, put: @escaping @MainActor (T, Bool) -> Void) {
        let key = Key(object: ObjectIdentifier(object), field: field)
        let current = get(object)
        if entries[key]?.object !== object {
            guard current != locked else { return }
            entries[key] = Entry(object: object, previous: current, locked: locked,
                                 get: { any in (any as? T).map(get) },
                                 put: { any, value in if let typed = any as? T { put(typed, value) } })
        }
        if current != locked { put(object, locked) }
    }

    /// Everything back as it was, on the objects still alive; the ledger is empty afterwards. A field that no longer
    /// holds the lock's own value was changed by the app or SwiftUI meanwhile: that newer value is kept.
    public func restoreAll() {
        let all = entries
        entries = [:]
        for entry in all.values {
            guard let object = entry.object, entry.get(object) == entry.locked else { continue }
            entry.put(object, entry.previous)
        }
    }
}
