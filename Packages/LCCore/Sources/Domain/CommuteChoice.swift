import Foundation

/// Q5: To Work / To Home chosen from the button bar. Choosing ends any detour; the trip flips only when it is the other way.
public enum CommuteChoice {
    public static func flipNeeded(current: CommuteDirection?, want: CommuteDirection) -> Bool {
        guard let current else { return false }
        return current != want
    }

    /// M0 audit PREF-3: the Board tab follows the Commute, so `route.commutePeriod` is the direction's period.
    public static func boardPeriodName(for direction: CommuteDirection) -> String { direction == .toWork ? "morning" : "evening" }
}
