import Domain
import Foundation

// Change 187 (R26): the words for the Leave-by hero when the trip's planner failed.

extension LeaveBy {
    public struct CantPlanCopy: Equatable, Sendable {
        public let title: String
        public let detail: String
        public let spoken: String
    }

    /// "Can't plan this trip right now" / "The journey planner isn't answering. The planner last answered at 08:35. The
    /// board below is live." The last answer is named only when there was one (within the hour), and the board is called
    /// live only when `LeaveBy.boardIsLive` says its own data is live (never over stale data).
    public static func cantPlanCopy(lastPlanAt: Date?, boardIsLive: Bool, clock: (Date) -> String) -> CantPlanCopy {
        func sentences(_ v: CopyVariant) -> String {
            var parts = [CopyKey.leaveByCantPlanDetail.text(v)]
            if let lastPlanAt { parts.append(CopyKey.leaveByCantPlanLastPlan.text(v, ["time": clock(lastPlanAt)])) }
            if boardIsLive { parts.append(CopyKey.leaveByCantPlanBoardLive.text(v)) }
            return parts.joined(separator: " ")
        }
        return CantPlanCopy(title: CopyKey.leaveByCantPlanTitle.text(),
                            detail: sentences(.full),
                            spoken: CopyKey.leaveByCantPlanTitle.text(.spoken) + ". " + sentences(.spoken))
    }
}
