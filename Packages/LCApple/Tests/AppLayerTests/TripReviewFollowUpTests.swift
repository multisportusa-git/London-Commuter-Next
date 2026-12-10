@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 follow-up review (14 Oct): each item with the test that failed on 8930b38.

@Suite("TripSession: follow-up review")
@MainActor
struct TripReviewFollowUpTests {
    // MARK: The run's direction comes from the leg

    /// A westbound rider at Stop 3 (tube stations share one id both ways). Train 361 first passes eastbound towards
    /// the end of the line, reverses at Stop 6, then comes back westbound: that second pass is the rider's train.
    @Test func aTrainPassingTheWrongWayFirstIsNotYetComingNeverGoneOrBoarded() async {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        let s = T.busStops
        let c: @Sendable (Int, Double) -> VehicleCall = { i, m in T.call(T.busStops[i].id, T.busStops[i].name, T.at(m)) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            let calls: [VehicleCall]
            if t < T.at(1.5) {
                calls = [c(2, 0.5), c(3, 1), c(4, 3), c(5, 5), c(6, 7), c(5, 10), c(4, 12), c(3, 14), c(2, 16), c(1, 18)]
            } else if t < T.at(6) {
                calls = [c(4, 3), c(5, 5), c(6, 7)]          // eastbound only: the return is not listed yet
            } else if t < T.at(9) {
                calls = [c(6, 7)]                             // at the end of the line
            } else if t < T.at(14.5) {
                calls = [c(4, 12), c(3, 14), c(2, 16), c(1, 18)]
            } else {
                calls = [c(2, 16), c(1, 18)]
            }
            return .fresh(calls, asOf: t)
        }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let west = T.row(line: "Jubilee", mode: .tube, at: T.at(14), platform: "1", direction: "Westbound", destination: "Stop 0", vehicle: "361")
            let east = T.row(line: "Jubilee", mode: .tube, at: T.at(1), platform: "2", direction: "Eastbound", destination: "Stop 6", vehicle: "361")
            return .fresh(t < T.at(1.5) ? [east, west] : (t < T.at(14.5) ? [west] : []), asOf: t)
        }
        let leg = TripPlanLeg(id: "jw", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "S3", name: "Stop 3", point: "1", pointKind: .platform, latitude: s[3].lat, longitude: s[3].lon),
                              alight: StopRef(id: "S1", name: "Stop 1"), direction: DirectionLabel(sign: "Westbound"), towards: "Stop 0",
                              plannedDeparture: T.at(14), walkSeconds: 0, run: .tube(line: "jubilee", train: "361"))
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        var phases: [LegPhase] = []
        for m in [0.0, 1.2, 2, 4, 7, 9.5, 11, 13.4, 15] {
            loc.put(s[3].lat, s[3].lon, at: T.at(m))   // waiting on the westbound platform
            await rig.at(T.at(m))
            if let p = rig.phase, phases.last != p { phases.append(p) }
            #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false, "\(m): never 'didn't show'")
            if m < 15 { #expect(rig.phase != .onBoard, "\(m): the eastbound pass is not the rider's train") }
        }
        #expect(phases == [.atStop, .boarding, .onBoard], "\(phases)")
    }

    /// No alighting stop and no destination (tube rows lack destinationName at times): the sign word ("Southbound",
    /// from the plan or the boarding row) gives the leg's direction along the line.
    @Test func withNoAlightingStopOrTowardsTheSignWordGivesTheDirection() async {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        let c: @Sendable (Int, Double) -> VehicleCall = { i, m in T.call(T.busStops[i].id, T.busStops[i].name, T.at(m)) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            let calls: [VehicleCall]
            if t < T.at(1.5) { calls = [c(2, 0.5), c(3, 1), c(4, 3), c(5, 5), c(6, 7)] }   // northbound, the wrong way
            else if t < T.at(6) { calls = [c(4, 3), c(5, 5), c(6, 7)] }
            else if t < T.at(14.5) { calls = [c(5, 10), c(4, 12), c(3, 14), c(2, 16)] }    // back southbound
            else { calls = [c(2, 16), c(1, 18)] }
            return .fresh(calls, asOf: t)
        }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let south = T.row(line: "Jubilee", mode: .tube, at: T.at(14), platform: "1", direction: "Southbound", destination: "", vehicle: "361")
            return .fresh(t < T.at(14.5) ? [south] : [], asOf: t)
        }
        let s = T.busStops
        let leg = TripPlanLeg(id: "js", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "S3", name: "Stop 3", point: "1", pointKind: .platform, latitude: s[3].lat, longitude: s[3].lon),
                              alight: nil, direction: DirectionLabel(sign: "Southbound"), towards: nil,
                              plannedDeparture: T.at(14), walkSeconds: 0, run: .tube(line: "jubilee", train: "361"))
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        var phases: [LegPhase] = []
        for m in [0.0, 2, 4, 9.5, 13.4, 15] {
            loc.put(s[3].lat, s[3].lon, at: T.at(m))
            await rig.at(T.at(m))
            if let p = rig.phase, phases.last != p { phases.append(p) }
            if m < 15 { #expect(rig.phase != .onBoard, "\(m): the northbound pass is not the rider's train") }
            #expect(rig.session.current?.issues.contains { $0.kind == .ghost } == false)
        }
        #expect(phases == [.atStop, .boarding, .onBoard], "\(phases)")
    }

    /// West Ham, Jubilee, "Westbound": the line really runs south to Canning Town there (~173°, 97° off west) and
    /// north-west to Stratford (~335°, 65° off). The sign word is ambiguous, so it gives no direction; a train passing
    /// eastbound to Stratford is never "coming" or "left", and "left" is judged from the board row alone.
    @Test func anAmbiguousSignWordAtWestHamGivesNoDirection() async throws {
        let fixture = try #require(HarnessFixture.shared?.legs.first { $0.name == "jubilee" })
        let seq = fixture.sequence
        let whm = fixture.stop("940GZZLUWHM")
        let wlat = try #require(whm.latitude), wlon = try #require(whm.longitude)
        #expect(VehicleRunTracker.signDirection("Westbound", board: try #require(seq.stations.firstIndex { $0.id == "940GZZLUWHM" }), sequence: seq) == nil)

        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        let c: @Sendable (String, Double) -> VehicleCall = { id, m in T.call(id, id, T.at(m)) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            let calls: [VehicleCall]
            if t < T.at(1.5) { calls = [c("940GZZLUCGT", 1), c("940GZZLUWHM", 2), c("940GZZLUSTD", 5)] }   // eastbound first
            else if t < T.at(7) { calls = [c("940GZZLUSTD", 5)] }
            else if t < T.at(12.5) { calls = [c("940GZZLUWHM", 12), c("940GZZLUCGT", 14), c("940GZZLUNGW", 17)] }
            else { calls = [c("940GZZLUCGT", 14), c("940GZZLUNGW", 17)] }
            return .fresh(calls, asOf: t)
        }
        rig.provider.arrivals = { _ in
            let t = clock.now
            let east = T.row(line: "Jubilee", mode: .tube, at: T.at(2), platform: "2", direction: "Eastbound", destination: "", vehicle: "361")
            let west = T.row(line: "Jubilee", mode: .tube, at: T.at(12), platform: "1", direction: "Westbound", destination: "", vehicle: "361")
            return .fresh(t < T.at(2.5) ? [east, west] : (t < T.at(12.4) ? [west] : []), asOf: t)
        }
        let leg = TripPlanLeg(id: "whm", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "940GZZLUWHM", name: "West Ham", point: "1", pointKind: .platform, latitude: wlat, longitude: wlon),
                              alight: nil, direction: DirectionLabel(sign: "Westbound"), towards: nil,
                              plannedDeparture: T.at(12), walkSeconds: 0, run: .tube(line: "jubilee", train: "361"))
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        var phases: [LegPhase] = []
        for m in [0.0, 1, 3, 5, 8, 11.3, 12.6, 13.2, 13.8] {
            loc.put(wlat, wlon, at: T.at(m))
            await rig.at(T.at(m))
            if let p = rig.phase, phases.last != p { phases.append(p) }
            if m < 13 { #expect(rig.phase != .onBoard, "\(m): the eastbound pass is not the rider's train") }
            #expect(rig.session.current?.issues.contains { $0.kind == .didYouBoard } == false, "\(m)")
        }
        #expect(phases == [.atStop, .boarding, .onBoard], "\(phases)")
    }

    /// Nothing at all says which way (no alighting stop, destination or sign word): before boarding no direction is
    /// learnt, and "it has left" needs the run's calls to have shown the boarding stop first.
    @Test func withNoDirectionAtAllATrainThatNeverListedTheStopHasNotLeft() async {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh([T.call("S4", "Stop 4", T.at(3)), T.call("S5", "Stop 5", T.at(5))], asOf: clock.now) }
        let leg = TripPlanLeg(id: "jx", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
                              board: StopRef(id: "S3", name: "Stop 3", latitude: T.busStops[3].lat, longitude: T.busStops[3].lon),
                              alight: nil, plannedDeparture: T.at(14), walkSeconds: 0, run: .tube(line: "jubilee", train: "361"))
        rig.session.start(TripStartRequest(plan: T.plan([leg])))
        for m in [0.0, 1, 2] {
            loc.put(T.busStops[3].lat, T.busStops[3].lon, at: T.at(m))
            await rig.at(T.at(m))
            #expect(rig.phase != .onBoard, "\(m)")
        }
    }

    // MARK: (a) An unanswered question expires

    @Test func anUnansweredDidYouGetOnEndsAfter15Minutes() async {
        let trip = BusTrip(walk: nil, location: FakeLocation(status: .denied))
        let rig = trip.rig
        await rig.at(T.t0)
        await rig.at(T.at(9))
        #expect(rig.text == "Did you get on the 08:13?")
        await rig.at(T.at(20))
        #expect(rig.text == "Did you get on the 08:13?", "still asked inside 15 minutes")
        await rig.at(T.at(24.5))
        #expect(rig.phase == .ended && rig.session.pill == nil, "unanswered: the trip ends, it never claims either way")
        #expect(rig.session.engine?.needs(now: T.at(25)).isEmpty == true, "nothing more polled")
        #expect(rig.location.stops == 1)
    }

    // MARK: (b) The in-flight guard belongs to one trip

    @Test func theFirstPollOfANewTripIsNotSkippedByTheOldTripsPoll() async {
        let provider = GatedProvider()
        let clock = TripTestClock(T.t0)
        let session = TripSession(provider: provider, now: { clock.now }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)], id: "A")))
        let a = Task { await session.tick() }
        await provider.untilEntered()
        session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)], id: "B")))
        let b = Task { await session.tick() }
        for _ in 0..<50 where provider.entries < 2 { await Task.yield() }
        #expect(provider.entries == 2, "B's first poll runs while A's is still out")
        provider.answer(.fresh([], asOf: T.t0))
        provider.answer(.fresh([T.row(line: "486", mode: .bus, at: T.at(8), vehicle: "YX61DPF")], asOf: T.t0))
        await a.value
        await b.value
        #expect(session.current?.tripID == "B" && session.current?.freshness.kind == .live)
    }

    // MARK: (c) Battery

    @Test func theGPSIsPreciseOnlyFromTenMinutesBeforeDepartureThroughBoarding() {
        let dep = T.at(30)
        #expect(LocationPolicy.for(phase: .planned, departure: dep, now: T.t0) == .coarse)
        #expect(LocationPolicy.for(phase: .walking, departure: dep, now: T.at(19)) == .coarse)
        #expect(LocationPolicy.for(phase: .walking, departure: dep, now: T.at(20)) == .precise)
        #expect(LocationPolicy.for(phase: .atStop, departure: dep, now: T.at(25)) == .precise)
        #expect(LocationPolicy.for(phase: .boarding, departure: dep, now: T.at(35)) == .precise)
        #expect(LocationPolicy.for(phase: .planned, departure: nil, now: T.t0) == .coarse, "no time known: battery first (Change 240, M6)")
        #expect(LocationPolicy.for(phase: .onBoard, departure: dep, now: T.at(40)) == .riding)
        #expect(LocationPolicy.coarse.distanceFilter == 20 && LocationPolicy.coarse.accuracy >= 100)
        #expect(LocationPolicy.riding.distanceFilter < 0, "on board every move: a train standing at a surface station keeps a fresh fix")
    }

    @Test func theSessionSetsThePolicyAsTheTripGoes() async {
        let loc = FakeLocation(status: .denied)
        let rig = BusTrip(walk: 240, location: loc).rig
        await rig.at(T.t0)
        #expect(loc.policy == .precise, "08:13 is under 10 minutes away")
        // A bus 40 minutes off, nothing heard from the broker yet: coarse until 10 minutes before.
        let far = Rig(location: FakeLocation(status: .denied))
        far.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: 240, departure: T.at(40))])))
        await far.at(T.t0)
        #expect(far.location.policy == .coarse)
        await far.at(T.at(31))
        #expect(far.location.policy == .precise)
    }
}
