import LookFeature
import Application
import Device
import Domain
import Foundation
import Presentation
import SwiftUI

extension TripRoot {
    /// The app's root (wiring PR): the session is `services.trip` (built on first use, only with `newTrip` on; nil and
    /// never built while off), the trip screen is PR-B's `TripScreen` in `look` (the overlay is a separate window, so
    /// the look, theme and template, is injected there, not inherited: the app passes `LiveLook.shared`, the same value
    /// its own window uses, through `wired(services:live:)`), and the flag is the one `services.trip` reads.
    ///
    /// Change 264 (K9 tooling), DEBUG only: `-qaTripPhase <phase>` (`launch`) puts the root on a fixture trip in that phase
    /// (`FixtureTripSession`, set against the launch clock, `-now` included) and opens its screen at launch. The real
    /// session is then never built, resumed or polled, so the rider's own trip and its snapshot are untouched. Labs
    /// `newTrip` still gates it; an invalid value is ignored (the app's own session, as without the option).
    public static func wired(services: AppServices, look: Look, launch: DebugLaunch) -> TripRootWiring {
        wired(services: services, lookSource: { look }, launch: launch)
    }

    /// The app's root drawn in the live look (Change 295): the trip screen reads `live.look` each time it is drawn, so a
    /// Settings › Look change redraws it at once, mid-trip too; the session, the pill and the lock are untouched by it.
    public static func wired(services: AppServices, live: LiveLook, launch: DebugLaunch) -> TripRootWiring {
        wired(services: services, lookSource: { live.look }, launch: launch)
    }


    private static func wired(services: AppServices, lookSource: @escaping @MainActor () -> Look, launch: DebugLaunch) -> TripRootWiring {
        let labs = services.labs
        let feeds = TripMapFeedCache()
        #if DEBUG
        let qa: (any TripSessionProviding)? = launch.qaTripPhase.map { phase in
            let now = launch.now ?? Date()
            let fixture = FixtureTripSession(TripFixture(qaPhase: phase), now: now)
            // Sprint harness: `-qaTripMap [<MapFixture>]` gives the fixture trip a map in the trip's phase (unknown name: none).
            if let name = launch.qaTripMap, let kind = name.isEmpty ? MapFixture.estimated : MapFixture(rawValue: name) {
                fixture.map = MapFixtures.make(kind, now: now, phase: phase.legPhase)
            }
            return fixture
        }
        #else
        let qa: (any TripSessionProviding)? = nil
        #endif
        let session: @MainActor () -> (any TripSessionProviding)?
        if let qa { session = { qa } } else { session = { services.trip } }
        let bareScreen = TripRoot.tripScreenFactory(look: lookSource, notices: services.notices,
                                                                   mapFeed: { feeds.feed(session()) },
                                                                   pausesWhenLocked: { qa == nil ? services.trip?.trackingPausesWhenLocked ?? false : false },
                                                                   notes: { qa == nil ? services.trip?.trackingNotes ?? [] : [] })
        // The overlay is its own window: the notice choices the app's root carries are handed to it here (Device builds them).
        let screen: TripScreenFactory = { n, send, close in AnyView(bareScreen(n, send, close).environment(\.noticeDisclosure, NoticeDisclosureStore.app)) }
        // The wall clock, as v4 (the bridge's ids and the pill's age; not `-now`).
        let root = TripRoot(session: session, isEnabled: { labs.isOn(.newTrip) }, opensAtLaunch: qa != nil, now: { Date() })
        // Change 236: with the trip screen in front, a trip's moment is a haptic, not a notification.
        services.isTripScreenShowing = { [weak root] in root?.showsTripScreen ?? false }
        return TripRootWiring(root: root, screen: screen, look: lookSource)
    }

    /// `theme` in the Commuter template (tests written before templates).
    public static func wired(services: AppServices, theme: Theme) -> TripRootWiring {
        wired(services: services, look: Look(theme: theme), launch: .current)
    }

    /// A root with no real session: DEBUG shows the fixture session (so the pill and bridge can be exercised);
}
