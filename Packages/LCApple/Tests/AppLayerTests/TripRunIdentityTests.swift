@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 run identity across polls (data spike "Run key per mode"; ledger R10, R15, R20). Repeated keys in one
// answer never merge; a key that outlives the trip is never followed into the next one.

@Suite("TripSession: run identity")
@MainActor
struct TripRunIdentityTests {
    // MARK: Bus: the registration carries on into the next trip

    @Test func callsAreCutAtTheTerminusTheRegistrationCarriesOnPast() {
        let c = [T.call("S4", "Stop 4", T.at(1)), T.call("S5", "Stop 5", T.at(3)), T.call("S6", "Stop 6", T.at(5)),
                 T.call("S5", "Stop 5", T.at(20)), T.call("S0", "Stop 0", T.at(30))]
        // The terminus ends it.
        #expect(VehicleRunTracker.cut(c, sequence: nil, terminus: "S6").map(\.stopId) == ["S4", "S5", "S6"])
        // Without a terminus: a stop listed again, or running against the line's order, is the next trip.
        #expect(VehicleRunTracker.cut(c, sequence: T.busSequence, terminus: nil).map(\.stopId) == ["S4", "S5", "S6"])
        #expect(VehicleRunTracker.cut(c, sequence: nil, terminus: nil).map(\.stopId) == ["S4", "S5", "S6"])
        // The next trip's stops are not on this direction's sequence at all (North Greenwich stop B after stop E).
        let next = [T.call("S6", "Stop 6", T.at(1)), T.call("490010374B", "North Greenwich Station", T.at(12))]
        #expect(VehicleRunTracker.cut(next, sequence: T.busSequence, terminus: nil).map(\.stopId) == ["S6"])
        // Unreadable times are dropped, never a crash.
        #expect(VehicleRunTracker.cut([VehicleCall(stopId: "S4", stopName: "x", expectedAt: "not a time")], sequence: nil, terminus: nil).isEmpty)
    }

    @Test func aLegWithNoAlightingStopEndsAtTheTerminusNotOnTheNextTrip() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            if t < T.at(2) { return .fresh([T.call("S5", "Stop 5", T.at(1)), T.call("S6", "Stop 6", T.at(3))], asOf: t) }
            // At the terminus: only the next trip's stops (another direction) are left.
            return .fresh([T.call("R6", "Stop 6 (back)", T.at(10)), T.call("R5", "Stop 5 (back)", T.at(12))], asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        #expect(rig.phase == .onBoard)
        await rig.at(T.at(4))
        // R36 (Change 122): one answer never ends a trip; the second in a row does.
        #expect(rig.phase == .onBoard, "one answer is not the end of the run")
        await rig.at(T.at(4.5))
        #expect(rig.phase == .ended, "the registration's next trip is not this run")
        #expect(rig.session.current?.instruction.text() == "Trip ended")
    }

    @Test func theNextTripOfTheSameBusIsNeverThisRun() {
        let leg = T.busLeg()
        let run = RunKey.bus(line: "486", registration: "YX61DPF", direction: nil, terminus: "S6")
        let rows = [T.row(line: "486", mode: .bus, at: T.at(8), vehicle: "YX61DPF"), T.row(line: "486", mode: .bus, at: T.at(56), vehicle: "YX61DPF")]
        #expect(RunMatcher.find(rows, leg: leg, run: run, near: T.at(8), notBefore: T.t0).flatMap(RunMatcher.time) == T.at(8))
        // The 08:13 has gone: the same registration 48 minutes on is its next trip, not this run.
        #expect(RunMatcher.find([rows[1]], leg: leg, run: run, near: T.at(8), notBefore: T.t0) == nil)
    }

    // MARK: Tube: one train under two lines

    @Test func train403UnderHammersmithAndMetropolitanIsOneRun() async {
        let rig = Rig()
        let clock = rig.clock
        let leg = TripPlanLeg(id: "hc", mode: .tube, line: LineRef(id: "hammersmith-city", name: "Hammersmith & City"),
                              board: StopRef(id: "940GZZLUBST", name: "Baker Street", point: "1", pointKind: .platform),
                              alight: StopRef(id: "940GZZLUKSX", name: "King's Cross St. Pancras"), towards: "Barking",
                              plannedDeparture: T.at(5), run: .tube(line: "hammersmith-city", train: "403"))
        rig.provider.arrivals = { _ in
            let t = clock.now
            let hc = T.row(line: "Hammersmith & City", mode: .tube, at: T.at(5), platform: "1", destination: "Barking", vehicle: "403")
            let met = T.row(line: "Metropolitan", mode: .tube, at: T.at(5).addingTimeInterval(1), platform: "1", destination: "Barking", vehicle: "403")
            // Another line's train with the same number elsewhere in the station: another train.
            let bakerloo = T.row(line: "Bakerloo", mode: .tube, at: T.at(2), platform: "4", destination: "Barking", vehicle: "403")
            return .fresh(t < T.at(1) ? [hc, met, bakerloo] : [met, bakerloo], asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        await rig.at(T.t0)
        let run = rig.session.current?.vehicle?.run
        #expect(run?.alsoLines.contains("Metropolitan") == true, "the second listing is learnt as the same train")
        #expect(rig.session.current?.vehicle?.departs?.expected == T.at(5), "the Bakerloo 403 is never this run")
        await rig.at(T.at(1.5))
        // Only the Metropolitan listing remains: still the same run, not a ghost.
        #expect(rig.session.current?.issues.isEmpty == true)
        #expect(rig.session.engine?.live.absent == 0)
    }

    @Test func aTrainNumberListedTwiceOnOneLineIsNeverMerged() {
        let leg = TripPlanLeg(id: "j", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"), board: StopRef(id: "NGW", name: "North Greenwich"),
                              alight: nil, towards: "Stratford", run: .tube(line: "jubilee", train: "361"))
        let rows = [T.row(line: "Jubilee", mode: .tube, at: T.at(4), destination: "Stratford", vehicle: "361"),
                    T.row(line: "Jubilee", mode: .tube, at: T.at(30), destination: "Stratford", vehicle: "361")]
        let found = RunMatcher.find(rows, leg: leg, run: leg.run, near: T.at(5), notBefore: T.t0)
        #expect(found.flatMap(RunMatcher.time) == T.at(4), "the listing nearest the run's time; the other is left alone")
        // Same stop twice in one vehicle answer: the first is kept, the second ends the trip's calls.
        let calls = [T.call("S2", "2", T.at(1)), T.call("S2", "2", T.at(1.2)), T.call("S3", "3", T.at(3))]
        #expect(VehicleRunTracker.cut(calls, sequence: nil, terminus: nil).map(\.stopId) == ["S2"])
    }

    // MARK: DLR: held

    static let westHam = (lat: 51.5285, lon: 0.0049)

    func dlrRig(boardRows: @escaping @Sendable (Date) -> [Departure], nextRows: @escaping @Sendable (Date) -> [Departure]) -> Rig {
        let rig = Rig(location: FakeLocation(status: .authorized))
        let clock = rig.clock
        let seq = LineSequence(lineId: "dlr", lineName: "DLR", direction: "", stations: [
            LineStation(id: "WHM", name: "West Ham"), LineStation(id: "STL", name: "Star Lane"), LineStation(id: "CGT", name: "Canning Town"),
            LineStation(id: "WLA", name: "Woolwich Arsenal")], stationIndex: 0)
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.arrivals = { id in .fresh(id == "WHM" ? boardRows(clock.now) : nextRows(clock.now), asOf: clock.now) }
        let leg = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"),
                              board: StopRef(id: "WHM", name: "West Ham", point: "3", pointKind: .platform, latitude: Self.westHam.lat, longitude: Self.westHam.lon),
                              alight: StopRef(id: "WLA", name: "Woolwich Arsenal"), towards: "Woolwich Arsenal",
                              plannedDeparture: T.at(5), plannedArrival: T.at(14), walkSeconds: 0, run: .held(boardingStopID: "WHM"))
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        return rig
    }

    nonisolated static func dlr(_ t: Date, _ dest: String = "Woolwich Arsenal") -> Departure { T.row(line: "DLR", mode: .dlr, at: t, platform: "3", destination: dest) }

    @Test func aHeldDLRIsReleasedOnlyWhenGoneTwiceAndSeenAtTheNextStation() async {
        let rig = dlrRig(boardRows: { t in t < T.at(5.2) ? [Self.dlr(T.at(5)), Self.dlr(T.at(10))] : [Self.dlr(T.at(10))] },
                         nextRows: { t in t >= T.at(4.5) && t < T.at(7) ? [Self.dlr(T.at(7))] : [] })
        await rig.at(T.t0)
        rig.location.put(Self.westHam.lat, Self.westHam.lon, at: T.at(4.6))   // the rider is on the platform
        await rig.at(T.at(4.6))
        #expect(rig.phase == .boarding)
        #expect(rig.session.engine?.live.seenAtNext == true)
        await rig.at(T.at(5.3))
        #expect(rig.phase == .boarding, "gone from one poll is not gone")
        await rig.at(T.at(5.6))
        #expect(rig.phase == .onBoard)
        #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false)
    }

    @Test func aDLRPredictionThatVanishesEarlyWithoutBeingSeenOnwardIsAGhost() async {
        let rig = dlrRig(boardRows: { t in t < T.at(2) ? [Self.dlr(T.at(5)), Self.dlr(T.at(10))] : [Self.dlr(T.at(10))] },
                         nextRows: { _ in [] })
        await rig.at(T.t0)
        await rig.at(T.at(2.5))
        await rig.at(T.at(3))
        #expect(rig.phase == .atStop)
        #expect(rig.session.current?.instruction.text() == "08:10 didn't show · next 08:15")
    }

    @Test func aDuplicatedDLRRowIsOneTrainNeverTwo() throws {
        let body = try JSONEncoder().encode([Self.dlr(T.at(5)), Self.dlr(T.at(10))])
        let doubled = QAFault.duplicateDLR.apply(to: body, path: "/v1/stations/WHM/arrivals")
        let rows = try JSONDecoder().decode([Departure].self, from: doubled)
        #expect(rows.count == 4)
        let leg = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "WHM", name: "West Ham"),
                              alight: nil, towards: "Woolwich Arsenal", run: .held(boardingStopID: "WHM"))
        // The train after the held one is the 08:15, never the held train's own twin.
        let alts = RunMatcher.alternatives(rows, leg: leg, run: leg.run, after: T.at(5))
        #expect(alts.first.flatMap(RunMatcher.time) == T.at(10))
        #expect(RunMatcher.find(rows, leg: leg, run: leg.run, near: T.at(5), notBefore: T.t0).flatMap(RunMatcher.time) == T.at(5))
    }

    // MARK: Rail: by RID (R15)

    @Test func aRailLegFollowsTheRIDFromTheBoardRowNotTheTimetable() async {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.arrivals = { _ in .fresh([Rail.row(Rail.rid, scheduled: T.at(10))], asOf: clock.now) }
        rig.provider.rail = { _ in
            let t = clock.now
            return .fresh(Rail.calls(dep: T.at(10), departed: t >= T.at(10.5)).map { c in
                var c = c
                if c.crs == "WWD", t >= T.at(12.5) { c.actualArrival = c.expectedArrival }
                if c.crs == "CTN", t >= T.at(15.5) { c.actualArrival = c.expectedArrival }
                return c
            }, asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await rig.at(T.t0)
        await rig.at(T.at(1))
        #expect(rig.provider.log.contains("rail:\(Rail.rid)"), "the train's own calls, by its RID")
        await rig.at(T.at(10.6))
        // Location is off: nothing says the rider got on, so the app asks; "I'm on" answers.
        #expect(rig.phase != .onBoard && rig.text == "Did you get on the 08:15?")
        rig.session.send(.confirmBoarded)
        #expect(rig.phase == .onBoard)
        #expect(rig.session.current?.legArrival?.basis == .live)
        await rig.at(T.at(13))
        #expect(rig.phase == .approaching && rig.text == "Get off next stop · Charlton")
        await rig.at(T.at(16))
        #expect(rig.phase == .arrived && rig.text == "You've arrived · Charlton")
    }

    @Test func anOvergroundRowsVehicleIdIsItsRID() {
        let leg = TripPlanLeg(id: "o", mode: .overground, line: LineRef(id: "lioness", name: "Lioness"), board: StopRef(id: "910GHGHI", name: "Highbury"), alight: nil)
        let row = T.row(line: "Lioness", mode: .overground, at: T.at(5), vehicle: "202610146736991")
        let key = RunMatcher.key(for: row, leg: leg, rows: [row])
        #expect(key.kind == .darwinRID && key.vehicle == "202610146736991" && key.wire == "rail:202610146736991")
        // R53 (Change 134): keyed by the RID, but followed by TfL's calls for that vehicle, never the National Rail path.
        #expect(TrackerKind.of(leg, run: key) == .vehicle)
    }

    // MARK: R20: whole words

    @Test func tonbridgeIsNotLondonBridge() {
        var leg = Rail.leg()
        leg.towards = "London Bridge"
        leg.direction = nil
        #expect(!RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "Tonbridge"), leg: leg))
        #expect(RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "London Bridge"), leg: leg))
        var bus = T.busLeg()
        bus.towards = "North Greenwich"
        #expect(RunMatcher.goesTheLegsWay(T.row(line: "486", mode: .bus, at: T.t0, destination: "Blackheath Village Or North Greenwich"), leg: bus))
    }

    /// R255: the run matcher shares the Leave-by rule: Stratford is not Stratford International.
    @Test func stratfordIsNotStratfordInternational() {
        var leg = Rail.leg()
        leg.towards = "Stratford International"
        leg.direction = nil
        #expect(!RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "Stratford"), leg: leg))
        #expect(RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "Stratford International"), leg: leg))
        leg.towards = "Blackheath Village Or North Greenwich"
        #expect(RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "North Greenwich"), leg: leg))
    }

    @Test func kewBridgeIsNotLondonBridge() {
        // Review of #245: the trip engine shares the Leave-by rule, so London Bridge is never found inside Kew Bridge,
        // and a longer form of the same place still is.
        var leg = Rail.leg()
        leg.towards = "London Bridge"
        leg.direction = nil
        #expect(!RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "Kew Bridge"), leg: leg))
        #expect(RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "London Bridge Bus Station"), leg: leg))
        leg.towards = "Kew Bridge"
        #expect(!RunMatcher.goesTheLegsWay(T.row(line: "SE", mode: .nationalRail, at: T.t0, destination: "London Bridge"), leg: leg))
    }
}
