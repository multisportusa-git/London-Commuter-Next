import Domain
import Foundation
import Observation

// Cycle 1, PR-C: the composition root's trip state. One object owns what sits above the whole app while Labs
// `newTrip` is on: the lock (cover), the On board pill, the trip screen's host, the "End this trip?" question before
// a running trip is replaced, and the one intent router every overlay control sends through (the lock gate).
//
// The session is a LAZY PARAMETER (`() -> TripSessionProviding?`). The app passes `wired(services:look:)` (wiring
// PR, Change 120): the real `TripSession` from `AppServices.trip` and PR-B's `TripScreen` in the app's look. The
// closure runs the first time the session is needed WITH Labs `newTrip` on, never before: with it off no session is
// ever built, touched or resumed, no trip intent is routed, there is no pill, the bridge answers `.unavailable` and the
// legacy trackers run exactly as today. THE LOCK IS NOT BEHIND THE FLAG (R136, Change 165): every rider gets the one
// lock (the cover, the badge, the window shields and `\.appLock`), whatever `newTrip` says.

/// Builds the trip screen (`wired` plugs in PR-B's `TripScreen`). `send` is the one router, `close` hides the screen
/// (back). With no factory the placeholder host draws the instruction in words from the copy catalogue.

@MainActor
@Observable
public final class TripRoot {
    public let lock: AppLock
    public let bridge: TripBridge
    /// Where "now" comes from (Device's clock, wired by Composition): the bridge's and the pill's.
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let flagIsOn: @MainActor () -> Bool
    @ObservationIgnored private let makeSession: @MainActor () -> (any TripSessionProviding)?
    @ObservationIgnored private var builtSession: (any TripSessionProviding)?
    @ObservationIgnored private var sessionBuilt = false
    @ObservationIgnored private var resumed = false
    /// Change 264: DEBUG `-qaTripPhase`: the trip screen opens at launch on the fixture trip.
    @ObservationIgnored private let opensAtLaunch: Bool
    /// The running trip was started from a new-Board row (`.newBoard`) and the rider has not boarded: leaving its screen
    /// with Back ends it (R89). Cleared the first time the screen is left, and by any other start.
    @ObservationIgnored private var endsWhenLeftBeforeBoarding = false

    /// The trip screen is showing (pill tap, or a legacy action just started a trip).
    public private(set) var isTripOpen = false
    /// A running trip would be replaced: the rider is being asked first (copy: "End this trip?").
    public private(set) var pendingStart: TripStartRequest?
    /// L2 (25 Oct): the last start had nothing to track; the rider is told "Couldn't start this trip" until they dismiss it.
    public private(set) var startFailed = false

    public init(session: @escaping @MainActor () -> (any TripSessionProviding)?, lock: AppLock = AppLock(),
                bridge: TripBridge? = nil, isEnabled: @escaping @MainActor () -> Bool,
                opensAtLaunch: Bool = false, now: @escaping @Sendable () -> Date) {
        self.makeSession = session
        self.opensAtLaunch = opensAtLaunch
        self.lock = lock
        self.now = now
        let bridge = bridge ?? TripBridge(now: now)
        self.bridge = bridge
        self.flagIsOn = isEnabled
        bridge.root = self
    }

    /// Release has no session at all, so with `newTrip` on the bridge stays off and the legacy tracker runs.
    public static func unwired(isEnabled: @escaping @MainActor () -> Bool, now: @escaping @Sendable () -> Date) -> TripRoot {
        #if DEBUG
        TripRoot(session: { FixtureTripSession() }, isEnabled: isEnabled, now: now)
        #else
        TripRoot(session: { nil }, isEnabled: isEnabled, now: now)
        #endif
    }

    // MARK: State

    /// The trip session; built on first use and only while `newTrip` is on (nil, and never built, while off).
    public var session: (any TripSessionProviding)? {
        guard isOn else { return nil }
        if !sessionBuilt {
            builtSession = makeSession()
            sessionBuilt = true
        }
        return builtSession
    }

    /// Labs `newTrip`. Reads the observable flag, so a view redraws when Settings flips it.
    public var isOn: Bool { flagIsOn() }

    /// On and a session is wired: the legacy actions may hand over to the new trip.
    public var isBridgeAvailable: Bool { isOn && session != nil }

    /// The lock as screens see it (`\.appLock`), whatever Labs `newTrip` says (R136).
    public var environmentLock: AppLockState { lock.state }

    /// The locked cover (tint and the press-and-hold badge) and the window shields are up: whenever locked, flag or no
    /// flag (R136; before, only with `newTrip` on, so riders with it off had only the leaky legacy lock).
    public var showsLockCover: Bool { lock.state.isLocked }

    /// A lock button was tapped (legacy `LockButton`, the App board header, the Chassis control): it only ever locks.
    /// A tap never unlocks: only the badge's one-second hold or its VoiceOver action does (R136).
    public func lockButtonTapped() {
        if !lock.state.isLocked { lock.lock() }
    }

    /// The pill to draw now; nil when off, no trip, not on board, or the trip screen is already showing.
    public func pillPresentation(at date: Date) -> OnBoardPillPresentation? {
        guard isPillShowing else { return nil }
        return OnBoardPillPresentation.make(session?.current, at: date)
    }

    /// The pill at the root's clock, for callers without a Chassis clock (tests, state checks). Views use
    /// `pillPresentation(at:)` with the Chassis tick's date so the pill's age counts with the footer's.
    public var pillPresentation: OnBoardPillPresentation? { pillPresentation(at: now()) }

    /// Whether the pill is drawn (cheap: no words made; layout asks this on every pass).
    public var isPillShowing: Bool {
        isOn && !showsTripScreen && OnBoardPillPresentation.isShown(session?.current)
    }

    /// K82A: the rider is on the vehicle (the pill's own condition, with or without the trip screen open). The legacy Commute hero
    /// reads this so it never judges the walk to the boarding stop ("Too tight") for a bus the rider is already riding.
    public var isRiding: Bool { isOn && OnBoardPillPresentation.isShown(session?.current) }

    /// The trip screen is drawn: it was opened and there is a trip to show. It closes itself when the trip goes (the
    /// rider closed it, it ended and was cleared, or the flag went off: `current` is nil) or was closed by the rider
    /// (`.abandoned`); an arrived or ended trip stays until Back, so the rider sees how it finished.
    public var showsTripScreen: Bool {
        guard isOn, isTripOpen, let now = session?.current else { return false }
        return now.phase != .abandoned
    }

    // MARK: Room for the pill (R37)

    /// The pill's frame in the overlay window, as last reported by the overlay (nil: not measured / not drawn).
    public private(set) var pillFrame: CGRect?

    /// The overlay reports the pill's frame (nil when the pill is gone).
    public func pillMeasured(_ frame: CGRect?) {
        if pillFrame != frame { pillFrame = frame }
    }

    /// The extra top safe-area inset the app windows carry while the pill shows (R37): the pill's height plus
    /// spacing, so navigation bars sit below it. Exactly zero with no pill, no trip, or Labs `newTrip` off. The lock
    /// does not change it: a locked pill is inert but still there.
    public func reservedTopInset(safeAreaTop: CGFloat) -> CGFloat {
        PillInsetPolicy.quantized(reservedTopInsetRaw(safeAreaTop: safeAreaTop))
    }

    /// The same, before rounding up to whole points (the controller smooths this, then rounds).
    public func reservedTopInsetRaw(safeAreaTop: CGFloat) -> CGFloat {
        PillInsetPolicy.rawTopInset(pillShowing: isPillShowing, pillFrame: pillFrame, safeAreaTop: safeAreaTop)
    }

    // MARK: The legacy trackers (no double tracking)

    /// The one gate for the legacy trackers (`LineTimelineView`, `JourneyView`): while a trip session is active they
    /// start no GPS, no ride recording and no polls of their own (the trip session does it), and show the
    /// "Trip in progress · Open" row instead. Off (or no trip running): false, and the legacy trackers run as today.
    public var suppressesLegacyTracking: Bool {
        guard isOn, let session else { return false }
        return session.isActive
    }

    /// RR: the running trip's id, nil when none. The app's ride recorder follows it (`suppressesLegacyTracking`'s own
    /// condition), so a trip's ride is recorded while the legacy trackers stay out of the way.
    public var activeTripID: String? { suppressesLegacyTracking ? session?.current?.tripID : nil }

    /// The legacy screens' "Trip in progress · Open" row: a trip is running and neither its pill nor its screen is
    /// showing (before boarding there is no pill: CLAUDE.md "On board pill").
    public var showsInProgressRow: Bool {
        suppressesLegacyTracking && !showsTripScreen && !isPillShowing
    }

    // MARK: The router (one; the lock gate)

    /// Every overlay control sends here. While locked nothing is delivered (only scrolling and the hold respond, and
    /// neither is an intent). Returns whether the intent was acted on.
    @discardableResult
    public func send(_ intent: Intent) -> Bool {
        guard lock.state.allows(nil) else { return false }
        // The lock is every rider's (R136); everything else here is Labs `newTrip` only.
        if intent == .toggleLock {
            lockButtonTapped()
            return true
        }
        guard isOn else { return false }
        switch intent {
        case .trip(let trip):
            if trip == .openTrip { isTripOpen = true }
            session?.send(trip)
            // The trip went (closed, cleared): the screen is closed, not left "open" for a later trip to pop up in.
            if !showsTripScreen { isTripOpen = false }
            return true
        case .dismiss:
            guard showsTripScreen else { return false }
            leaveTripScreen()
            return true
        default:
            // The board's own intents belong to BoardStore.
            return false
        }
    }

    /// Change 168: the planner's new route for the rest of the trip (a replan mid-trip). A rider action like the others:
    /// the lock gate holds it (nothing is delivered while locked). Returns whether the trip changed.
    @discardableResult
    public func replan(with route: JourneyRoute) -> Bool {
        guard isOn, lock.state.allows(nil) else { return false }
        return session?.replan(with: route) ?? false
    }

    /// Hides the trip screen (back).
    public func closeTripScreen() {
        guard isOn, lock.state.allows(nil) else { return }
        leaveTripScreen()
    }

    /// The rider left the trip without Back: switched tab, or the trip screen went away (its host disappeared). The same
    /// rule as Back (R89): a trip started from a new-Board row and not yet boarded ends. Not while locked (nothing the
    /// rider does then is a leaving); a no-op when nothing applies, so calling it after Back is harmless.
    public func riderLeftTrip() {
        guard isOn, lock.state.allows(nil) else { return }
        endBoardStartedTripIfNotBoarded()
        if session?.current == nil { isTripOpen = false } // the trip went: no screen left "open" for a later trip to pop up in
    }

    /// Back. A trip started from a new-Board row that the rider has not boarded yet stops following the vehicle (no
    /// session, no pill); a trip on board, or one from any other origin, stays exactly as today.
    private func leaveTripScreen() {
        isTripOpen = false
        endBoardStartedTripIfNotBoarded()
    }

    /// The rule holds for the board-started trip's whole life: leaving while on board keeps it (the pill takes over), and
    /// after an Undo back to before boarding the next leaving still ends it (re-review of #221). The flag is cleared only
    /// when this trip ends here or is gone; a new start sets it afresh (`start`, `confirmReplacement`).
    private func endBoardStartedTripIfNotBoarded() {
        guard endsWhenLeftBeforeBoarding else { return }
        guard let session, let phase = session.current?.phase else {
            endsWhenLeftBeforeBoarding = false // the trip went: nothing left to end
            return
        }
        switch phase {
        case .planned, .walking, .atStop, .boarding:
            endsWhenLeftBeforeBoarding = false
            session.end()
        default:
            break // on board (said "I'm on", or the app saw it), or later: the pill and the trip carry on
        }
    }

    // MARK: Launch and the flag (the hook calls these)

    /// At launch (the hook's `.task`, only while `newTrip` is on): resume the trip from its snapshot, once per session.
    public func resumeOnce() async {
        guard isOn, !resumed, let session else { return }
        resumed = true
        await session.resumeIfNeeded()
        // Change 264: DEBUG `-qaTripPhase`: the fixture trip's screen is open from launch.
        if opensAtLaunch, session.current != nil { isTripOpen = true }
        // R275 (Change 199): the board-started rule outlives a relaunch. The flag was memory only, so a resumed pre-board
        // trip from a new-Board row lingered (polling, precise location) up to its ghost expiry after the rider left it.
        // Review 1 (L) B1: and it is never left running unseen (no screen, no pill before boarding): its screen opens again,
        // so the rider sees it and leaving it ends it. Decided under JB's B→C authorisation: always reopen, rather than end
        // one whose departure has passed; the engine's own rules (didn't show, next, "Did you get on?") say what became of it.
        if session.tripOrigin == .newBoard, let phase = session.current?.phase,
           [.planned, .walking, .atStop, .boarding].contains(phase) {
            endsWhenLeftBeforeBoarding = true
            isTripOpen = true
        }
    }

    /// Labs `newTrip` switched off (the hook sees the flag change, or leaves the view tree; a no-op while the flag is
    /// still on): the session that was BUILT ends (`session` is already nil once the flag reads off), and is dropped so
    /// a fresh one is built if the flag comes back; the screen and the replacement question go. The lock STAYS (R136):
    /// its cover and badge are drawn whatever the flag, so only the hold unlocks.
    public func flagTurnedOff() {
        // Only when the flag really is off: the hook also disappears under a full-screen cover, and that must never end
        // a live trip (its snapshot would go) or drop the lock without the hold.
        guard !isOn else { return }
        builtSession?.end()
        builtSession = nil
        sessionBuilt = false
        resumed = false
        isTripOpen = false
        pendingStart = nil
        startFailed = false
        endsWhenLeftBeforeBoarding = false
    }

    // MARK: Starting a trip (the bridge's one door)

    /// Starts the trip, or asks first when one is running (`TripSessionProviding.start` replaces a running trip: the
    /// caller asks the rider).
    func start(_ request: TripStartRequest) -> TripBridgeOutcome {
        guard isBridgeAvailable, let session else { return .unavailable }
        // Locked: nothing happens (only scrolling and the hold respond).
        guard lock.state.allows(nil) else { return .ignoredWhileLocked }
        // L2: a plan with no legs starts nothing; say so rather than open an empty screen (or nothing at all).
        guard !request.plan.legs.isEmpty else {
            startFailed = true
            return .couldNotStart
        }
        startFailed = false
        if session.isActive {
            pendingStart = request
            return .awaitingReplacementConfirm
        }
        guard begin(request, on: session) else { return .couldNotStart }
        return .started
    }

    /// Starts `request` and opens its screen. L2 follow-up: a start that leaves nothing to show (no `current`, or already
    /// `.abandoned`) opens nothing and says "Couldn't start this trip"; a tap is never silent. False then.
    private func begin(_ request: TripStartRequest, on session: any TripSessionProviding) -> Bool {
        session.start(request)
        guard let now = session.current, now.phase != .abandoned else {
            isTripOpen = false
            endsWhenLeftBeforeBoarding = false
            startFailed = true
            return false
        }
        endsWhenLeftBeforeBoarding = request.plan.origin == .newBoard && !request.alreadyOnBoard
        isTripOpen = true
        return true
    }

    /// "End trip" on the replacement question.
    public func confirmReplacement() {
        guard isOn, lock.state.allows(nil), let request = pendingStart, let session else { return }
        pendingStart = nil
        startFailed = false
        _ = begin(request, on: session)
    }

    /// "OK" on the couldn't-start message.
    public func dismissStartFailed() {
        startFailed = false
    }

    /// "Keep tracking" on the replacement question: the running trip carries on.
    public func keepCurrentTrip() {
        pendingStart = nil
    }

    // MARK: The legacy lock buttons (one lock, every rider)

    /// The overlay window that draws the press-and-hold badge and puts up the shields is in the scene (the overlay
    /// controller sets this in `install` / `remove`). Not observed by views: only the fail-safe below reads it.
    @ObservationIgnored public var isCoverInstalled = false

    /// `AppSettings.isLocked` changed to `locked` (any rider, R136). Returns the value the legacy flag must now hold:
    /// a legacy lock press locks the root; a legacy flag going false (a legacy lock-button tap while locked) never
    /// unlocks the root while the cover is up (only the hold does), so it is put back to locked.
    /// FAIL-SAFE: with no cover installed (no scene found, the window taken down) there is no badge to hold, so that
    /// tap unlocks rather than leaving the rider locked until they kill the app. With the cover up the shield stops
    /// the tap from arriving anyway.
    public func legacyLockChanged(to locked: Bool) -> Bool {
        if locked {
            if !lock.state.isLocked { lock.lock() }
            return true
        }
        if lock.state.isLocked && !isCoverInstalled { lock.unlock() }
        return lock.state.isLocked
    }
}
