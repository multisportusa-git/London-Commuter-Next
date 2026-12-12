import Foundation
import Testing
@testable import Domain
import Application

// Change 166 (Phase B item 1; R99, R103, R104): one journey context. The header, the journey card, the Leave-by hero,
// the opened tracker and the trip all take their words from one JourneyContext, and `disagreements` fails if any of
// them name a different trip or route. JB's places and his 15 Oct 09:21 one-off (Charlton Park Road -> Wyndcliff Road)
// are the fixtures, as in ThisTripOverrideTests.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 15 Oct 2026 09:21 London.
private let now = iso.date(from: "2026-10-15T08:21:00Z")!
private let arrival = iso.date(from: "2026-10-15T08:42:00Z")!

/// Home placed well over CommuteSaveGuard.nearMetres (1.2 km) from Work, so "same place" never blurs the two.
private let home = Station(id: "490010146L", name: "Nadine Street", lat: 51.4907, lon: 0.0645)
private let work = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
private let charltonParkRoad = Station(id: "490005135Q", name: "Charlton Park Road", lat: 51.4826, lon: 0.0398)
private let wyndcliffRoad = Station(id: "490014820W", name: "Wyndcliff Road", lat: 51.4812, lon: 0.0362)
private let pub = Station(id: "940GZZLUNGW", name: "North Greenwich Underground Station", lat: 51.5005, lon: 0.0039)

private func commute(_ d: CommuteDirection, reason: String = "You're near work") -> JourneyContext.Base {
    .commute(d, reason: reason, home: home, work: work)
}

private func oneOffPin(madeOnDetour: Bool = false, setAt: Date = now) -> ThisTripOverride.Pin {
    ThisTripOverride.Pin(tripKey: ThisTripOverride.key(charltonParkRoad, wyndcliffRoad), origin: charltonParkRoad,
                         destination: wyndcliffRoad, setAt: setAt, oneOff: true, madeOnDetour: madeOnDetour)
}

private func chooserPin(_ origin: Station, _ destination: Station) -> ThisTripOverride.Pin {
    ThisTripOverride.Pin(tripKey: ThisTripOverride.key(origin, destination), origin: origin, destination: destination,
                         setAt: now, oneOff: false)
}

private let savedMorning = JourneyContext.ChosenRoute(source: .savedMorning, origin: home, destination: work)
private let reversedMorning = JourneyContext.ChosenRoute(source: .morningReversed, origin: work, destination: home)

/// A trip started from the context's board ("Track" on a Commute board row): one leg, boarding at the origin.
private func trip(from context: JourneyContext, origin: TripOrigin = .legacyTrack) -> PlannedTrip {
    let leg = TripPlanLeg(id: "leg-1", mode: .bus, line: LineRef(id: "53", name: "53"),
                          board: StopRef(id: context.origin.id, name: context.origin.name), alight: nil)
    return context.stamp(PlannedTrip(id: "trip-1", legs: [leg], origin: origin, createdAt: now))
}

/// What every consumer shows, read the way the screens read it.
private func everyConsumer(_ c: JourneyContext) -> [JourneyContext.Disagreement] {
    c.disagreements(header: c.header, card: c.card, heroArrivePlace: c.heroArrivePlace, trackerPlaces: c.trackerPlaces,
                    trip: trip(from: c))
}

struct Scenario: CustomTestStringConvertible, Sendable {
    let name: String
    let context: JourneyContext
    var testDescription: String { name }
}

private let scenarios: [Scenario] = [
    Scenario(name: "morning, saved route followed",
             context: JourneyContext.make(base: commute(.toWork, reason: "Morning"), pin: nil, saved: savedMorning, now: now)!.following(planned: true)),
    Scenario(name: "evening, morning reversed",
             context: JourneyContext.make(base: commute(.toHome), pin: nil, saved: reversedMorning, now: now)!.following(planned: true)),
    Scenario(name: "evening, saved route can't be planned",
             context: JourneyContext.make(base: commute(.toHome), pin: nil, saved: reversedMorning, now: now)!.following(planned: false)),
    Scenario(name: "nothing chosen",
             context: JourneyContext.make(base: commute(.toWork), pin: nil, saved: nil, now: now)!),
    Scenario(name: "journey picked in Choose journey",
             context: JourneyContext.make(base: commute(.toHome), pin: chooserPin(work, home), saved: reversedMorning, now: now)!.following(planned: true)),
    Scenario(name: "detour",
             context: JourneyContext.make(base: .detour(origin: work, destination: pub), pin: nil, saved: nil, now: now)!),
    Scenario(name: "this trip only over the commute (JB 09:21)",
             context: JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: now)!.following(planned: true)),
    Scenario(name: "this trip only over a detour",
             context: JourneyContext.make(base: .detour(origin: work, destination: pub), pin: oneOffPin(madeOnDetour: true), saved: nil, now: now)!.following(planned: false)),
]

@Suite("Change 166: one journey context")
struct JourneyContextAgreementTests {
    @Test("every consumer reads the same trip and route", arguments: scenarios)
    func everyConsumerAgrees(_ s: Scenario) {
        #expect(everyConsumer(s.context).isEmpty, "\(everyConsumer(s.context))")
    }

    @Test("a consumer showing another trip is caught")
    func driftIsCaught() {
        let oneOff = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: now)!.following(planned: true)
        let commuteOnly = JourneyContext.make(base: commute(.toHome), pin: nil, saved: reversedMorning, now: now)!.following(planned: true)
        // R99 exactly: the header and the hero from the commute while the card follows the one-off.
        let found = oneOff.disagreements(header: commuteOnly.header, card: oneOff.card,
                                         heroArrivePlace: commuteOnly.heroArrivePlace,
                                         trackerPlaces: commuteOnly.trackerPlaces, trip: trip(from: commuteOnly))
        #expect(found.contains { if case .header = $0 { true } else { false } })
        #expect(found.contains { if case .hero = $0 { true } else { false } })
        #expect(found.contains { if case .tracker = $0 { true } else { false } })
        #expect(found.contains { if case .trip = $0 { true } else { false } })
        // R103 exactly: the card names the saved route while TfL's fastest is followed.
        let fallback = commuteOnly.following(planned: false)
        let cardDrift = fallback.disagreements(card: commuteOnly.card)
        #expect(cardDrift.count == 1 && cardDrift.allSatisfy { if case .card = $0 { true } else { false } })
        #expect(commuteOnly.cardLabel() == "Your morning route, reversed" && fallback.cardLabel() == "TfL's fastest · your pick can't be planned now")
        // A trip with no context at all is not this trip.
        let bare = PlannedTrip(id: "t", legs: trip(from: oneOff).legs, origin: .legacyTrack, createdAt: now)
        #expect(oneOff.disagreements(trip: bare) == [.trip("carries no journey context")])
    }
}

@Suite("Change 166: R99, the trip named is the trip followed")
struct JourneyContextR99Tests {
    @Test("this trip only: every consumer names Charlton Park Road to Wyndcliff Road, never the commute")
    func oneOffNamesItself() {
        let c = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: now)!.following(planned: true)
        #expect(c.purpose == .thisTripOnly && c.direction == nil)
        #expect(c.header.chip() == "ONE-OFF TRIP" && c.header.reason() == "Just this trip")
        #expect(c.header.origin == charltonParkRoad && c.header.destination == wyndcliffRoad)
        #expect(c.header.endAction == .endThisTripOnly(backToDetour: false))
        // The hero's words, as the Commute tab makes them (`leaveText`, `arriveText` over the context's places).
        func arrive(_ approximate: Bool, _ variant: CopyVariant = .full) -> String { JourneyContext.arriveText(c.heroArrivePlace, time: arrival, approximate: approximate, variant) }
        #expect(arrive(false) == "Arrive Wyndcliff Road 09:42")
        #expect(JourneyContext.leaveText(c.heroLeavePlace(boarding: nil, board: nil)) == "Leave Charlton Park Road")
        #expect(c.trackerTitle() == "Charlton Park Road to Wyndcliff Road")
        #expect(c.cardLabel() == "Picked for this trip")
        #expect(arrive(true) == "Arrive Wyndcliff Road about 09:42")
        #expect(arrive(false, .spoken) == "Arrive at Wyndcliff Road at 09:42")
        // R99 is about the arrival place: every variant names it (review of #220).
        for variant in CopyVariant.allCases {
            #expect(arrive(false, variant).contains("Wyndcliff Road"))
            #expect(arrive(true, variant).contains("Wyndcliff Road"))
        }
        #expect(c.saveSlot == nil, "a one-off is never saved as a commute from the trip it names")
    }

    @Test("the commute's direction flipping (location, clock) never drops the one-off")
    func oneOffSurvivesAFlip() {
        let a = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: now)!
        let b = JourneyContext.make(base: commute(.toWork, reason: "Morning"), pin: oneOffPin(), saved: savedMorning, now: now)!
        #expect(a.key == b.key)
    }

    @Test("after its hold the commute comes back on its saved route")
    func oneOffExpires() {
        let later = now.addingTimeInterval(ThisTripOverride.hold + 60)
        let c = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: later)!
        #expect(c.purpose == .commute && c.origin == work && c.destination == home && c.chosen == .morningReversed)
    }

    @Test("a one-off made on a detour goes back to the detour")
    func oneOffOnDetour() {
        let c = JourneyContext.make(base: .detour(origin: work, destination: pub), pin: oneOffPin(madeOnDetour: true), saved: nil, now: now)!
        #expect(c.header.endAction == .endThisTripOnly(backToDetour: true))
        #expect(c.header.endLabel() == "End this one-off trip")
    }
}

@Suite("Change 166: R103, the card says which route is followed")
struct JourneyContextR103Tests {
    @Test("the chosen route couldn't be planned: TfL's fastest, said so, and the trip says planner")
    func fallbackIsLabelled() {
        let c = JourneyContext.make(base: commute(.toWork), pin: nil, saved: savedMorning, now: now)!.following(planned: false)
        #expect(c.chosen == .savedMorning && c.followed == .tflFastest)
        #expect(c.card == .tflFastestInstead(of: .savedMorning) && c.cardLabel() == RouteSourceLabel.fallback)
        #expect(c.tripOrigin == .planner)
        #expect(trip(from: c, origin: .unknown).origin == .planner)
    }

    @Test("nothing chosen: labelled TfL's fastest, never the rider's route")
    func nothingChosen() {
        let c = JourneyContext.make(base: commute(.toWork), pin: nil, saved: nil, now: now)!
        #expect(c.chosen == .tflFastest && c.following == .asChosen && c.cardLabel() == "TfL's fastest")
        #expect(c.following(planned: false).cardLabel() == "TfL's fastest", "nothing to fall back from")
    }

    @Test("a saved route that doesn't run between the trip's ends is not followed")
    func savedRouteMustConnect() {
        let elsewhere = JourneyContext.ChosenRoute(source: .savedMorning, origin: charltonParkRoad, destination: pub)
        let incomplete = JourneyContext.ChosenRoute(source: .savedMorning, origin: home, destination: work, isComplete: false)
        #expect(JourneyContext.make(base: commute(.toWork), pin: nil, saved: elsewhere, now: now)!.chosen == .tflFastest)
        #expect(JourneyContext.make(base: commute(.toWork), pin: nil, saved: incomplete, now: now)!.chosen == .tflFastest)
        #expect(JourneyContext.make(base: commute(.toHome), pin: nil, saved: savedMorning, now: now)!.chosen == .tflFastest,
                "the morning route the wrong way round is not the way home")
    }

    @Test("a detour never follows the saved commute route")
    func detourIgnoresCommuteRoute() {
        let c = JourneyContext.make(base: .detour(origin: home, destination: work), pin: nil, saved: savedMorning, now: now)!
        #expect(c.purpose == .detour && c.chosen == .tflFastest && c.header.endAction == .endDetour)
    }

    @Test("an answer for another trip is never applied: a failed plan for the evening doesn't label the morning")
    func staleAnswerIgnored() {
        let evening = JourneyContext.make(base: commute(.toHome), pin: nil, saved: reversedMorning, now: now)!
        let failed = evening.answer(planned: false)
        let morning = JourneyContext.make(base: commute(.toWork, reason: "Morning"), pin: nil, saved: savedMorning, now: now)!
        #expect(morning.applying(failed).following == .planning, "still planning its own route")
        #expect(morning.applying(failed).card == .planning(.savedMorning), "planning: nothing claimed yet")
        #expect(evening.applying(failed).cardLabel() == RouteSourceLabel.fallback)
        // The same trip with a different chosen route (a pin made since) is another plan, too.
        let picked = JourneyContext.make(base: commute(.toHome), pin: chooserPin(work, home), saved: reversedMorning, now: now)!
        #expect(picked.applying(failed).following == .planning)
    }
}

@Suite("Change 166: R104, Home and Work are never swapped")
struct JourneyContextR104Tests {
    @Test("the context names only its own slot, and the guard keeps Home and Work")
    func saveSlotIsTheDirection() {
        let morning = JourneyContext.make(base: commute(.toWork), pin: nil, saved: nil, now: now)!
        let evening = JourneyContext.make(base: commute(.toHome), pin: nil, saved: nil, now: now)!
        #expect(morning.saveSlot == .morning && evening.saveSlot == .evening)
        #expect(JourneyContext.make(base: .detour(origin: work, destination: pub), pin: nil, saved: nil, now: now)!.saveSlot == nil)
        // The evening trip's own legs (Work -> Home) into its own slot: saved, places kept.
        #expect(CommuteSaveGuard.check(slot: evening.saveSlot!, origin: evening.origin, destination: evening.destination,
                                       home: home, work: work, builtByHand: true) == .save(home: nil, work: nil))
        // Into the other slot (JB's R104 path): refused, nothing changes.
        let swapped = CommuteSaveGuard.check(slot: morning.saveSlot!, origin: evening.origin, destination: evening.destination,
                                             home: home, work: work, builtByHand: true)
        if case .refuse(let reason, _) = swapped { #expect(reason == .wrongWay) } else { Issue.record("saved Work->Home as the morning: \(swapped)") }
    }

    @Test("the context never carries anything that could become Home or Work but the trip's own ends")
    func contextNeverRewritesPlaces() {
        let c = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: reversedMorning, now: now)!
        // A one-off's ends are its own; the commute's Home and Work are untouched by making it.
        #expect(c.origin != home && c.origin != work && c.destination != home && c.destination != work)
    }
}

/// The snapshot file as JSON, to edit like a file from another build.
private func object(_ snap: TripSnapshot) throws -> [String: Any] {
    let data = try #require(snap.encoded())
    let any = try JSONSerialization.jsonObject(with: data)
    return try #require(any as? [String: Any])
}

@Suite("Change 166: the context survives a relaunch")
struct JourneyContextCodingTests {
    @Test("a trip's context round-trips through the snapshot")
    func roundTrip() throws {
        let c = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: nil, now: now)!.following(planned: false)
        let snap = TripSnapshot(savedAt: now, plan: trip(from: c), legIndex: 0, legs: [])
        let data = try #require(snap.encoded())
        let back = try #require(TripSnapshot.decode(data))
        #expect(back.plan.context == c)
        #expect(c.disagreements(trip: back.plan).isEmpty)
    }

    @Test("a snapshot from before Change 166 still resumes, with no context")
    func oldSnapshot() throws {
        let plain = PlannedTrip(id: "t", legs: trip(from: JourneyContext.make(base: commute(.toWork), pin: nil, saved: nil, now: now)!).legs,
                                origin: .legacyTrack, createdAt: now)
        var json = try object(TripSnapshot(savedAt: now, plan: plain, legIndex: 0, legs: []))
        var plan = try #require(json["plan"] as? [String: Any])
        plan.removeValue(forKey: "context")
        json["plan"] = plan
        let back = try #require(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: json)))
        #expect(back.plan.context == nil && back.plan.legs.count == 1)
    }

    @Test("an unreadable or newer context is dropped or read honestly, never the trip")
    func tolerant() throws {
        let c = JourneyContext.make(base: commute(.toHome), pin: nil, saved: reversedMorning, now: now)!.following(planned: true)
        var json = try object(TripSnapshot(savedAt: now, plan: trip(from: c), legIndex: 0, legs: []))
        var plan = try #require(json["plan"] as? [String: Any])
        var ctx = try #require(plan["context"] as? [String: Any])
        // A newer build's values: unknown purpose, source and following.
        ctx["purpose"] = "teleport"; ctx["chosen"] = "aiPick"; ctx["following"] = "maybe"; ctx["direction"] = "sideways"
        plan["context"] = ctx
        json["plan"] = plan
        let newer = try #require(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: json)))
        let read = try #require(newer.plan.context)
        #expect(read.purpose == .unknown && read.direction == nil)
        #expect(read.followed == .tflFastest && read.cardLabel() == "TfL's fastest", "unsure: never claimed as the rider's route")
        #expect(read.header.chip() == "ONE-OFF TRIP", "an unknown purpose is not shown as the commute")
        // A context that can't be read at all (no places) is dropped; the trip resumes.
        plan["context"] = ["purpose": "commute"]
        json["plan"] = plan
        let broken = try #require(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: json)))
        #expect(broken.plan.context == nil && broken.plan.legs.count == 1)
    }
}

@Suite("Change 166: the words come from the copy catalogue")
struct JourneyContextCopyTests {
    @Test("header words, as the legacy tab showed them")
    func headerWords() {
        let morning = JourneyContext.make(base: commute(.toWork, reason: "Morning"), pin: nil, saved: nil, now: now)!
        let evening = JourneyContext.make(base: commute(.toHome), pin: nil, saved: nil, now: now)!
        let detour = JourneyContext.make(base: .detour(origin: work, destination: pub), pin: nil, saved: nil, now: now)!
        #expect(morning.header.chip() == "TO WORK" && morning.header.reason() == "Morning")
        #expect(morning.header.endLabel() == "Switch to going home")
        #expect(evening.header.chip() == "HOME" && evening.header.reason() == "You're near work")
        #expect(evening.header.endLabel() == "Switch to going to work")
        #expect(detour.header.chip() == "ONE-OFF TRIP" && detour.header.reason() == "One-off trip")
        #expect(detour.header.endLabel() == "End this one-off trip")
        let oneOff = JourneyContext.make(base: commute(.toHome), pin: oneOffPin(), saved: nil, now: now)!
        #expect(oneOff.header.endLabel() == ThisTripOverride.endLabel(madeOnDetour: false), "same words as Change 158")
    }

    @Test("card words for every source")
    func cardWords() {
        let words = JourneyContext.RouteSource.allCases.map { JourneyContext.Card.following($0).label() }
        #expect(words == ["Your morning route", "Your evening route", "Your morning route, reversed", "Picked for this trip",
                          "Picked for this trip", "TfL's fastest", "TfL's fastest"])
        #expect(JourneyContext.Card.tflFastestInstead(of: .savedEvening).label() == RouteSourceLabel.fallback)
    }
}

// Review of #220 (independent Opus, REQUEST CHANGES): while the chosen route is being planned the card claimed it over
// the route still on screen (often TfL's fastest), and an edited saved route reused the old route's answer.
@Suite("Change 166 review: planning claims nothing, an edited route is a new plan")
struct JourneyContextReviewTests {
    @Test("while planning, the card doesn't claim the rider's route")
    func planningClaimsNothing() {
        let c = JourneyContext.make(base: commute(.toWork), pin: nil, saved: savedMorning, now: now)!
        #expect(c.following == .planning)
        #expect(c.card == .planning(.savedMorning))
        #expect(c.cardLabel() == "Planning your route…")
        #expect(c.following(planned: true).cardLabel() == "Your morning route")
        #expect(c.following(planned: false).cardLabel() == RouteSourceLabel.fallback)
        // A picked journey, too.
        let picked = JourneyContext.make(base: commute(.toHome), pin: chooserPin(work, home), saved: nil, now: now)!
        #expect(picked.cardLabel() != "Picked for this trip")
    }

    @Test("an edited saved route is a new plan: the old route's answer doesn't apply")
    func editedRouteIsANewPlan() {
        let before = JourneyContext.ChosenRoute(source: .savedMorning, origin: home, destination: work, key: "home-bus-53-work")
        let after = JourneyContext.ChosenRoute(source: .savedMorning, origin: home, destination: work, key: "home-dlr-work")
        let old = JourneyContext.make(base: commute(.toWork), pin: nil, saved: before, now: now)!
        let edited = JourneyContext.make(base: commute(.toWork), pin: nil, saved: after, now: now)!
        #expect(old.planKey != edited.planKey)
        #expect(edited.applying(old.answer(planned: false)).following == .planning)
        #expect(old.applying(old.answer(planned: false)).following == .tflFastestInstead)
        // An edited pin, the same.
        let pinA = JourneyContext.make(base: commute(.toHome), pin: chooserPin(work, home), saved: nil, now: now, pinRouteKey: "a")!
        let pinB = JourneyContext.make(base: commute(.toHome), pin: chooserPin(work, home), saved: nil, now: now, pinRouteKey: "b")!
        #expect(pinB.applying(pinA.answer(planned: true)).following == .planning)
    }

    @Test("the hero arriving at Charlton Park Road is not a trip to Charlton")
    func heroSimilarName() {
        let c = JourneyContext.make(base: commute(.toWork), pin: nil, saved: nil, now: now)!
        #expect(c.destination.name == "Charlton")
        let found = c.disagreements(heroArrivePlace: charltonParkRoad)
        #expect(found.count == 1 && found.allSatisfy { if case .hero = $0 { true } else { false } })
        #expect(c.disagreements(heroArrivePlace: Station(id: "CTN", name: "Charlton Rail Station")).isEmpty, "the same station, tidied")
    }
}
