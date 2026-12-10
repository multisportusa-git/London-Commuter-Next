import Domain
import Foundation
import Testing

/// Q1 review fixes: tab selection mapping and the banner weather refresh/stale rules.
struct Q1TabSelectionAndWeatherTests {
    @Test func toHomeWhileGoingToWorkFlipsOnce() {
        #expect(TabSelection.plan(tab: .toHome, current: .toWork) == TabSelection(selected: .toHome, flip: true, openPlanner: false))
        #expect(TabSelection.plan(tab: .toHome, current: .toHome).flip == false)
        #expect(TabSelection.plan(tab: .toWork, current: .toHome).flip)
    }

    @Test func noHomeAndWorkNeverFlipsOrPlans() {
        #expect(TabSelection.plan(tab: .toHome, current: nil) == TabSelection(selected: .toHome, flip: false, openPlanner: false))
        #expect(TabSelection.plan(tab: .planner, current: nil) == TabSelection(selected: .planner, flip: false, openPlanner: false))
    }

    /// M0-P1-landing-2: the Planner tab (Q3) is the one-off planner itself, so selecting it (tab bar or the landing page's
    /// "Plan to X") stays on it and never redirects to the Commute tab's Choose journey.
    @Test func plannerStaysOnThePlannerForEveryDirection() {
        for current in [CommuteDirection.toHome, .toWork, nil] {
            #expect(TabSelection.plan(tab: .planner, current: current) == TabSelection(selected: .planner, flip: false, openPlanner: false))
        }
    }

    @Test func legacyTabsNormaliseAndOthersStay() {
        #expect(TabSelection.plan(tab: .commute, current: .toHome).selected == .toHome)
        #expect(TabSelection.plan(tab: .weather, current: nil).selected == .toWork)
        for t in [AppTab.nearby, .board, .settings] { #expect(TabSelection.plan(tab: t, current: .toHome) == TabSelection(selected: t, flip: false, openPlanner: false)) }
    }

    @Test func refreshThrottleRetryAndPlaceMove() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        #expect(BannerWeatherPolicy.shouldRefresh(lastAttempt: nil, lastAttemptFailed: false, placeChanged: false, now: t0))
        #expect(!BannerWeatherPolicy.shouldRefresh(lastAttempt: t0, lastAttemptFailed: false, placeChanged: false, now: t0 + 19 * 60))
        #expect(BannerWeatherPolicy.shouldRefresh(lastAttempt: t0, lastAttemptFailed: false, placeChanged: false, now: t0 + 20 * 60))
        #expect(BannerWeatherPolicy.shouldRefresh(lastAttempt: t0, lastAttemptFailed: true, placeChanged: false, now: t0 + 2 * 60))
        #expect(!BannerWeatherPolicy.shouldRefresh(lastAttempt: t0, lastAttemptFailed: true, placeChanged: false, now: t0 + 60))
        #expect(BannerWeatherPolicy.shouldRefresh(lastAttempt: t0, lastAttemptFailed: false, placeChanged: true, now: t0 + 1))
    }

    @Test func staleReadingIsHiddenAndFutureIsNotTrusted() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        #expect(!BannerWeatherPolicy.isShowable(readAt: nil, now: t0))
        #expect(BannerWeatherPolicy.isShowable(readAt: t0, now: t0 + 3600))
        #expect(!BannerWeatherPolicy.isShowable(readAt: t0, now: t0 + 3601))
        #expect(!BannerWeatherPolicy.isShowable(readAt: t0 + 10, now: t0))
    }

    @Test func placeKeyIgnoresWalkingButNotACrossLondonMove() {
        #expect(BannerWeatherPolicy.placeKey(latitude: 51.4890, longitude: 0.0320) == BannerWeatherPolicy.placeKey(latitude: 51.4910, longitude: 0.0300))
        #expect(BannerWeatherPolicy.placeKey(latitude: 51.4890, longitude: 0.0320) != BannerWeatherPolicy.placeKey(latitude: 51.5500, longitude: -0.1000))
    }
}
