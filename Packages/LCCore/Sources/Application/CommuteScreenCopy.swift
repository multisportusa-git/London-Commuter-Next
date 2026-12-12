import Domain
import Foundation

// Change 169: the words for the Commute model's screen (CommuteScreen holds meanings only, like JourneyContext).

extension CommuteScreen {
    /// The journey card's source label; nil while no route is shown.
    public func cardLabel(_ variant: CopyVariant = .full) -> String? { card?.label(variant) }

    /// "Going somewhere else today?" / "Going somewhere else tonight?" (R101).
    public func elsewherePrompt(_ variant: CopyVariant = .full) -> String {
        (elsewhereTonight ? CopyKey.commuteElsewhereTonight : .commuteElsewhereToday).text(variant)
    }
}

extension CommuteScreen.LeaveHero {
    /// "Leave Charlton Park Road".
    public func leaveWords(_ variant: CopyVariant = .full) -> String { JourneyContext.leaveText(leavePlace, variant) }

    /// "Arrive Wyndcliff Road 09:42"; nil when the plan can't time it.
    public func arriveWords(_ variant: CopyVariant = .full) -> String? {
        arrive.map { JourneyContext.arriveText($0.place, time: $0.time, approximate: $0.approximate, variant) }
    }
}

// MARK: - Line cautions (R39, Change 196)

public extension LegCaution {
    /// The caution's words: TfL's status and its own reason, or that the status couldn't be checked.
    func text(_ variant: CopyVariant = .full) -> String {
        switch self {
        case .line(let name, let status, let reason?):
            CopyKey.commuteLineCaution.text(variant, ["line": name, "status": status, "reason": reason])
        case .line(let name, let status, nil):
            CopyKey.commuteLineCautionNoReason.text(variant, ["line": name, "status": status])
        case .couldNotCheck:
            CopyKey.commuteLineStatusUnchecked.text(variant)
        }
    }
}
