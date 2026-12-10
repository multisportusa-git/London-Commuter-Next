import Application
import SwiftUI

#if canImport(UIKit)
import MapKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Cycle 1, PR-C: the pass-through UIWindow above the app. The lock cover and the On board pill must sit above sheets
// and full-screen covers (which live inside the app's own window), so they live in a second window one level above
// the app's. That window is transparent to touches except where `OverlayHitPolicy` says otherwise. R136 (Change 165):
// the window and its lock parts are installed for EVERY rider; only the pill and the trip screen are behind Labs
// `newTrip` (RootOverlayContent draws them only with it on).
//
// THE LOCK (JB, 15 Oct: "only two actions available to the user: 1. scroll up or down (not on the map, only up and
// down on the page). 2. unlock"). On lock the controller, for every app window of the scene:
//  1. adds a `LockShield` recogniser: it begins on touch-down, cancels touches in views (`cancelsTouchesInView`),
//     delays their delivery (`delaysTouchesBegan`), and runs simultaneously ONLY with the pan of a page (a scroll
//     view that scrolls up and down) that is not in a map and does not start mostly sideways (`LockShieldPolicy`).
//     A page pans natively; taps, long presses, swipe actions, context menus, the back swipe, sideways rows and
//     carousels and every map gesture are forced to wait for the shield, which never fails, so they never run;
//  2. belt and braces, through one `LockRestoreLedger` (each previous value restored exactly on unlock): every
//     presented controller gets `isModalInPresentation = true` (a sheet can't be swiped away) and is hidden from
//     VoiceOver; every navigation controller's back swipe is switched off; every tab bar stops taking touches; every
//     map stops scrolling, zooming, rotating and pitching; every refresh control is switched off and its scroll view
//     stops bouncing (no pull to refresh); a row that only scrolls sideways stops scrolling;
//  3. ends editing (`endEditing(true)`: the keyboard window sits above the overlay and would stay typeable);
//  4. sets `accessibilityElementsHidden = true` on the window's root view (VoiceOver reaches only the lock badge and
//     its unlock action).
// All of it is re-applied (idempotent, first memory kept) on every touch-down, when a window appears or becomes key,
// and by a 2 s sweep while locked (paused when the scene is not in front), so a sheet presented, a map built or a
// refresh control SwiftUI put back while locked is caught. Unlock removes the shields and puts back every remembered
// value that still holds the lock's own value. The overlay window gets the same shield (minus the badge) when it
// covers the screen itself (trip screen, "End this trip?"). If no overlay is installed, a legacy lock-button tap
// unlocks (fail-safe, `TripRoot.legacyLockChanged`). VoiceOver: the app is hidden while locked, so a VoiceOver rider
// can't scroll it (only the badge and its unlock action are reachable). The UIKit here
// is device-only to verify; the decisions it applies are pure and tested on the Mac.

@MainActor
final class LockShield: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// The badge's frame in this window, which must reach the hold gesture.
    var exclusion: (@MainActor () -> CGRect?)?
    /// Every touch-down re-applies the lock first (a sheet presented, a map or refresh control rebuilt meanwhile).
    var onTouchDown: (@MainActor () -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesBegan = true
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouchDown?()
        if state == .possible { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let all = event.allTouches ?? touches
        guard all.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) else { return }
        if state == .began || state == .changed { state = .ended } else { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        LockShieldPolicy.allowsSimultaneous(Self.kind(of: other))
    }

    /// Nothing can stop the shield recognising.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    /// Everything but a page's pan must wait for the shield, which never fails: so it never runs.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        LockShieldPolicy.mustWaitForTheShield(Self.kind(of: other))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view else { return true }
        return LockShieldPolicy.shouldReceive(touch: touch.location(in: view), exclusion: exclusion?())
    }

    /// A scroll view's own pan (with its shape and how far the finger has moved so far), or anything else (a scroll
    /// view's pinch included).
    static func kind(of other: UIGestureRecognizer) -> LockGestureKind {
        guard let scroll = other.view as? UIScrollView, scroll.panGestureRecognizer === other else { return .other }
        return .scrollViewPan(geometry(of: scroll), insideMap: isInsideMap(scroll),
                              translation: scroll.panGestureRecognizer.translation(in: scroll))
    }

    static func geometry(of scroll: UIScrollView) -> LockScrollGeometry {
        let inset = scroll.adjustedContentInset
        return LockScrollGeometry(contentSize: scroll.contentSize, boundsSize: scroll.bounds.size,
                                  horizontalInsets: inset.left + inset.right, verticalInsets: inset.top + inset.bottom,
                                  alwaysBounceHorizontal: scroll.alwaysBounceHorizontal,
                                  alwaysBounceVertical: scroll.alwaysBounceVertical)
    }

    private static func isInsideMap(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let v = current {
            if v is MKMapView { return true }
            current = v.superview
        }
        return false
    }
}

/// R37: the host window's root controller carries the pill's space in its additional top safe-area inset.
extension UIViewController: InsetTarget {
    var additionalTopInset: CGFloat {
        get { additionalSafeAreaInsets.top }
        set { additionalSafeAreaInsets.top = newValue }
    }
}

@MainActor
private final class Weak<T: AnyObject> {
    weak var value: T?
    init(_ value: T) { self.value = value }
}

@MainActor
final class OverlayWindow: UIWindow {
    /// Set by the controller.
    var decide: ((CGPoint) -> OverlayHit)?
    /// The overlay window's safe area changed (rotation, island): the pill's reserved space is measured against it.
    var onSafeAreaChange: (() -> Void)?

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onSafeAreaChange?()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let decide else { return nil }
        switch decide(point) {
        case .passThrough: return nil
        case .interactive: return super.hitTest(point, with: event)
        }
    }
}

@MainActor
final class OverlayWindowController {
    private let root: TripRoot
    private let screen: TripScreenFactory?
    private let regions = OverlayRegions()
    private var window: OverlayWindow?
    private var host: UIHostingController<RootOverlayContent>?
    private var container: UIViewController?

    private var shields: [ObjectIdentifier: (window: Weak<UIWindow>, shield: LockShield)] = [:]
    /// Everything the lock switched off, with its previous value (R136).
    private let ledger = LockRestoreLedger()
    private var lockApplied = false
    private var windowObservers: [NSObjectProtocol] = []
    /// While locked and the scene is in front: re-applies the lock every 2 s (a sheet presented by the app, a map
    /// SwiftUI rebuilt).
    private var sweep: Task<Void, Never>?

    // R37: room for the pill. `appWindow` is the window that hosts the app root (the one holding the installer view,
    // i.e. the TripRootHook); only its root controller is inset. `settledRaw` is the smoothed unrounded inset;
    // `insetApplier` adds it to the controller's own `additionalSafeAreaInsets.top` and puts that back exactly.
    private weak var appWindow: UIWindow?
    private var settledRaw: CGFloat = 0
    private let insetApplier = PillInsetApplier()
    private var insetSweep: Task<Void, Never>?

    init(root: TripRoot, screen: TripScreenFactory?) { self.root = root; self.screen = screen }

    /// Whatever Labs `newTrip` says (R136).
    private var isLockedNow: Bool { root.showsLockCover }

    func install(in scene: UIWindowScene, appWindow host: UIWindow?) {
        appWindow = host
        guard window == nil else { return }
        let w = OverlayWindow(windowScene: scene)
        w.windowLevel = UIWindow.Level.alert + 1
        w.backgroundColor = .clear

        let container = UIViewController()
        container.view.backgroundColor = .clear
        let host = UIHostingController(rootView: RootOverlayContent(root: root, regions: regions, screen: screen))
        host.view.backgroundColor = .clear
        container.addChild(host)
        host.view.frame = container.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.view.addSubview(host.view)
        host.didMove(toParent: container)

        w.rootViewController = container
        w.decide = { [weak self] point in
            guard let self else { return .passThrough }
            return OverlayHitPolicy.decide(isLocked: self.isLockedNow, point: point, interactive: self.regions.interactive,
                                           lockBadge: self.regions.lockBadge,
                                           overlayCoversScreen: self.root.showsTripScreen || self.root.pendingStart != nil
                                               || self.root.startFailed)
        }
        w.onSafeAreaChange = { [weak self] in self?.syncInset() }
        w.isHidden = false     // visible but never key: the app keeps the keyboard and the status bar
        window = w
        self.host = host
        self.container = container

        // A window that appears while locked (a system picker, a second scene window) is covered too.
        windowObservers.append(NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.lockApplied == true { self?.applyLock() }
                self?.applyInset(animated: false)    // idempotent: a window that came back is brought up to date
            }
        })
        windowObservers.append(NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.lockApplied == true { self?.applyLock() }
            }
        })
        root.isCoverInstalled = true      // the badge can be held: a legacy tap no longer unlocks (fail-safe off)
        observeLock()
        syncLock()
        observeInset()
        syncInset()
    }

    func remove() {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers = []
        releaseLock()
        releaseInset()
        if window != nil { root.isCoverInstalled = false }   // no badge any more: the fail-safe is back on
        window?.isHidden = true
        window?.decide = nil
        window?.onSafeAreaChange = nil
        window = nil
        host = nil
        container = nil
    }

    // MARK: Following the lock

    private func observeLock() {
        guard window != nil else { return }
        withObservationTracking {
            _ = root.showsLockCover
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncLock()
                self?.observeLock()
            }
        }
    }

    private func syncLock() {
        if isLockedNow { applyLock() } else if lockApplied { releaseLock() }
    }

    // MARK: Room for the pill (R37)
    //
    // The pill is drawn in this window, above the app, so a navigation bar underneath would sit behind it. The window
    // that hosts the app root gets an additional TOP safe-area inset on its root controller equal to the pill's bottom
    // edge (plus spacing) less the safe area that window already clears. Every screen below (tab bar controller,
    // navigation controllers, SwiftUI content) inherits it, so legacy screens need no change: their navigation bars
    // are laid out under the pill. Zero (nothing touched) with no pill, no trip or Labs `newTrip` off. The lock does
    // not change it. The pill's frame is in this overlay window's coordinates, which are the screen's, the same as
    // the host window's (both full screen). The host window's own `safeAreaInsets.top` is the system's (the island /
    // status bar); the root controller's additional inset applies to its view, not to the window, so it is not in it.

    private func observeInset() {
        guard window != nil else { return }
        withObservationTracking {
            _ = rawInsetNow()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.syncInset()
                self?.observeInset()
            }
        }
    }

    /// Per target window (the host window's own top safe area).
    private func rawInsetNow() -> CGFloat {
        guard let appWindow else { return 0 }
        return root.reservedTopInsetRaw(safeAreaTop: appWindow.safeAreaInsets.top)
    }

    private func syncInset() {
        guard window != nil else { return }
        // Smooth the RAW value, then round up (smoothing the rounded value turned 102.9 -> 103.1 into a 1 pt step).
        settledRaw = PillInsetPolicy.step(previousRaw: settledRaw, proposedRaw: rawInsetNow()).raw
        applyInset(animated: !UIAccessibility.isReduceMotionEnabled)
        updateInsetSweep()
    }

    /// Idempotent: also runs when a window appears. Hidden or not, the host window's controller is always the target
    /// while an inset is wanted; at zero the ledger puts back every remembered controller, hidden windows included.
    private func applyInset(animated: Bool) {
        let extra = PillInsetPolicy.quantized(settledRaw)
        var presented: [PresentedInsetCandidate] = []
        if extra > 0, let appWindow {
            for vc in Self.controllers(in: appWindow).presented where Self.takesPillSpace(vc) && vc.isViewLoaded {
                let top = vc.view.convert(vc.view.bounds.origin, to: nil).y + vc.view.safeAreaInsets.top - vc.additionalSafeAreaInsets.top
                presented.append(PresentedInsetCandidate(target: vc, contentTop: top))
            }
        }
        let wanted = PillInsetApplier.wanted(root: extra > 0 ? appWindow?.rootViewController : nil, rootExtra: extra,
                                             pillEdge: extra > 0 ? root.reservedTopInsetRaw(safeAreaTop: 0) : 0, presented: presented)
        let changed = insetApplier.sync(wanted)
        guard !changed.isEmpty else { return }
        let controllers = changed.compactMap { $0 as? UIViewController }
        let relayout = { for vc in controllers { vc.view.layoutIfNeeded() } }
        if animated { UIView.animate(withDuration: 0.2, animations: relayout) } else { relayout() }
    }

    /// R52: sheets and covers carry the pill's space; alerts, popovers and the system's own controllers do not.
    private static func takesPillSpace(_ vc: UIViewController) -> Bool {
        !(vc is UIAlertController) && vc.modalPresentationStyle != .popover
    }

    /// Presentations happen without telling us, so while the pill shows the inset is re-checked a few times a second.
    private func updateInsetSweep() {
        if settledRaw > 0 {
            guard insetSweep == nil else { return }
            insetSweep = Self.every(nanoseconds: 400_000_000) { [weak self] in
                guard let self else { return false }
                if self.window?.windowScene?.activationState == .foregroundActive { self.applyInset(animated: false) }
                return true
            }
        } else {
            insetSweep?.cancel()
            insetSweep = nil
        }
    }

    /// Everything back as it was (the hook leaves the tree: Labs `newTrip` off).
    private func releaseInset() {
        settledRaw = 0
        updateInsetSweep()
        for case let vc as UIViewController in insetApplier.sync([]) { vc.view.layoutIfNeeded() }
    }

    private func appWindows(in scene: UIWindowScene) -> [UIWindow] {
        scene.windows.filter { $0 !== window && !$0.isHidden }
    }

    /// Idempotent: safe to run again (touch-down, a window appearing or becoming key, the sweep). No scene, no window,
    /// no root controller, no navigation controller or a map not yet built: each is simply skipped.
    private func applyLock() {
        guard let scene = window?.windowScene else { return }
        lockApplied = true
        for w in appWindows(in: scene) {
            installShield(on: w, exclusion: nil)
            w.endEditing(true)
            holdControllers(in: w)
            if let rootView = w.rootViewController?.view { hide(rootView) }
            holdViews(in: w)
        }
        if let window {
            installShield(on: window, exclusion: { [weak self] in self?.regions.lockBadge })
            window.rootViewController?.view.accessibilityViewIsModal = true
        }
        startSweep()
    }

    private func releaseLock() {
        guard lockApplied else { return }
        lockApplied = false
        stopSweep()
        for (_, entry) in shields {
            if let w = entry.window.value { w.removeGestureRecognizer(entry.shield) }
        }
        shields = [:]
        ledger.restoreAll()
        window?.rootViewController?.view.accessibilityViewIsModal = false
    }

    private func startSweep() {
        guard sweep == nil else { return }
        sweep = Self.every(nanoseconds: 2_000_000_000) { [weak self] in    // main-actor jobs also run while a page scrolls
            guard let self else { return false }
            if self.lockApplied, self.isLockedNow, self.window?.windowScene?.activationState == .foregroundActive { self.applyLock() }
            return true
        }
    }

    private func stopSweep() {
        sweep?.cancel()
        sweep = nil
    }

    /// A repeating UI wait (Task.sleep, no run-loop timer): `tick` runs on the main actor every `nanoseconds` until the
    /// task is cancelled or `tick` answers false (its owner is gone).
    private static func every(nanoseconds: UInt64, _ tick: @escaping @MainActor () -> Bool) -> Task<Void, Never> {
        Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: nanoseconds)
                if Task.isCancelled || !tick() { return }
            }
        }
    }

    private func hide(_ view: UIView) {
        ledger.hold(view, .accessibilityHidden, locked: true, get: { $0.accessibilityElementsHidden }) { $0.accessibilityElementsHidden = $1 }
    }

    /// Sheets can't be swiped away and are hidden from VoiceOver; no back swipe; the tab bar takes no touch.
    private func holdControllers(in w: UIWindow) {
        let (all, presented) = Self.controllers(in: w)
        for vc in presented {
            ledger.hold(vc, .modalInPresentation, locked: true, get: { $0.isModalInPresentation }) { $0.isModalInPresentation = $1 }
            // A sheet is not under the root view: hide it from VoiceOver too.
            if vc.isViewLoaded { hide(vc.view) }
        }
        for vc in all {
            if let nav = vc as? UINavigationController {
                if let pop = nav.interactivePopGestureRecognizer {
                    ledger.hold(pop, .backSwipe, locked: false, get: { $0.isEnabled }) { $0.isEnabled = $1 }
                }
                if #available(iOS 26, *), let pop = nav.interactiveContentPopGestureRecognizer {
                    ledger.hold(pop, .contentBackSwipe, locked: false, get: { $0.isEnabled }) { $0.isEnabled = $1 }
                }
            }
            if let tabs = vc as? UITabBarController {
                let bar = tabs.tabBar
                ledger.hold(bar, .tabBar, locked: false, get: { $0.isUserInteractionEnabled }) { $0.isUserInteractionEnabled = $1 }
            }
        }
    }

    /// Maps hold still; no pull to refresh; sideways rows don't scroll. Bounded walk (a pathological tree can't hang it).
    private func holdViews(in w: UIWindow) {
        var stack: [UIView] = [w]
        var visited = 0
        while let view = stack.popLast(), visited < 20_000 {
            visited += 1
            if let map = view as? MKMapView {
                ledger.hold(map, .mapScroll, locked: false, get: { $0.isScrollEnabled }) { $0.isScrollEnabled = $1 }
                ledger.hold(map, .mapZoom, locked: false, get: { $0.isZoomEnabled }) { $0.isZoomEnabled = $1 }
                ledger.hold(map, .mapRotate, locked: false, get: { $0.isRotateEnabled }) { $0.isRotateEnabled = $1 }
                ledger.hold(map, .mapPitch, locked: false, get: { $0.isPitchEnabled }) { $0.isPitchEnabled = $1 }
                continue    // a map's own innards are the map's
            }
            if let scroll = view as? UIScrollView {
                if let refresh = scroll.refreshControl {
                    ledger.hold(refresh, .refreshControl, locked: false, get: { $0.isEnabled }) { $0.isEnabled = $1 }
                    // No overscroll at the top, so the refresh control can't be pulled even if it ignores isEnabled.
                    ledger.hold(scroll, .bounces, locked: false, get: { $0.bounces }) { $0.bounces = $1 }
                }
                if LockShield.geometry(of: scroll).isSidewaysOnlyRow {
                    ledger.hold(scroll, .sidewaysScroll, locked: false, get: { $0.isScrollEnabled }) { $0.isScrollEnabled = $1 }
                }
            }
            stack.append(contentsOf: view.subviews)
        }
    }

    private func installShield(on w: UIWindow, exclusion: (@MainActor () -> CGRect?)?) {
        let key = ObjectIdentifier(w)
        if let existing = shields[key] {
            if existing.window.value === w { return }   // same window still there
            shields[key] = nil                          // address reused by a new window: install afresh
        }
        let shield = LockShield()
        shield.exclusion = exclusion
        shield.onTouchDown = { [weak self] in
            guard let self, self.lockApplied, self.isLockedNow else { return }
            self.applyLock()
        }
        w.addGestureRecognizer(shield)
        shields[key] = (Weak(w), shield)
    }

    /// Every view controller from the window's root, through children and presentations (each once), and the
    /// presented ones among them.
    private static func controllers(in w: UIWindow) -> (all: [UIViewController], presented: [UIViewController]) {
        var all: [UIViewController] = [], presented: [UIViewController] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ vc: UIViewController) {
            guard seen.insert(ObjectIdentifier(vc)).inserted else { return }
            all.append(vc)
            if let p = vc.presentedViewController {
                if !presented.contains(where: { $0 === p }) { presented.append(p) }
                visit(p)
            }
            for child in vc.children { visit(child) }
        }
        if let rootVC = w.rootViewController { visit(rootVC) }
        return (all, presented)
    }
}

/// A zero-size view whose only job is to find the app's window scene and put the overlay window in it, and to take it
/// down again when the view goes away.
struct OverlayWindowInstaller: UIViewRepresentable {
    let root: TripRoot
    let screen: TripScreenFactory?

    func makeCoordinator() -> OverlayWindowController { OverlayWindowController(root: root, screen: screen) }

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.isUserInteractionEnabled = false
        view.controller = context.coordinator
        return view
    }

    func updateUIView(_ uiView: InstallerView, context: Context) {}

    static func dismantleUIView(_ uiView: InstallerView, coordinator: OverlayWindowController) {
        coordinator.remove()
    }

    final class InstallerView: UIView {
        weak var controller: OverlayWindowController?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { controller?.install(in: scene, appWindow: window) }
        }
    }
}
#endif

// MARK: The hook ContentView carries

/// The only thing the legacy view tree holds for the trip root. R136: present for EVERY rider (the ContentView
/// `.overlay`), it installs the overlay window (the lock cover, badge and shields for everyone; the pill and trip screen
/// only with Labs `newTrip` on) and keeps the legacy lock and the root lock as one. With `newTrip` on it resumes the
/// trip once at launch; when the flag goes off it ends the trip that was built (the lock stays: only the hold unlocks).
public struct TripRootHook: View {
    let root: TripRoot
    @Binding var legacyLocked: Bool
    /// The trip screen the app wired (main window's environment), handed to the overlay window explicitly: that window
    /// hosts its own SwiftUI tree, which does not inherit this environment.
    @Environment(\.tripScreenFactory) private var tripScreen

    public init(root: TripRoot, legacyLocked: Binding<Bool>) {
        self.root = root
        self._legacyLocked = legacyLocked
    }

    public var body: some View {
        installer
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            // Legacy lock buttons (settings.isLocked) -> the root lock; the root lock -> the legacy flag, so the
            // legacy screens' `.disabled(settings.isLocked)` agree with the cover. A legacy flag going false never
            // unlocks the root (it is put back): only the hold does.
            .onChange(of: legacyLocked, initial: true) { _, locked in
                let held = root.legacyLockChanged(to: locked)
                if held != locked { legacyLocked = held }
            }
            .onChange(of: root.lock.state.isLocked) { _, locked in
                if legacyLocked != locked { legacyLocked = locked }
            }
            // Nothing resumes unless newTrip is on (`resumeOnce` checks); once per session, and again when the flag
            // comes back on (a fresh session).
            .task(id: root.isOn) { await root.resumeOnce() }
            // Flag turned off: the trip that was built ends. A no-op while the flag is on.
            .onChange(of: root.isOn) { _, on in
                if !on { root.flagTurnedOff() }
            }
            .onDisappear { root.flagTurnedOff() }
    }

    @ViewBuilder
    private var installer: some View {
        #if canImport(UIKit)
        OverlayWindowInstaller(root: root, screen: tripScreen)
        #else
        Color.clear
        #endif
    }
}
