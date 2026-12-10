import Foundation

// Change 158 (R99-R101, R103; legacy Commute tab safety patch; JB's phone, 15 Oct 09:21-09:24, build 30 63a610f+).
// Commute -> Route legs -> "This trip only": Charlton Park Road -> Wyndcliff Road, Bus, line 380, "Use for this trip".
// The tab followed that route but kept naming the commute (header "HOME · You're near work · Nadine Street -> Charlton",
// hero "Arrive Charlton 09:42", the row's journey screen), quietly rode the 53 instead of the 380, labelled a planner
// fallback "Picked for this trip", and asked "Going somewhere else tonight?" at 09:21. The rules below decide what the
// legacy Commute tab names; CommuteStore (app target) applies them. They never read or write Home or Work.

/// A route picked "for this trip only" (CommuteStore's pin) and the trip the Commute tab then names.
///
/// Review of 628a8ce: the intent is recorded when the pin is made. Only the leg editor's "This trip only" with ends
/// other than the trip's makes a one-off; a journey picked in Choose journey never does (its first stop may be a bus
/// stop by Home, e.g. Anchor and Hope Lane, and the commute must keep HOME and the flip). A one-off is keyed by its own
/// two places, not by the commute's direction (which location or the clock can flip mid-ride or on relaunch); it ends
/// after `hold`, on its X, or when the rider flips, sets or ends a detour.
public enum ThisTripOverride {
    /// A pin lasts this long, then the commute comes back on its own.
    public static let hold: TimeInterval = 4 * 3600
    /// The header's reason line while the override is active (the chip says ONE-OFF TRIP).
    public static let reason = "Just this trip"

    public struct Pin: Equatable, Sendable {
        /// The trip it follows: the commute's (or detour's) key for a chooser pin, its own ends' key for a one-off.
        public var tripKey: String
        public var origin: Station?
        public var destination: Station?
        public var setAt: Date
        /// Built "for this trip only" between other places: the tab names this route's own places.
        public var oneOff: Bool
        /// Made while a detour was the trip: its X goes back to the detour, not "my commute".
        public var madeOnDetour: Bool
        public init(tripKey: String, origin: Station?, destination: Station?, setAt: Date, oneOff: Bool, madeOnDetour: Bool = false) {
            self.tripKey = tripKey
            self.origin = origin
            self.destination = destination
            self.setAt = setAt
            self.oneOff = oneOff
            self.madeOnDetour = madeOnDetour
        }
    }

    /// The trip the tab names while a one-off is active: the pinned route's own two places.
    public struct Header: Equatable, Sendable {
        public let origin: Station
        public let destination: Station
        public let madeOnDetour: Bool
        /// "Charlton Park Road to Wyndcliff Road": the title of the journey screen a board row opens.
        public var title: String { ThisTripOverride.title(origin: origin, destination: destination) }
    }

    /// A trip's identity by its two places' names (the same key CommuteStore has always pinned under).
    public static func key(_ origin: Station, _ destination: Station) -> String {
        "\(TripPlan.placeKey(origin.name))>\(TripPlan.placeKey(destination.name))"
    }

    /// The leg editor's "This trip only": a one-off only when the route runs between other places than the trip.
    public static func isOneOff(routeOrigin: Station?, routeDestination: Station?, tripOrigin: Station, tripDestination: Station) -> Bool {
        guard let routeOrigin, let routeDestination else { return false }
        return !(samePlace(routeOrigin, tripOrigin) && samePlace(routeDestination, tripDestination))
    }

    /// Within its hold. A clock set back before the pin was made does not keep it alive.
    public static func isActive(_ pin: Pin?, now: Date) -> Bool {
        guard let pin else { return false }
        let age = now.timeIntervalSince(pin.setAt)
        return age.isFinite && age < hold && age > -hold
    }

    /// The pin is the route the trip with this key follows.
    public static func applies(_ pin: Pin?, toTripKey key: String, now: Date) -> Bool {
        guard let pin, isActive(pin, now: now) else { return false }
        return pin.tripKey == key
    }

    /// The trip the tab names instead of the commute (or detour): an active one-off's own places, whichever way the
    /// commute resolves. nil for no pin, an expired one, a chooser pin, or one with a missing end.
    public static func override(pin: Pin?, now: Date) -> Header? {
        guard let pin, pin.oneOff, isActive(pin, now: now),
              let origin = pin.origin, let destination = pin.destination else { return nil }
        return Header(origin: origin, destination: destination, madeOnDetour: pin.madeOnDetour)
    }

    /// The intent fields of a saved pin (CommuteStore's `commute.pinned`). A pin saved before Change 158 has neither.
    public struct StoredIntent: Decodable, Sendable {
        public var oneOff: Bool?
        public var madeOnDetour: Bool?
        public init(oneOff: Bool?, madeOnDetour: Bool?) {
            self.oneOff = oneOff
            self.madeOnDetour = madeOnDetour
        }
    }

    /// Re-review: a pin saved by an earlier build has no recorded intent (JB's 09:21 one-off would load as a commute
    /// pin and show the commute header over the one-off route, the bug itself). It is dropped, not guessed from its
    /// ends: the commute comes back honestly on its saved route.
    public static func keepsLoadedPin(_ intent: StoredIntent) -> Bool {
        intent.oneOff != nil
    }

    /// What the rider did on the Commute tab, for what happens to the pin.
    public enum Event: Sendable { case flipped, detourSet, detourEnded, oneOffEnded }

    /// A one-off ends with any of these; a chooser pin stays (it follows its own trip key, as before) unless ended.
    public static func pin(after event: Event, _ pin: Pin?) -> Pin? {
        guard let pin else { return nil }
        if pin.oneOff { return nil }
        return event == .oneOffEnded ? nil : pin
    }

    /// VoiceOver label of the header's X while a one-off is shown.
    public static func endLabel(madeOnDetour: Bool) -> String {
        "End this one-off trip"
    }

    /// Same id, or the same name once tidied ("Charlton" / "Charlton Rail Station"). Deliberately not "within a
    /// short walk": Wyndcliff Road is under a kilometre from Charlton and must still be named as itself.
    static func samePlace(_ a: Station, _ b: Station) -> Bool {
        (!a.id.isEmpty && a.id == b.id) || TripPlan.placeKey(a.name) == TripPlan.placeKey(b.name)
    }

    public static func title(origin: Station, destination: Station) -> String {
        "\(lcDisplayName(origin.name)) to \(lcDisplayName(destination.name))"
    }
}

/// The leave-by hero's place lines (JB 09:24): "Leave Charlton Park Road", "Arrive Wyndcliff Road 09:42".
public enum LeaveByHeroWords {
    /// Where the board's departures leave from: the planner's boarding stop, else the board's station (a change
    /// station on a later stage), else the trip's origin. Never the trip's origin over a change station's board.
    public static func leavePlace(boarding: Station?, board: Station?, tripOrigin: Station) -> Station {
        boarding ?? board ?? tripOrigin
    }

    public static func leave(from origin: Station) -> String {
        "Leave \(lcDisplayName(origin.name))"
    }

    public static func arrive(at destination: Station, time: Date, approximate: Bool) -> String {
        "Arrive \(lcDisplayName(destination.name)) \(approximate ? "about " : "")\(DepartureFormatting.clockTime(from: time))"
    }
}

/// R100: a line the rider typed that the planner doesn't run between the two stops. The resolver still follows a line
/// that does (better than nothing), but never silently.
public enum LineChoice {
    static func matches(_ wanted: String, _ line: String) -> Bool {
        TripPlan.lineKey(wanted.trimmingCharacters(in: .whitespacesAndNewlines)) == TripPlan.lineKey(line.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// For the journey card: "TfL's planner didn't offer the 380 here · showing 53". nil when no line was typed, it is
    /// ridden, or nothing was ridden.
    public static func substitutionNote(wanted: String, ridden: [String]) -> String? {
        let wanted = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let ridden = ridden.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !wanted.isEmpty, !ridden.isEmpty, !ridden.contains(where: { matches(wanted, $0) }) else { return nil }
        return "TfL's planner didn't offer the \(wanted) here · showing \(ridden.joined(separator: ", "))"
    }

    /// For the leg editor, before "Use for this trip": nil until the lines between the stops are known.
    public static func editorWarning(wanted: String, offered: [String]) -> String? {
        let wanted = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !offered.isEmpty, !offered.contains(where: { matches(wanted, $0) }) else { return nil }
        return "TfL's planner didn't offer the \(wanted) between these stops. The trip will use a line it did offer, and say so."
    }
}

/// R103: the journey card's source label. When the chosen route can't be planned the tab follows the planner's own
/// fastest journey, and the card must not call that the rider's pick.
public enum RouteSourceLabel {
    public static let fallback = "TfL's fastest · your pick can't be planned now"

    public static func text(source: String?, followingChosenRoute: Bool) -> String? {
        guard let source else { return nil }
        return followingChosenRoute ? source : fallback
    }
}

/// R101: the "somewhere else" button's words follow the London time of day (17:00-03:59 is tonight).
public enum ElsewherePrompt {
    /// 17:00-03:59 London time is tonight (Change 169: the Commute model reads this; CommuterCopy has the words).
    public static func isTonight(now: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt
        let hour = calendar.component(.hour, from: now)
        return hour >= 17 || hour < 4
    }

    public static func text(now: Date) -> String {
        isTonight(now: now) ? "Going somewhere else tonight?" : "Going somewhere else today?"
    }
}
