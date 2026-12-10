import Domain
import Foundation

// FLOW-3 (flow audit, 27 Oct 2026): "Track" on the Commute tab used to open the legacy un-themed `LineTimelineView`,
// while "I'm on this" then handed over to the new themed trip screen — two unrelated screens for one boarding. The
// preview is now the new themed pre-board screen in the chosen Look (`TripPreviewScreen`), built from this target.
// It never starts the trip (T1 / #536: previewing a departure row must never start the session); only "I'm on this"
// does, through the bridge, exactly as before. The legacy tracker stays only on the `newTrip`-off path
// (`CommuteTabStore.onTrackUnavailable`).

/// What the themed pre-board preview needs: the tapped row's boarding stop and departure, its line id, where the
/// rider gets off when the app knows it (Change 163), the planner route the row belongs to (Change 168: the whole
/// trip's legs) and the journey context that labels it the commute (Change 166). A board pick tied to no route
/// carries neither route nor context (R99/R103): a one-off, never labelled as the commute.
// Plain, `Sendable` data (every member is `Sendable`): the pure `TripPreview.plan`/`nowModel` read it off the main
// actor, so it must not be actor-isolated.
public struct TripPreviewTarget: Sendable {
    public let station: Station
    public let departure: Departure
    public let lineID: String?
    public let alight: StopRef?
    public let route: JourneyRoute?
    public let context: (any TripRouteContext)?

    public init(station: Station, departure: Departure, lineID: String? = nil, alight: StopRef? = nil,
                route: JourneyRoute? = nil, context: (any TripRouteContext)? = nil) {
        self.station = station
        self.departure = departure
        self.lineID = lineID
        self.alight = alight
        self.route = route
        self.context = context
    }
}

/// Builds the pre-board trip the preview draws. Pure: a `TripEngine` from the plan, never a session — no polls, no
/// GPS, no ride recording are started (T1 / #536). The plan is the one the bridge would start on "I'm on this"
/// (`TripBridge.plan`, every leg of the route, labelled by the context), shown in its first, not-yet-boarded leg.
/// `@MainActor` to match `TripBridge` (the plan builder is main-actor-isolated): the only callers are the main-actor
/// `TripPreviewScreen` and the main-actor tests, so this costs nothing and keeps the work where the UI runs it.
@MainActor
public enum TripPreview {
    public static func plan(_ t: TripPreviewTarget, now: Date, id: String) -> PlannedTrip {
        TripBridge.plan(station: t.station, departure: t.departure, lineID: t.lineID, origin: .legacyTrack,
                        now: now, id: id, alight: t.alight, route: t.route, context: t.context)
    }

    /// The pre-board `NowModel` to render (phase `.planned`: the leg, where it boards and where it goes, no rider dot).
    public static func nowModel(_ t: TripPreviewTarget, now: Date, id: String = "preview") -> NowModel {
        let engine = TripEngine(TripStartRequest(plan: plan(t, now: now, id: id), alreadyOnBoard: false), now: now)
        return engine.model(now: now)
    }
}
