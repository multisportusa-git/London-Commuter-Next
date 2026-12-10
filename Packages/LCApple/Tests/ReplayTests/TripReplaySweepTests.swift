@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Phase A7 (next-phase plan, 15 Oct): the replay sweep. Recorded legs from the night and morning runs
// (`scripts/qa-scan.py replay-export`, one fixture per leg: the Mac recorder's polls of the vehicle it followed, the
// line's stops, when TfL said it boarded and arrived) are played through TripSession poll by poll, and each leg is
// checked against what the rider must never see:
//   - a crash or hang (the test process dies: a P0);
//   - phases going backwards (on board, then "at the stop" again);
//   - no arrival, or an arrival more than 2 min from the recorded one; the trip ended before the vehicle got there;
//   - an arrival time shown as "Timetable" (or, on a tram, anything but live) while the vehicle's calls list the stop;
//   - an arrival time shown as live while the vehicle's data is more than 2 min old (a gap in the recording);
//   - an arrived (or ended) trip still saying "Lost track of this train" (R134).
// The committed corpus (CommuterCoreTests/Fixtures/replay/) runs on every `swift test`. baseline.json lists its known
// violations, each with the open ledger row that owns it (docs/qa/ROBUSTNESS_LEDGER.md) and how many times it is seen.
// The test fails on a violation not in the baseline (a regression), on a known one seen more often (a second instance is
// not hidden by the first), on a baseline row that is not open in the ledger or a file not in the corpus, and on a known
// one seen less often or no longer (a fix landed: update or remove it, so the baseline only shrinks). Whether a leg
// follows a vehicle, and which vehicle's calls exist, come from the recording, never from the engine under test. The full corpus
// (~500 legs, ~40 MB, not committed) runs only when REPLAY_CORPUS names its folder and writes report.json there;
// REPLAY_REPORT names where the committed corpus's report goes. After a recording ends (~1-2 min after the arrival) its
// tail is synthesised as TfL answers (passed stops drop out), so the app can see the vehicle leave the alighting stop.

struct ReplayFixture: Decodable, Sendable {
    struct Station: Decodable, Sendable { let id: String; let name: String; let lat: Double?; let lon: Double? }
    struct Call: Decodable, Sendable { let stopId: String; let stopName: String; let expectedAt: String }
    struct Poll: Decodable, Sendable { let t: String; let calls: [Call] }
    struct Leg: Decodable, Sendable {
        let name: String, mode: String, lineId: String, lineName: String?, board: String, alight: String
        let due: String, arrived: String?, boarded: String?
        let vehicle: String?, destination: String?, platform: String?, source: String?
        let stations: [Station]
        let polls: [Poll]
    }
    let legs: [Leg]
}

struct ReplayResult: Codable, Equatable {
    var file: String
    var mode: String
    var phases: [String]
    var arrivedDeltaSeconds: Double?
    var violations: [String]
    /// How many episodes of each violation were seen: a run of consecutive ticks breaking a rule counts once (its
    /// onset), so a fix that moves an arrival by one tick does not change the count; a second, separate episode of a
    /// baselined type is not hidden by the first. End-of-leg rules count once.
    var counts: [String: Int] = [:]
    /// When and how each violation was first seen (not compared with the baseline).
    var details: [String] = []
}

enum ReplayCorpus {
    static let committed: URL = TestFixtures.core("replay")

    static func files(in dir: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" && $0.lastPathComponent != "baseline.json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func date(_ s: String?) -> Date? { s.flatMap { DepartureFormatting.date(fromISO8601: $0) } }

    /// A place name to compare a destination with a stop: lower-cased, without "Underground/DLR/Rail Station", "Station".
    static func place(_ name: String) -> String {
        var s = name.lowercased().trimmingCharacters(in: .whitespaces)
        for suffix in [" underground station", " dlr station", " rail station", " tram stop", " station"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
            break
        }
        return s
    }

    /// The vehicle the recording followed, as a vehicle the app can follow: none for the DLR (no ids) and none for
    /// TfL's tube placeholder "000" (R127). Decided from the recording, never from the engine under test.
    static func followedVehicle(_ leg: ReplayFixture.Leg) -> String? {
        guard let v = Placeholder.clean(leg.vehicle) else { return nil }
        switch mode(leg.mode) {
        case .dlr: return nil
        case .tube where v.allSatisfy({ $0 == "0" }): return nil
        default: return v
        }
    }

    static func mode(_ wire: String) -> WireMode { wire == "elizabeth" ? .elizabethLine : WireMode(wire: wire) }

    /// The run as "I'm on this" keys it from a board row (RunMatcher.key): the recorded vehicle as TfL gave it.
    static func run(_ leg: ReplayFixture.Leg) -> RunKey {
        let v = Placeholder.clean(leg.vehicle)
        switch mode(leg.mode) {
        case .bus: return v.map { .bus(line: leg.lineId, registration: $0, direction: nil, terminus: nil) } ?? .held(mode: .bus, line: leg.lineId, boardingStopID: leg.board)
        case .tube: return v.map { .tube(line: leg.lineId, train: $0) } ?? .held(mode: .tube, line: leg.lineId, boardingStopID: leg.board)
        case .tram: return v.map { .tram(fleet: $0, terminus: nil) } ?? .held(mode: .tram, line: leg.lineId, boardingStopID: leg.board)
        case .overground, .elizabethLine:
            return v.map { .rail(rid: $0, mode: mode(leg.mode), line: leg.lineId) } ?? .held(mode: mode(leg.mode), line: leg.lineId, boardingStopID: leg.board)
        default: return .held(mode: mode(leg.mode), line: leg.lineId, boardingStopID: leg.board)
        }
    }
}

/// The recorded polls in time order: what TfL said at each moment (Sendable, read by the provider's closures).
struct ReplayPolls: Sendable {
    struct Poll: Sendable {
        let t: Date
        let calls: [ReplayFixture.Call]
        var synthetic = false
        var vehicleCalls: [VehicleCall] { calls.map { VehicleCall(stopId: $0.stopId, stopName: $0.stopName, expectedAt: $0.expectedAt) } }
    }
    let polls: [Poll]
    /// Only a recording that saw the arrival gets a synthesised tail (a lost run stays lost).
    let tail: Bool
    init(_ leg: ReplayFixture.Leg) {
        tail = leg.arrived != nil
        // The recorder logs a vehicle's calls only up to the alighting stop (live-trip.py VehicleFollower: `run[:idx+1]`).
        // TfL lists the stops after it too, so a vehicle that carries on is seen leaving the rider's stop. Where the
        // alighting stop is not the end of the line, the next station is added as a modelled call 2 min after the
        // alighting stop's time; at a terminus nothing is added (the run really ends there).
        // A vehicle whose destination is the alighting stop ends there too, even where the line goes on.
        let endsAtAlight = leg.destination.map { ReplayCorpus.place($0) } == leg.stations.first { $0.id == leg.alight }.map { ReplayCorpus.place($0.name) }
        let next = endsAtAlight ? nil
            : leg.stations.firstIndex { $0.id == leg.alight }.flatMap { i in i + 1 < leg.stations.count ? leg.stations[i + 1] : nil }
        func extended(_ calls: [ReplayFixture.Call]) -> [ReplayFixture.Call] {
            guard let next, let a = calls.last(where: { $0.stopId == leg.alight }), let at = ReplayCorpus.date(a.expectedAt),
                  !calls.contains(where: { $0.stopId == next.id }) else { return calls }
            return calls + [ReplayFixture.Call(stopId: next.id, stopName: next.name, expectedAt: T.iso(at.addingTimeInterval(120)))]
        }
        polls = leg.polls.compactMap { p in ReplayCorpus.date(p.t).map { Poll(t: $0, calls: extended(p.calls)) } }.sorted { $0.t < $1.t }
    }
    /// The last poll at or before `t`. After the recording ends (the recorder stops ~1-2 min after the arrival), the
    /// next polls are synthesised the way TfL answers them: the last calls without the stops already passed (a stop
    /// drops out once its time is 30 s gone), stamped now. Gaps inside the recording stay gaps (old data).
    func latest(_ t: Date) -> Poll? {
        guard let p = polls.last(where: { $0.t <= t }) else { return nil }
        guard tail, p.t == polls.last?.t, t.timeIntervalSince(p.t) > 20 else { return p }
        let cutoff = t.addingTimeInterval(-30)
        return Poll(t: t, calls: p.calls.filter { (ReplayCorpus.date($0.expectedAt) ?? .distantPast) > cutoff }, synthetic: true)
    }
}

/// What the trip showed at one replay tick, next to what the recording said then.
struct ReplayTick {
    let t: Date
    let model: NowModel
    let poll: ReplayPolls.Poll?
    let arrivedAt: Date?
}

@MainActor
enum ReplayPlayer {
    static let rank: [LegPhase: Int] = [.planned: 0, .walking: 1, .atStop: 2, .boarding: 3, .onBoard: 4, .approaching: 5,
                                        .interchange: 6, .arrived: 7, .ended: 7, .abandoned: 7]

    /// Plays one recorded leg; returns what was seen and every rule it broke.
    /// `run`: the run the trip is keyed to (default: the recorded vehicle, as "I'm on this" keys it); a test passes another
    /// to prove a jump to the wrong train is seen.
    /// `observe`: called on every tick that has a trip (the gate sweep's extra checks); it never changes what is played.
    /// Defect V (JB 26 Oct): what the map's coming vehicle must never be, before boarding: exact (TfL gives times, not places), or past
    /// the boarding stop without saying so (`passedBoardingStop`). On board the rider's own GPS may place it, so only the pre-board map is judged.
    static func glyphViolations(_ map: TripMapModel?) -> [String] {
        guard let map, !map.phase.isRiding, let v = map.vehicle else { return [] }
        var out: [String] = []
        if v.source != .estimated || v.fixAge != nil || v.basis != .interpolated { out.append("glyph-not-estimated") }
        if let boarding = map.stops.first(where: \.isBoarding), let at = boarding.chainage,
           v.chainage > at + TripMapModel.Vehicle.passedStopBy, !v.passedBoardingStop {
            out.append("glyph-past-stop-unflagged")
        }
        return out
    }

    static func play(_ leg: ReplayFixture.Leg, file: String, extra: TimeInterval = 900, run: RunKey? = nil,
                     observe: ((ReplayTick) -> Void)? = nil) async -> ReplayResult {
        let mode = ReplayCorpus.mode(leg.mode)
        let recorded = ReplayPolls(leg)
        let polls = recorded.polls
        var result = ReplayResult(file: file, mode: leg.mode, phases: [], arrivedDeltaSeconds: nil, violations: [])
        guard let first = polls.first?.t else {
            result.violations.append("no-polls")
            return result
        }
        let stations = leg.stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }
        let seq = LineSequence(lineId: leg.lineId, lineName: leg.lineName ?? leg.lineId, direction: "", stations: stations,
                               stationIndex: stations.firstIndex { $0.id == leg.board } ?? 0)
        func stop(_ id: String) -> StopRef {
            let s = leg.stations.first { $0.id == id }
            return StopRef(id: id, name: s?.name ?? id, latitude: s?.lat, longitude: s?.lon)
        }
        let towards = leg.destination
        let lineName = leg.lineName ?? leg.lineId
        // The plan knows only what the board row said: no arrival time from the recording's end (that is the answer).
        let firstAlight = polls.first.flatMap { p in p.calls.first { $0.stopId == leg.alight } }.flatMap { ReplayCorpus.date($0.expectedAt) }
        let plan = TripPlanLeg(id: "leg-\(leg.name)", mode: mode, line: LineRef(id: leg.lineId, name: lineName),
                               board: stop(leg.board), alight: stop(leg.alight), towards: towards,
                               plannedDeparture: ReplayCorpus.date(leg.due), plannedArrival: firstAlight, run: run ?? ReplayCorpus.run(leg))
        let location = FakeLocation(status: .authorized)
        let rig = Rig(now: first, location: location)
        let clock = rig.clock
        let maxAge: TimeInterval = 60
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: first) }
        // Only the recorded vehicle has calls: a trip that asks for another train (a jump, R127/R129 class) gets none.
        let recordedVehicle = Placeholder.clean(leg.vehicle)
        rig.provider.vehicle = { vehicleID, _ in
            guard vehicleID == recordedVehicle else { return .refused(Reason("not the recorded vehicle")) }
            let now = clock.now
            guard let p = recorded.latest(now) else { return .refused(Reason("before the first recorded poll")) }
            let age = now.timeIntervalSince(p.t)
            // A gap in the recording is a failed fetch: the last good answer, with its age.
            return age > maxAge ? .stale(p.vehicleCalls, age: .seconds(age), because: Reason("recording gap")) : .fresh(p.vehicleCalls, asOf: p.t)
        }
        rig.provider.arrivals = { id in
            let now = clock.now
            guard let p = recorded.latest(now) else { return .fresh([], asOf: now) }
            let rows = p.calls.filter { $0.stopId == id }.compactMap { c -> Departure? in
                guard let at = ReplayCorpus.date(c.expectedAt) else { return nil }
                return T.row(line: lineName, mode: mode, at: at, platform: id == leg.board ? (leg.platform ?? "") : "",
                             destination: towards ?? "", vehicle: mode == .dlr ? nil : Placeholder.clean(leg.vehicle))
            }
            // After the recording ends (or in a gap), the board's answer is as old as the vehicle's: stale, with its age.
            let age = now.timeIntervalSince(p.t)
            return age > maxAge ? .stale(rows, age: .seconds(age), because: Reason("recording gap")) : .fresh(rows, asOf: p.t)
        }
        rig.session.start(TripStartRequest(plan: PlannedTrip(id: "replay-\(leg.name)", legs: [plan], origin: .planner, createdAt: first)))
        rig.session.beginPlacingMap()

        let macArrived = ReplayCorpus.date(leg.arrived)
        var ticks = polls.map(\.t)
        var t = ticks.last ?? first
        let end = t.addingTimeInterval(extra)
        while t < end { t = t.addingTimeInterval(20); ticks.append(t) }
        var top = -1
        var seen = Set<String>()
        var liveTicks = 0, timetableTicks = 0
        // Episodes: a rule broken on this tick and not on the previous one starts a new episode.
        var brokenNow = Set<String>(), brokenBefore = Set<String>()
        func note(_ v: String, _ why: @autoclosure () -> String = "") {
            if brokenNow.insert(v).inserted, !brokenBefore.contains(v) { result.counts[v, default: 0] += 1 }
            if seen.insert(v).inserted { result.violations.append(v); result.details.append("\(v): \(why())") }
        }
        // Read while the trip lives: a finished trip is cleared from the session and its snapshot deleted.
        var arrivedAt: Date?
        for t in ticks {
            brokenBefore = brokenNow
            brokenNow = []
            if rig.session.engine?.phase.isPreBoard ?? true, let lat = plan.board.latitude, let lon = plan.board.longitude {
                location.put(lat, lon, at: t)
            }
            await rig.at(t)
            arrivedAt = arrivedAt ?? rig.session.engine?.arrivedAt ?? rig.store.snapshot?.arrivedAt
            guard let m = rig.session.current else { continue }
            observe?(ReplayTick(t: t, model: m, poll: recorded.latest(t), arrivedAt: arrivedAt))
            for v in Self.glyphViolations(rig.session.currentMap) { note(v, "\(T.iso(t)) \(m.phase.rawValue)") }
            if result.phases.last != m.phase.rawValue { result.phases.append(m.phase.rawValue) }
            if let r = rank[m.phase] {
                if r < top { note("phase-backwards:\(m.phase.rawValue)") }
                top = max(top, r)
            }
            // R134: a run that reached its stop is not "lost" ("Lost track of this train since …" on the arrived screen).
            if m.phase == .arrived || m.phase == .ended, m.freshness.reasonCode == TripFreshness.lostTrackReason {
                note("arrived-with-lost-track", "\(T.iso(t)) \(m.phase.rawValue) since \(String(describing: m.freshness.asOf))")
            }
            if m.phase.isFinished, let arr = macArrived, t < arr.addingTimeInterval(-120), m.phase != .arrived {
                note("ended-before-arrival")
            }
            // The vehicle's own calls still list the alighting stop, fresh: its time is live.
            if m.phase == .onBoard || m.phase == .approaching, let p = recorded.latest(t), let basis = m.legArrival?.basis {
                let age = t.timeIntervalSince(p.t)
                let listed = p.calls.contains { $0.stopId == leg.alight }
                // A held run (no vehicle id: DLR, or a tube "000" after R127) has no calls of its own: its times are
                // honestly the plan's, whatever other trains' calls say.
                let followsVehicle = ReplayCorpus.followedVehicle(leg) != nil
                if !p.synthetic, age <= maxAge, listed, followsVehicle {
                    liveTicks += 1
                    if basis == .timetable { timetableTicks += 1 }
                    if basis == .timetable {
                        note("timetable-while-live", "\(T.iso(t)) \(m.phase.rawValue), poll \(Int(age))s old lists the alight; run \(String(describing: rig.session.engine?.memory.run)); arrival \(String(describing: m.legArrival))")
                    }
                    if mode == .tram, basis != .live { note("tram-not-live:\(basis.rawValue)") }
                }
                // Stale shown as live: the time says live AND the screen's freshness says live, on data >2 min old.
                if age > 120, basis == .live, m.freshness.kind == .live {
                    note("stale-shown-live", "\(T.iso(t)) \(m.phase.rawValue): arrival live, freshness live, poll \(Int(age))s old")
                }
            }
            // Before boarding the time shown is the departure: never live from data more than 2 min old.
            if m.phase.isPreBoard, let p = recorded.latest(t), !p.synthetic, t.timeIntervalSince(p.t) > 120,
               m.vehicle?.departs?.basis == .live, m.freshness.kind == .live {
                note("stale-shown-live", "\(T.iso(t)) \(m.phase.rawValue): departure live, freshness live, poll \(Int(t.timeIntervalSince(p.t)))s old")
            }
        }
        brokenBefore = []
        brokenNow = []
        if timetableTicks > 0 {
            result.details.append("timetable on \(timetableTicks) of \(liveTicks) riding ticks with fresh calls listing the alight")
        }
        switch (arrivedAt, macArrived) {
        case let (app?, mac?):
            let d = app.timeIntervalSince(mac)
            result.arrivedDeltaSeconds = d.rounded()
            if d > 120 { note("arrived-late") }
            if d < -120 { note("arrived-early") }
        case (nil, _?):
            let asked = Set(rig.provider.log.filter { $0.hasPrefix("vehicle:") })
            note("no-arrival", "vehicle calls asked: \(asked.sorted()); recorded vehicle \(leg.vehicle ?? "none")")
        case (_?, nil): note("arrived-without-recorded-arrival")
        case (nil, nil): break
        }
        return result
    }
}

@Suite("Replay sweep (Phase A7): recorded legs through TripSession")
@MainActor
struct TripReplaySweepTests {
    static func load(_ url: URL) -> ReplayFixture.Leg? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ReplayFixture.self, from: $0) }?.legs.first
    }

    static func sweep(_ dir: URL) async -> [ReplayResult] {
        var out: [ReplayResult] = []
        for url in ReplayCorpus.files(in: dir) {
            guard let leg = load(url) else {
                out.append(ReplayResult(file: url.lastPathComponent, mode: "?", phases: [], arrivedDeltaSeconds: nil, violations: ["unreadable"]))
                continue
            }
            out.append(await ReplayPlayer.play(leg, file: url.lastPathComponent))
        }
        return out
    }

    static func write(_ results: [ReplayResult], to path: String?) {
        guard let path, !path.isEmpty else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(results).write(to: URL(fileURLWithPath: path))
    }

    /// The committed corpus: every violation must be a known one (baseline.json); new ones fail the test.
    /// Runs in every `swift test` and in `scripts/lc_check.sh` (the regression net). LC_SKIP_REPLAY=1 skips it for quick
    /// local iteration only; lc_check never sets it.
    @Test(.disabled(if: ProcessInfo.processInfo.environment["LC_SKIP_REPLAY"] == "1", "LC_SKIP_REPLAY=1 (local iteration only)"))
    func committedCorpusHasNoNewViolations() async throws {
        let dir = ReplayCorpus.committed
        let files = ReplayCorpus.files(in: dir)
        try #require(!files.isEmpty, "no replay corpus at \(dir.path)")
        let baseline = try Self.baseline(dir)
        let open = Self.openLedgerRows()
        let names = Set(files.map(\.lastPathComponent))
        for (file, rows) in baseline {
            #expect(names.contains(file), "baseline names \(file), which is not in the corpus: remove it")
            for (violation, entry) in rows {
                #expect(open.contains(entry.row), "baseline \(file) \(violation) cites \(entry.row), which is not an open row of the ledger")
            }
        }
        let results = await Self.sweep(dir)
        Self.write(results, to: ProcessInfo.processInfo.environment["REPLAY_REPORT"])
        for r in results {
            for problem in Self.compare(r, with: baseline[r.file] ?? [:]) { Issue.record(Comment(rawValue: problem)) }
        }
    }

    /// What differs between a leg's replay and its baseline entries: a new violation, a known one seen more or fewer times
    /// than recorded (the baseline only shrinks: update it when a fix lowers a count), or one that no longer happens.
    static func compare(_ r: ReplayResult, with known: [String: BaselineEntry]) -> [String] {
        var out: [String] = []
        for (v, entry) in known.sorted(by: { $0.key < $1.key }) {
            let n = r.counts[v] ?? 0
            if n == 0 { out.append("\(r.file): \(v) no longer happens: remove it from baseline.json") }
            else if n > entry.count { out.append("\(r.file): \(v) seen \(n) times, baseline \(entry.count) (\(entry.row)): a new instance \(r.details)") }
            else if n < entry.count { out.append("\(r.file): \(v) seen \(n) times, baseline \(entry.count): lower now, update baseline.json") }
        }
        let new = r.violations.filter { known[$0] == nil }
        if !new.isEmpty {
            out.append("\(r.file): new replay violations \(new) (phases \(r.phases), arrival Δ \(r.arrivedDeltaSeconds.map { "\($0)s" } ?? "none")) \(r.details)")
        }
        return out
    }

    @Test func aViolationSeenMoreOftenThanItsBaselineFails() {
        var r = ReplayResult(file: "x.json", mode: "bus", phases: [], arrivedDeltaSeconds: nil, violations: ["timetable-while-live"])
        r.counts = ["timetable-while-live": 3]
        let entry = BaselineEntry(row: "R132", count: 1)
        #expect(Self.compare(r, with: ["timetable-while-live": entry]).count == 1, "a second instance must not hide behind the first")
        r.counts = ["timetable-while-live": 1]
        #expect(Self.compare(r, with: ["timetable-while-live": entry]).isEmpty)
        #expect(Self.compare(r, with: [:]).count == 1, "unknown violation")
        #expect(Self.compare(ReplayResult(file: "x.json", mode: "bus", phases: [], arrivedDeltaSeconds: nil, violations: []),
                             with: ["timetable-while-live": entry]).count == 1, "a fixed violation must leave the baseline")
    }

    /// One known violation: the open ledger row that owns it and how many times the replay sees it.
    struct BaselineEntry: Codable, Equatable {
        let row: String
        let count: Int
    }

    /// baseline.json: file → violation → {row, count}.
    static func baseline(_ dir: URL) throws -> [String: [String: BaselineEntry]] {
        let url = dir.appendingPathComponent("baseline.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: [String: BaselineEntry]].self, from: Data(contentsOf: url))
    }

    /// Ledger rows whose status is open or fixing (docs/qa/ROBUSTNESS_LEDGER.md, column 6).
    static func openLedgerRows() -> Set<String> {
        let url = TestFixtures.qa("ROBUSTNESS_LEDGER.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out = Set<String>()
        for line in text.split(separator: "\n") where line.hasPrefix("| R") {
            let cols = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count > 6 else { continue }
            let status = cols[6].lowercased()
            if status.hasPrefix("open") || status.hasPrefix("fixing") { out.insert(cols[1]) }
        }
        return out
    }

    /// Review of #213: the trip keyed to another train must not be fed the recorded vehicle's calls (a jump to the wrong
    /// train, R127/R129 class, would otherwise replay green).
    @Test func aTripKeyedToAnotherTrainIsNotFedTheRecordedCalls() async throws {
        let leg = try #require(Self.load(ReplayCorpus.committed.appendingPathComponent("P10-mac__jubilee.json")))
        let r = await ReplayPlayer.play(leg, file: "P10-mac__jubilee.json", extra: 300, run: .tube(line: "jubilee", train: "999"))
        // R229 (L0): with train 999 never listed, the trip now ends ("Trip ended", nothing claimed) once its departure is long
        // gone, where it used to wait at the stop for good ("no-arrival"). Either way it never rides or arrives on calls it was
        // not keyed to (the sweep counts an ended trip's end as its arrival, so the phases are what tell).
        #expect(!r.phases.contains("onBoard") && !r.phases.contains("approaching") && !r.phases.contains("arrived"),
                "train 999 was never recorded, yet the trip rode: \(r.violations) \(r.phases)")
    }

    // MARK: Defect V: the coming vehicle on the map (JB 26 Oct)

    @Test func anExactGlyphBeforeBoardingIsAViolation() {
        let gps = MapFx.vehicle(at: 0, basis: .riderGPS, source: .fromYourGPS, fixAge: 3)  // at the boarding stop: not past it
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(gps), phase: .atStop)) == ["glyph-not-estimated"])
    }

    @Test func aGlyphPastTheBoardingStopMustSaySo() {
        let c = MapFx.vehicle(at: 0.5)  // the boarding stop (point 0) is behind it
        let past = TripMapModel.Vehicle(point: c.point, heading: c.heading, chainage: c.chainage, target: c.target, basis: .interpolated,
                                        source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false, dataAsOf: MapFx.t0,
                                        passedBoardingStop: false)
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(past), phase: .atStop)) == ["glyph-past-stop-unflagged"])
        let flagged = TripMapModel.Vehicle(point: c.point, heading: c.heading, chainage: c.chainage, target: c.target, basis: .interpolated,
                                           source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false, dataAsOf: MapFx.t0,
                                           passedBoardingStop: true)
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(flagged), phase: .atStop)).isEmpty, "past and said: fine")
    }

    @Test func anEstimatedGlyphBeforeTheStopAndNoGlyphAreNotViolations() {
        let behind = TripMapModel.Vehicle(point: MapFx.pt(-1), heading: 90, chainage: -MapFx.step,
                                          target: MotionTarget(chainage: -MapFx.step, speed: 0, upper: 0), basis: .interpolated,
                                          source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false, dataAsOf: MapFx.t0)
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(behind), phase: .atStop)).isEmpty)
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(nil), phase: .atStop)).isEmpty)
        #expect(ReplayPlayer.glyphViolations(nil).isEmpty)
    }

    @Test func onBoardTheRidersOwnGPSMayPlaceIt() {
        let gps = MapFx.vehicle(basis: .riderGPS, source: .fromYourGPS, fixAge: 3)
        #expect(ReplayPlayer.glyphViolations(MapFx.model(vehicle: .some(gps), phase: .onBoard)).isEmpty)
    }

    @Test func ledgerReaderFindsOpenRows() {
        let open = Self.openLedgerRows()
        #expect(open.count > 0, "the ledger reader found no open rows (path or format changed?)")
    }

    /// The full corpus, only when REPLAY_CORPUS names it: a report, and a crash fails the run.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REPLAY_CORPUS"] != nil))
    func fullCorpusReport() async throws {
        let dir = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["REPLAY_CORPUS"]))
        let results = await Self.sweep(dir)
        Self.write(results, to: dir.appendingPathComponent("report.json").path)
        #expect(!results.isEmpty)
    }
}
