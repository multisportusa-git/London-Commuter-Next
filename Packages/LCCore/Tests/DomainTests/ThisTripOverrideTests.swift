import Foundation
import Testing
@testable import Domain

// Change 158 (R99-R101, JB's phone 15 Oct 09:21-09:24, build 30 63a610f+). Commute -> Route legs -> "This trip only":
// leg 1 Charlton Park Road -> Wyndcliff Road, Bus, LINE 380 ("Runs between these stations: 54 53 422"), then "Use for
// this trip". The Commute tab followed the trip (card "09:39-09:42 · 53 [WB] · Picked for this trip") but its header still
// said "HOME · You're near work · Nadine Street -> Charlton", the hero said "Arrive Charlton 09:42", the row's journey
// screen was titled with the commute's places, the 380 was silently replaced by the 53, and the button below the board
// asked "Going somewhere else tonight?" at 09:21. Wrong answers shown as right.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 15 Oct 2026 09:21 London (08:21 UTC).
private let pinnedAt = iso.date(from: "2026-10-15T08:21:00Z")!
private func at(_ hhmmUTC: String) -> Date { iso.date(from: "2026-10-15T\(hhmmUTC):00Z")! }

// JB's saved places (never changed by a one-off trip) and the trip he built.
private let home = Station(id: "490010146L", name: "Nadine Street", lat: 51.4887, lon: 0.0304)
private let work = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
private let charltonParkRoad = Station(id: "490005135Q", name: "Charlton Park Road", lat: 51.4826, lon: 0.0398)
private let wyndcliffRoad = Station(id: "490014820W", name: "Wyndcliff Road", lat: 51.4812, lon: 0.0362)

/// The commute trip the phone showed at 09:21: Nadine Street -> Charlton.
private let commuteKey = ThisTripOverride.key(home, work)

/// What the leg editor's "This trip only" now records for JB's route (CommuteStore.pin).
private func pinForTheTrip(setAt: Date = pinnedAt, madeOnDetour: Bool = false) -> ThisTripOverride.Pin {
    let oneOff = ThisTripOverride.isOneOff(routeOrigin: charltonParkRoad, routeDestination: wyndcliffRoad,
                                           tripOrigin: home, tripDestination: work)
    return ThisTripOverride.Pin(tripKey: oneOff ? ThisTripOverride.key(charltonParkRoad, wyndcliffRoad) : commuteKey,
                                origin: charltonParkRoad, destination: wyndcliffRoad, setAt: setAt, oneOff: oneOff,
                                madeOnDetour: madeOnDetour)
}

/// What the Commute tab (and every screen it opens) names: the one-off's places when one applies, else the commute's.
private func tabTrip(pin: ThisTripOverride.Pin?, now: Date, base: (Station, Station) = (home, work)) -> (origin: Station, destination: Station) {
    if let header = ThisTripOverride.override(pin: pin, now: now) { return (header.origin, header.destination) }
    return base
}

@Suite("This trip only: the Commute tab names the trip, not the commute (R99, Change 158)")
struct ThisTripOverrideHeaderTests {
    @Test func theHeaderNamesTheTripsOwnPlacesWhileTheOverrideIsActive() {
        let header = ThisTripOverride.override(pin: pinForTheTrip(), now: pinnedAt.addingTimeInterval(60))
        #expect(header?.origin.name == "Charlton Park Road", "the header said Nadine Street")
        #expect(header?.destination.name == "Wyndcliff Road", "the header said Charlton")
        #expect(ThisTripOverride.reason == "Just this trip", "marked as a one-off, not HOME / You're near work")
        // The one-off's own trip follows the pinned route.
        #expect(ThisTripOverride.applies(pinForTheTrip(), toTripKey: ThisTripOverride.key(charltonParkRoad, wyndcliffRoad), now: pinnedAt))
    }

    @Test func theScreenARowOpensIsTitledWithTheTrip() {
        // JB 09:24: tapping the 09:39 53 opened the bus route under a header with the commute's places.
        let trip = tabTrip(pin: pinForTheTrip(), now: pinnedAt.addingTimeInterval(3 * 60))
        #expect(ThisTripOverride.title(origin: trip.origin, destination: trip.destination) == "Charlton Park Road to Wyndcliff Road")
    }

    @Test func clearedOrExpiredGoesBackToTheCommute() {
        #expect(ThisTripOverride.override(pin: nil, now: pinnedAt) == nil)
        let expired = pinnedAt.addingTimeInterval(ThisTripOverride.hold + 1)
        #expect(ThisTripOverride.override(pin: pinForTheTrip(), now: expired) == nil)
        let back = tabTrip(pin: nil, now: pinnedAt)
        #expect(back.origin == home && back.destination == work)
        // A clock set back before the pin was made must not keep it for ever.
        let clockBack = pinnedAt.addingTimeInterval(-(ThisTripOverride.hold + 1))
        #expect(ThisTripOverride.override(pin: pinForTheTrip(), now: clockBack) == nil)
        // The X ends it.
        #expect(ThisTripOverride.pin(after: .oneOffEnded, pinForTheTrip()) == nil)
    }

    @Test func theOneOffSurvivesTheCommuteDirectionFlippingByItself() {
        // Review: the commute's direction comes from location or the clock and can flip mid-ride or on relaunch
        // (Nadine Street -> Charlton becomes Charlton -> Nadine Street). The one-off is keyed by its own places.
        let now = pinnedAt.addingTimeInterval(20 * 60)
        let flipped = tabTrip(pin: pinForTheTrip(), now: now, base: (work, home))
        #expect(flipped.origin == charltonParkRoad && flipped.destination == wyndcliffRoad)
        #expect(!ThisTripOverride.applies(pinForTheTrip(), toTripKey: ThisTripOverride.key(work, home), now: now))
    }

    @Test func theRidersOwnFlipOrDetourEndsTheOneOff() {
        for event in [ThisTripOverride.Event.flipped, .detourSet, .detourEnded, .oneOffEnded] {
            #expect(ThisTripOverride.pin(after: event, pinForTheTrip()) == nil, "\(event)")
        }
    }

    @Test func aChooserPinBoardingByHomeKeepsTheCommute() {
        // Review: Choose journey's 380 boarding at Anchor and Hope Lane (not named Nadine Street) is still the
        // commute: HOME, the flip button and "Picked for this trip" stay; it is never a one-off.
        let anchorAndHope = Station(id: "490003191S", name: "Anchor and Hope Lane", lat: 51.4889, lon: 0.0330)
        let chooser = ThisTripOverride.Pin(tripKey: commuteKey, origin: anchorAndHope, destination: work, setAt: pinnedAt, oneOff: false)
        #expect(ThisTripOverride.override(pin: chooser, now: pinnedAt) == nil)
        #expect(ThisTripOverride.applies(chooser, toTripKey: commuteKey, now: pinnedAt), "the commute follows the picked journey")
        #expect(ThisTripOverride.pin(after: .flipped, chooser) == chooser, "a chooser pin behaves as before")
        #expect(ThisTripOverride.pin(after: .oneOffEnded, chooser) == nil)
    }

    @Test func theEditorMakesAOneOffOnlyForOtherPlaces() {
        #expect(ThisTripOverride.isOneOff(routeOrigin: charltonParkRoad, routeDestination: wyndcliffRoad, tripOrigin: home, tripDestination: work))
        let sameNamed = Station(id: "", name: "Charlton Rail Station")
        #expect(!ThisTripOverride.isOneOff(routeOrigin: home, routeDestination: sameNamed, tripOrigin: home, tripDestination: work),
                "the commute's own places, built leg by leg: HOME stays true")
        #expect(!ThisTripOverride.isOneOff(routeOrigin: charltonParkRoad, routeDestination: nil, tripOrigin: home, tripDestination: work),
                "an incomplete route never replaces the commute with a half-named trip")
    }

    @Test func theXSaysWhereItGoesBack() {
        // J1 (D-28, 27 Oct 2026): both forms now say "End this one-off trip" — no commute reference.
        #expect(ThisTripOverride.endLabel(madeOnDetour: false) == "End this one-off trip")
        #expect(ThisTripOverride.endLabel(madeOnDetour: true) == "End this one-off trip")
        #expect(ThisTripOverride.override(pin: pinForTheTrip(madeOnDetour: true), now: pinnedAt)?.madeOnDetour == true)
    }

    @Test func endLabelDoesNotReferenceCommute() {
        // J1: "back to my commute" removed — one-off trips don't imply a commute is running
        #expect(!ThisTripOverride.endLabel(madeOnDetour: false).contains("commute"))
        #expect(!ThisTripOverride.endLabel(madeOnDetour: true).contains("commute"))
    }

    @Test func aPinSavedByTheOldBuildIsDropped() throws {
        // JB's 09:21 pin as build 30 saved it: no oneOff. Kept, it would load as a commute pin and put the commute's
        // header over the one-off route until about 13:21.
        let old = #"{"tripKey":"nadine street>charlton","setAt":782208060,"route":{"legs":[]}}"#
        let oldIntent = try JSONDecoder().decode(ThisTripOverride.StoredIntent.self, from: Data(old.utf8))
        #expect(!ThisTripOverride.keepsLoadedPin(oldIntent))
        // Pins saved from now on carry their intent and are kept.
        let chooser = #"{"tripKey":"nadine street>charlton","setAt":782208060,"route":{"legs":[]},"oneOff":false,"madeOnDetour":false}"#
        #expect(ThisTripOverride.keepsLoadedPin(try JSONDecoder().decode(ThisTripOverride.StoredIntent.self, from: Data(chooser.utf8))))
        let oneOff = #"{"tripKey":"charlton park road>wyndcliff road","setAt":782208060,"route":{"legs":[]},"oneOff":true,"madeOnDetour":false}"#
        #expect(ThisTripOverride.keepsLoadedPin(try JSONDecoder().decode(ThisTripOverride.StoredIntent.self, from: Data(oneOff.utf8))))
    }

    @Test func homeAndWorkAreNeverChanged() {
        let savedHome = home, savedWork = work
        _ = ThisTripOverride.override(pin: pinForTheTrip(), now: pinnedAt)
        #expect(home == savedHome && work == savedWork)
        // The override's places come from the pinned route, never from Home or Work.
        let trip = tabTrip(pin: pinForTheTrip(), now: pinnedAt)
        #expect(trip.origin != home && trip.destination != work)
        let half = ThisTripOverride.Pin(tripKey: commuteKey, origin: charltonParkRoad, destination: nil, setAt: pinnedAt, oneOff: true)
        #expect(ThisTripOverride.override(pin: half, now: pinnedAt) == nil)
    }
}

@Suite("Leave-by hero: leave and arrive name the trip's own places (R99, Change 158)")
struct LeaveByHeroWordsTests {
    /// The 53 from Stop Q (Charlton Park Road) at 09:39, at Wyndcliff Road 09:42.
    private func route() -> JourneyRoute {
        JourneyRoute(durationMinutes: 3, departureTime: iso.string(from: at("08:39")), arrivalTime: iso.string(from: at("08:42")), legs: [
            JourneyLeg(label: "53", color: "#DC241F", mode: "bus", from: "Charlton Park Road", to: "Wyndcliff Road",
                       departureTime: iso.string(from: at("08:39")), arrivalTime: iso.string(from: at("08:42")), lineName: "53",
                       directions: ["Lambeth North"], fromId: "490005135Q"),
        ], transferNote: "no changes")
    }

    private func the53(expected: String) -> Departure {
        Departure(line: "53", mode: "bus", platform: "Q", direction: "", destination: "Lambeth North, Lower Marsh",
                  expectedAt: iso.string(from: at(expected)), scheduledAt: iso.string(from: at("08:39")),
                  secondsToArrive: 1080, operatorName: nil, status: nil)
    }

    @Test func theHeroSaysLeaveCharltonParkRoadArriveWyndcliffRoad() throws {
        let trip = tabTrip(pin: pinForTheTrip(), now: pinnedAt)
        let r = route()
        let arrival = try #require(TripPlan(routes: [r]).arrival(for: the53(expected: "08:39"), route: r))
        #expect(arrival.date == at("08:42"), "09:42 is when the 53 reaches Wyndcliff Road, the trip's end")
        // Stage 0: the board is Stop Q at Charlton Park Road (the planner's own boarding stop).
        let stopQ = Station(id: "490005135Q", name: "Charlton Park Road")
        #expect(LeaveByHeroWords.leave(from: LeaveByHeroWords.leavePlace(boarding: nil, board: stopQ, tripOrigin: trip.origin))
                == "Leave Charlton Park Road")
        #expect(LeaveByHeroWords.arrive(at: trip.destination, time: arrival.date, approximate: arrival.approximate)
                == "Arrive Wyndcliff Road \(DepartureFormatting.clockTime(from: at("08:42")))", "the hero said Arrive Charlton 09:42")
    }

    @Test func aLateBusMovesTheArrivalAtWyndcliffRoad() throws {
        let r = route()
        let arrival = try #require(TripPlan(routes: [r]).arrival(for: the53(expected: "08:41"), route: r))
        #expect(arrival.date == at("08:44"))
        #expect(LeaveByHeroWords.arrive(at: wyndcliffRoad, time: arrival.date, approximate: arrival.approximate)
                == "Arrive Wyndcliff Road \(DepartureFormatting.clockTime(from: at("08:44")))")
    }

    @Test func aChangeStationsBoardNamesTheChangeStationNotTheTripsStart() {
        // Review: a later stage's board (Woolwich Dockyard, the change on Nadine Street -> Charlton) shares the hero
        // and the trip; "Leave Nadine Street" over Woolwich Dockyard's departures would contradict the board.
        let dockyard = Station(id: "WWD", name: "Woolwich Dockyard")
        let place = LeaveByHeroWords.leavePlace(boarding: nil, board: dockyard, tripOrigin: home)
        #expect(LeaveByHeroWords.leave(from: place) == "Leave Woolwich Dockyard")
        // The planner's boarding stop wins over the searched station ("TfL's fastest route boards at X").
        let stopL = Station(id: "490010146L", name: "Nadine Street")
        #expect(LeaveByHeroWords.leavePlace(boarding: stopL, board: dockyard, tripOrigin: home) == stopL)
        #expect(LeaveByHeroWords.leavePlace(boarding: nil, board: nil, tripOrigin: home) == home)
    }
}

@Suite("A typed line that doesn't run between the stops is never dropped silently (R100, Change 158)")
struct LineChoiceTests {
    @Test func theCardSaysTheChosenLineWasReplaced() {
        #expect(LineChoice.substitutionNote(wanted: "380", ridden: ["53"]) == "TfL's planner didn't offer the 380 here · showing 53")
    }

    @Test func noNoteWhenTheChosenLineIsRidden() {
        #expect(LineChoice.substitutionNote(wanted: "53", ridden: ["53"]) == nil)
        #expect(LineChoice.substitutionNote(wanted: "Jubilee line", ridden: ["Jubilee"]) == nil)
        #expect(LineChoice.substitutionNote(wanted: " n1 ", ridden: ["N1"]) == nil)
        #expect(LineChoice.substitutionNote(wanted: "", ridden: ["53"]) == nil, "blank means any line")
        #expect(LineChoice.substitutionNote(wanted: "380", ridden: []) == nil, "nothing ridden: nothing to say it was swapped for")
    }

    @Test func theEditorWarnsBeforeUseForThisTrip() {
        let warning = LineChoice.editorWarning(wanted: "380", offered: ["54", "53", "422"])
        #expect(warning == "TfL's planner didn't offer the 380 between these stops. The trip will use a line it did offer, and say so.")
        #expect(LineChoice.editorWarning(wanted: "53", offered: ["54", "53", "422"]) == nil)
        #expect(LineChoice.editorWarning(wanted: "380", offered: []) == nil, "still loading or none found: no false alarm")
        #expect(LineChoice.editorWarning(wanted: "", offered: ["53"]) == nil)
    }
}

@Suite("The journey card says when it is not following the rider's pick (R103, Change 158)")
struct RouteSourceLabelTests {
    @Test func plannerFallbackIsNotLabelledAsTheRidersPick() {
        // The chosen route could not be planned (planner error, offline): the card shows TfL's fastest instead.
        #expect(RouteSourceLabel.text(source: "Picked for this trip", followingChosenRoute: false)
                == "TfL's fastest · your pick can't be planned now")
        #expect(RouteSourceLabel.text(source: "Your morning route", followingChosenRoute: false)
                == "TfL's fastest · your pick can't be planned now")
    }

    @Test func followingThePickKeepsItsLabel() {
        #expect(RouteSourceLabel.text(source: "Picked for this trip", followingChosenRoute: true) == "Picked for this trip")
        #expect(RouteSourceLabel.text(source: nil, followingChosenRoute: false) == nil, "nothing chosen: the card's own 'Change'")
    }
}

@Suite("The 'somewhere else' button follows the time of day (R101, Change 158)")
struct ElsewherePromptTests {
    @Test func morningSaysToday() {
        #expect(ElsewherePrompt.text(now: at("08:21")) == "Going somewhere else today?", "09:21 London said 'tonight'")
        #expect(ElsewherePrompt.text(now: at("15:59")) == "Going somewhere else today?")
    }

    @Test func eveningAndNightSayTonight() {
        #expect(ElsewherePrompt.text(now: at("16:00")) == "Going somewhere else tonight?")
        #expect(ElsewherePrompt.text(now: at("22:30")) == "Going somewhere else tonight?")
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-10-16T01:30:00Z")!) == "Going somewhere else tonight?")
    }

    @Test func theNightEndsAt04London() {
        // 03:59 / 04:00 BST (02:59 / 03:00 UTC).
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-10-16T02:59:00Z")!) == "Going somewhere else tonight?")
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-10-16T03:00:00Z")!) == "Going somewhere else today?")
    }

    @Test func winterUsesGMT() {
        // 15 Dec: London is UTC. 16:59 today, 17:00 tonight; 03:59 tonight, 04:00 today.
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-12-15T16:59:00Z")!) == "Going somewhere else today?")
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-12-15T17:00:00Z")!) == "Going somewhere else tonight?")
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-12-16T03:59:00Z")!) == "Going somewhere else tonight?")
        #expect(ElsewherePrompt.text(now: iso.date(from: "2026-12-16T04:00:00Z")!) == "Going somewhere else today?")
    }
}
