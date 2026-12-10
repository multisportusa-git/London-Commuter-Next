@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 defect B (phone, 25 Oct; recorded ride 2026-10-13_162716-HammersmithCity): the broker's Hammersmith & City sequence
// lists West Ham twice, the hub `HUBWEH` "West Ham" (chainage 19412) and the station `940GZZLUWHM` "West Ham Underground
// Station" (19414). A trip opened from the West Ham board boards at `HUBWEH`; the train's calls name `940GZZLUWHM`. The stop
// list showed West Ham twice, before boarding ("still to come" twice) and on board ("passed, You board here" AND "the next
// stop") for 4+ minutes. One place is one row: the hub and its station are one stop, never both passed and next.

enum HCWestHam {
    static let t0 = DepartureFormatting.date(fromISO8601: "2026-10-13T15:27:16Z") ?? .distantPast
    static func iso(_ s: String) -> Date { DepartureFormatting.date(fromISO8601: s) ?? .distantPast }

    /// The recorded sequence from Bromley-by-Bow on (as the broker gave it, stationIndex 24 = HUBWEH, shifted to 1 here).
    static let sequence = LineSequence(lineId: "hammersmith-city", lineName: "Hammersmith & City",
                                       direction: "Hammersmith (H&C Line)  ↔  Barking ", stations: [
        LineStation(id: "940GZZLUBBB", name: "Bromley-by-Bow Underground Station", lat: 51.524839, lon: -0.011538, chainage: 18209),
        LineStation(id: "HUBWEH", name: "West Ham", lat: 51.528178, lon: 0.004997, chainage: 19412),
        LineStation(id: "940GZZLUWHM", name: "West Ham Underground Station", lat: 51.528136, lon: 0.005055, chainage: 19414),
        LineStation(id: "940GZZLUPLW", name: "Plaistow Underground Station", lat: 51.531341, lon: 0.017451, chainage: 20344),
        LineStation(id: "940GZZLUUPK", name: "Upton Park Underground Station", lat: 51.53534, lon: 0.035263, chainage: 21654),
        LineStation(id: "940GZZLUEHM", name: "East Ham Underground Station", lat: 51.538948, lon: 0.051186, chainage: 22828),
        LineStation(id: "940GZZLUBKG", name: "Barking Underground Station", lat: 51.539321, lon: 0.081053, chainage: 24896),
    ], stationIndex: 1)

    /// The train 270's calls at 15:28:09 (recorded): West Ham under the station id only.
    static let calls = [
        T.call("940GZZLUWHM", "West Ham Underground Station", iso("2026-10-13T15:30:00Z")),
        T.call("940GZZLUPLW", "Plaistow Underground Station", iso("2026-10-13T15:31:31Z")),
        T.call("940GZZLUUPK", "Upton Park Underground Station", iso("2026-10-13T15:33:29Z")),
        T.call("940GZZLUEHM", "East Ham Underground Station", iso("2026-10-13T15:35:30Z")),
        T.call("940GZZLUBKG", "Barking Underground Station", iso("2026-10-13T15:39:00Z")),
    ]

    /// The board row tapped at West Ham (`HUBWEH`): train 270 to Barking.
    @MainActor static func plan() -> PlannedTrip {
        let row = T.row(line: "Hammersmith & City", mode: .tube, at: iso("2026-10-13T15:30:00Z"), platform: "Eastbound - Platform 2",
                        direction: "Eastbound", destination: "Barking", vehicle: "270")
        return TripBridge.plan(station: Station(id: "HUBWEH", name: "West Ham", lat: 51.528178, lon: 0.004997), departure: row,
                               lineID: "hammersmith-city", origin: .newBoard, now: t0, id: "hc-weh")
    }

    @MainActor static func rig(onBoard: Bool) async -> Rig {
        let r = Rig(now: t0)
        r.provider.sequence = { _, _ in .fresh(sequence, asOf: t0) }
        r.provider.vehicle = { _, _ in .fresh(calls, asOf: t0) }
        r.session.start(TripStartRequest(plan: plan(), alreadyOnBoard: onBoard))
        await r.at(t0.addingTimeInterval(60))
        return r
    }
}

@MainActor
@Suite struct HubStationOnePlaceL2BTests {
    func westHams(_ r: Rig) -> [TripProgressStop] {
        (r.session.current?.progress?.stops ?? []).filter { TripPlan.placeKey($0.name) == "west ham" }
    }

    @Test(arguments: [false, true])
    func westHamIsOneRow(onBoard: Bool) async throws {
        let r = await HCWestHam.rig(onBoard: onBoard)
        let stops = try #require(r.session.current?.progress?.stops, "precondition: a stop list")
        #expect(!stops.isEmpty)
        #expect(westHams(r).count == 1, "West Ham listed \(westHams(r).count) times: \(stops.map { "\($0.name) \($0.status)" })")
        #expect(westHams(r).first?.isBoarding == true, "West Ham is where the rider boards")
    }

    @Test func onBoardWestHamIsNeverBothPassedAndNext() async throws {
        let r = await HCWestHam.rig(onBoard: true)
        let statuses = Set(westHams(r).map(\.status))
        #expect(!(statuses.contains(.passed) && statuses.contains(.next)), "West Ham both passed and the next stop")
        let stops = r.session.current?.progress?.stops ?? []
        #expect(stops.filter { $0.status == .next }.count <= 1)
    }

    /// The collapse itself: a hub and its station side by side are one stop; the leg's id is kept, the other is its alias.
    @Test func aHubAndItsStationCollapseKeepingTheLegsId() {
        let (seq, aliases) = HCWestHam.sequence.collapsingHubDuplicates(keep: ["HUBWEH"])
        #expect(seq.stations.map(\.id) == ["940GZZLUBBB", "HUBWEH", "940GZZLUPLW", "940GZZLUUPK", "940GZZLUEHM", "940GZZLUBKG"])
        #expect(aliases == ["940GZZLUWHM": "HUBWEH"])
        #expect(seq.stationIndex == 1)
        // With no leg id among them, the station's own id (the one the vehicles call at) is kept.
        let (plain, a2) = HCWestHam.sequence.collapsingHubDuplicates(keep: [])
        #expect(plain.stations.map(\.id).contains("940GZZLUWHM") && !plain.stations.map(\.id).contains("HUBWEH"))
        #expect(a2 == ["HUBWEH": "940GZZLUWHM"])
        // Never two different places, and never two non-hub stops (a bus stop pair of one name across the road).
        let far = LineSequence(lineId: "x", lineName: "x", direction: "", stations: [
            LineStation(id: "HUBAAA", name: "A", chainage: 0), LineStation(id: "940GZZLUBBB", name: "B", chainage: 1)], stationIndex: 0)
        #expect(far.collapsingHubDuplicates(keep: []).0.stations.count == 2)
        let bus = LineSequence(lineId: "x", lineName: "x", direction: "", stations: [
            LineStation(id: "490A", name: "Stop", chainage: 0), LineStation(id: "490B", name: "Stop", chainage: 5)], stationIndex: 0)
        #expect(bus.collapsingHubDuplicates(keep: []).0.stations.count == 2)
    }
}

// L2 defect A (Jubilee row tap at North Greenwich: no trip, no message), the hub-origin case: the recorded board
// (2026-10-13_161247-Jubilee, `/v1/stations/HUBNGW/board` at 15:12:02) has train 350 (15:06:49, already gone; its calls
// start at Canary Wharf) and "ZZ00ZZZ" (15:15:49); the sequence lists `HUBNGW` and `940GZZLUNGW` side by side. A tap on
// either row opens a trip the screen shows (the hub-origin case is not what made the tap silent).
enum JubNGW {
    static let now = HCWestHam.iso("2026-10-13T15:12:47Z")
    static let sequence = LineSequence(lineId: "jubilee", lineName: "Jubilee", direction: "Stratford  ↔  Stanmore ", stations: [
        LineStation(id: "940GZZLUWHM", name: "West Ham Underground Station", lat: 51.528136, lon: 0.005055, chainage: 1630),
        LineStation(id: "940GZZLUCGT", name: "Canning Town Underground Station", lat: 51.513584, lon: 0.008322, chainage: 3264),
        LineStation(id: "HUBNGW", name: "North Greenwich", lat: 51.500474, lon: 0.004295, chainage: 4748),
        LineStation(id: "940GZZLUNGW", name: "North Greenwich Underground Station", lat: 51.50047, lon: 0.004287, chainage: 4749),
        LineStation(id: "940GZZLUCYF", name: "Canary Wharf Underground Station", lat: 51.503488, lon: -0.018246, chainage: 6343),
        LineStation(id: "940GZZLUCWR", name: "Canada Water Underground Station", lat: 51.497931, lon: -0.049405, chainage: 8584),
    ], stationIndex: 2)
}

@MainActor
@Suite struct HubOriginJubileeL2ATests {
    @Test(arguments: [("350", "2026-10-13T15:06:49Z"), ("ZZ00ZZZ", "2026-10-13T15:15:49Z")])
    func aRowTapAtTheHubOpensATrip(vehicle: String, at: String) async throws {
        let r = Rig(now: JubNGW.now)
        r.provider.sequence = { _, _ in .fresh(JubNGW.sequence, asOf: JubNGW.now) }
        r.provider.vehicle = { _, _ in
            .fresh([T.call("940GZZLUCYF", "Canary Wharf Underground Station", HCWestHam.iso("2026-10-13T15:13:01Z")),
                    T.call("940GZZLUCWR", "Canada Water Underground Station", HCWestHam.iso("2026-10-13T15:16:02Z"))], asOf: JubNGW.now)
        }
        let root = TripRoot(session: { r.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let row = Departure(line: "Jubilee", mode: "tube", platform: "", direction: "", destination: "Stanmore Underground Station",
                            expectedAt: at, scheduledAt: at, secondsToArrive: 0, operatorName: nil, status: nil, currentLocation: nil,
                            vehicleId: vehicle, serviceId: nil)
        let plan = TripBridge.plan(station: Station(id: "HUBNGW", name: "North Greenwich"), departure: row, lineID: "jubilee",
                                   origin: .newBoard, now: JubNGW.now, id: "jub-\(vehicle)")
        #expect(root.start(TripStartRequest(plan: plan)) == .started)
        #expect(root.showsTripScreen, "\(vehicle): the tap opened nothing")
        await r.at(JubNGW.now.addingTimeInterval(20))
        #expect(root.showsTripScreen || root.startFailed, "\(vehicle): the screen went with no word after one poll")
    }
}
