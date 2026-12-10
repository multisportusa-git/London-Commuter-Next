import Domain
import Foundation

// Cycle 1, PR-C: the On board pill as the overlay draws it (CLAUDE.md "On board pill"). Everything comes from
// `NowModel.pill` and the copy catalogue; the overlay writes no words of its own.

public struct OnBoardPillPresentation: Equatable, Sendable {
    /// "End this trip?" with its two answers.
    public struct Confirm: Equatable, Sendable {
        public let prompt: String
        public let spokenPrompt: String
        public let endLabel: String
        public let keepLabel: String
    }

    public let title: String
    public let spokenTitle: String
    /// The title as the sentence it is, so the view draws the sign regular and the worked-out bound in italics with its needle (R265).
    public let titleLine: TripLine
    /// "Opens your trip" (VoiceOver hint on the pill).
    public let hint: String
    /// "Close trip" (VoiceOver label on the close button).
    public let closeLabel: String
    /// Set as the leg ends: what the pill becomes ("Next: Jubilee from North Greenwich").
    public let handoverTitle: String?
    public let spokenHandover: String?
    /// R77: why the data isn't live, in the trip screen footer's own words and age ("Offline · last updated 08:05");
    /// nil while the trip is live (or still loading).
    public let stateLine: String?
    public let spokenState: String?
    public let confirm: Confirm?
    public let legIndex: Int
    public let legCount: Int

    /// Whether a pill is drawn for this moment at all: cheap (no words made), so layout can ask on every pass.
    public static func isShown(_ now: NowModel?) -> Bool {
        guard let now, now.pill != nil, now.phase.showsPill, !now.phase.isFinished else { return false }
        return true
    }

    /// The pill for this moment, or nil: no trip, the trip is over, or the phase doesn't show one (never while
    /// boarding; the last leg ending closes the pill, there is nothing to hand over to). `date` is the Chassis clock's
    /// instant (the footer's own), which the state line's age is counted against.
    public static func make(_ now: NowModel?, at date: Date) -> OnBoardPillPresentation? {
        guard isShown(now), let now, let pill = now.pill else { return nil }
        let confirm = pill.isConfirmingClose ? Confirm(
            prompt: CopyKey.tripPillCloseConfirm.text(.full), spokenPrompt: CopyKey.tripPillCloseConfirm.text(.spoken),
            endLabel: CopyKey.tripActionEnd.text(.full), keepLabel: CopyKey.tripActionKeep.text(.full)) : nil
        // R77: not live and not just loading: say so, in the trip screen footer's own words and age (one freshness
        // model, the TripScreenModel's), never a bare "On board" that reads as live.
        let state = now.freshness.kind == .live || now.freshness.kind == .loading
            ? nil : TripScreenModel.make(now).stateLine(now: date)
        return OnBoardPillPresentation(
            title: pill.title.text(.full), spokenTitle: pill.title.text(.spoken), titleLine: pill.title,
            hint: CopyKey.tripPillHint.text(.full), closeLabel: CopyKey.tripPillCloseLabel.text(.full),
            handoverTitle: pill.handsOverTo?.text(.full), spokenHandover: pill.handsOverTo?.text(.spoken),
            stateLine: state?.text(.full), spokenState: state?.text(.spoken),
            confirm: confirm, legIndex: pill.legIndex, legCount: pill.legCount)
    }

    /// What VoiceOver reads for the pill: the title, then the state, then the handover.
    public var accessibilityLabel: String {
        [spokenTitle, spokenState, spokenHandover].compactMap { $0 }.joined(separator: ". ")
    }
}
