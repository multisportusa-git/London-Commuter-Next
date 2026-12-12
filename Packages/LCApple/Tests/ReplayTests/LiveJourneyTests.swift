import Device
import CoreLocation
import Foundation
import Testing
@testable import Domain
@testable import TestSupport

// Change 101: JB's 13 Oct trip, run again on 14 Oct with the vehicles that
// were really running, independent of JB: the 486 from Nadine Street to
// North Greenwich, the Jubilee to West Ham, the DLR to Woolwich Arsenal, and
// National Rail to Charlton. scripts/live-journey.py recorded TfL's live
// predictions for each vehicle (National Rail: TfL's timetable), and
// scripts/live-journey-fixture.py made `live-journey-2026-10-14.json`.
//
// Each leg is played through the tracker exactly as the app does: the
// evidence once a second (RouteTrack, TrainProgress), the marker at 60 fps
// (MotionDriver), placed on the map by the drawn line. The bus is drawn on
// TfL's road line, the trains on the shipped rail network. Then, as JB asked:
// - the vehicle stays on the map's roads and tracks: every drawn position is
//   measured against OpenStreetMap's roads and rails (`osm-journey-2026-10-14.json`),
//   not against the line the app drew;
// - it moves fluidly: never backwards, no leap, no freeze while TfL says it
//   moves, no sudden change of speed;
// - it stops where TfL reported, and never runs past a stop before TfL says
//   it got there (which would need it to come back);
// - it leaves and arrives when TfL said, and each change is catchable.

@Suite("Live journey: Nadine Street to Charlton, 14 Oct (Change 101)")
struct LiveJourneyTests {
    struct Fixture: Decodable {
        struct Station: Decodable { let id: String?; let name: String; let lat: Double?; let lon: Double? }
        struct Call: Decodable { let stopId: String; let stopName: String; let expectedAt: String }
        struct Poll: Decodable { let t: String; let calls: [Call] }
        struct Leg: Decodable {
            let name: String, mode: String, lineId: String, board: String, alight: String
            let due: String, arrived: String?
            let stations: [Station]
            let path: [[Double]]?
            let polls: [Poll]
        }
        let legs: [Leg]
    }

    static func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let data = try? Data(contentsOf: coreFixtureURL(name, "json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static let fixture = load("live-journey-2026-10-14", as: Fixture.self)
    static let osm = Ground.load()
    static func date(_ s: String) -> Date { DepartureFormatting.date(fromISO8601: s)! }

    // MARK: Ground truth: OpenStreetMap's roads and rails along the trip

    struct Ground: Sendable {
        /// Segments by kind ("road", "subway", "light_rail", "rail"), in a 100 m grid.
        let grid: [String: [Int64: [(Coordinate, Coordinate)]]]

        static func load() -> Ground? {
            struct Raw: Decodable { let ways: [String: [String]] }
            guard let raw = LiveJourneyTests.load("osm-journey-2026-10-14", as: Raw.self) else { return nil }
            var grid: [String: [Int64: [(Coordinate, Coordinate)]]] = [:]
            for (kind, lines) in raw.ways {
                for encoded in lines {
                    let p = RailNetwork.decode(encoded)
                    for (a, b) in zip(p, p.dropFirst()) {
                        for c in Set([cell(a), cell(b), cell(mid(a, b))]) { grid[kind, default: [:]][c, default: []].append((a, b)) }
                    }
                }
            }
            return Ground(grid: grid)
        }

        static func mid(_ a: Coordinate, _ b: Coordinate) -> Coordinate {
            Coordinate(latitude: (a.latitude + b.latitude) / 2, longitude: (a.longitude + b.longitude) / 2)
        }
        static func cell(_ c: Coordinate) -> Int64 {
            Int64((c.latitude * 1100).rounded(.down)) * 1_000_000 + Int64((c.longitude * 700).rounded(.down))
        }

        /// Metres from c to the nearest way of these kinds, or nil when the
        /// fixture has none within ~200 m (a gap in the ground truth, counted
        /// on its own; it used to be +infinity and trapped in `Int()`: ledger R1).
        func distance(_ c: Coordinate, kinds: [String]) -> Double? {
            var best: Double?
            let key = Self.cell(c)
            for kind in kinds {
                for dy: Int64 in -2...2 { for dx: Int64 in -2...2 {
                    for (a, b) in grid[kind]?[key + dy * 1_000_000 + dx] ?? [] {
                        guard let d = RoutePath([a, b]).project(c)?.offset, d.isFinite else { continue }
                        best = min(best ?? d, d)
                    }
                }}
            }
            return best
        }
    }

    // MARK: Playing a leg as the app does

    struct Frame { let t: Date; let s: Double; let evidence: Double?; let upper: Double? }
    struct Played {
        let leg: Fixture.Leg
        let path: RoutePath
        /// Metres along the drawn line of each stop on the ride (board..alight).
        let stops: [(name: String, s: Double, time: Date?)]
        let boardS: Double, alightS: Double
        var frames: [Frame] = []
        let kinds: [String]
    }

    static func sequence(_ leg: Fixture.Leg) -> LineSequence {
        let stations = leg.stations.map { LineStation(id: $0.id ?? $0.name, name: $0.name, lat: $0.lat, lon: $0.lon, chainage: nil) }
        let board = stations.firstIndex { $0.id == leg.board } ?? 0
        return LineSequence(lineId: leg.lineId, lineName: leg.lineId, direction: "", stations: stations, stationIndex: board, path: leg.path)
    }

    /// The line the app draws: the bus on TfL's road line, a TfL rail line
    /// through the shipped network (LineTimelineView.railGeometry).
    static func geometry(_ leg: Fixture.Leg, _ seq: LineSequence) -> RouteGeometry? {
        if leg.mode == "bus" { return RouteGeometry.build(sequence: seq) }
        guard let network = RailNetwork.shared else { return nil }
        let run = network.track(ids: seq.stations.map(\.id), coordinates: seq.stations.map(\.coordinate))
        guard run.onTrack == run.stretches, run.path.count > 1 else { return nil }
        return RouteGeometry.build(sequence: seq, refined: run.path, refinedSource: .networkTrack)
    }

    /// A bus or TfL train: TfL's predictions for it (the DLR has no vehicle
    /// ids, so the app has only the time due at the boarding stop).
    static func playTfL(_ leg: Fixture.Leg) -> Played? {
        let seq = sequence(leg)
        guard let geo = geometry(leg, seq), !leg.polls.isEmpty else { return nil }
        let isBus = leg.mode == "bus"
        let hasVehicle = leg.mode != "dlr"
        let ids = seq.stations.map(\.id)
        guard let bi = ids.firstIndex(of: leg.board), let ai = ids.firstIndex(of: leg.alight) else { return nil }
        // TfL's last word on each stop's time (what the app keeps as lastPredicted).
        var lastTime: [String: Date] = [:]
        for p in leg.polls { for c in p.calls { lastTime[c.stopId] = date(c.expectedAt) } }
        let chain = geo.chainage
        let stops = (bi...ai).compactMap { i in chain[i].map { (name: seq.stations[i].name, s: $0, time: lastTime[ids[i]]) } }
        var out = Played(leg: leg, path: geo.path, stops: stops, boardS: chain[bi] ?? 0, alightS: chain[ai] ?? geo.path.length,
                         kinds: isBus ? ["road"] : leg.mode == "dlr" ? ["light_rail"] : ["subway", "rail"])
        var driver = MotionDriver(maxSpeed: isBus ? 16 : 40)
        var calls: [VehicleCall]?
        // The app passes each fetch through this before it builds a RouteTrack (LineTimelineView), so a minute
        // flip or a few seconds of revision doesn't pull the evidence about (R12).
        var smoother = PredictionSmoother(mode: leg.mode, policy: .motion)
        var last: [String: Date] = [:]
        var due = leg.due
        var pollIndex = 0
        var evidence: MotionTarget?
        let t0 = date(leg.polls.first!.t)
        let t1 = (leg.arrived.map(date) ?? date(leg.polls.last!.t)).addingTimeInterval(90)
        let fps = 60.0
        var frame = 0
        while true {
            let t = t0.addingTimeInterval(Double(frame) / fps)
            if t > t1 { break }
            var fresh = false
            while pollIndex < leg.polls.count, date(leg.polls[pollIndex].t) <= t {
                let p = leg.polls[pollIndex]
                if hasVehicle {
                    calls = smoother.ingest(p.calls.map { VehicleCall(stopId: $0.stopId, stopName: $0.stopName, expectedAt: $0.expectedAt) })
                    for c in calls ?? [] { last[c.stopId] = date(c.expectedAt) }
                } else if let here = p.calls.first(where: { $0.stopId == leg.board }) {
                    due = here.expectedAt
                }
                pollIndex += 1
                fresh = true
            }
            if frame % Int(fps) == 0 || fresh {
                let dep = Departure(line: leg.lineId, mode: leg.mode, platform: "", direction: "", destination: seq.stations.last!.name,
                                    expectedAt: due, scheduledAt: due, secondsToArrive: 0, operatorName: nil, status: nil)
                let track = RouteTrack(sequence: seq, calls: calls, lastPredicted: last, departure: dep,
                                       monitoredId: leg.board, monitoredName: seq.stations[bi].name, isBus: isBus, now: t,
                                       geometry: geo)
                evidence = track.target
                driver.update(track.target, at: t)
            }
            if let s = driver.frame(at: t) {
                out.frames.append(Frame(t: t, s: s, evidence: evidence?.chainage, upper: evidence?.upper))
            }
            frame += 1
        }
        return out
    }

    /// National Rail as the Commute journey tracker draws it: the shipped
    /// network between the calls, the timetable's departure and arrival,
    /// calls in between spaced evenly (JourneyView.timedLegs).
    static func playRail(_ leg: Fixture.Leg) -> Played? {
        guard let network = RailNetwork.shared, let arrived = leg.arrived else { return nil }
        let ids: [String?] = leg.stations.map(\.id)
        let points = leg.stations.map { s in s.lat.flatMap { lat in s.lon.map { Coordinate(latitude: lat, longitude: $0) } } }
        let run = network.track(ids: ids, coordinates: points)
        guard run.onTrack == run.stretches else { return nil }
        let geo = RouteGeometry.build(line: run.path, stops: points, trackShape: true)
        let chain = TrainProgress.callChainage(geo)
        let dep = date(leg.due), arr = date(arrived)
        let n = leg.stations.count
        var calls: [TrainProgress.Call] = []
        for i in 0..<n {
            let time = dep.addingTimeInterval(arr.timeIntervalSince(dep) * Double(i) / Double(max(1, n - 1)))
            calls.append(TrainProgress.Call(name: leg.stations[i].name, time: time, exact: i == 0 || i == n - 1,
                                            departure: i == 0 ? dep : (i < n - 1 ? time.addingTimeInterval(30) : nil),
                                            coordinate: geo.snapped[i], chainage: chain[i]))
        }
        let stops = (0..<n).map { (name: leg.stations[$0].name, s: chain[$0], time: Optional(calls[$0].time)) }
        var out = Played(leg: leg, path: geo.path, stops: stops, boardS: chain.first ?? 0, alightS: chain.last ?? geo.path.length,
                         kinds: ["rail"])
        let progressLeg = TrainProgress.Leg(legIndex: 0, calls: calls, isLive: false)
        var driver = MotionDriver(maxSpeed: TrainProgress.maxSpeed)
        var evidence: MotionTarget?
        let t0 = dep.addingTimeInterval(-120), t1 = arr.addingTimeInterval(90)
        var frame = 0
        while true {
            let t = t0.addingTimeInterval(Double(frame) / 60)
            if t > t1 { break }
            if frame % 60 == 0 {
                let p = TrainProgress(legs: [progressLeg], now: t, liveLocation: nil)
                evidence = p.target
                driver.update(p.target, at: t)
            }
            if let s = driver.frame(at: t) { out.frames.append(Frame(t: t, s: s, evidence: evidence?.chainage, upper: evidence?.upper)) }
            frame += 1
        }
        return out
    }

    static let played: [Played] = (fixture?.legs ?? []).compactMap { $0.mode == "national-rail" ? playRail($0) : playTfL($0) }

    static func leg(_ name: String) throws -> Played {
        try #require(fixture != nil, "live-journey-2026-10-14.json missing")
        return try #require(played.first { $0.leg.name == name }, "leg \(name) did not play")
    }

    static let legs = ["486", "jubilee", "dlr", "national-rail"]

    /// A measured value for the report, never through `Int()` (which traps on
    /// a non-finite value and takes the whole test process with it: ledger R1).
    static func m(_ x: Double) -> String { x.isFinite ? String(format: "%.0f", x) : "\(x)" }

    /// The sharpest change of direction along a path, in degrees, between
    /// pieces at least 40 m long. Same rule as `RailCoverageTests.sharpestTurn`,
    /// which stays in CommuterCoreTests (a test target cannot see another's types).
    static func sharpestTurn(_ path: [Coordinate]) -> Double? {
        var points: [Coordinate] = []
        for p in path where points.last.map({ RailNetwork.metres($0, p) >= 40 }) ?? true { points.append(p) }
        guard points.count > 2 else { return nil }
        var worst = 0.0
        for i in 1..<(points.count - 1) {
            let a = Heading.bearing(points[i - 1], points[i]), b = Heading.bearing(points[i], points[i + 1])
            worst = max(worst, abs((b - a + 540).truncatingRemainder(dividingBy: 360) - 180))
        }
        return worst
    }

    /// Checks the app doesn't pass yet: each is a cycle 1 item (trip plan
    /// section 8, robustness ledger). Recorded as known issues so the suite
    /// stays green for every build; when the fix lands the known issue stops
    /// being recorded and the test fails until its entry here is removed.
    static let cycle1: [String: String] = [
        // (movesFluidly/486, movesFluidly/jubilee and stopsWhereReportedAndNeverRunsPast/jubilee were here until PR-A1:
        // PredictionSmoother, R12, stopped a few seconds of revision pulling the evidence back behind the drawn vehicle.)
        // A train calls at every station: TripSession runs come to rest on each stop (plan principle 2).
        "stopsWhereReportedAndNeverRunsPast/national-rail": "cycle 1 PR-A: National Rail rests on 2 of 3 stations",
        // The DLR has no vehicle id (data spike): held at the stop in cycle 1, followed stop by stop by the
        // broker's runs in cycle 2 (D5). Until then it has no time at the alighting stop.
        "stopsWhereReportedAndNeverRunsPast/dlr": "cycle 2 D5: the DLR has no vehicle to follow, so it rests on no station (R10)",
        "leavesAndArrivesOnTime/dlr": "cycle 2 D5: no DLR time at the alighting stop without a vehicle (R10)",
        "everyChangeIsCatchable/all": "cycle 2 D5: the DLR leg has no arrival time to check the change against (R10)",
    ]

    static func check(_ test: String, _ leg: String, _ body: () throws -> Void) rethrows {
        if let why = cycle1["\(test)/\(leg)"] {
            withKnownIssue(Comment(rawValue: why)) { try body() }
        } else {
            try body()
        }
    }

    static func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    // MARK: Checks

    /// Every drawn position, once a second, on a real road (bus) or track
    /// (train) as OpenStreetMap has it.
    @Test(arguments: legs)
    func staysOnTheMapsRoadsAndTracks(_ name: String) throws {
        try Self.check("staysOnTheMapsRoadsAndTracks", name) {
            let p = try Self.leg(name)
            let ground = try #require(Self.osm)
            let riding = p.frames.enumerated().filter { $0.offset % 60 == 0 }.map(\.element)
                .filter { $0.s >= p.boardS - 1 && $0.s <= p.alightS + 1 }
            let measured = riding.compactMap { p.path.point(at: $0.s) }.map { ground.distance($0, kinds: p.kinds) }
            let off = measured.compactMap { $0 }.sorted()
            let noGround = measured.count - off.count
            // Every riding second has a way of its kind in the ground truth: a gap
            // fails here, by name, instead of trapping (the DLR's Woolwich tunnel).
            #expect(noGround == 0, "\(noGround) s of \(name) have no OpenStreetMap way within 200 m")
            try #require(off.count > 30)
            let median = off[off.count / 2], p95 = off[min(off.count - 1, Int(Double(off.count) * 0.95))], worst = off[off.count - 1]
            print("[live] \(name): on \(p.kinds.joined(separator: "/")) median \(Self.m(median)) m, 95th \(Self.m(p95)) m, worst \(Self.m(worst)) m over \(off.count) s")
            // A road's centre line to a bus lane, a track's centre line to the
            // drawn line rounded through junctions.
            #expect(median < (name == "486" ? 8 : 6))
            #expect(worst < (name == "486" ? 25 : 20))
        }
    }

    /// The ride really covers the distance between its stops: a train whose
    /// stops can't be placed is drawn inside a few metres and "passes" every
    /// other check without moving (the National Rail leg: ledger R1).
    @Test(arguments: legs)
    func theRideCoversTheDistanceBetweenItsStops(_ name: String) throws {
        try Self.check("theRideCoversTheDistanceBetweenItsStops", name) {
            let p = try Self.leg(name)
            let ends = p.leg.stations.filter { $0.id == p.leg.board || $0.id == p.leg.alight }
            let a = try #require(ends.first.flatMap { s in s.lat.flatMap { lat in s.lon.map { Coordinate(latitude: lat, longitude: $0) } } })
            let b = try #require(ends.last.flatMap { s in s.lat.flatMap { lat in s.lon.map { Coordinate(latitude: lat, longitude: $0) } } },
                                 "\(name): the alighting stop has a position")
            let straight = Self.metres(a, b), drawn = p.alightS - p.boardS
            print("[live] \(name): drawn ride \(Self.m(drawn)) m, straight line \(Self.m(straight)) m")
            #expect(drawn > 0.5 * straight, "\(name): drawn \(Self.m(drawn)) m for \(Self.m(straight)) m between the stops")
        }
    }

    /// The line itself never doubles back (a turnaround on the map).
    @Test(arguments: legs)
    func theDrawnLineNeverTurnsBack(_ name: String) throws {
        try Self.check("theDrawnLineNeverTurnsBack", name) {
            let p = try Self.leg(name)
            let ride = p.path.slice(from: p.boardS, to: p.alightS)
            let turn = Self.sharpestTurn(ride) ?? 0
            print("[live] \(name): sharpest turn on the ride \(Self.m(turn))°")
            #expect(turn < 120)
        }
    }

    /// Fluid: never backwards, never faster than catching up allows, no
    /// freeze while TfL's evidence is ahead, no sudden change of speed.
    @Test(arguments: legs)
    func movesFluidly(_ name: String) throws {
        try Self.check("movesFluidly", name) {
            let p = try Self.leg(name)
            let f = p.frames
            try #require(f.count > 600)
            let steps = zip(f.dropFirst(), f).map { $0.s - $1.s }
            let maxSpeed = name == "486" ? 16.0 : name == "national-rail" ? TrainProgress.maxSpeed : 40.0
            #expect(steps.allSatisfy { $0 >= -1e-9 }, "never backwards")
            let worstStep = steps.max() ?? 0
            #expect(worstStep <= maxSpeed * VehicleMotion.catchUpFactor / 60 + 1e-5, "no leap: worst \(worstStep) m in a frame")
            // Speed over each second, and its change from one second to the next.
            var speeds: [Double] = []
            var i = 0
            while i + 60 < f.count { speeds.append(f[i + 60].s - f[i].s); i += 60 }
            let jerk = zip(speeds.dropFirst(), speeds).map { abs($0 - $1) }.max() ?? 0
            var longest = 0, run = 0
            for k in 1..<f.count {
                let moved = f[k].s - f[k - 1].s
                let ahead = (f[k].evidence ?? f[k].s) - f[k].s > 15 && (f[k].upper ?? .infinity) - f[k].s > 15
                if moved < 1e-4 && ahead { run += 1; longest = max(longest, run) } else { run = 0 }
            }
            print("[live] \(name): \(f.count) frames, top \(Self.m(speeds.max() ?? 0)) m/s, biggest change of speed \(String(format: "%.1f", jerk)) m/s in 1 s, longest freeze with TfL ahead \(String(format: "%.1f", Double(longest) / 60)) s")
            #expect(longest < 30, "no freeze over half a second while TfL says it moves")
            #expect(jerk < (name == "486" ? 4 : 6), "no sudden change of speed")
        }
    }

    /// Stops as reported, and never past a stop before TfL says it got there
    /// (which would need it to come back).
    @Test(arguments: legs)
    func stopsWhereReportedAndNeverRunsPast(_ name: String) throws {
        try Self.check("stopsWhereReportedAndNeverRunsPast", name) {
            let p = try Self.leg(name)
            var early: [String] = []
            var rested: [String] = []
            for stop in p.stops {
                guard let time = stop.time else { continue }
                // Drawn more than 20 m past the stop over 30 s before TfL's time there.
                if let f = p.frames.first(where: { $0.s > stop.s + 20 }), f.t < time.addingTimeInterval(-30) {
                    early.append("\(stop.name) \(Self.m(time.timeIntervalSince(f.t))) s early")
                }
                // A train calls at every station: it comes to rest on the dot.
                let atStop = p.frames.filter { abs($0.s - stop.s) < 3 }
                if let a = atStop.first, let b = atStop.last, b.t.timeIntervalSince(a.t) >= 5 { rested.append(stop.name) }
            }
            print("[live] \(name): rested on \(rested.count) of \(p.stops.count) stops; ran past early: \(early)")
            #expect(early.isEmpty)
            if name != "486" { #expect(rested.count == p.stops.count, "a train rests on every station: \(rested)") }
        }
    }

    /// It leaves the boarding stop and reaches the alighting stop when TfL said.
    @Test(arguments: legs)
    func leavesAndArrivesOnTime(_ name: String) throws {
        try Self.check("leavesAndArrivesOnTime", name) {
            let p = try Self.leg(name)
            let board = try #require(p.stops.first?.time), alight = try #require(p.stops.last?.time)
            let left = try #require(p.frames.first { $0.s > p.boardS + 5 }?.t)
            let reached = try #require(p.frames.first { $0.s >= p.alightS - 3 }?.t)
            print("[live] \(name): left \(Self.m(left.timeIntervalSince(board))) s after TfL's time, reached the end \(Self.m(reached.timeIntervalSince(alight))) s after it")
            #expect(left.timeIntervalSince(board) > -30 && left.timeIntervalSince(board) < 120)
            #expect(abs(reached.timeIntervalSince(alight)) < 120)
        }
    }

    /// Each change is catchable: the next vehicle leaves after this one
    /// arrives and the walk between them.
    @Test func everyChangeIsCatchable() throws {
        try Self.check("everyChangeIsCatchable", "all") {
            try #require(Self.played.count == 4, "all four legs played")
            let walk: [Double] = [360, 300, 300]
            for (k, (a, b)) in zip(Self.played, Self.played.dropFirst()).enumerated() {
                let arrive = try #require(a.stops.last?.time), leave = try #require(b.stops.first?.time)
                print("[live] \(a.leg.name) arrives \(arrive), \(b.leg.name) leaves \(leave)")
                #expect(leave.timeIntervalSince(arrive) >= walk[k] - 60)
            }
        }
    }
}
