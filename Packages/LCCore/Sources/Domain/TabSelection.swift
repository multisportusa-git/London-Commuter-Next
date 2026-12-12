import Foundation

/// The app's tabs. Q1: the bar reads Near Me, Board, Planner, To Work, To Home, Settings. `commute` and `weather` are only
/// values QA launch arguments and older call sites set; they are never left selected (see `TabSelection.plan`).
public enum AppTab: String, Hashable, Sendable {
    case commute, nearby, board, weather, settings, planner, toWork, toHome
}

/// What a change of the selected tab does (Q1): which tab ends up selected, whether the Commute direction flips, and whether the
/// Choose journey page opens. Pure, so every case is tested without the app.
public struct TabSelection: Equatable, Sendable {
    public let selected: AppTab
    public let flip: Bool
    public let openPlanner: Bool

    public init(selected: AppTab, flip: Bool, openPlanner: Bool) {
        self.selected = selected
        self.flip = flip
        self.openPlanner = openPlanner
    }

    /// `current`: the Commute screen's direction now (nil with no Home/Work saved, so nothing is flipped or planned).
    public static func plan(tab: AppTab, current: CommuteDirection?) -> TabSelection {
        let currentTab: AppTab = (current ?? .toWork) == .toWork ? .toWork : .toHome
        switch tab {
        case .planner:
            // Q3: the Planner tab is the one-off planner (PlannerView); stay on it. Redirecting to the Commute tab's
            // Choose journey showed the commute instead of the chosen place (M0-P1-landing-2).
            return TabSelection(selected: .planner, flip: false, openPlanner: false)
        case .commute, .weather:
            return TabSelection(selected: currentTab, flip: false, openPlanner: false)
        case .toWork, .toHome:
            let want: CommuteDirection = tab == .toWork ? .toWork : .toHome
            return TabSelection(selected: tab, flip: current != nil && current != want, openPlanner: false)
        case .nearby, .board, .settings:
            return TabSelection(selected: tab, flip: false, openPlanner: false)
        }
    }
}
