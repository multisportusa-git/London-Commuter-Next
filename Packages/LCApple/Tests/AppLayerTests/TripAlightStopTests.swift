@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 163 (R108): "I'm on this bus" / "Track this bus" built the trip with `alight: nil` even when the app knew where
// the rider gets off (the one-off trip, the commute, the planned journey). The trip now carries it: the stop list marks
// it, "Get off next stop" comes one stop before, the ride arrives there, and the worked-out bound points at it.

@Suite("Change 163: a board-row trip carries the rider's stop (R108)")
@MainActor
struct TripAlightStopTests {
    static let board = Station(id: "S1", name: "Stop 1", lat: T.busStops[1].lat, lon: T.busStops[1].lon)
    static func row(_ t: Date = T.at(1)) -> Departure {
        T.row(line: "486", mode: .bus, at: t, destination: "North Greenwich", vehicle: "YX61DPF")
    }

    func rig(_ seq: LineSequence = T.busSequence, calls: CallsBox) -> Rig {
        let rig = Rig(now: T.t0)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        let row = Self.row()
        rig.provider.arrivals = { _ in .fresh([row], asOf: clock.now) }
        return rig
    }

    // MARK: The plan

    @Test func aBoardRowStartWithAKnownOneOffDestinationCarriesTheStop() {
        let oneOff = AlightCandidate(source: .oneOffTrip, line: "486", from: Self.board, to: Station(id: "S5", name: "Stop 5"))
        let alight = TripBridge.alight([oneOff], station: Self.board, departure: Self.row())
        #expect(alight?.id == "S5")
        #expect(alight?.pointKind == .stopLetter, "a bus stop is a stop, never a platform")
        let plan = TripBridge.plan(station: Self.board, departure: Self.row(), lineID: "486", origin: .legacyImOnThis, now: T.t0,
                                   id: "p", alight: alight)
        #expect(plan.legs.first?.alight?.name == "Stop 5")
        // Nothing known: as before, unknown.
        #expect(TripBridge.plan(station: Self.board, departure: Self.row(), lineID: "486", origin: .legacyImOnThis, now: T.t0, id: "p")
            .legs.first?.alight == nil)
        // Never the boarding stop itself.
        let same = TripBridge.plan(station: Self.board, departure: Self.row(), lineID: "486", origin: .legacyImOnThis, now: T.t0, id: "p",
                                   alight: StopRef(id: "S1", name: "Stop 1"))
        #expect(same.legs.first?.alight == nil)
    }

    @Test func theCommuteLegCarriesTheStopAndAmbiguityIsNil() {
        let commute = AlightCandidate(source: .commuteLeg, line: "486", from: Self.board, to: Station(id: "S4", name: "Stop 4"))
        #expect(TripBridge.alight([commute], station: Self.board, departure: Self.row())?.id == "S4")
        let other = AlightCandidate(source: .commuteLeg, line: "486", from: Self.board, to: Station(id: "S6", name: "Stop 6"))
        #expect(TripBridge.alight([commute, other], station: Self.board, departure: Self.row()) == nil)
        // The planned journey's leg (the broker's stop id) on this line.
        let journey = JourneyRoute(durationMinutes: 12, departureTime: T.iso(T.t0), arrivalTime: T.iso(T.at(12)),
                                   legs: [JourneyLeg(label: "486", color: "", mode: "bus", from: "Stop 1", to: "Stop 5",
                                                     lineName: "486", fromId: "S1", toId: "S5")], transferNote: "")
        #expect(TripBridge.alight(AlightCandidate.legs(of: journey), station: Self.board, departure: Self.row())?.id == "S5")
    }

    // MARK: The trip

    @Test func theTripMarksTheStopWarnsOneStopBeforeAndArrives() async throws {
        let calls = CallsBox()
        calls.calls = T.busCalls(from: 2, first: T.at(1))
        let rig = rig(calls: calls)
        // The place the one-off named, not the line's own stop id: the trip takes the run's stop by name.
        let plan = TripBridge.plan(station: Self.board, departure: Self.row(), lineID: "486", origin: .legacyImOnThis, now: T.t0,
                                   id: "p", alight: StopRef(id: "HUB5", name: "Stop 5", pointKind: .stopLetter))
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await rig.at(T.t0)
        let m = try #require(rig.session.current)
        #expect(m.leg.alight?.id == "S5", "the run's own stop")
        #expect(m.progress?.stops.first(where: \.isAlighting)?.id == "S5")
        #expect(m.progress?.stops.first(where: \.isBoarding)?.id == "S1")
        let screen = TripScreenModel.make(m)
        #expect(screen.header?.to?.value == "Stop 5")
        #expect(screen.progress.first(where: \.isAlighting).map { $0.markers.contains(Phrase(.tripMarkerAlight)) } == true)
        #expect(rig.phase == .onBoard)

        // One stop before: "Get off next stop · Stop 5".
        calls.calls = T.busCalls(from: 5, first: T.at(5))
        await rig.at(T.at(4))
        #expect(rig.phase == .approaching)
        #expect(rig.text == "Get off next stop · Stop 5")

        // TfL has called at Stop 5 and dropped it: arrived there.
        calls.calls = T.busCalls(from: 6, first: T.at(8))
        await rig.at(T.at(6))
        #expect(rig.phase == .arrived || rig.phase == .ended, "\(String(describing: rig.phase))")
    }

    @Test func aStopTheRunDoesntCallAtIsDropped() async throws {
        let calls = CallsBox()
        calls.calls = T.busCalls(from: 2, first: T.at(1))
        let rig = rig(calls: calls)
        let plan = TripBridge.plan(station: Self.board, departure: Self.row(), lineID: "486", origin: .legacyImOnThis, now: T.t0,
                                   id: "p", alight: StopRef(id: "ZZ", name: "Piccadilly Circus"))
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await rig.at(T.t0)
        #expect(rig.session.current?.leg.alight == nil, "never a stop the bus can't reach")
        #expect(rig.phase == .onBoard)
    }

    /// Review (Change 163): tube station ids are the same both ways, so an eastbound commute leg's stop is "on the line" for
    /// a westbound train too. It was kept, and the run was then followed backwards (wrong way, no "Get off next stop").
    @Test func aWestboundRowNeverTakesAnEastboundCommuteStop() async throws {
        let s = T.busStops
        let board = Station(id: "S3", name: "Stop 3", lat: s[3].lat, lon: s[3].lon)
        let west = T.row(line: "Jubilee", mode: .tube, at: T.at(2), platform: "1", direction: "Westbound", destination: "Stop 0", vehicle: "361")
        func alight(commuteTo stop: Int) async -> StopRef? {
            let calls = CallsBox()
            calls.calls = [T.call("S3", "Stop 3", T.at(2)), T.call("S2", "Stop 2", T.at(4)), T.call("S1", "Stop 1", T.at(6)),
                           T.call("S0", "Stop 0", T.at(8))]
            let rig = rig(calls: calls)
            let clock = rig.clock
            rig.provider.arrivals = { _ in .fresh([west], asOf: clock.now) }
            let commute = AlightCandidate(source: .commuteLeg, line: "Jubilee", from: board,
                                          to: Station(id: s[stop].id, name: s[stop].name))
            let given = TripBridge.alight([commute], station: board, departure: west)
            #expect(given?.id == s[stop].id, "unchecked until the line is fetched")
            let plan = TripBridge.plan(station: board, departure: west, lineID: "jubilee", origin: .legacyTrack, now: T.t0, id: "jw",
                                       alight: given)
            rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: false))
            await rig.at(T.t0)
            return rig.session.current?.leg.alight
        }
        #expect(await alight(commuteTo: 5) == nil, "Stop 5 is behind a westbound train")
        #expect(await alight(commuteTo: 1)?.id == "S1", "Stop 1 is ahead of it: kept")
    }

    /// Review (Change 163): a short-working (front display "Stop 4") never reaches a stop beyond it.
    @Test func aShortWorkingDropsAStopBeyondItsEnd() async throws {
        let short = T.row(line: "486", mode: .bus, at: T.at(1), destination: "Stop 4", vehicle: "YX61DPF")
        func alight(_ given: StopRef) async -> StopRef? {
            let calls = CallsBox()
            calls.calls = T.busCalls(from: 2, first: T.at(1), through: 4)
            let rig = rig(calls: calls)
            let clock = rig.clock
            rig.provider.arrivals = { _ in .fresh([short], asOf: clock.now) }
            let plan = TripBridge.plan(station: Self.board, departure: short, lineID: "486", origin: .legacyImOnThis, now: T.t0, id: "sw",
                                       alight: given)
            rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
            await rig.at(T.t0)
            return rig.session.current?.leg.alight
        }
        #expect(await alight(StopRef(id: "HUB6", name: "Stop 6")) == nil, "by name, beyond the run's end")
        #expect(await alight(StopRef(id: "S6", name: "Stop 6")) == nil, "by id, beyond the run's end")
        #expect(await alight(StopRef(id: "HUB4", name: "Stop 4"))?.id == "S4", "its own end: kept")
    }

    @Test func theWorkedOutBoundForAnOnBoardStartPointsAtTheRidersStop() async throws {
        // R128's U-route: east to the rider's stop, then north and back west to the end of the line.
        let pts: [(Double, Double)] = [(51.48, 0.00), (51.48, 0.01), (51.48, 0.02), (51.49, 0.02), (51.50, 0.01), (51.51, -0.01)]
        let seq = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                               stations: pts.enumerated().map { LineStation(id: "U\($0.offset)", name: "U Stop \($0.offset)",
                                                                            lat: $0.element.0, lon: $0.element.1) },
                               stationIndex: 0)
        let board = Station(id: "U0", name: "U Stop 0", lat: 51.48, lon: 0.00)
        let row = T.row(line: "486", mode: .bus, at: T.at(1), destination: "U Stop 5", vehicle: "YX61DPF")
        func heading(alight: StopRef?) async -> CompassPoint8? {
            let calls = CallsBox()
            calls.calls = (1...5).map { T.call("U\($0)", "U Stop \($0)", T.at(Double($0))) }
            let rig = rig(seq, calls: calls)
            rig.session.start(TripStartRequest(plan: TripBridge.plan(station: board, departure: row, lineID: "486", origin: .legacyImOnThis,
                                                                     now: T.t0, id: "u", alight: alight), alreadyOnBoard: true))
            await rig.at(T.t0)
            return rig.session.current?.leg.direction?.heading
        }
        #expect(await heading(alight: nil) == .n, "no stop known: the run's end")
        #expect(await heading(alight: StopRef(id: "", name: "U Stop 2")) == .e)
    }
}
