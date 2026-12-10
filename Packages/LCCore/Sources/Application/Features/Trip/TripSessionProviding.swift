import Domain
import Foundation
import Observation

// Cycle 1 trip contract: the application layer's trip session, as every surface sees it. PR-A3 implements
// `TripSessionProviding` (TripSession v1: legs by stop id, the leg state machine, run identity, honest time, the
// Murphy cases, TripSnapshot resume). PR-B renders `current` through `TripScreenModel.make`; PR-C shows the pill and
// the lock cover and starts sessions from the legacy "Track / I'm on this" actions (Labs `newTrip`). Until A3 lands,
// B and C build against `FixtureTripSession`.

/// The one trip session (plan principle 1: an active trip is app state, not a screen; a board refresh can't close it).
@MainActor
public protocol TripSessionProviding: AnyObject, Observable {
    /// The one output; nil when there is no trip. Rebuilt on every poll, fix and rider action.
    var current: NowModel? { get }
    /// Starts a trip. A running trip is replaced: the caller (PR-C) asks the rider first.
    func start(_ request: TripStartRequest)
    /// The only place a trip intent acts (ADR-006).
    func send(_ intent: TripIntent)
    /// Change 168: the planner's new route for the rest of the trip. False when nothing changed (no trip, finished, or a
    /// route with no ride). Sessions that cannot replan keep the default (false).
    @discardableResult
    func replan(with route: JourneyRoute) -> Bool
    /// At launch: resume from a valid `TripSnapshot`, discard a corrupt or expired one (ghost expiry). Never
    /// touches saved Home/Work.
    func resumeIfNeeded() async
    /// Ends the trip on every surface (no model, no snapshot, no polling, no location). The composition root calls it
    /// on the session it built when Labs `newTrip` is switched off (wiring PR).
    func end()
    /// R275 (Change 199): where the running trip was started (a resumed one included); nil when unknown.
    var tripOrigin: TripOrigin? { get }
    /// ADR-033: the trip's map for the same moment as `current` (published in the same step, so list and map agree). nil
    /// when no screen is placing a map (`beginPlacingMap`), when there is no trip, or when the leg's line has not loaded
    /// yet. Worked out only while a screen places a map: today's battery use is unchanged.
    var currentMap: TripMapModel? { get }
    /// A screen that draws the map says so while it is on screen (calls nest; each needs its `endPlacingMap`). The map is
    /// then worked out at once and with every publish.
    func beginPlacingMap()
    func endPlacingMap()
    /// ADR-033 PR 2 (R324): the map worked out again as of `now` while a screen places one. The map host calls it on every
    /// Chassis tick, so the rider's dot and the GPS evidence step every second, not only when a poll lands. The rider is
    /// judged at `now`, not at the time of the last poll.
    func refreshMap(at now: Date)
    /// ADR-033 PR 2 (R321): the app came back to the front. A fix taken before now is no evidence once it is not fresh.
    func noteForeground()
    /// Defect V (JB 26 Oct): the rider's answer to "the bus shows past your stop".
    func choosePassedStop(_ choice: ComingVehicleChoice)
}

extension TripSessionProviding {
    @discardableResult
    public func replan(with route: JourneyRoute) -> Bool { false }
    /// R275 (Change 199): where the running trip was started (a resumed one included); nil when unknown.
    public var tripOrigin: TripOrigin? { nil }
    /// ADR-033: sessions that have no map (the fixtures, test fakes) keep the defaults.
    public var currentMap: TripMapModel? { nil }
    public func beginPlacingMap() {}
    public func endPlacingMap() {}
    public func refreshMap(at now: Date) {}
    public func noteForeground() {}
    public func choosePassedStop(_ choice: ComingVehicleChoice) {}
    /// ADR-033 PR 2 (R325): says a screen is placing the map until the token is released or dropped. The release is
    /// idempotent, so one stray release cannot switch off another screen's map.
    public func placeMap() -> MapPlacingToken {
        beginPlacingMap()
        return MapPlacingToken { [weak self] in self?.endPlacingMap() }
    }
    /// A trip is running (not arrived, ended or closed).
    public var isActive: Bool { current.map { !$0.phase.isFinished } ?? false }
    /// The On board pill, while it shows.
    public var pill: TripPill? { current?.pill }

    public func confirmBoarded() { send(.confirmBoarded) }
    public func madeIt() { send(.madeIt) }
    public func undo() { send(.undo) }
    /// The rider confirmed closing the trip (pill close → confirm).
    public func userClosed() { send(.confirmClose) }
}

/// The app-wide lock (CLAUDE.md "Lock"; plan principle 4). PR-C owns the implementation and the full-screen cover at
/// the root: while locked only scrolling and press-and-hold-to-unlock respond, everywhere, including the tab bar,
/// back and the pill.
@MainActor
public protocol AppLockProviding: AnyObject, Observable {
    var state: AppLockState { get }
    func lock()
    /// Called by the cover after the hold (`AppLockState.holdToUnlock`) or the VoiceOver unlock action only.
    func unlock()
}
