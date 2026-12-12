@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 162 (ledger R127, P1; Phase A analysis of the overnight recordings 14 Oct): TfL gives the tube train number
// "000" as a placeholder (10,425 of 15,579 Metropolitan call rows, 184 Jubilee rows, every DLR row). The app took
// "000" as a real train number, so every "000" Metropolitan train keyed as one run (`tube:metropolitan:000`) and a
// trip could jump to another train: a wrong vehicle shown as the rider's. An all-zero (or empty) vehicle id is now
// missing at every identity boundary: the leg falls to the held tracker (as the DLR does) and follows its own train by
// the board's times. Real ids ("446") key exactly as before.

/// The g060 recording (`.qa/tonight-2026-10-14/g060/journey.jsonl`, Metropolitan, Northwood Hills 940GZZLUNWH to
/// Finchley Road, 14 Oct 21:30 London), compacted: the southbound rows at Northwood Hills (0) and Pinner (1), poll by
/// poll; every one of them carried vehicleId "000". Times are seconds after 20:30:00Z. The rider's train is the
/// Baker Street train due at Northwood Hills 20:35:29-20:36:34; it left by 20:37:52 (gone from 472 on, one flicker
/// at 452), and was at Pinner until 20:39:33. The next "000" trains south are the Aldgate (20:55, listed from 290 on)
/// and one with no destination (20:48-20:49, from 532 on).
enum G060Fixture {
    static let t0 = DepartureFormatting.date(fromISO8601: "2026-10-14T20:30:00Z") ?? .distantPast
    static func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    static let northwoodHills = Station(id: "940GZZLUNWH", name: "Northwood Hills", lat: 51.600572, lon: -0.409464)
    static let ids = ["940GZZLUNWH", "940GZZLUPNR"]
    static let polls: [(t: Double, rows: [(stop: Int, at: Double, destination: String)])] = [
        (147, [(0, 328, ""), (1, 477, "")]),
        (169, [(0, 331, ""), (1, 451, "")]),
        (189, [(0, 331, ""), (1, 451, "")]),
        (209, [(0, 330, "Baker Street"), (1, 480, "Baker Street")]),
        (229, [(0, 359, "Baker Street"), (1, 509, "Baker Street")]),
        (249, [(0, 359, "Baker Street"), (1, 509, "Baker Street")]),
        (270, [(0, 359, "Baker Street"), (1, 509, "Baker Street")]),
        (290, [(0, 330, "Baker Street"), (0, 1530, "Aldgate"), (1, 480, "Baker Street"), (1, 1710, "Aldgate")]),
        (310, [(0, 330, "Baker Street"), (0, 1530, "Aldgate"), (1, 480, "Baker Street"), (1, 1710, "Aldgate")]),
        (330, [(0, 329, "Baker Street"), (0, 1560, "Aldgate"), (1, 480, "Baker Street"), (1, 1740, "Aldgate")]),
        (350, [(0, 334, "Baker Street"), (0, 1590, "Aldgate"), (1, 510, "Baker Street"), (1, 1770, "Aldgate")]),
        (371, [(0, 359, "Baker Street"), (0, 1560, "Aldgate"), (1, 540, "Baker Street"), (1, 1740, "Aldgate")]),
        (391, [(0, 359, "Baker Street"), (0, 1560, "Aldgate"), (1, 540, "Baker Street"), (1, 1740, "Aldgate")]),
        (411, [(0, 394, "Baker Street"), (0, 1529, "Aldgate"), (1, 569, "Baker Street"), (1, 1709, "Aldgate")]),
        (431, [(0, 1529, "Aldgate"), (1, 569, "Baker Street"), (1, 1709, "Aldgate")]),
        (452, [(0, 394, "Baker Street"), (0, 1529, "Aldgate"), (1, 569, "Baker Street"), (1, 1709, "Aldgate")]),
        (472, [(0, 1529, "Aldgate"), (1, 569, "Baker Street"), (1, 1709, "Aldgate")]),
        (492, [(0, 1621, "Aldgate"), (1, 478, "Baker Street"), (1, 1801, "Aldgate")]),
        (512, [(0, 1621, "Aldgate"), (1, 478, "Baker Street"), (1, 1801, "Aldgate")]),
        (532, [(0, 1175, ""), (0, 1655, "Aldgate"), (1, 513, "Baker Street"), (1, 1295, ""), (1, 1835, "Aldgate")]),
        (553, [(0, 1135, ""), (0, 1675, "Aldgate"), (1, 539, "Baker Street"), (1, 1315, ""), (1, 1855, "Aldgate")]),
        (573, [(0, 1135, ""), (0, 1675, "Aldgate"), (1, 539, "Baker Street"), (1, 1315, ""), (1, 1855, "Aldgate")]),
        (593, [(0, 1173, ""), (0, 1712, "Aldgate"), (1, 1292, ""), (1, 1832, "Aldgate")]),
        (613, [(0, 1173, ""), (0, 1712, "Aldgate"), (1, 1292, ""), (1, 1832, "Aldgate")]),
        (635, [(0, 1137, ""), (0, 1737, "Aldgate"), (1, 1317, ""), (1, 1857, "Aldgate")]),
        (655, [(0, 1172, ""), (0, 1772, "Aldgate"), (1, 1352, ""), (1, 1892, "Aldgate")]),
    ]

    static func row(_ at: Double, _ destination: String) -> Departure {
        T.row(line: "Metropolitan", mode: .tube, at: Self.at(at), platform: "Southbound - Platform 2", direction: "Southbound",
              destination: destination, vehicle: "000")
    }

    /// One station's arrivals at `t`: the last recorded poll, as the broker gave it.
    static func arrivals(_ id: String, at t: Date) -> [Departure] {
        guard let i = ids.firstIndex(of: id) else { return [] }
        let poll = polls.last { at($0.t) <= t } ?? polls[0]
        return poll.rows.filter { $0.stop == i }.map { row($0.at, $0.destination) }
    }

    static let sequence = LineSequence(lineId: "metropolitan", lineName: "Metropolitan", direction: "inbound", stations: [
        LineStation(id: "940GZZLUNWH", name: "Northwood Hills", lat: 51.600572, lon: -0.409464),
        LineStation(id: "940GZZLUPNR", name: "Pinner", lat: 51.592901, lon: -0.381161),
        LineStation(id: "940GZZLUNHA", name: "North Harrow", lat: 51.584872, lon: -0.362408),
        LineStation(id: "940GZZLUHOH", name: "Harrow-on-the-Hill", lat: 51.579195, lon: -0.337225),
        LineStation(id: "940GZZLUFYR", name: "Finchley Road", lat: 51.546825, lon: -0.179845),
    ], stationIndex: 0)
}

@Suite("Change 162 (R127): a tube train number of \"000\" is no train number")
@MainActor
struct TripTubePlaceholderIdTests {
    static let met = LineRef(id: "metropolitan", name: "Metropolitan")

    func metLeg(run: RunKey? = nil) -> TripPlanLeg {
        TripPlanLeg(id: "met", mode: .tube, line: Self.met,
                    board: StopRef(id: "940GZZLUNWH", name: "Northwood Hills", point: "2", pointKind: .platform),
                    alight: StopRef(id: "940GZZLUFYR", name: "Finchley Road"), towards: "Baker Street",
                    plannedDeparture: G060Fixture.at(330), run: run)
    }

    // MARK: (a) two different "000" trains are never one run

    @Test func placeholderVehicleIdsAreMissing() {
        for raw in ["000", "0", "00", "0000", " 000 ", "", "   ", "null"] {
            #expect(Placeholder.vehicleID(raw) == nil, "\"\(raw)\" was taken as a vehicle id")
        }
        #expect(Placeholder.vehicleID(nil) == nil)
        for real in ["446", "403", "001", "100", "YX61DPF", "202610146736991"] {
            #expect(Placeholder.vehicleID(real) == real)
        }
        #expect(Placeholder.vehicleID(" 446 ") == "446")
    }

    @Test func twoMetropolitanTrainsBothNumbered000AreNeverOneRun() {
        let leg = metLeg()
        let mine = G060Fixture.row(330, "Baker Street")
        let other = G060Fixture.row(1529, "Aldgate")
        let rows = [mine, other]
        let a = RunMatcher.key(for: mine, leg: leg, rows: rows)
        let b = RunMatcher.key(for: other, leg: leg, rows: rows)
        #expect(a.vehicle == nil && b.vehicle == nil, "keyed on a placeholder: \(String(describing: a.wire)) / \(String(describing: b.wire))")
        #expect(a.kind != .tubeTrainNumber && b.kind != .tubeTrainNumber)
        #expect(a.isHeld && b.isHeld)
        #expect(a.wire == nil)
        // A key carrying "000" (an older build's saved plan, a decoded runId) is no train either.
        let saved = RunKey.tube(line: "metropolitan", train: "000")
        #expect(saved.vehicle == nil && saved.isHeld)
        #expect(!saved.isSameRun(RunKey.tube(line: "metropolitan", train: "000")), "two \"000\" trains merged")
        let decoded = try? JSONDecoder().decode(RunKey.self, from: Data(#"{"kind":"tubeTrainNumber","mode":"tube","line":"metropolitan","vehicle":"000"}"#.utf8))
        #expect(decoded != nil && decoded?.vehicle == nil)
        // The board row's own bridge key ("Track" / "I'm on this").
        let bridged = TripBridge.runKey(departure: mine, mode: .tube, lineID: "metropolitan", boardingStopID: "940GZZLUNWH")
        #expect(bridged?.vehicle == nil, "TripBridge keyed on \(String(describing: bridged?.wire))")
        // Held, the other "000" train 20 minutes on is never this run.
        #expect(RunMatcher.find(rows, leg: leg, run: saved, near: G060Fixture.at(330), notBefore: G060Fixture.at(0))
            .flatMap(RunMatcher.time) == G060Fixture.at(330))
        #expect(RunMatcher.find([other], leg: leg, run: saved, near: G060Fixture.at(394), notBefore: G060Fixture.at(0)) == nil,
                "the next \"000\" train was taken for the rider's")
        #expect(RunMatcher.find([other], leg: leg, run: a, near: G060Fixture.at(394), notBefore: G060Fixture.at(0)) == nil)
        // No tube train-number lookup is made for a placeholder, and "000" listed under another line is no twin.
        #expect(TrackerKind.of(leg, run: a) == .held && TrackerKind.of(leg, run: saved) == .held)
        let hc = T.row(line: "Hammersmith & City", mode: .tube, at: G060Fixture.at(331), platform: "Southbound - Platform 2", vehicle: "000")
        #expect(RunMatcher.alsoLines(for: mine, in: [mine, hc]).isEmpty)
    }

    @Test func aPlaceholderIdFromTheBrokerIsDecodedAsMissing() throws {
        let json = #"[{"line":"Metropolitan","mode":"tube","platform":"Southbound - Platform 2","direction":"Southbound","destination":"Baker Street","expectedAt":"2026-10-14T20:35:30Z","secondsToArrive":200,"vehicleId":"000"}]"#
        let rows = try JSONDecoder().decode([Departure].self, from: Data(json.utf8))
        #expect(rows.first?.vehicleId == nil)
        #expect(rows.first?.memoryKey == nil, "\"000\" would share last-seen times between trains")
        let wire = try JSONDecoder().decode(BoardRowWire.self, from: Data(#"{"line":"Metropolitan","mode":"tube","destination":"Baker Street","vehicleId":"000"}"#.utf8))
        #expect(wire.vehicleId == nil && wire.memoryKey == nil)
        // In-memory rows (the Watch, tests) are guarded by the key too.
        #expect(G060Fixture.row(330, "Baker Street").memoryKey == nil)
    }

    // MARK: (b) a trip started on a "000" row follows its own train by the board's times

    @Test func g060TripStartedOnA000RowIsHeldAndNeverJumpsToAnother000Train() async throws {
        let start = G060Fixture.at(209)
        let plan = TripBridge.plan(station: G060Fixture.northwoodHills, departure: G060Fixture.row(330, "Baker Street"),
                                   lineID: "metropolitan", origin: .legacyTrack, now: start, id: "g060")
        #expect(plan.legs.first?.run?.vehicle == nil, "the plan keyed on \(String(describing: plan.legs.first?.run?.wire))")

        let rig = Rig(now: start)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(G060Fixture.sequence, asOf: clock.now) }
        rig.provider.arrivals = { id in .fresh(G060Fixture.arrivals(id, at: clock.now), asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: plan))
        var sawOwnTrain = false
        for poll in G060Fixture.polls where poll.t >= 209 {
            await rig.at(G060Fixture.at(poll.t))
            let m = try #require(rig.session.current)
            let run = m.vehicle?.run
            #expect(run?.vehicle == nil, "at \(poll.t) s the run is keyed on \(String(describing: run?.wire))")
            #expect(TrackerKind.of(m.leg, run: run) == .held)
            #expect(!rig.provider.log.contains { $0.hasPrefix("vehicle:000") }, "the calls of every \"000\" train were asked for")
            if let e = m.vehicle?.departs?.expected {
                // The rider's train (20:35:29-20:36:34), never the 20:48 or 20:55 "000" trains.
                #expect(e < G060Fixture.at(700), "at \(poll.t) s the trip jumped to another \"000\" train due \(e.timeIntervalSince(G060Fixture.t0)) s")
                if e >= G060Fixture.at(320) && e <= G060Fixture.at(400) { sawOwnTrain = true }
            }
        }
        #expect(sawOwnTrain, "the trip never showed its own train")
    }

    // MARK: (c) a real train number keys exactly as before

    @Test func aRealTrainNumberStillKeysAsTheTubeTrain() {
        // g006: Metropolitan 446, Moorgate to Baker Street, 14 Oct 16:52.
        let leg = TripPlanLeg(id: "g006", mode: .tube, line: Self.met,
                              board: StopRef(id: "940GZZLUMGT", name: "Moorgate", point: "1", pointKind: .platform),
                              alight: StopRef(id: "940GZZLUBST", name: "Baker Street"), towards: "Aldgate")
        let row = T.row(line: "Metropolitan", mode: .tube, at: G060Fixture.at(-2200), platform: "Eastbound - Platform 1",
                        direction: "Eastbound", destination: "Aldgate", vehicle: "446")
        let key = RunMatcher.key(for: row, leg: leg, rows: [row])
        #expect(key == RunKey.tube(line: "metropolitan", train: "446"))
        #expect(key.wire == "tube:metropolitan:446")
        #expect(TrackerKind.of(leg, run: key) == .vehicle)
        #expect(TripBridge.runKey(departure: row, mode: .tube, lineID: "metropolitan", boardingStopID: "940GZZLUMGT")
            == RunKey.tube(line: "metropolitan", train: "446"))
        #expect(key.isSameRun(RunKey.tube(line: "metropolitan", train: "446")))
        #expect(row.memoryKey == "Metropolitan/446")
    }

    // MARK: (d) a DLR row is unchanged

    @Test func aDLRRowIsStillHeldOnItsBoardingStop() {
        let leg = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "940GZZDLWHM", name: "West Ham"),
                              alight: nil, towards: "Woolwich Arsenal")
        for vehicle in ["000", nil] {
            let row = T.row(line: "DLR", mode: .dlr, at: T.at(5), platform: "3", destination: "Woolwich Arsenal", vehicle: vehicle)
            #expect(TripBridge.runKey(departure: row, mode: .dlr, lineID: "dlr", boardingStopID: "940GZZDLWHM") == .held(boardingStopID: "940GZZDLWHM"))
            #expect(RunMatcher.key(for: row, leg: leg, rows: [row]) == .held(mode: .dlr, line: "dlr", boardingStopID: "940GZZDLWHM"))
        }
    }
}
