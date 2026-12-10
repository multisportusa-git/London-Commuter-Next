import Foundation
import Testing
@testable import Domain

// Change 194 (R193, P1). D's phone, build 2a5ce9e+, 16 Oct 09:02, Commute TO WORK Charlton → Nadine Street: TfL planned
// "national-rail 09:20 Southeastern towards Cannon Street" (a loop service via Woolwich) for Charlton → Woolwich Dockyard,
// then the 380. The Leave-by hero matched the planner's "towards Cannon Street" to the FIRST Cannon Street row on
// Charlton's board (09:02, platform 1, London-bound, not calling at Woolwich Dockyard), and the trip started from it:
// "Southeastern in 2 min · Platform 1 … EB", the wrong train shown as right. Darwin's train was the 09:20 to Slade Green,
// platform 2 (RID 202610168088866; `.qa/tonight-2026-10-15/phone-S1-saved-commute/twin-ctn-wwd-2`). A National Rail row
// carries no direction and (on this board) no calling points, so a name says nothing about which way it runs: a rail row
// now belongs to a planner leg only by the leg's planned time, and never when it heads away from the leg.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 16 Oct 2026 09:00 London (08:00 UTC).
private let base = iso.date(from: "2026-10-16T08:00:00Z")!
private func at(_ minutes: Double) -> String { iso.string(from: base.addingTimeInterval(minutes * 60)) }

private let charlton = (51.4866, 0.0314), dockyard = (51.4911, 0.0546)
private let cannonStreet = (51.5113, -0.0904), sladeGreen = (51.4677, 0.1906)

private func rail(to destination: String, platform: String, at minutes: Double) -> Departure {
    Departure(line: "Southeastern", mode: "national-rail", platform: platform, direction: "", destination: destination,
              expectedAt: at(minutes), scheduledAt: at(minutes), secondsToArrive: Int(minutes * 60), operatorName: "Southeastern",
              status: nil)
}

/// TfL's plan: Southeastern "towards Cannon Street" from Charlton to Woolwich Dockyard at `departs`, then the 380.
private func loopPlan(departs: Double?) -> TripPlan {
    let train = JourneyLeg(label: "Southeastern", color: "#000", mode: "national-rail", from: "Charlton", to: "Woolwich Dockyard",
                           path: [[charlton.0, charlton.1], [dockyard.0, dockyard.1]], departureTime: departs.map(at),
                           lineName: "Southeastern", directions: ["London Cannon Street"])
    let bus = JourneyLeg(label: "380", color: "#DC241F", mode: "bus", from: "Woolwich Dockyard", to: "Nadine Street",
                         path: [[dockyard.0, dockyard.1], [51.4846, 0.0390]], departureTime: at(28), lineName: "380",
                         directions: ["Belmarsh Prison"])
    return TripPlan(routes: [JourneyRoute(durationMinutes: 22, departureTime: departs.map(at) ?? "", arrivalTime: at(42),
                                          legs: [train, bus], transferNote: "1 change", fare: nil)])
}

private func withTermini<T>(_ body: () throws -> T) rethrows -> T {
    let saved = TripPlan.terminusCoordinates
    defer { TripPlan.terminusCoordinates = saved }
    TripPlan.terminusCoordinates[TripPlan.placeKey("Cannon Street")] = .init(latitude: cannonStreet.0, longitude: cannonStreet.1)
    TripPlan.terminusCoordinates[TripPlan.placeKey("Slade Green")] = .init(latitude: sladeGreen.0, longitude: sladeGreen.1)
    return try body()
}

extension TripPlanning {
@Suite("A rail row belongs to a planner leg by its time, never by a name (R193, Change 194)")
struct RailRowByTimeR193Tests {
    @Test func theFieldCaseTheLoopTrainIsTheRidersNotTheFirstRowNamedLikeIt() throws {
        try withTermini {
            let plan = loopPlan(departs: 20)
            let london = rail(to: "Cannon Street", platform: "1", at: 2.5)    // 09:02, London-bound
            let slade = rail(to: "Slade Green", platform: "2", at: 20.5)       // 09:20, via Woolwich Dockyard
            #expect(plan.route(for: london) == nil, "a London-bound train taken for the loop service by its name")
            #expect(plan.route(for: slade) != nil, "the planned 09:20 is on the board")
            let rows = LeaveBy.rows(departures: [london, slade], plan: plan, hasDestination: true, walk: nil, earliest: nil,
                                    showAll: false, now: base).rows
            let hero = try #require(LeaveBy.heroRow(in: rows, hasDestination: true, plan: plan))
            #expect(hero.departure.destination == "Slade Green" && hero.departure.platform == "2",
                    "hero: \(hero.departure.destination) platform \(hero.departure.platform)")
        }
    }

    @Test func aTrainAtThePlannedTimeHeadingAwayIsRefused() {
        withTermini {
            // A London-bound train a minute after the planned loop service: inside the time window, the wrong way.
            #expect(loopPlan(departs: 20).route(for: rail(to: "Cannon Street", platform: "1", at: 21)) == nil)
        }
    }

    /// D, 09:12: the app's board may show the loop train itself as "London Cannon Street" (09:21, inside the window), and
    /// a westbound Cannon Street train runs in the same minutes. Both END at Cannon Street, so the terminus can't tell
    /// them apart; where they CALL can (the broker's service calls, by Darwin RID).
    @Test func theLoopTrainLabelledCannonStreetIsMatchedByWhereItCalls() throws {
        try withTermini {
            let saved = TripPlan.railCallsByRID
            defer { TripPlan.railCallsByRID = saved }
            var loop = rail(to: "London Cannon Street", platform: "1", at: 21)
            loop.serviceId = "LOOP"
            var west = rail(to: "London Cannon Street", platform: "1", at: 19.5)
            west.serviceId = "WEST"
            TripPlan.railCallsByRID["LOOP"] = ["Woolwich Dockyard", "Woolwich Arsenal", "Plumstead", "Abbey Wood"].map(TripPlan.placeKey)
            TripPlan.railCallsByRID["WEST"] = ["Westcombe Park", "Maze Hill", "Greenwich", "London Bridge", "London Cannon Street"]
                .map(TripPlan.placeKey)
            let plan = loopPlan(departs: 20)
            #expect(plan.route(for: loop) != nil, "calls at Woolwich Dockyard: the planned train, whatever its label")
            #expect(plan.route(for: west) == nil, "does not call at Woolwich Dockyard")
            let rows = LeaveBy.rows(departures: [west, loop], plan: plan, hasDestination: true, walk: nil, earliest: nil,
                                    showAll: false, now: base).rows
            let hero = try #require(LeaveBy.heroRow(in: rows, hasDestination: true, plan: plan))
            #expect(hero.departure.serviceId == "LOOP")
        }
    }

    /// D, 09:25 (reproduced on the 09:22): Charlton's board lists only Cannon Street (platform 1) and Dartford (platform 2)
    /// rows; Darwin's 09:20 loop train, platform 2, calling at Woolwich Dockyard, is the row labelled Dartford. Its calls
    /// decide, whatever the label, with or without its end placed.
    @Test func theLoopTrainLabelledDartfordIsMatchedAndTheCannonStreetRowRefused() throws {
        let savedCalls = TripPlan.railCallsByRID, savedTermini = TripPlan.terminusCoordinates
        defer { TripPlan.railCallsByRID = savedCalls; TripPlan.terminusCoordinates = savedTermini }
        var loop = rail(to: "Dartford", platform: "2", at: 20)
        loop.serviceId = "LOOP2"
        var west = rail(to: "London Cannon Street", platform: "1", at: 21)
        west.serviceId = "WEST2"
        TripPlan.railCallsByRID["LOOP2"] = ["Woolwich Dockyard", "Woolwich Arsenal", "Plumstead", "Abbey Wood", "Belvedere"]
            .map(TripPlan.placeKey)
        TripPlan.railCallsByRID["WEST2"] = ["Westcombe Park", "Maze Hill", "Greenwich", "London Bridge", "London Cannon Street"]
            .map(TripPlan.placeKey)
        let plan = loopPlan(departs: 20)
        for placed in [false, true] {
            TripPlan.terminusCoordinates = placed
                ? [TripPlan.placeKey("Dartford"): .init(latitude: 51.4467, longitude: 0.2188),
                   TripPlan.placeKey("London Cannon Street"): .init(latitude: cannonStreet.0, longitude: cannonStreet.1)]
                : [:]
            #expect(plan.route(for: loop) != nil, "termini placed \(placed): calls at Woolwich Dockyard")
            #expect(plan.route(for: west) == nil, "termini placed \(placed): does not call there")
            let rows = LeaveBy.rows(departures: [loop, west], plan: plan, hasDestination: true, walk: nil, earliest: nil,
                                    showAll: false, now: base).rows
            let hero = try #require(LeaveBy.heroRow(in: rows, hasDestination: true, plan: plan))
            #expect(hero.departure.serviceId == "LOOP2" && hero.departure.platform == "2")
        }
    }

    @Test func callsUnknownAndItsEndNotPlacedIsRefusedNeverMatchedByName() {
        let saved = TripPlan.terminusCoordinates
        defer { TripPlan.terminusCoordinates = saved }
        TripPlan.terminusCoordinates = [:]
        // A westbound "Cannon Street" alone in the planned minutes, before the lookups land: refused, so the hero says
        // NEXT ON YOUR PLAN for a refresh rather than offer the wrong train by its name.
        #expect(loopPlan(departs: 20).route(for: rail(to: "Cannon Street", platform: "1", at: 20)) == nil)
        #expect(loopPlan(departs: 20).route(for: rail(to: "Slade Green", platform: "2", at: 20)) == nil)
    }

    @Test func callsUnknownAndItsEndPlacedTheWayItRunsDecides() {
        withTermini {
            #expect(loopPlan(departs: 20).route(for: rail(to: "Slade Green", platform: "2", at: 20)) != nil)
            // A loop train labelled Cannon Street with no calls yet reads as heading away: refused (blank, not wrong).
            #expect(loopPlan(departs: 20).route(for: rail(to: "Cannon Street", platform: "1", at: 21)) == nil)
        }
    }

    @Test func callMatchingIsByWholeWords() {
        #expect(TripPlan.calls(["London Cannon Street"].map(TripPlan.placeKey), at: "Cannon Street"))
        #expect(TripPlan.calls(["Woolwich Dockyard"].map(TripPlan.placeKey), at: "Woolwich Dockyard"))
        #expect(!TripPlan.calls(["Woolwich Arsenal"].map(TripPlan.placeKey), at: "Woolwich Dockyard"))
        #expect(!TripPlan.calls(["Tonbridge"].map(TripPlan.placeKey), at: "London Bridge"))
        #expect(!TripPlan.calls([], at: "Woolwich Dockyard"))
    }

    @Test func aLateTrainStillMatchesByItsScheduledTime() {
        withTermini {
            // Scheduled 09:20 (the planner's timetabled time), expected 09:31: still the planned train.
            let late = Departure(line: "Southeastern", mode: "national-rail", platform: "2", direction: "", destination: "Slade Green",
                                 expectedAt: at(31), scheduledAt: at(20), secondsToArrive: 1860, operatorName: "Southeastern",
                                 status: "Delayed")
            #expect(loopPlan(departs: 20).route(for: late) != nil)
        }
    }

    @Test func aRailLegWithNoPlannedTimeMatchesNoRow() {
        withTermini {
            let plan = loopPlan(departs: nil)
            #expect(plan.route(for: rail(to: "Cannon Street", platform: "1", at: 2.5)) == nil)
            #expect(plan.route(for: rail(to: "Slade Green", platform: "2", at: 20)) == nil)
        }
    }

    @Test func aTrainOutsideTheWindowIsAnotherTrain() {
        withTermini {
            // The next Slade Green train, 30 minutes on: the same way, not the planned one.
            #expect(loopPlan(departs: 20).route(for: rail(to: "Slade Green", platform: "2", at: 50)) == nil)
        }
    }
}
}

// Change 194 review 1 (Opus, launched by G).
extension TripPlanning {
@Suite("R193 review 1: calls by exact station, slicing, and never following away from a rail board")
struct RailRowByTimeR193Review1Tests {
    /// B1: whole-word containment either way let a near-namesake count: "new eltham" contains "eltham", "catford bridge"
    /// contains "catford" (both Southeastern). A Sidcup-line train calling at New Eltham is not the train to Eltham.
    @Test func aNearNamesakeIsNotTheStation() {
        let keys = { (names: [String]) in TripPlan.callsAfter(names.map { RailCall(name: $0) } , boarding: "Lewisham") ?? [] }
        #expect(!TripPlan.calls(keys(["Lewisham", "Hither Green", "Lee", "Mottingham", "New Eltham", "Sidcup"]), at: "Eltham"))
        #expect(!TripPlan.calls(keys(["Lewisham", "Ladywell", "Catford Bridge", "Lower Sydenham"]), at: "Catford"))
        #expect(TripPlan.calls(keys(["Lewisham", "Blackheath", "Kidbrooke", "Eltham", "Falconwood"]), at: "Eltham"))
        #expect(TripPlan.calls(keys(["Lewisham", "London Bridge", "London Cannon Street"]), at: "Cannon Street"), "London dropped")
    }

    @Test func aStationCodeMatchesWhenBothSidesHaveOne() {
        let calls = TripPlan.callsAfter([RailCall(name: "Charlton", crs: "CTN"), RailCall(name: "Woolwich Dockyard", crs: "WWD")],
                                        boarding: "Charlton", crs: "CTN") ?? []
        #expect(TripPlan.calls(calls, at: "Woolwich Dockyard Rail Station", crs: "WWD"), "the code agrees though the names differ")
        #expect(!TripPlan.calls(calls, at: "Woolwich Arsenal", crs: "WWA"))
    }

    /// S3: when the boarding station is not in the list, the whole list included stops the train had already called at
    /// (a London-bound train that called at Woolwich Dockyard before Charlton matched). Not found: calls unknown.
    @Test func callsAreOnlyThoseAfterTheBoardingStationAndUnknownWhenItIsMissing() {
        let west = [RailCall(name: "Woolwich Dockyard"), RailCall(name: "Charlton"), RailCall(name: "London Bridge")]
        #expect(TripPlan.callsAfter(west, boarding: "Charlton").map { TripPlan.calls($0, at: "Woolwich Dockyard") } == false)
        #expect(TripPlan.callsAfter([RailCall(name: "Woolwich Dockyard"), RailCall(name: "London Bridge")], boarding: "Charlton") == nil)
        // A cancelled call is not a call; a train ending at the rider's stop calls there.
        let cancelled = [RailCall(name: "Charlton"), RailCall(name: "Woolwich Dockyard", cancelled: true), RailCall(name: "Plumstead")]
        #expect(TripPlan.callsAfter(cancelled, boarding: "Charlton").map { TripPlan.calls($0, at: "Woolwich Dockyard") } == false)
        let ending = [RailCall(name: "Charlton"), RailCall(name: "Woolwich Dockyard")]
        #expect(TripPlan.callsAfter(ending, boarding: "Charlton").map { TripPlan.calls($0, at: "Woolwich Dockyard") } == true)
    }

    /// B2: on the refresh that loads the plan no rail row matches yet (no calls, no termini), and the board moved to the
    /// planner's boarding stop id (910GCHARLTN), whose legacy board is empty: "No departures", stuck. A board that lists
    /// the leg's line, or a leg that starts at this very station, is never left.
    @Test func aRailBoardThatListsTheLegsLineIsNeverLeft() throws {
        let saved = TripPlan.terminusCoordinates
        defer { TripPlan.terminusCoordinates = saved }
        TripPlan.terminusCoordinates = [:]
        let here = Station(id: "CTN", name: "Charlton", lat: charlton.0, lon: charlton.1)
        let plan = loopPlan(departs: 20)
        let leg = try #require(plan.routes.first?.legs.first { !$0.isWalking })
        var fromNaPTAN = leg
        fromNaPTAN.fromId = "910GCHARLTN"
        let board = [rail(to: "London Cannon Street", platform: "1", at: 19), rail(to: "Dartford", platform: "2", at: 20)]
        #expect(!LeaveBy.followsPlannerBoardingStop(departures: board, plan: plan, leg: fromNaPTAN, station: here))
        #expect(!LeaveBy.followsPlannerBoardingStop(departures: [], plan: plan, leg: fromNaPTAN, station: here),
                "the leg starts here: stay, even with nothing listed yet")
        // A different stop with nothing of the leg's line on this board: follow, as before.
        var elsewhere = fromNaPTAN
        elsewhere.from = "Woolwich Arsenal"
        elsewhere.fromId = "910GWOLWXR"
        #expect(LeaveBy.followsPlannerBoardingStop(departures: [], plan: plan, leg: elsewhere, station: here))
    }

    /// Review 2 (M): a saved route's preset plan is resolved once and not re-planned while the app is open, so after its
    /// 09:20 has gone no later train was ever within the planned minutes, and the hero said NEXT ON YOUR PLAN for every
    /// train. A train whose calls are known and include the leg's alighting station serves the leg at any time.
    @Test func aLaterTrainThatCallsAtTheStopServesAPlanWhoseTrainHasGone() {
        let savedCalls = TripPlan.railCallsByRID
        defer { TripPlan.railCallsByRID = savedCalls }
        let plan = loopPlan(departs: 20)                       // the preset's 09:20, long gone at 09:25
        var next = rail(to: "Slade Green", platform: "2", at: 35)
        next.serviceId = "NEXT"
        TripPlan.railCallsByRID["NEXT"] = ["Woolwich Dockyard", "Woolwich Arsenal", "Plumstead"].map(TripPlan.placeKey)
        #expect(plan.route(for: next) != nil, "the 09:35 calls at Woolwich Dockyard: it serves the leg")
        var unknown = rail(to: "Slade Green", platform: "2", at: 35)
        unknown.serviceId = "UNKNOWN"
        #expect(plan.route(for: unknown) == nil, "calls unknown and outside the planned minutes: not taken")
        var skips = rail(to: "Slade Green", platform: "2", at: 35)
        skips.serviceId = "SKIPS"
        TripPlan.railCallsByRID["SKIPS"] = ["Woolwich Arsenal", "Plumstead"].map(TripPlan.placeKey)
        #expect(plan.route(for: skips) == nil, "does not call at Woolwich Dockyard")
    }

    /// Review 2 (M, N1): the two stay rules are for National Rail legs only. A bus leg "from Charlton Station" (the 486's
    /// stop, place key "charlton") must still move the board off Charlton rail station; a plan boarding at Nadine Street
    /// Stop M must still move off Stop L although L lists a 486 (to Bexleyheath). Both followed before Change 194.
    @Test func busLegsStillFollowThePlannersStop() throws {
        func busLeg(from: String, fromId: String) -> JourneyLeg {
            JourneyLeg(label: "486", color: "#DC241F", mode: "bus", from: from, to: "North Greenwich",
                       path: [[51.4868, 0.0320], [51.5005, 0.0045]], departureTime: at(20), lineName: "486",
                       directions: ["North Greenwich"], fromId: fromId)
        }
        func plan(_ leg: JourneyLeg) -> TripPlan {
            TripPlan(routes: [JourneyRoute(durationMinutes: 20, departureTime: at(20), arrivalTime: at(40), legs: [leg],
                                           transferNote: "", fare: nil)])
        }
        let ctn = Station(id: "CTN", name: "Charlton", lat: charlton.0, lon: charlton.1)
        let fromStation = busLeg(from: "Charlton Station", fromId: "490005183E")
        #expect(LeaveBy.followsPlannerBoardingStop(departures: [rail(to: "London Cannon Street", platform: "1", at: 19)],
                                                   plan: plan(fromStation), leg: fromStation, station: ctn),
                "a bus stop named after the station is another stop: follow it")
        let stopL = Station(id: "490010146L", name: "Nadine Street", lat: 51.4846, lon: 0.0390)
        let atM = busLeg(from: "Nadine Street", fromId: "490010146N")
        let bexleyheath = Departure(line: "486", mode: "bus", platform: "L", direction: "", destination: "Bexleyheath",
                                    expectedAt: at(18), scheduledAt: at(18), secondsToArrive: 1080, operatorName: nil, status: nil)
        #expect(LeaveBy.followsPlannerBoardingStop(departures: [bexleyheath], plan: plan(atM), leg: atM, station: stopL),
                "Stop L's 486 runs the other way: move to Stop M")
    }
}
}
