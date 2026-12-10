import Domain
import Foundation

// Change 166: the words for a JourneyContext. Core says what each consumer shows (which places, which route source,
// which action); these say it, from the copy catalogue, so the legacy Commute tab and every theme use the same words.

extension JourneyContext.Header {
    /// The chip: "TO WORK", "HOME", "ONE-OFF TRIP".
    public func chip(_ variant: CopyVariant = .full) -> String {
        switch kind {
        case .toWork: CopyKey.journeyChipToWork.text(variant)
        case .home: CopyKey.journeyChipHome.text(variant)
        case .oneOff: CopyKey.journeyChipOneOff.text(variant)
        }
    }

    /// The reason line: the commute's resolved reason ("You're near work"), else the one-off's own.
    public func reason(_ variant: CopyVariant = .full) -> String {
        switch purpose {
        case .commute: commuteReason
        case .thisTripOnly: CopyKey.journeyReasonThisTripOnly.text(variant)
        case .detour, .unknown: CopyKey.journeyReasonDetour.text(variant)
        }
    }

    /// The end/flip button's label (VoiceOver uses `.spoken`).
    public func endLabel(_ variant: CopyVariant = .spoken) -> String {
        switch endAction {
        case .flip(let to): (to == .toHome ? CopyKey.journeyEndFlipToHome : .journeyEndFlipToWork).text(variant)
        case .endDetour: CopyKey.journeyEndDetour.text(variant)
        case .endThisTripOnly(let backToDetour):
            (backToDetour ? CopyKey.journeyEndThisTripOnlyToDetour : .journeyEndThisTripOnly).text(variant)
        }
    }
}

extension JourneyContext.Card {
    /// "Your morning route", "Picked for this trip", "TfL's fastest", "TfL's fastest · your pick can't be planned now".
    public func label(_ variant: CopyVariant = .full) -> String {
        switch self {
        case .tflFastestInstead: CopyKey.journeySourceTflFastestInstead.text(variant)
        case .planning: CopyKey.journeySourcePlanning.text(variant)
        case .following(let source):
            switch source {
            case .savedMorning: CopyKey.journeySourceSavedMorning.text(variant)
            case .savedEvening: CopyKey.journeySourceSavedEvening.text(variant)
            case .morningReversed: CopyKey.journeySourceMorningReversed.text(variant)
            case .pickedForTrip, .builtForTrip: CopyKey.journeySourcePickedForTrip.text(variant)
            // Unsure: never claimed as the rider's route.
            case .tflFastest, .unknown: CopyKey.journeySourceTflFastest.text(variant)
            }
        }
    }
}

extension JourneyContext {
    /// The journey card's source label.
    public func cardLabel(_ variant: CopyVariant = .full) -> String { card.label(variant) }

    /// "Leave Charlton Park Road".
    public func heroLeave(boarding: Station?, board: Station?, _ variant: CopyVariant = .full) -> String {
        Self.leaveText(heroLeavePlace(boarding: boarding, board: board), variant)
    }

    /// "Arrive Wyndcliff Road 09:42" (or "about 09:42" when the arrival is approximate).
    public func heroArrive(time: Date, approximate: Bool, _ variant: CopyVariant = .full) -> String {
        Self.arriveText(heroArrivePlace, time: time, approximate: approximate, variant)
    }

    /// The hero's leave words for a place (shared with the Commute model's hero, Change 169).
    public static func leaveText(_ place: Station, _ variant: CopyVariant = .full) -> String {
        CopyKey.journeyHeroLeave.text(variant, ["place": lcDisplayName(place.name)])
    }

    /// The hero's arrival words for a place and time.
    public static func arriveText(_ place: Station, time: Date, approximate: Bool, _ variant: CopyVariant = .full) -> String {
        (approximate ? CopyKey.journeyHeroArriveAbout : .journeyHeroArrive)
            .text(variant, ["place": lcDisplayName(place.name), "time": DepartureFormatting.clockTime(from: time)])
    }

    /// "Charlton Park Road to Wyndcliff Road".
    public func trackerTitle(_ variant: CopyVariant = .full) -> String {
        CopyKey.journeyTrackerTitle.text(variant, ["origin": lcDisplayName(trackerPlaces.origin.name),
                                                   "destination": lcDisplayName(trackerPlaces.destination.name)])
    }
}

extension JourneyLeg {
    /// The visible walk row label: "Walk X min to Place" when duration is known, "Walk to Place" when not,
    /// or "Walk X min"/"Walk" when no destination is available.
    public func walkLegLabel() -> String {
        let mins = durationMinutes.map(String.init) ?? ""
        if let dest = walkDestination {
            if mins.isEmpty { return "Walk to \(dest)" }
            return CopyKey.journeyWalkLeg.text(.full, ["minutes": mins, "place": dest])
        }
        return durationMinutes.map { "Walk \($0) min" } ?? "Walk"
    }

    /// The VoiceOver walk row label: spells "minutes" in full; no stray "min" when duration is absent.
    public func walkLegSpokenLabel() -> String {
        let mins = durationMinutes.map(String.init) ?? ""
        if let dest = walkDestination {
            if mins.isEmpty { return "Walk to \(dest)" }
            return CopyKey.journeyWalkLeg.text(.spoken, ["minutes": mins, "place": dest])
        }
        return durationMinutes.map { "Walk \($0) minutes" } ?? "Walk"
    }
}
