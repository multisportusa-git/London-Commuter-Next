import Foundation
import Testing
@testable import Domain

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private func at(_ seconds: Double, from base: Date = Date(timeIntervalSince1970: 1_791_590_100)) -> String {
    iso.string(from: base.addingTimeInterval(seconds))
}
private let base = Date(timeIntervalSince1970: 1_791_590_100)

private func dep(_ line: String, to destination: String, in seconds: Double, direction: String = "", status: String? = nil,
                 platform: String = "1") -> Departure {
    Departure(line: line, mode: "tube", platform: platform, direction: direction, destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: status)
}

/// Charlton (51.4866, 0.0314) eastwards to Woolwich Arsenal on Southeastern, then the Elizabeth line west.
private func route(boardIn seconds: Double, line: String = "Southeastern", directions: [String]? = ["Dartford"],
                   arriveIn arrive: Double = 3600, walkFirst: Int = 5) -> JourneyRoute {
    JourneyRoute(durationMinutes: 58, departureTime: at(seconds - Double(walkFirst) * 60), arrivalTime: at(arrive),
                 legs: [
                    JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: walkFirst),
                    JourneyLeg(label: line, color: "#000", mode: "national-rail", from: "Charlton", to: "Woolwich Arsenal",
                               path: [[51.4866, 0.0314], [51.4900, 0.0690]], departureTime: at(seconds), lineName: line,
                               directions: directions, fromLat: 51.4866, fromLon: 0.0314, toLat: 51.4900, toLon: 0.0690),
                    JourneyLeg(label: "Elizabeth line", color: "#6950a1", mode: "elizabeth-line"),
                 ],
                 transferNote: "1 change", fare: JourneyFare(totalPence: 370, display: "£3.70", chargeLevel: "Peak",
                                                             peakPence: 370, offPeakPence: 300, zones: "1-3"))
}

/// `TripPlan.terminusCoordinates` is shared static state: `terminusHeadingAway` writes it while any
/// `route(for:)` caller reads it, so these two suites run one at a time (a trait on one suite
/// would not hold back the other). S5 moves the dictionary into a store.
@Suite("Trip planning", .serialized) enum TripPlanning {}

extension TripPlanning {
@Suite("LeaveBy")
struct LeaveByTests {
    let walk = WalkEstimate(seconds: 600, metres: 670, routed: true)

    @Test func walkEstimate() {
        #expect(walk.minutes == 10 && walk.isWalkable && walk.distanceLabel == "670 m")
        #expect(WalkEstimate(seconds: 30, metres: 1450, routed: false).minutes == 1)
        #expect(WalkEstimate(seconds: 30, metres: 1450, routed: false).distanceLabel == "1.4 km" ||
                WalkEstimate(seconds: 30, metres: 1450, routed: false).distanceLabel == "1.5 km")
        #expect(!WalkEstimate(seconds: 46 * 60, metres: 4000, routed: true).isWalkable)
    }

    @Test func reachFromWalk() {
        let deps = [dep("Jubilee", to: "Stratford", in: 300), dep("Jubilee", to: "Stratford", in: 700),
                    dep("Jubilee", to: "Stratford", in: 900), dep("Jubilee", to: "Stratford", in: 1500)]
        let r = LeaveBy.rows(departures: deps, plan: .empty, hasDestination: false, walk: walk, earliest: nil,
                             showAll: false, now: base).rows
        // The 300 s train is too tight; it is kept as "just missed" ahead of the first catchable.
        #expect(r.count == 4)
        guard case .tooTight = r[0].reach else { Issue.record("first should be too tight"); return }
        guard case .leaveNow = r[1].reach else { Issue.record("second: leave now"); return }
        guard case .leave = r[2].reach else { Issue.record("third: leave by"); return }
        #expect(r[1].isCatchable && !r[0].isCatchable)
    }

    /// E13 (2026-10-14): these used to be trimmed to the last one ahead of the first catchable, so at Woolwich Arsenal on
    /// a 40-minute walk the 09:11-09:13 trains were not listed at all. A train the walk can't make stays on the board,
    /// muted, as "Too tight"; only trains that have really gone are trimmed (see LegacyBoardSafetyTests).
    @Test func unreachableTrainsStayListed() {
        let deps = [dep("Jubilee", to: "Stratford", in: 60), dep("Jubilee", to: "Stratford", in: 120, platform: "2"),
                    dep("Jubilee", to: "Stratford", in: 1500)]
        let r = LeaveBy.rows(departures: deps, plan: .empty, hasDestination: false, walk: walk, earliest: nil,
                             showAll: false, now: base).rows
        #expect(r.count == 3, "the two trains the 10 minute walk can't make are still listed, in time order")
        #expect(!r[0].isCatchable && !r[1].isCatchable && r[2].isCatchable)
        let all = LeaveBy.rows(departures: deps, plan: .empty, hasDestination: false, walk: walk, earliest: nil,
                               showAll: true, now: base).rows
        #expect(all.count == 3)
    }

    /// Field test 2026-10-13 (Change 94, F1): at Pontoon Dock, 40 m from the platform, the train due now was
    /// "too tight" and trimmed, so JB could not pick the train he was boarding.
    @Test func atTheStopTheVehicleInFrontIsBoardable() {
        let near = WalkEstimate(seconds: 39, metres: 40, routed: false, atStop: true)
        let deps = [dep("DLR", to: "Bank", in: -150), dep("DLR", to: "Bank", in: -45), dep("DLR", to: "Bank", in: 30),
                    dep("DLR", to: "Woolwich Arsenal", in: 110), dep("DLR", to: "Bank", in: 400)]
        let r = LeaveBy.rows(departures: deps, plan: .empty, hasDestination: false, walk: near, earliest: nil,
                             showAll: false, now: base).rows
        #expect(r.count == 5, "one gone row (the 150 s one) is kept as the last that left, and there is no longer run to trim")
        guard case .tooTight = r[0].reach else { Issue.record("left 150 s ago: gone"); return }
        guard case .boardNow = r[1].reach else { Issue.record("due 45 s ago: may still be at the stop"); return }
        guard case .boardNow = r[2].reach else { Issue.record("due in 30 s: board now"); return }
        guard case .boardNow = r[3].reach else { Issue.record("due in 110 s: board now"); return }
        guard case .wait = r[4].reach else { Issue.record("due in 400 s: wait"); return }
        #expect(r[1].isCatchable && r[1].isAtStopReach && r[1].isBoardNow && !r[0].isCatchable)
        let hero = LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty)
        #expect(hero?.id == r[1].id, "the hero is the one in front of you, not the next catchable on foot")
    }

    @Test func atStopRadiusFollowsAccuracy() {
        #expect(WalkEstimate.isAtStop(distance: 40, accuracy: 10))
        #expect(WalkEstimate.isAtStop(distance: 140, accuracy: 65))
        #expect(!WalkEstimate.isAtStop(distance: 200, accuracy: 65))
        #expect(WalkEstimate.isAtStop(distance: 200, accuracy: 250), "a poor fix widens the radius")
        #expect(!WalkEstimate.isAtStop(distance: 400, accuracy: 2000), "capped at 300 m")
        // Off the stop the old maths holds: 60 s walk + 60 s buffer makes a train due in 90 s too tight.
        let walking = WalkEstimate(seconds: 60, metres: 200, routed: false)
        let r = LeaveBy.rows(departures: [dep("DLR", to: "Bank", in: 90), dep("DLR", to: "Bank", in: 600)], plan: .empty,
                             hasDestination: false, walk: walking, earliest: nil, showAll: false, now: base).rows
        guard case .tooTight = r[0].reach else { Issue.record("walking: too tight"); return }
    }

    @Test func duplicatesFromHubRemovedAndCancelled() {
        let d = dep("Jubilee", to: "Stratford", in: 1200)
        let c = dep("Jubilee", to: "Stanmore", in: 1300, status: "Cancelled")
        let r = LeaveBy.rows(departures: [d, d, c], plan: .empty, hasDestination: false, walk: nil, earliest: nil,
                             showAll: false, now: base).rows
        #expect(r.count == 2 && r[1].isCancelled && !r[1].isCatchable)
        guard case .unknown = r[0].reach else { Issue.record("no walk: unknown"); return }
    }

    @Test func beforeArrivalOnAChangeBoard() {
        let deps = [dep("Elizabeth line", to: "Paddington", in: 300), dep("Elizabeth line", to: "Paddington", in: 400),
                    dep("Elizabeth line", to: "Paddington", in: 500), dep("Elizabeth line", to: "Paddington", in: 600)]
        let r = LeaveBy.rows(departures: deps, plan: .empty, hasDestination: false, walk: walk,
                             earliest: base.addingTimeInterval(10_000), showAll: false, now: base).rows
        #expect(r.count == 3, "nothing reachable yet: the last three show the pattern")
    }

    @Test func tripMatchingAndFallback() {
        // R193 (Change 194): a National Rail row is the plan's train at its time and the way it runs (Dartford placed).
        let saved = TripPlan.terminusCoordinates
        defer { TripPlan.terminusCoordinates = saved }
        TripPlan.terminusCoordinates[TripPlan.placeKey("Dartford")] = .init(latitude: 51.4467, longitude: 0.2188)
        let plan = TripPlan(routes: [route(boardIn: 900)])
        let dartford = Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "",
                                 destination: "Dartford", expectedAt: at(900), scheduledAt: at(900), secondsToArrive: 900,
                                 operatorName: "Southeastern", status: nil)
        let other = dep("Jubilee", to: "Stanmore", in: 800)
        let res = LeaveBy.rows(departures: [other, dartford], plan: plan, hasDestination: true, walk: walk, earliest: nil,
                               showAll: false, now: base)
        #expect(!res.unmatchedFallback && res.rows.count == 1 && res.rows[0].route != nil)
        let none = LeaveBy.rows(departures: [other], plan: plan, hasDestination: true, walk: walk, earliest: nil,
                                showAll: false, now: base)
        #expect(none.unmatchedFallback && none.rows.count == 1)
    }

    @Test func bestGetsYouThereFirst() {
        let early = route(boardIn: 900, arriveIn: 4000)
        let late = route(boardIn: 1200, arriveIn: 4000)
        let plan = TripPlan(routes: [early, late])
        let r = [
            LeaveBy.Row(departure: dep("Southeastern", to: "Dartford", in: 900), route: early, expected: base.addingTimeInterval(900),
                        reach: .leave(base), isCancelled: false),
            LeaveBy.Row(departure: dep("Southeastern", to: "Dartford", in: 1200), route: late, expected: base.addingTimeInterval(1200),
                        reach: .leave(base), isCancelled: false),
        ]
        #expect(LeaveBy.best(in: r, requireRoute: true, hasDestination: true, plan: plan)?.id == r[0].id)
        #expect(LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: plan)?.id == r[0].id)
        #expect(LeaveBy.best(in: [], requireRoute: false, hasDestination: true, plan: plan) == nil)
    }

    /// Change 202 (R285): Leave-by places the rider (walk, "At the stop", BOARD NOW) only from a fresh, precise fix
    /// with permission; anything else is "location off / approximate / unavailable", never a confident answer.
    @Test func leaveByUsesOnlyATrustedFix() {
        func fix(acc: Double, age: TimeInterval, lat: Double = 51.4866, lon: Double = 0.0314) -> LocationFix {
            LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: acc,
                       verticalAccuracy: -1, timestamp: base.addingTimeInterval(-age))
        }
        let good = fix(acc: 20, age: 5)
        #expect(LeaveByFix.problem(good, permission: .allowed, precise: true, now: base) == nil)
        #expect(LeaveByFix.problem(fix(acc: 65, age: 5), permission: .allowed, precise: true, now: base) == nil,
                "the legacy manager asks for 100 m fixes: a 65 m wifi fix at home still gives the walk")
        #expect(LeaveByFix.problem(good, permission: .off, precise: true, now: base) == .off, "revoked: the old fix is not used")
        #expect(LeaveByFix.problem(good, permission: .off, precise: true, now: base) == .off)
        #expect(LeaveByFix.problem(nil, permission: .off, precise: true, now: base) == .off)
        #expect(LeaveByFix.problem(good, permission: .allowed, precise: false, now: base) == .approximate,
                "Precise Location off: a fuzzed point")
        #expect(LeaveByFix.problem(nil, permission: .allowed, precise: true, now: base) == .unavailable)
        #expect(LeaveByFix.problem(good, permission: .notAsked, precise: true, now: base) == .unavailable)
        #expect(LeaveByFix.problem(fix(acc: 20, age: 90), permission: .allowed, precise: true, now: base) == nil,
                "stationary, last fix 90 s old: the walk is still shown (the legacy manager takes one fix per screen poll)")
        #expect(LeaveByFix.problem(fix(acc: 20, age: 121), permission: .allowed, precise: true, now: base) == .unavailable,
                "older than 2 min (no signal in the station): no age-less walk")
        #expect(LeaveByFix.problem(fix(acc: 20, age: -130), permission: .allowed, precise: true, now: base) == .unavailable,
                "stamped 2 min in the future (the clock moved)")
        #expect(LeaveByFix.problem(fix(acc: 300, age: 5), permission: .allowed, precise: true, now: base) == .unavailable,
                "a 300 m fix gave BOARD NOW up to 300 m from the stop")
        #expect(LeaveByFix.problem(fix(acc: -1, age: 5), permission: .allowed, precise: true, now: base) == .unavailable,
                "iOS marks the fix invalid")
        #expect(LeaveByFix.problem(fix(acc: 20, age: 5, lat: 0, lon: 0), permission: .allowed, precise: true, now: base)
                == .unavailable, "(0, 0) is not a place")
        #expect(LeaveByFix.problem(fix(acc: 20, age: 5, lat: .nan, lon: 0.03), permission: .allowed, precise: true, now: base)
                == .unavailable)
        // "At the stop" / BOARD NOW needs a fix under 30 s old (plan decision 3), the walk one under 2 min.
        #expect(LeaveByFix.mayPlaceAtStop(good, now: base))
        #expect(!LeaveByFix.mayPlaceAtStop(fix(acc: 20, age: 31), now: base), "31 s old: no BOARD NOW from it")
        #expect(!LeaveByFix.mayPlaceAtStop(fix(acc: 20, age: -31), now: base))
        #expect(!LeaveByFix.mayPlaceAtStop(nil, now: base))
        // The trusted fix is the input to the walk: an untrusted one gives none (so no "At the stop", no BOARD NOW).
        #expect(LeaveByFix.trusted(fix(acc: 300, age: 5), permission: .allowed, precise: true, now: base) == nil)
        #expect(LeaveByFix.trusted(good, permission: .allowed, precise: true, now: base) == good)
        #expect(LeaveByFix.note(.off) == "location off")
        #expect(LeaveByFix.note(.approximate) == "location approximate")
        #expect(LeaveByFix.note(.unavailable) == "location unavailable")
    }
}

@Suite("TripPlan")
struct TripPlanTests {
    @Test func keys() {
        #expect(TripPlan.lineKey("Elizabeth line") == "elizabeth")
        #expect(TripPlan.lineKey("Hammersmith & City") == "hammersmith and city")
        #expect(TripPlan.lineKey("Waterloo-City") == "waterloo city")
        #expect(TripPlan.placeKey("Stratford International DLR Station") == TripPlan.placeKey("Stratford Intl"))
        #expect(TripPlan.placeKey("London Cannon Street") == TripPlan.placeKey("Cannon St"))
        #expect(TripPlan.placeKey("Rainham (Kent)") == "rainham")
    }

    @Test func headings() {
        let east = JourneyLeg(label: "x", color: "", path: [[51.5, 0.0], [51.5, 0.1]])
        #expect(TripPlan.headings(of: east) == ["eastbound"])
        let southEast = JourneyLeg(label: "x", color: "", path: [[51.53, -0.13], [51.505, -0.086]])
        #expect(Set(TripPlan.headings(of: southEast)) == ["eastbound", "southbound"])
        #expect(TripPlan.headings(of: JourneyLeg(label: "x", color: "")).isEmpty)
    }

    @Test func routeForDeparture() {
        let plan = TripPlan(routes: [route(boardIn: 900)])
        #expect(plan.hasDirectionData)
        let right = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "", destination: "Dartford",
                              expectedAt: at(900), scheduledAt: at(900), secondsToArrive: 0, operatorName: nil, status: nil)
        // R193 (Change 194): a National Rail row is matched by its time and the way it runs (its end placed, as
        // LeaveByModel geocodes it), never by its name alone.
        #expect(plan.route(for: right) == nil, "Dartford not yet placed: refused, not guessed")
        let saved = TripPlan.terminusCoordinates
        defer { TripPlan.terminusCoordinates = saved }
        TripPlan.terminusCoordinates[TripPlan.placeKey("Dartford")] = .init(latitude: 51.4467, longitude: 0.2188)
        #expect(plan.route(for: right) != nil)
        let wrongWay = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "Westbound",
                                 destination: "Dartford", expectedAt: at(900), scheduledAt: at(900), secondsToArrive: 0,
                                 operatorName: nil, status: nil)
        #expect(plan.route(for: wrongWay) == nil, "a westbound train is never the way east")
        let elsewhere = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "",
                                  destination: "Cannon Street", expectedAt: at(900), scheduledAt: at(900), secondsToArrive: 0,
                                  operatorName: nil, status: nil)
        #expect(plan.route(for: elsewhere) == nil)
        // Change 152 (R91): line-only used to take this. A train with no direction whose terminus we can't place is
        // not guessed to be the way (and Cannon Street is west of a leg that goes east, so it never would be).
        #expect(plan.route(for: elsewhere, lineOnly: true) == nil)
        #expect(TripPlan.empty.services.isEmpty)
    }

    /// Field test 2026-10-13 (Change 96): the Commute hero showed the 486 to Bexleyheath for a leg to North
    /// Greenwich, because nothing matched and the line-only fallback took any 486.
    @Test func busTheOtherWayIsNeverTheLeg() {
        let leg = JourneyRoute(durationMinutes: 20, departureTime: at(600), arrivalTime: at(1800), legs: [
            JourneyLeg(label: "486", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "North Greenwich",
                       path: [[51.4887, 0.0304], [51.5005, 0.0045]], departureTime: at(600), lineName: "486",
                       directions: ["North Greenwich Station"]),
        ], transferNote: "", fare: nil)
        let plan = TripPlan(routes: [leg])
        func bus(_ to: String) -> Departure {
            Departure(line: "486", mode: "bus", platform: "M", direction: "", destination: to,
                      expectedAt: at(600), scheduledAt: at(600), secondsToArrive: 600, operatorName: nil, status: nil)
        }
        #expect(plan.route(for: bus("North Greenwich")) != nil)
        #expect(plan.route(for: bus("Bexleyheath, Town Centre")) == nil)
        #expect(plan.route(for: bus("Bexleyheath, Town Centre"), lineOnly: true) == nil,
                "a bus's destination is the end of its route: another one is the other way")
        let r = LeaveBy.rows(departures: [bus("Bexleyheath, Town Centre")], plan: plan, hasDestination: true, walk: nil,
                             earliest: nil, showAll: false, now: base)
        #expect(r.unmatchedFallback && r.rows.allSatisfy { $0.route == nil }, "shown as not this trip, never as the hero")
    }

    @Test func busStopSaysWhichSideOfTheRoad() {
        var stop = Station(id: "490010146N", name: "Nadine Street", modes: ["bus"])
        #expect(stop.sideLabel == nil)
        stop.stopLetter = "M"; stop.towards = "North Greenwich"; stop.heading = "W"
        #expect(stop.sideLabel == "Stop M · towards North Greenwich", "R126: the sign alone, never with TfL's compass point")
        stop.towards = nil
        #expect(stop.sideLabel == "Stop M · W", "no sign: the compass point stays")
        stop.towards = "North Greenwich"
        let json = #"{"id":"490011853W","name":"Millennium Leisure Park East","stopLetter":"W","towards":"North Greenwich","heading":"NW"}"#
        let decoded = try? JSONDecoder().decode(Station.self, from: Data(json.utf8))
        #expect(decoded?.sideLabel == "Stop W · towards North Greenwich")
    }

    @Test func terminusHeadingAway() {
        let plan = TripPlan(routes: [route(boardIn: 900, directions: nil)])
        TripPlan.terminusCoordinates[TripPlan.placeKey("Barnehurst West Test")] = Coordinate(latitude: 51.49, longitude: -0.3)
        let away = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "",
                             destination: "Barnehurst West Test", expectedAt: at(900), scheduledAt: at(900), secondsToArrive: 0,
                             operatorName: nil, status: nil)
        #expect(plan.route(for: away) == nil)
        TripPlan.terminusCoordinates[TripPlan.placeKey("Barnehurst West Test")] = nil
    }

    @Test func arrivalShiftsWithTheTrain() {
        let r = route(boardIn: 900, arriveIn: 3600)
        let plan = TripPlan(routes: [r])
        let later = dep("Southeastern", to: "Dartford", in: 1020)
        let a = plan.arrival(for: later, route: r)!
        #expect(a.date == base.addingTimeInterval(3720))
        #expect(!a.approximate)
        let muchLater = dep("Southeastern", to: "Dartford", in: 1500)
        #expect(plan.arrival(for: muchLater, route: r)!.approximate, "with a change, a big shift is approximate")
        #expect(r.plannedBoarding == base.addingTimeInterval(900))
        let oldBroker = JourneyRoute(durationMinutes: 10, departureTime: at(0), arrivalTime: at(600),
                                     legs: [JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: 4),
                                            JourneyLeg(label: "Jubilee", color: "")], transferNote: "")
        #expect(oldBroker.plannedBoarding == base.addingTimeInterval(240))
    }
}
}

@Suite("Models")
struct ModelTests {
    @Test func tolerantDepartureDecode() throws {
        let json = #"{"line":"Jubilee","mode":"tube","platform":"3","destination":"Stanmore Underground Station","expectedAt":"2026-10-11T02:26:00Z","secondsToArrive":360,"operator":"TfL"}"#
        let d = try JSONDecoder().decode(Departure.self, from: Data(json.utf8))
        #expect(d.scheduledAt == d.expectedAt && d.direction.isEmpty && d.operatorName == "TfL")
        #expect(d.destinationWithDirection == "Stanmore")
        #expect(d.id == "Jubilee-3-Stanmore Underground Station-2026-10-11T02:26:00Z")
        #expect(d.lateSeconds == 0 && !d.isDelayed && d.liveSecondsToArrive(now: Date()) >= 0)
    }

    @Test func directions() {
        let names = ["Northbound": "NB", "Southbound": "SB", "Eastbound": "EB", "Westbound": "WB", "Inner Rail": "IR",
                     "Outer Rail": "OR", "Clockwise": "CW", "Anti-Clockwise": "ACW", "": "", "Up": "Up"]
        for (full, short) in names {
            let d = Departure(line: "x", mode: "tube", platform: "", direction: full, destination: "Bank Station",
                              expectedAt: at(0), scheduledAt: at(0), secondsToArrive: 0, operatorName: nil, status: nil)
            #expect(d.directionAbbreviation == short)
            #expect(d.destinationWithDirection == (short.isEmpty ? "Bank" : "Bank · \(short)"))
        }
    }

    @Test func delay() {
        let d = Departure(line: "x", mode: "national-rail", platform: "", direction: "", destination: "x",
                          expectedAt: at(300), scheduledAt: at(0), secondsToArrive: 0, operatorName: nil, status: nil)
        #expect(d.lateSeconds == 300 && d.isDelayed)
    }

    @Test func cardinal() {
        let a = Coordinate(latitude: 51.5, longitude: 0)
        #expect(CardinalDirection.between(a, Coordinate(latitude: 51.6, longitude: 0)) == .north)
        #expect(CardinalDirection.between(a, Coordinate(latitude: 51.4, longitude: 0)) == .south)
        #expect(CardinalDirection.between(a, Coordinate(latitude: 51.5, longitude: 0.1)) == .east)
        #expect(CardinalDirection.between(a, Coordinate(latitude: 51.5, longitude: -0.1)) == .west)
        #expect(CardinalDirection.between(a, a) == nil)
        #expect(CardinalDirection.west.label == "Westbound" && CardinalDirection.north.abbreviation == "NB")
        #expect(CardinalDirection.south.label == "Southbound" && CardinalDirection.east.abbreviation == "EB")
    }

    @Test func legsAndFares() {
        let leg = route(boardIn: 0).legs[1]
        #expect(leg.directionAbbreviation == "[EB]")
        #expect(leg.coordinates.count == 2 && !leg.isWalking)
        #expect(JourneyLeg(label: "x", color: "").directionAbbreviation.isEmpty)
        let fare = route(boardIn: 0).fare!
        #expect(fare.shortText == "£3.70" && fare.detailText == "Peak · off-peak £3.00 · zones 1-3")
    }

    @Test func railCallTimes() {
        let c = RailCall(name: "Charlton", scheduledDeparture: at(0), expectedDeparture: at(60))
        #expect(c.actualTime == nil && c.bestTime == base.addingTimeInterval(60))
        let done = RailCall(name: "Charlton", scheduledArrival: at(0), actualArrival: at(30))
        #expect(done.actualTime == base.addingTimeInterval(30))
    }

    @Test func stations() {
        let s = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314, distanceM: 670)
        #expect(s.coordinate != nil && s.walkMinutes == 9)
        #expect(Station(id: "x", name: "x").coordinate == nil && Station(id: "x", name: "x").walkMinutes == nil)
        #expect(Route(origin: s).destination == nil)
        #expect(LineStation(id: "a", name: "a", lat: 0, lon: 0).coordinate == nil)
        #expect(Disruption(category: "Minor", description: "x").id == "Minor-x")
        #expect(VehicleCall(stopId: "a", stopName: "b", expectedAt: "c").stopName == "b")
    }
}

@Suite("Formatting")
struct FormattingTests {
    @Test func parsing() {
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-11T02:26:00Z") != nil)
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-11T02:26:00.123Z") != nil)
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-04T17:46:00") == ISO8601DateFormatter().date(from: "2026-10-04T16:46:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "soon") == nil)
        #expect(DepartureFormatting.clockTime(fromISO8601: "soon") == "soon")
        #expect(DepartureFormatting.clockTime(fromISO8601: "2026-10-11T02:26:00Z").count == 5)
        #expect(DepartureFormatting.clockTime(from: base).count == 5)
        #expect(DepartureFormatting.minutesLabel(secondsToArrive: 59) == "DUE")
        #expect(DepartureFormatting.minutesLabel(secondsToArrive: 300) == "5M")
    }

    @Test func platforms() {
        #expect(PlatformFormatting.cleanPlatform("Westbound - Platform 3") == "3")
        #expect(PlatformFormatting.cleanPlatform("9A") == "9A")
        #expect(PlatformFormatting.cleanPlatform("outbound") == "")
        #expect(PlatformFormatting.cleanPlatform(" Platform 2 ") == "2")
        // TfL's "null" placeholder at some bus stops is no platform (Change 59).
        #expect(PlatformFormatting.cleanPlatform("null") == "")
        #expect(PlatformFormatting.announced("NULL") == "" && PlatformFormatting.announced("4") == "4")
        let json = #"{"line":"486","mode":"bus","platform":"null","destination":"Bexleyheath","expectedAt":"2026-10-12T01:52:00+01:00","secondsToArrive":1500}"#
        let row = try? JSONDecoder().decode(Departure.self, from: Data(json.utf8))
        #expect(row?.platform == "")
    }

    @Test func stationNames() {
        #expect(lcDisplayName("Liverpool Street Underground Station") == "Liverpool Street")
        #expect(lcDisplayName("Stratford") == "Stratford")
        #expect(StationSearchCleanup.isNationalRailCRS("CTN") && !StationSearchCleanup.isNationalRailCRS("HUBLBG"))
        #expect(StationSearchCleanup.isBoardStation(Station(id: "CTN", name: "Charlton")))
        #expect(StationSearchCleanup.isBoardStation(Station(id: "490001058F", name: "x", modes: ["bus"])))
        #expect(!StationSearchCleanup.isBoardStation(Station(id: "930GGNP", name: "x")))
        #expect(StationSearchCleanup.isBoardStation(Station(id: "940GZZLULNB", name: "x")))
    }

    @Test func heading() {
        let a = Coordinate(latitude: 51.5, longitude: 0)
        #expect(abs(Heading.bearing(a, Coordinate(latitude: 51.5, longitude: 0.1)) - 90) < 1)
    }
}

@Suite("Commute direction")
struct CommuteDirectionTests {
    let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    let work = Station(id: "LST", name: "Liverpool Street", lat: 51.5178, lon: -0.0823)

    @Test func locationFirst() {
        let nearHome = LocationFix(latitude: 51.487, longitude: 0.031)
        #expect(CommuteResolver.autoDirection(now: base, location: nearHome, home: home, work: work) == (.toWork, "You're near home"))
        let nearWork = LocationFix(latitude: 51.517, longitude: -0.082)
        #expect(CommuteResolver.autoDirection(now: base, location: nearWork, home: home, work: work) == (.toHome, "You're near work"))
        let between = LocationFix(latitude: 51.505, longitude: -0.04)
        #expect(CommuteResolver.autoDirection(now: base, location: between, home: home, work: work).1.hasPrefix("You're nearer"))
        let homeSide = LocationFix(latitude: 51.495, longitude: 0.0)
        #expect(CommuteResolver.autoDirection(now: base, location: homeSide, home: home, work: work) == (.toWork, "You're nearer home"))
    }

    @Test func timeOfDay() {
        func at(_ hour: Int) -> (CommuteDirection, String) {
            CommuteResolver.autoDirection(now: Clock(fixed: base, hourOverride: hour).now(), location: nil, home: home, work: work)
        }
        #expect(at(8) == (.toWork, "Morning") && at(14) == (.toHome, "Afternoon") && at(19) == (.toHome, "Evening"))
        #expect(at(2) == (.toHome, "Late night"))
        #expect(CommuteDirection.toWork.flipped == .toHome && CommuteDirection.toHome.title == "HOME")
        #expect(CommuteDirection.toWork.title == "TO WORK" && CommuteDirection.toHome.flipped == .toWork)
    }
}

@Suite("DebugLaunch")
struct DebugLaunchTests {
    @Test func catalogueNamesAndValues() {
        let b64 = Data(#"{"id":"CTN"}"#.utf8).base64EncodedString()
        let d = DebugLaunch(arguments: ["/app", "-qaTab", "nearby", "-qaBoardLat", "51.5", "-qaTrainOffset", "-120",
                                        "-qaLanding", "YES", "-themeLab", "-qaHour", "18", "-qa.commute.home", b64,
                                        "-now", "2026-10-25T01:30:00Z", "stray"])
        #expect(d.string(.qaTab) == "nearby")
        #expect(d.double(.qaBoardLat) == 51.5)
        #expect(d.double(.qaTrainOffset) == -120)
        #expect(d.bool(.qaLanding) && d.bool(.themeLab) && !d.bool(.qaEditor))
        #expect(d.int(.qaHour) == 18 && d.string(.qaEditor) == nil)
        #expect(d.storeOverride("commute.home") == Data(#"{"id":"CTN"}"#.utf8))
        #expect(d.now == ISO8601DateFormatter().date(from: "2026-10-25T01:30:00Z"))
        #expect(!DebugLaunch(arguments: ["-qaLanding", "NO"]).bool(.qaLanding))
        #expect(DebugLaunch.Name.allCases.count == 33, "17 from spec 10.4 (24 less -labs and the original screens' -qaStage, -qaTrackLine, -qaJourney, -qaChooser, -qaPlanned, -qaBoardMode, dropped 10 Dec), -qa.crashTest (S2.2 brief), -qaWeatherFail (F6), -qaFault (PR-A3), -template (P0, ADR-032), -qaScreen and -qaState (Change 170), -qaPlanFail (Change 187), -qaResume (Change 212), -qaTripPhase (Change 264), -qaUnavailable (V-D2), -qaRider and -qaOffline (KG), -qaLocation (P1-C-11), -qaColorScheme (KS), -qaLanding (K81 audit U-6), -qaTripMap (sprint harness a74f9d19)")
        #expect(DebugLaunch(arguments: ["/app", "-template", "line"]).string(.template) == "line")
    }
}

@Suite("Sourced and LoadState")
struct SourcedTests {
    @Test func sourced() {
        let s = Sourced(5, source: .liveTfL, asOf: base)
        #expect(s.map { "\($0) min" }.value == "5 min" && s.map { $0 }.source == .liveTfL)
        #expect(Source.liveTfL.isLive && Source.fromYourGPS.isLive && !Source.estimated.isLive)
        #expect(!Source.cached(age: .seconds(30)).isLive)
    }

    @Test func loadState() {
        let states: [LoadState<Int>] = [.loading, .loaded(1), .stale(2, age: .seconds(40)),
                                        .offline(lastGood: 3, since: base), .failed(Reason("timeout")), .empty(Reason("none"))]
        #expect(states.map(\.value) == [nil, 1, 2, 3, nil, nil])
        #expect(states.map { $0.map { $0 * 10 } }.map(\.value) == [nil, 10, 20, 30, nil, nil])
        #expect(LoadState<Int>.failed(Reason("timeout")) != LoadState<Int>.empty(Reason("timeout")), "failure is not empty")
        #expect(Reason("x", detail: "y").detail == "y")
    }
}
