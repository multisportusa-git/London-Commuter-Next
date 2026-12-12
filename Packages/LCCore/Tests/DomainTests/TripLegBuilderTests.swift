import Domain
import Foundation
import Testing

// Change 168 (part 2): the route the rider follows (the planner's journey) as a multi-leg PlannedTrip. One test per
// failure mode in E's brief; each was red against the one-ride-one-leg skeleton first.

enum Journey {
    static func at(_ hhmm: String) -> String { "2026-10-15T\(hhmm):00" }
    static func date(_ hhmm: String) -> Date? { DepartureFormatting.date(fromISO8601: at(hhmm)) }

    static func walk(_ from: String, _ to: String, minutes: Int?, toId: String? = nil, dep: String? = nil, arr: String? = nil) -> JourneyLeg {
        JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking", from: from, to: to, durationMinutes: minutes,
                   departureTime: dep.map(at), arrivalTime: arr.map(at), toId: toId)
    }

    static func ride(_ mode: String?, line: String?, lineId: String? = nil, label: String? = nil, from: String, fromId: String?,
                     to: String, toId: String?, dep: String, arr: String, towards: String? = nil,
                     fromAt: (Double, Double)? = nil, toAt: (Double, Double)? = nil) -> JourneyLeg {
        JourneyLeg(label: label ?? line ?? "?", color: "#000000", mode: mode, from: from, to: to, departureTime: at(dep),
                   arrivalTime: at(arr), lineId: lineId, lineName: line, directions: towards.map { [$0] }, fromId: fromId, toId: toId,
                   fromLat: fromAt?.0, fromLon: fromAt?.1, toLat: toAt?.0, toLon: toAt?.1)
    }

    static func route(_ legs: [JourneyLeg], dep: String = "08:00", arr: String = "09:00") -> JourneyRoute {
        JourneyRoute(durationMinutes: 60, departureTime: at(dep), arrivalTime: at(arr), legs: legs, transferNote: "")
    }

    static let charlton = (51.4886, 0.0333), londonBridge = (51.5055, -0.0865)
    static let ngwTube = (51.5005, 0.0039), ngwBus = (51.5003, 0.0045), canningTown = (51.5147, 0.0082)
}

@Suite struct TripLegBuilderTests {
    // MARK: Walk-only legs

    @Test func walksFoldIntoTheNextRidesWalkAndAWalkOnlyRouteIsNoTrip() throws {
        let r = Journey.route([
            Journey.walk("Charlton Road", "Charlton Rail Station", minutes: 4, toId: "910GCHRLTN"),
            Journey.ride("national-rail", line: "Southeastern", lineId: "southeastern", from: "Charlton Rail Station", fromId: "910GCHRLTN",
                         to: "London Bridge Rail Station", toId: "910GLNDNBDE", dep: "08:04", arr: "08:17", fromAt: Journey.charlton, toAt: Journey.londonBridge),
            Journey.walk("London Bridge Rail Station", "London Bridge", minutes: 3),
            Journey.walk("London Bridge", "London Bridge Underground Station", minutes: 2),
            Journey.ride("tube", line: "Jubilee", lineId: "jubilee", from: "London Bridge Underground Station", fromId: "940GZZLULNB",
                         to: "Canary Wharf Underground Station", toId: "940GZZLUCYF", dep: "08:23", arr: "08:29"),
            Journey.walk("Canary Wharf Underground Station", "Office", minutes: 6),
        ])
        let legs = TripLegBuilder.legs(from: r)
        try #require(legs.count == 2, "walks are not legs of their own")
        #expect(legs[0].walkSeconds == 240, "the walk before the first ride is its walk to the stop")
        #expect(legs[1].walkSeconds == 300, "two walks in a row add up")
        #expect(legs.map(\.id) == ["leg-1", "leg-2"])
        #expect(legs.allSatisfy { $0.mode != .walking })

        let walkOnly = Journey.route([Journey.walk("Home", "Work", minutes: 12)])
        #expect(TripLegBuilder.legs(from: walkOnly).isEmpty)
        #expect(TripLegBuilder.plan(following: walkOnly, context: nil, origin: .planner, id: "t", now: .distantPast) == nil,
                "a walk is not a trip to track")
        let unknownWalk = Journey.route([Journey.walk("Home", "Stop", minutes: nil), r.legs[1]])
        #expect(TripLegBuilder.legs(from: unknownWalk).first?.walkSeconds == nil, "an unknown walk stays unknown, never 0")
    }

    // MARK: No stop codes

    @Test func aLegWithNoStopCodesBorrowsTheStationsCodeOrStaysEmptyNeverInvented() throws {
        let r = Journey.route([
            Journey.walk("Charlton Road", "Charlton Rail Station", minutes: 4, toId: "910GCHRLTN"),
            Journey.ride("national-rail", line: "Southeastern", from: "Charlton Rail Station", fromId: nil,
                         to: "London Bridge Rail Station", toId: nil, dep: "08:04", arr: "08:17"),
            Journey.ride("national-rail", line: "Thameslink", from: "London Bridge Rail Station", fromId: "910GLNDNBDE",
                         to: "Blackfriars Rail Station", toId: nil, dep: "08:22", arr: "08:27"),
            Journey.ride("bus", line: "N1", from: "Somewhere", fromId: "", to: "Elsewhere", toId: "  ", dep: "08:40", arr: "08:50"),
        ])
        let legs = TripLegBuilder.legs(from: r)
        try #require(legs.count == 3)
        #expect(legs[0].board.id == "910GCHRLTN", "the walk ends at the station's code")
        #expect(legs[0].alight?.id == "910GLNDNBDE", "the next ride boards the same station under its code")
        #expect(legs[1].alight?.id == "" && legs[1].alight?.name == "Blackfriars Rail Station", "no code: kept by name, empty id")
        #expect(legs[2].board.id == "" && legs[2].board.name == "Somewhere", "nothing to borrow: never a made-up code")
        #expect(legs[2].alight?.id == "")
    }

    // MARK: A planner leg the board can't match

    @Test func aPlannerLegKeepsTheLineAsBothIdAndNameAndAnUnknownModeIsUnknown() throws {
        let r = Journey.route([
            Journey.ride("elizabeth-line", line: "Elizabeth line", lineId: "elizabeth", from: "Woolwich", fromId: "910GWOLWXR",
                         to: "Canary Wharf", toId: "910GCANWHRF", dep: "08:10", arr: "08:16"),
            Journey.ride("gondola", line: nil, label: "IFS Cloud Cable Car", from: "Royal Docks", fromId: "X1",
                         to: "Greenwich Peninsula", toId: "X2", dep: "08:30", arr: "08:40"),
            Journey.ride(nil, line: "", label: "486", from: "North Greenwich", fromId: "490G", to: "Charlton", toId: "490H",
                         dep: "08:50", arr: "09:00"),
        ])
        let legs = TripLegBuilder.legs(from: r)
        try #require(legs.count == 3)
        #expect(legs[0].line == LineRef(id: "elizabeth", name: "Elizabeth line"), "the board may name it either way")
        #expect(legs[0].mode == .elizabethLine)
        #expect(legs[1].mode == .unknown && legs[1].line?.name == "IFS Cloud Cable Car" && legs[1].line?.id == "ifs-cloud-cable-car")
        #expect(legs[2].line == LineRef(id: "486", name: "486"), "an empty line name falls back to the label")
        #expect(legs[2].mode == .unknown)
    }

    // MARK: Same line, two legs

    @Test func oneLineSplitIntoTwoLegsIsOneRide() throws {
        let r = Journey.route([
            Journey.ride("tube", line: "Jubilee", lineId: "jubilee", from: "North Greenwich", fromId: "940GZZLUNGW",
                         to: "Canning Town", toId: "940GZZLUCGT", dep: "08:10", arr: "08:13", towards: "Stratford",
                         fromAt: Journey.ngwTube, toAt: Journey.canningTown),
            Journey.ride("tube", line: "Jubilee", lineId: "jubilee", from: "Canning Town", fromId: "940GZZLUCGT",
                         to: "Stratford", toId: "940GZZLUSTD", dep: "08:13", arr: "08:18", towards: "Stratford",
                         fromAt: Journey.canningTown, toAt: (51.5416, -0.0034)),
        ])
        let legs = TripLegBuilder.legs(from: r)
        try #require(legs.count == 1, "the rider stays on: no handover at Canning Town")
        #expect(legs[0].board.id == "940GZZLUNGW" && legs[0].alight?.id == "940GZZLUSTD")
        #expect(legs[0].plannedDeparture == Journey.date("08:10") && legs[0].plannedArrival == Journey.date("08:18"))

        // A walk between, or another line, is a real change.
        let walked = Journey.route([r.legs[0], Journey.walk("Canning Town", "Canning Town", minutes: 2), r.legs[1]])
        #expect(TripLegBuilder.legs(from: walked).count == 2)
        var dlr = r.legs[1]
        dlr.lineName = "DLR"; dlr.lineId = "dlr"; dlr.mode = "dlr"
        #expect(TripLegBuilder.legs(from: Journey.route([r.legs[0], dlr])).count == 2)
        // The same line back the way it came (a reversal) is two rides.
        let back = Journey.ride("tube", line: "Jubilee", lineId: "jubilee", from: "Canning Town", fromId: "940GZZLUCGT",
                                to: "North Greenwich", toId: "940GZZLUNGW", dep: "08:15", arr: "08:18",
                                fromAt: Journey.canningTown, toAt: Journey.ngwTube)
        #expect(TripLegBuilder.legs(from: Journey.route([r.legs[0], back])).count == 2)
    }

    // MARK: Alight of leg n is not the boarding of leg n+1

    @Test func aChangeBetweenTwoStopsCarriesItsWalkAndKeepsBothCodes() throws {
        let tube = Journey.ride("tube", line: "Jubilee", lineId: "jubilee", from: "Canary Wharf", fromId: "940GZZLUCYF",
                                to: "North Greenwich Underground Station", toId: "940GZZLUNGW", dep: "08:10", arr: "08:14",
                                fromAt: (51.5035, -0.0187), toAt: Journey.ngwTube)
        let bus = Journey.ride("bus", line: "486", lineId: "486", from: "North Greenwich Station", fromId: "490000167G",
                               to: "Charlton Village", toId: "490005183E", dep: "08:22", arr: "08:35", fromAt: Journey.ngwBus)
        let walked = TripLegBuilder.legs(from: Journey.route([tube, Journey.walk("NGW", "Stop G", minutes: 5), bus]))
        try #require(walked.count == 2)
        #expect(walked[0].alight?.id == "940GZZLUNGW" && walked[1].board.id == "490000167G")
        #expect(walked[1].walkSeconds == 300)
        #expect(walked[1].board.pointKind == .stopLetter, "a bus boards at a stop, never a platform")

        // No walk leg between two different stops: the walk is unknown, never "already there".
        let noWalk = TripLegBuilder.legs(from: Journey.route([tube, bus]))
        #expect(noWalk[1].walkSeconds == nil)
        // The same stop: no walk.
        var sameStop = bus
        sameStop.fromId = "940GZZLUNGW"; sameStop.from = "North Greenwich Underground Station"
        #expect(TripLegBuilder.legs(from: Journey.route([tube, sameStop]))[1].walkSeconds == 0)
    }

    // MARK: Replan mid-trip

    @Test func aReplanKeepsTheLegsAlreadyRiddenAndNeverReusesALegID() throws {
        let first = Journey.route([
            Journey.ride("bus", line: "486", from: "A", fromId: "A", to: "B", toId: "B", dep: "08:00", arr: "08:10"),
            Journey.ride("tube", line: "Jubilee", from: "B", fromId: "B", to: "C", toId: "C", dep: "08:15", arr: "08:20"),
            Journey.ride("dlr", line: "DLR", from: "C", fromId: "C", to: "D", toId: "D", dep: "08:25", arr: "08:30"),
        ])
        let trip = try #require(TripLegBuilder.plan(following: first, context: nil, origin: .planner, id: "trip", now: .distantPast))
        let rest = Journey.route([
            Journey.ride("bus", line: "129", from: "B", fromId: "B", to: "D", toId: "D", dep: "08:18", arr: "08:33"),
        ])
        let re = try #require(TripLegBuilder.replan(trip, keeping: 1, with: rest))
        #expect(re.id == "trip" && re.origin == trip.origin && re.createdAt == trip.createdAt)
        #expect(re.legs.count == 2 && re.legs[0] == trip.legs[0], "the ridden leg is kept as it was")
        #expect(re.legs[1].id == "leg-4", "never leg-2 again: a dropped leg's memory must not attach to a new leg")
        #expect(re.legs[1].walkSeconds == 0, "boards where the kept leg ends")
        #expect(TripLegBuilder.replan(trip, keeping: 1, with: Journey.route([Journey.walk("B", "D", minutes: 20)])) == nil,
                "a replan with nothing to ride changes nothing")
        #expect(TripLegBuilder.replan(trip, keeping: 99, with: rest)?.legs.count == 4, "keeping more than there is keeps all")
        #expect(TripLegBuilder.replan(trip, keeping: -3, with: rest)?.legs.map(\.id) == ["leg-4"])
    }

    // MARK: Context

    struct Stamp: TripRouteContext {
        func stamp(_ plan: PlannedTrip) -> PlannedTrip {
            var p = plan
            p.origin = .savedCommute
            return p
        }
    }

    @Test func theFollowedRoutesContextStampsThePlan() throws {
        let r = Journey.route([Journey.ride("bus", line: "486", from: "A", fromId: "A", to: "B", toId: "B", dep: "08:00", arr: "08:10")])
        let p = try #require(TripLegBuilder.plan(following: r, context: Stamp(), origin: .planner, id: "t", now: .distantPast))
        #expect(p.origin == .savedCommute)
        #expect(TripLegBuilder.plan(following: r, context: nil, origin: .planner, id: "t", now: .distantPast)?.origin == .planner)
    }
}
