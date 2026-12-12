@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 defect F1 (recorded ride 2026-10-12_221639-Northern, replayed on the phone 25 Oct): a Northern line train from London
// Bridge (`HUBLBG`) to Edgware runs via Bank. The broker's sequence for the hub is the Charing Cross branch (Battersea Power
// Station .. Edgware, stationIndex -1: London Bridge is not on it). Before boarding the trip had no direction and no stop
// list; on board the list began "Euston, the next stop" and dropped London Bridge ("You board here") and the five Bank
// branch stops (Bank, Moorgate, Old Street, Angel, King's Cross) that the train's own calls held. Standing rule: a route is
// built from the data there is, and the boarding stop is never dropped.

enum NorthernLBG {
    static func iso(_ s: String) -> Date { DepartureFormatting.date(fromISO8601: s) ?? .distantPast }
    static let departure = iso("2026-10-12T21:16:16Z")

    /// The recorded `/v1/lines/northern/sequence` for `HUBLBG` (as the broker gave it, stationIndex -1).
    static let sequence = LineSequence(lineId: "northern", lineName: "Northern", direction: "Battersea Power Station  ↔  Edgware ", stations: [
        LineStation(id: "940GZZBPSUST", name: "Battersea Power Station Underground Station", lat: 51.479932, lon: -0.142142, chainage: 0),
        LineStation(id: "940GZZNEUGST", name: "Nine Elms Underground Station", lat: 51.479912, lon: -0.128476, chainage: 946),
        LineStation(id: "940GZZLUKNG", name: "Kennington Underground Station", lat: 51.488337, lon: -0.105963, chainage: 2765),
        LineStation(id: "940GZZLUWLO", name: "Waterloo Underground Station", lat: 51.503299, lon: -0.11478, chainage: 4537),
        LineStation(id: "940GZZLUEMB", name: "Embankment Underground Station", lat: 51.507058, lon: -0.122666, chainage: 5225),
        LineStation(id: "940GZZLUCHX", name: "Charing Cross Underground Station", lat: 51.50741, lon: -0.127277, chainage: 5547),
        LineStation(id: "940GZZLULSQ", name: "Leicester Square Underground Station", lat: 51.511386, lon: -0.128426, chainage: 5996),
        LineStation(id: "940GZZLUTCR", name: "Tottenham Court Road Underground Station", lat: 51.516426, lon: -0.13041, chainage: 6573),
        LineStation(id: "940GZZLUGDG", name: "Goodge Street Underground Station", lat: 51.520599, lon: -0.134361, chainage: 7112),
        LineStation(id: "940GZZLUWRR", name: "Warren Street Underground Station", lat: 51.524951, lon: -0.138321, chainage: 7668),
        LineStation(id: "940GZZLUEUS", name: "Euston Underground Station", lat: 51.527999, lon: -0.133785, chainage: 8130),
        LineStation(id: "940GZZLUMTC", name: "Mornington Crescent Underground Station", lat: 51.534679, lon: -0.138789, chainage: 8950),
        LineStation(id: "940GZZLUCTN", name: "Camden Town Underground Station", lat: 51.539292, lon: -0.14274, chainage: 9531),
        LineStation(id: "940GZZLUCFM", name: "Chalk Farm Underground Station", lat: 51.544118, lon: -0.153388, chainage: 10443),
        LineStation(id: "940GZZLUBZP", name: "Belsize Park Underground Station", lat: 51.550311, lon: -0.164648, chainage: 11483),
        LineStation(id: "940GZZLUHTD", name: "Hampstead Underground Station", lat: 51.556239, lon: -0.177464, chainage: 12589),
        LineStation(id: "940GZZLUGGN", name: "Golders Green Underground Station", lat: 51.572259, lon: -0.194039, chainage: 14708),
        LineStation(id: "940GZZLUBTX", name: "Brent Cross Underground Station", lat: 51.57665, lon: -0.213622, chainage: 16149),
        LineStation(id: "940GZZLUHCL", name: "Hendon Central Underground Station", lat: 51.583301, lon: -0.226424, chainage: 17304),
        LineStation(id: "940GZZLUCND", name: "Colindale Underground Station", lat: 51.595424, lon: -0.249919, chainage: 19417),
        LineStation(id: "940GZZLUBTK", name: "Burnt Oak Underground Station", lat: 51.602774, lon: -0.264048, chainage: 20692),
        LineStation(id: "940GZZLUEGW", name: "Edgware Underground Station", lat: 51.613653, lon: -0.274928, chainage: 22117),
    ], stationIndex: -1)

    static func calls(_ rows: [(String, String, String)]) -> [VehicleCall] { rows.map { T.call($0.0, $0.1, iso($0.2)) } }

    /// Train 144's calls at 21:16:40 (recorded): it has just left London Bridge.
    static let callsAfterLondonBridge = calls([
        ("940GZZLUBNK", "Bank Underground Station", "2026-10-12T21:17:06Z"),
        ("940GZZLUMGT", "Moorgate Underground Station", "2026-10-12T21:19:06Z"),
        ("940GZZLUODS", "Old Street Underground Station", "2026-10-12T21:21:05Z"),
        ("940GZZLUAGL", "Angel Underground Station", "2026-10-12T21:23:05Z"),
        ("940GZZLUKSX", "King's Cross St. Pancras Underground Station", "2026-10-12T21:26:06Z"),
        ("940GZZLUEUS", "Euston Underground Station", "2026-10-12T21:28:06Z"),
        ("940GZZLUCTN", "Camden Town Underground Station", "2026-10-12T21:31:05Z"),
        ("940GZZLUCFM", "Chalk Farm Underground Station", "2026-10-12T21:33:05Z"),
        ("940GZZLUBZP", "Belsize Park Underground Station", "2026-10-12T21:35:05Z"),
        ("940GZZLUHTD", "Hampstead Underground Station", "2026-10-12T21:37:06Z"),
        ("940GZZLUGGN", "Golders Green Underground Station", "2026-10-12T21:41:06Z"),
        ("940GZZLUBTX", "Brent Cross Underground Station", "2026-10-12T21:44:06Z"),
    ])

    /// Train 144's calls at 21:24:48 (recorded): King's Cross next.
    static let callsAtAngel = calls([
        ("940GZZLUKSX", "King's Cross St. Pancras Underground Station", "2026-10-12T21:26:05Z"),
        ("940GZZLUEUS", "Euston Underground Station", "2026-10-12T21:27:36Z"),
        ("940GZZLUCTN", "Camden Town Underground Station", "2026-10-12T21:30:35Z"),
        ("940GZZLUCFM", "Chalk Farm Underground Station", "2026-10-12T21:32:35Z"),
        ("940GZZLUBZP", "Belsize Park Underground Station", "2026-10-12T21:34:35Z"),
        ("940GZZLUHTD", "Hampstead Underground Station", "2026-10-12T21:37:05Z"),
        ("940GZZLUGGN", "Golders Green Underground Station", "2026-10-12T21:41:06Z"),
        ("940GZZLUBTX", "Brent Cross Underground Station", "2026-10-12T21:44:35Z"),
        ("940GZZLUHCL", "Hendon Central Underground Station", "2026-10-12T21:46:06Z"),
        ("940GZZLUCND", "Colindale Underground Station", "2026-10-12T21:50:05Z"),
        ("940GZZLUBTK", "Burnt Oak Underground Station", "2026-10-12T21:52:36Z"),
    ])

    /// Before it reached London Bridge, the same train's calls list London Bridge under its station id, then the rest.
    static let callsBeforeLondonBridge = [T.call("940GZZLULNB", "London Bridge Underground Station", departure)] + callsAfterLondonBridge

    /// The Bank branch stops the train's calls hold between London Bridge and Euston.
    static let bankBranch = ["940GZZLUBNK", "940GZZLUMGT", "940GZZLUODS", "940GZZLUAGL", "940GZZLUKSX"]

    /// Review of #504 (1): a train via Bank that leaves the Edgware branch's line at Camden Town for High Barnet (or Mill
    /// Hill East), one stop every two minutes from `first`, from London Bridge (its station id) when `fromLondonBridge`.
    static func highBarnetCalls(first: Date, fromLondonBridge: Bool = false, millHillEast: Bool = false) -> [VehicleCall] {
        var stops: [(String, String)] = [
            ("940GZZLUBNK", "Bank Underground Station"), ("940GZZLUMGT", "Moorgate Underground Station"),
            ("940GZZLUODS", "Old Street Underground Station"), ("940GZZLUAGL", "Angel Underground Station"),
            ("940GZZLUKSX", "King's Cross St. Pancras Underground Station"), ("940GZZLUEUS", "Euston Underground Station"),
            ("940GZZLUCTN", "Camden Town Underground Station"), ("940GZZLUKSH", "Kentish Town Underground Station"),
            ("940GZZLUTFP", "Tufnell Park Underground Station"), ("940GZZLUACY", "Archway Underground Station"),
            ("940GZZLUHGT", "Highgate Underground Station"), ("940GZZLUEFY", "East Finchley Underground Station"),
            ("940GZZLUFYC", "Finchley Central Underground Station"),
        ]
        let end: [(String, String)] = millHillEast ? [("940GZZLUMHL", "Mill Hill East Underground Station")]
            : [("940GZZLUWFN", "West Finchley Underground Station"), ("940GZZLUWOP", "Woodside Park Underground Station"),
               ("940GZZLUTAW", "Totteridge & Whetstone Underground Station"), ("940GZZLUHBT", "High Barnet Underground Station")]
        stops.append(contentsOf: end)
        if fromLondonBridge { stops.insert(("940GZZLULNB", "London Bridge Underground Station"), at: 0) }
        return stops.enumerated().map { T.call($0.element.0, $0.element.1, first.addingTimeInterval(Double($0.offset) * 120)) }
    }

    /// The stops on the Edgware branch only (north of Camden Town): never on a High Barnet train's route.
    static let edgwareBranch = ["940GZZLUCFM", "940GZZLUBZP", "940GZZLUHTD", "940GZZLUGGN", "940GZZLUBTX", "940GZZLUHCL",
                                "940GZZLUCND", "940GZZLUBTK", "940GZZLUEGW"]

    /// The board row tapped at London Bridge (`HUBLBG`): train 144 to Edgware (the corpus row carries no direction word).
    @MainActor static func plan(now: Date) -> PlannedTrip {
        let row = T.row(line: "Northern", mode: .tube, at: departure, destination: "Edgware Underground Station", vehicle: "144")
        return TripBridge.plan(station: Station(id: "HUBLBG", name: "London Bridge", lat: 51.505721, lon: -0.088873), departure: row,
                               lineID: "northern", origin: .newBoard, now: now, id: "nor-lbg")
    }

    /// A rig whose train answers `early` before `switchAt` and `late` from then on.
    @MainActor static func rig(start: Date, onBoard: Bool, early: [VehicleCall], late: [VehicleCall]? = nil,
                               switchAt: Date = .distantFuture) -> Rig {
        let r = Rig(now: start)
        let clock = r.clock
        r.provider.sequence = { _, _ in .fresh(sequence, asOf: start) }
        r.provider.vehicle = { _, _ in
            let now = clock.now
            return .fresh(now >= switchAt ? (late ?? early) : early, asOf: now)
        }
        r.session.start(TripStartRequest(plan: plan(now: start), alreadyOnBoard: onBoard))
        return r
    }
}

@MainActor
@Suite struct NorthernBankBranchF1Tests {
    func describe(_ stops: [TripProgressStop]) -> String { stops.map { "\($0.name) \($0.status)\($0.isBoarding ? " (board)" : "")" }.joined(separator: ", ") }

    /// Before boarding: a stop list from London Bridge, through the Bank branch, and the bound worked out (north-west to Edgware).
    @Test func beforeBoardingTheListAndTheBoundComeFromTheTrainsCalls() async throws {
        let start = NorthernLBG.iso("2026-10-12T21:13:30Z")
        let r = NorthernLBG.rig(start: start, onBoard: false, early: NorthernLBG.callsBeforeLondonBridge)
        await r.at(start.addingTimeInterval(20))
        await r.at(start.addingTimeInterval(40))
        let model = try #require(r.session.current)
        #expect(model.phase.isPreBoard, "precondition: still before boarding, \(model.phase)")
        let stops = try #require(model.progress?.stops, "no stop list before boarding")
        #expect(stops.first?.isBoarding == true, "the list must start where the rider boards: \(describe(stops))")
        #expect(stops.first.map { TripPlan.placeKey($0.name) } == "bridge" || stops.first?.name.contains("London Bridge") == true,
                "the first stop is London Bridge: \(describe(stops))")
        let ids = stops.map(\.id)
        #expect(Array(ids.dropFirst().prefix(5)) == NorthernLBG.bankBranch, "the Bank branch stops follow London Bridge: \(describe(stops))")
        #expect(ids.contains("940GZZLUEUS") && !ids.contains("940GZZLUCHX"), "via Bank, never the Charing Cross branch: \(describe(stops))")
        let direction = try #require(model.leg.direction, "no direction before boarding")
        #expect(direction.sign == nil && direction.heading == .nw, "the worked-out bound is NW (London Bridge to Edgware): \(direction)")
    }

    /// On board (the recorded ride: "I'm on" just after the train left London Bridge, its calls starting at Bank): the list
    /// keeps London Bridge ("You board here") and the Bank branch, never starting at Euston.
    @Test func onBoardTheListKeepsTheBoardingStopAndTheBankBranch() async throws {
        let start = NorthernLBG.iso("2026-10-12T21:16:39Z")
        let r = NorthernLBG.rig(start: start, onBoard: true, early: NorthernLBG.callsAfterLondonBridge,
                                late: NorthernLBG.callsAtAngel, switchAt: NorthernLBG.iso("2026-10-12T21:24:00Z"))
        await r.at(start.addingTimeInterval(5))
        await r.at(start.addingTimeInterval(25))
        let first = try #require(r.session.current?.progress?.stops, "no stop list on board")
        #expect(first.first?.isBoarding == true, "the list must keep the boarding stop: \(describe(first))")
        #expect(Array(first.map(\.id).dropFirst().prefix(5)) == NorthernLBG.bankBranch, "the Bank branch follows: \(describe(first))")
        #expect(first.first(where: { $0.status == .next })?.id == "940GZZLUBNK", "Bank is the next stop: \(describe(first))")

        await r.at(NorthernLBG.iso("2026-10-12T21:24:50Z"))
        await r.at(NorthernLBG.iso("2026-10-12T21:25:10Z"))
        let later = try #require(r.session.current?.progress?.stops, "no stop list on board later")
        #expect(later.first?.isBoarding == true, "the boarding stop stays listed: \(describe(later))")
        #expect(later.first(where: { $0.status == .next })?.id == "940GZZLUKSX", "King's Cross is next: \(describe(later))")
        let passed = later.filter { $0.status == .passed }.map(\.id)
        #expect(NorthernLBG.bankBranch.dropLast().allSatisfy(passed.contains), "Bank to Angel are passed: \(describe(later))")
    }

    /// Review of #504 (2): a route built from one train's calls is that train's. The Edgware train (144) is cancelled and the
    /// rider takes the next northbound one (201, to High Barnet): the route is rebuilt from 201's calls, never left as
    /// 144's Edgware branch (nor 201's stops appended to it).
    @Test func anotherTrainRebuildsTheRouteFromItsOwnCalls() async throws {
        let start = NorthernLBG.iso("2026-10-12T21:13:30Z")
        let cancelAt = start.addingTimeInterval(30)
        let barnet = NorthernLBG.departure.addingTimeInterval(240)
        let r = Rig(now: start)
        let clock = r.clock
        r.provider.sequence = { _, _ in .fresh(NorthernLBG.sequence, asOf: start) }
        r.provider.arrivals = { _ in
            let now = clock.now
            return .fresh([T.row(line: "Northern", mode: .tube, at: NorthernLBG.departure, direction: "Northbound",
                                 destination: "Edgware Underground Station", vehicle: "144", status: now >= cancelAt ? "Cancelled" : nil),
                           T.row(line: "Northern", mode: .tube, at: barnet, direction: "Northbound",
                                 destination: "High Barnet Underground Station", vehicle: "201")], asOf: now)
        }
        r.provider.vehicle = { id, _ in
            .fresh(id == "201" ? NorthernLBG.highBarnetCalls(first: barnet, fromLondonBridge: true) : NorthernLBG.callsBeforeLondonBridge,
                   asOf: clock.now)
        }
        // A leg that names no front display, only the sign word: either train may be the rider's.
        var plan = NorthernLBG.plan(now: start)
        plan.legs[0].towards = nil
        plan.legs[0].direction = DirectionLabel(sign: "Northbound")
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: false))
        await r.at(start.addingTimeInterval(10))
        await r.at(start.addingTimeInterval(20))
        let first = try #require(r.session.current?.progress?.stops, "precondition: a route from 144's calls")
        #expect(first.contains { $0.id == "940GZZLUEGW" }, "precondition: 144's route runs to Edgware: \(describe(first))")

        await r.at(cancelAt)
        await r.at(cancelAt.addingTimeInterval(10))
        r.session.send(.acceptProposal)
        await r.at(cancelAt.addingTimeInterval(20))
        await r.at(cancelAt.addingTimeInterval(30))
        let model = try #require(r.session.current)
        #expect(model.phase.isPreBoard, "precondition: still before boarding, \(model.phase)")
        let stops = try #require(model.progress?.stops, "no stop list for 201")
        let ids = stops.map(\.id)
        #expect(!ids.contains { NorthernLBG.edgwareBranch.contains($0) }, "never 144's Edgware branch on 201's route: \(describe(stops))")
        #expect(ids.last == "940GZZLUHBT", "201's own route, to High Barnet: \(describe(stops))")
        #expect(stops.first?.isBoarding == true, "the list starts where the rider boards: \(describe(stops))")
    }
}

/// The route from the calls itself (`CallRoute`), and its failure modes.
@Suite struct CallRouteF1Tests {
    static func leg(mode: WireMode = .tube, board: StopRef = StopRef(id: "HUBLBG", name: "London Bridge", latitude: 51.505721, longitude: -0.088873),
                    towards: String? = "Edgware Underground Station") -> TripPlanLeg {
        TripPlanLeg(id: "l", mode: mode, line: LineRef(id: "northern", name: "Northern"), board: board, alight: nil, towards: towards)
    }

    @Test func theRouteIsTheBoardingStopTheCallsAndTheLineOnFromThem() throws {
        let route = try #require(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.callsAfterLondonBridge, leg: Self.leg(),
                                                 departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared))
        let ids = route.stations.map(\.id)
        #expect(ids.first == "HUBLBG" && route.stationIndex == 0)
        #expect(Array(ids.dropFirst().prefix(5)) == NorthernLBG.bankBranch)
        #expect(ids.suffix(4) == ["940GZZLUHCL", "940GZZLUCND", "940GZZLUBTK", "940GZZLUEGW"], "the line on past the calls: \(ids)")
        #expect(!ids.contains("940GZZLUMTC") && !ids.contains("940GZZLUCHX"), "never the other branch's stops: \(ids)")
        #expect(route.path == nil && route.stations.allSatisfy { $0.chainage == nil }, "no shape or chainage of another branch")
        #expect(route.stations[0].lat == 51.505721, "the boarding stop keeps its place")
        // The same from calls that list London Bridge under its station id (before the train got there): one boarding row.
        let before = try #require(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.callsBeforeLondonBridge, leg: Self.leg(),
                                                  departure: NorthernLBG.departure, riding: false, network: RailNetwork.shared))
        #expect(before.stations.map(\.id) == ids)
    }

    /// Review of #504 (1): the line is run on past the calls only when they end on it, and only for a train whose front
    /// display (when named) is on it. A High Barnet or Mill Hill East train leaves the Edgware branch's line at Camden
    /// Town: never Chalk Farm to Edgware after its own last stop.
    @Test func theLineRunsOnOnlyWhenTheCallsEndOnIt() throws {
        let t = NorthernLBG.departure.addingTimeInterval(60)
        let barnet = try #require(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.highBarnetCalls(first: t),
                                                  leg: Self.leg(towards: "High Barnet Underground Station"),
                                                  departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared))
        let ids = barnet.stations.map(\.id)
        #expect(ids.first == "HUBLBG" && ids.last == "940GZZLUHBT", "the calls to High Barnet: \(ids)")
        #expect(!ids.contains { NorthernLBG.edgwareBranch.contains($0) }, "never the Edgware branch: \(ids)")

        let mill = try #require(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.highBarnetCalls(first: t, millHillEast: true),
                                                leg: Self.leg(towards: "Mill Hill East Underground Station"),
                                                departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared))
        #expect(mill.stations.last?.id == "940GZZLUMHL" && !mill.stations.contains { NorthernLBG.edgwareBranch.contains($0.id) },
                "\(mill.stations.map(\.id))")

        // TfL's horizon ends at Camden Town (on the line): a train signed to High Barnet, which the line never names, is not
        // run on along it.
        let short = Array(NorthernLBG.highBarnetCalls(first: t).prefix(7))
        let cut = try #require(CallRoute.build(line: NorthernLBG.sequence, calls: short, leg: Self.leg(towards: "High Barnet Underground Station"),
                                               departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared))
        #expect(cut.stations.last?.id == "940GZZLUCTN" && !cut.stations.contains { NorthernLBG.edgwareBranch.contains($0.id) },
                "\(cut.stations.map(\.id))")
    }

    @Test func noRouteWhenTheCallsCannotSayIt() {
        let leg = Self.leg()
        // Nothing, or no readable time.
        #expect(CallRoute.build(line: NorthernLBG.sequence, calls: [], leg: leg, departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared) == nil)
        let bad = [VehicleCall(stopId: "940GZZLUBNK", stopName: "Bank Underground Station", expectedAt: "soon")]
        #expect(CallRoute.build(line: NorthernLBG.sequence, calls: bad, leg: leg, departure: NorthernLBG.departure, riding: true, network: RailNetwork.shared) == nil)
        // Before boarding, calls that skip the boarding stop while its time is after them: no route, never a guess.
        #expect(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.callsAfterLondonBridge, leg: leg,
                                departure: NorthernLBG.iso("2026-10-12T21:30:00Z"), riding: false, network: RailNetwork.shared) == nil)
        #expect(CallRoute.build(line: NorthernLBG.sequence, calls: NorthernLBG.callsAfterLondonBridge, leg: leg, departure: nil, riding: false, network: RailNetwork.shared) == nil)
        // Calls going the other way (to Morden), for a train signed to Edgware: no route.
        let south = [T.call("940GZZLULNB", "London Bridge Underground Station", NorthernLBG.departure),
                     T.call("940GZZLUBOR", "Borough Underground Station", NorthernLBG.departure.addingTimeInterval(90)),
                     T.call("940GZZLUEAC", "Elephant & Castle Underground Station", NorthernLBG.departure.addingTimeInterval(180)),
                     T.call("940GZZLUKNG", "Kennington Underground Station", NorthernLBG.departure.addingTimeInterval(300))]
        #expect(CallRoute.build(line: NorthernLBG.sequence, calls: south, leg: leg, departure: NorthernLBG.departure, riding: false, network: RailNetwork.shared) == nil)
    }

    @Test func aStopListedAgainEndsTheTripsCalls() throws {
        let t = NorthernLBG.departure
        let calls = [T.call("940GZZLUBNK", "Bank Underground Station", t.addingTimeInterval(60)),
                     T.call("940GZZLUMGT", "Moorgate Underground Station", t.addingTimeInterval(180)),
                     T.call("940GZZLUBNK", "Bank Underground Station", t.addingTimeInterval(900))]
        let route = try #require(CallRoute.build(line: nil, calls: calls, leg: Self.leg(towards: nil), departure: t, riding: true, network: RailNetwork.shared))
        #expect(route.stations.map(\.id) == ["HUBLBG", "940GZZLUBNK", "940GZZLUMGT"])
    }

    @Test func aBusBoardsByItsStopIdNeverByAName() {
        let board = StopRef(id: "490A", name: "Stop One")
        let leg = Self.leg(mode: .bus, board: board, towards: nil)
        let t = NorthernLBG.departure
        // The stop across the road has the same name: not the boarding stop, and its time is before the boarding time.
        let calls = [T.call("490B", "Stop One", t.addingTimeInterval(-120)), T.call("490C", "Stop Two", t.addingTimeInterval(60))]
        #expect(CallRoute.build(line: nil, calls: calls, leg: leg, departure: t, riding: false, network: RailNetwork.shared) == nil)
        let own = [T.call("490A", "Stop One", t), T.call("490C", "Stop Two", t.addingTimeInterval(60))]
        #expect(CallRoute.build(line: nil, calls: own, leg: leg, departure: t, riding: false, network: RailNetwork.shared)?.stations.map(\.id) == ["490A", "490C"])
    }

    @Test func onlyAModeWithItsOwnCallsBuildsOne() {
        #expect(CallRoute.mayBuild(Self.leg(mode: .tube)) && CallRoute.mayBuild(Self.leg(mode: .bus)))
        #expect(!CallRoute.mayBuild(Self.leg(mode: .dlr)) && !CallRoute.mayBuild(Self.leg(mode: .nationalRail)))
    }

    @Test func aHubTheLineListsUnderItsStationIdBoardsThere() throws {
        let bank = LineSequence(lineId: "northern", lineName: "Northern", direction: "", stations: [
            LineStation(id: "940GZZLUBOR", name: "Borough Underground Station"),
            LineStation(id: "940GZZLULNB", name: "London Bridge Underground Station", lat: 51.5052, lon: -0.0864),
            LineStation(id: "940GZZLUBNK", name: "Bank Underground Station"),
        ], stationIndex: -1)
        let board = Self.leg().board
        let named = try #require(CallRoute.aliasingHubBoard(bank, board: board))
        #expect(named.stations.map(\.id) == ["940GZZLUBOR", "HUBLBG", "940GZZLUBNK"] && named.stationIndex == 1)
        #expect(named.stations[1].lat == 51.5052)
        #expect(CallRoute.aliasingHubBoard(NorthernLBG.sequence, board: board) == nil, "not on this branch at all")
        #expect(CallRoute.aliasingHubBoard(bank, board: StopRef(id: "940GZZLUXXX", name: "London Bridge")) == nil, "no hub")
    }

    @Test func aLaterAnswerOnlyLengthensTheRoute() throws {
        let t = NorthernLBG.departure
        let route = try #require(CallRoute.build(line: nil, calls: [T.call("940GZZLUBNK", "Bank Underground Station", t.addingTimeInterval(60))],
                                                 leg: Self.leg(towards: nil), departure: t, riding: true, network: RailNetwork.shared))
        let later = [T.call("940GZZLUBNK", "Bank Underground Station", t.addingTimeInterval(50)),
                     T.call("940GZZLUMGT", "Moorgate Underground Station", t.addingTimeInterval(170))]
        let longer = try #require(CallRoute.extending(route, with: later, network: RailNetwork.shared))
        #expect(longer.stations.map(\.id) == ["HUBLBG", "940GZZLUBNK", "940GZZLUMGT"])
        // Review of #504 (5): a station added later has its place, as `build` gives one (the rail network).
        #expect(longer.stations[2].lat != nil && longer.stations[2].lon != nil, "Moorgate has its place")
        #expect(CallRoute.extending(longer, with: later, network: RailNetwork.shared) == nil, "nothing new")
        #expect(CallRoute.extending(longer, with: [T.call("940GZZLUODS", "Old Street Underground Station", t)], network: RailNetwork.shared) == nil, "not from its end")
    }
}
