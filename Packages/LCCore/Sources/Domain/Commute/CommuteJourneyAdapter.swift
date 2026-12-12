import Foundation

// Change 169: the ONE place the Commute model touches Change 166's JourneyContext (lane 1, still moving until its PR
// lands). The model works out the base trip (direction and why, or a detour) and the saved route for that direction;
// this file turns them into JourneyContext's `Base` and `ChosenRoute` (with each route's own key, so an edited route is
// a new plan), calls `make`, and applies the planner's answer with `applying(_:)` (only an answer for this trip and
// route). If JourneyContext's names change, only this file changes.

enum CommuteJourneyAdapter {
    /// The trip before any pin, as the model resolved it.
    enum Trip: Sendable, Equatable {
        case commute(CommuteDirection, reason: String, home: Station, work: Station)
        case detour(origin: Station, destination: Station)
    }

    /// The saved route for the commute's direction and where it came from.
    struct Saved: Sendable, Equatable {
        var source: JourneyContext.RouteSource
        var route: CommuteSavedRoute
    }

    static func context(trip: Trip?, pin: ThisTripOverride.Pin?, pinnedRoute: CommuteSavedRoute?, saved: Saved?,
                        now: Date) -> JourneyContext? {
        let base: JourneyContext.Base? = trip.map {
            switch $0 {
            case .commute(let d, let reason, let home, let work): .commute(d, reason: reason, home: home, work: work)
            case .detour(let o, let d): .detour(origin: o, destination: d)
            }
        }
        let chosen = saved.map {
            JourneyContext.ChosenRoute(source: $0.source, origin: $0.route.origin, destination: $0.route.destination,
                                       isComplete: $0.route.isComplete, key: $0.route.key)
        }
        return JourneyContext.make(base: base, pin: pin, saved: chosen, now: now, pinRouteKey: pinnedRoute?.pinKey)
    }

    /// The context with the planner's answer applied, only when the answer is for this context's plan (`answerKey`
    /// is the key the answer carries): `planned` false when TfL's fastest replaced the chosen route.
    static func applying(_ context: JourneyContext, answerKey: String, planned: Bool) -> JourneyContext {
        context.applying(JourneyContext.PlanAnswer(planKey: answerKey, planned: planned))
    }
}
