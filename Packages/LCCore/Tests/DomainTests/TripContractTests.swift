import Domain
import Application
import Foundation
import Testing

// Cycle 1 trip contract (docs/handover/briefs/CYCLE1_CONTRACT.md): the Core types are total and Codable-safe, and
// every sentence a trip can say has its words.

private let now = Date(timeIntervalSince1970: 1_791_961_500) // 14 Oct 2026 08:05 London

private func leg() -> TripPlanLeg {
    TripPlanLeg(id: "leg-486", mode: .bus, line: LineRef(id: "486", name: "486"),
                board: StopRef(id: "490010146N", name: "Nadine Street", point: "M", pointKind: .stopLetter, side: .acrossTheRoad),
                alight: StopRef(id: "490010374E", name: "North Greenwich"),
                direction: DirectionLabel(heading: .n, basis: .stopBearing, bearing: 336), towards: "North Greenwich",
                plannedDeparture: now.addingTimeInterval(480), run: .bus(line: "486", registration: "YX61DPF", direction: "inbound", terminus: "490010374E"))
}

private func model(phase: LegPhase = .onBoard) -> NowModel {
    NowModel(tripID: "t1", generatedAt: now, legIndex: 0, legCount: 2, leg: leg(), phase: phase,
             issues: [TripIssue(kind: .delayed, severity: .warning, message: TripLine(.delayed, TripLineArgs(time: now)))],
             instruction: TripLine(.rideTo, TripLineArgs(count: 6, stop: "North Greenwich")),
             progress: TripProgress(stops: [TripProgressStop(id: "a", name: "A", status: .passed), TripProgressStop(id: "b", name: "B", status: .next, isAlighting: true)]),
             freshness: TripFreshness(kind: .live, asOf: now),
             pill: TripPill(title: TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486")), legIndex: 0, legCount: 2))
}

/// Every placeholder filled, so every kind must render completely.
private let allArgs = TripLineArgs(
    time: now, was: now, next: now, arrive: now, minutes: 6, count: 3, stop: "Charlton", point: "3", pointKind: .platform,
    wasPoint: "1", line: "Jubilee", plannedLine: "486", towards: "Stratford", mode: .tube,
    direction: DirectionLabel(sign: "Eastbound", heading: .n, basis: .routeGeometry))

@Suite("Trip contract: copy")
struct TripCopyTests {
    @Test func everyLineKindHasCompleteWordsInEveryVariant() {
        for kind in TripLineKind.allCases {
            let line = TripLine(kind, allArgs)
            #expect(line.isComplete, "\(kind.rawValue) needs a value TripLineArgs cannot give")
            for variant in CopyVariant.allCases {
                let text = line.text(variant)
                #expect(!text.contains("{") && !text.isEmpty, "\(kind.rawValue) \(variant.rawValue): \(text)")
            }
        }
    }

    @Test func incompleteLineFallsBackInsteadOfShowingAPlaceholder() {
        let line = TripLine(.delayed) // no time
        #expect(!line.isComplete)
        #expect(line.text() == "Trip in progress")
        #expect(TripLine(.unknown).text() == "Trip in progress")
    }

    @Test func directionSaysSignWordFirstThenComputedHeading() {
        let line = TripLine(.changeTo, TripLineArgs(time: now, minutes: 6, point: "3", pointKind: .platform, line: "Jubilee",
                                                    direction: DirectionLabel(sign: "Eastbound", heading: .n, basis: .routeGeometry)))
        // The sign takes precedence (JB, 14 Oct): no worked-out NB beside it.
        #expect(line.text() == "Jubilee · Platform 3 · Eastbound · the 08:05 · 6 min walk")
        #expect(line.text(.spoken).contains("Eastbound, as signed") && !line.text(.spoken).contains("worked out"))
        let unsigned = TripLine(.changeTo, TripLineArgs(time: now, minutes: 6, point: "3", pointKind: .platform, line: "DLR",
                                                       direction: DirectionLabel(heading: .n, basis: .routeGeometry)))
        #expect(unsigned.text() == "DLR · Platform 3 · NB · the 08:05 · 6 min walk")
        #expect(unsigned.text(.spoken).contains("heading north, worked out by the app"))
        // A heading taken from the sign word adds nothing: not drawn.
        let signOnly = DirectionLabel(sign: "Westbound", heading: .w, basis: .signWord)
        #expect(!signOnly.showsComputedHeading && signOnly.headingArgument == nil)
        #expect(DirectionLabel(sign: "null").isEmpty, "the provider's literal \"null\" is not a sign")
    }

    @Test func compassIsTotal() {
        #expect(CompassPoint8.from(bearing: 336) == .nw)
        #expect(CompassPoint8.from(bearing: 350) == .n)
        #expect(CompassPoint8.from(bearing: -10) == .n)
        #expect(CompassPoint8.from(bearing: 725) == .n)
        #expect(CompassPoint8.from(bearing: 140) == .se)
        #expect(CompassPoint8.from(bearing: .nan) == nil)
        #expect(CompassPoint8.from(bearing: .infinity) == nil)
        for p in CompassPoint8.allCases where p != .unknown { #expect(p.copyKey != nil) }
    }
}

@Suite("Trip contract: identity")
struct TripIdentityTests {
    @Test func runKeysFollowTheDataSpikeFormats() {
        #expect(RunKey.bus(line: "486", registration: "YX61DPF", direction: "inbound", terminus: "490010374E").wire == "bus:486:YX61DPF:inbound")
        #expect(RunKey.tube(line: "jubilee", train: "361").wire == "tube:jubilee:361")
        #expect(RunKey.rail(rid: "202610146736991", mode: .elizabethLine).wire == "rail:202610146736991")
        #expect(RunKey.river(line: "rb1", trip: "9015450000108605").wire == "river:rb1:9015450000108605")
        #expect(RunKey.held(boardingStopID: "940GZZDLWHM").isHeld && RunKey.held(boardingStopID: "940GZZDLWHM").wire == nil)
        #expect(RunKey(kind: .tubeTrainNumber, mode: .tube, line: "jubilee", vehicle: "").isHeld, "an empty vehicle id is no key")
    }

    @Test func stopPlaceholdersAreDropped() {
        for raw in ["null", "Platform Unknown", "", "  "] {
            #expect(StopRef(id: "x", name: "X", point: raw).point == nil, "\(raw)")
        }
        #expect(StopRef(id: "x", name: "X", latitude: .nan).latitude == nil)
    }
}

@Suite("Trip contract: Codable")
struct TripCodableTests {
    private func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try TripSnapshot.encoder().encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func nowModelRoundTrips() throws {
        let m = model()
        let back = try TripSnapshot.decoder().decode(NowModel.self, from: TripSnapshot.encoder().encode(m))
        #expect(back == m)
    }

    @Test func snapshotRoundTripsAndKeepsAnUnknownFutureCase() throws {
        let plan = PlannedTrip(id: "t1", legs: [leg()], origin: .legacyImOnThis, createdAt: now)
        let snap = TripSnapshot(savedAt: now, plan: plan, legIndex: 0,
                                legs: [LegMemory(legID: "leg-486", phase: .onBoard, run: leg().run, issues: [.delayed])], lastNow: model())
        let data = try #require(snap.encoded())
        #expect(TripSnapshot.decode(data) == snap)

        // A newer build wrote values this build doesn't know: they become .unknown, the snapshot is kept.
        var text = try #require(String(data: data, encoding: .utf8))
        text = text.replacingOccurrences(of: "\"onBoard\"", with: "\"teleporting\"")
            .replacingOccurrences(of: "\"delayed\"", with: "\"timeTravel\"")
            .replacingOccurrences(of: "\"legacyImOnThis\"", with: "\"fromTheFuture\"")
            .replacingOccurrences(of: "\"rideTo\"", with: "\"hoverTo\"")
        let future = try #require(TripSnapshot.decode(Data(text.utf8)))
        #expect(future.legs.first?.phase == .unknown)
        #expect(future.legs.first?.issues == [.unknown])
        #expect(future.plan.origin == .unknown)
        #expect(future.lastNow?.phase == .unknown)
        #expect(future.lastNow?.instruction.kind == .unknown)
        #expect(future.lastNow?.instruction.text() == "Trip in progress")
        #expect(future.lastNow?.issues.first?.kind == .unknown)
        #expect(future.plan.legs.count == 1, "the trip itself survives")
    }

    @Test func aBadElementIsDroppedNotTheModel() throws {
        var obj = try json(model())
        var issues = try #require(obj["issues"] as? [Any])
        issues.append(["kind": 42]) // unreadable: kind is not a string -> tolerant field, still an issue
        issues.append("not an object")
        obj["issues"] = issues
        obj["freshness"] = "garbage"
        obj["phase"] = 7
        let data = try JSONSerialization.data(withJSONObject: obj)
        let back = try TripSnapshot.decoder().decode(NowModel.self, from: data)
        #expect(back.issues.count == 2, "the string element is dropped; the object with a bad kind decodes as .unknown")
        #expect(back.issues.last?.kind == .unknown)
        #expect(back.freshness.kind == .unknown && back.phase == .unknown)
        #expect(back.leg == model().leg)
    }

    @Test func corruptSnapshotIsDiscardedNotThrown() {
        #expect(TripSnapshot.decode(Data("{\"version\":1,\"plan\":".utf8)) == nil)
        #expect(TripSnapshot.decode(Data()) == nil)
        #expect(TripSnapshot.decode(Data("[]".utf8)) == nil)
    }

    @Test func snapshotClampsItsLegIndex() {
        let plan = PlannedTrip(id: "t1", legs: [leg()], origin: .manualEntry, createdAt: now)
        #expect(TripSnapshot(savedAt: now, plan: plan, legIndex: 9, legs: []).legIndex == 0)
        #expect(TripSnapshot(savedAt: now, plan: plan, legIndex: -3, legs: []).legIndex == 0)
    }
}

@Suite("Trip contract: values")
struct TripValueTests {
    @Test func progressCountsAreTotal() {
        #expect(TripProgress(stops: []).remainingToAlight == 0 && TripProgress(stops: []).next == nil)
        let p = model().progress
        #expect(p?.passedCount == 1 && p?.remainingToAlight == 1 && p?.next?.id == "b")
    }

    @Test func freshnessAgeNeverNegative() {
        let f = TripFreshness(kind: .stale, asOf: now.addingTimeInterval(60))
        #expect(f.age(now: now) == 0, "a clock moving backwards gives 0, not a negative age")
        #expect(TripFreshness(kind: .offline).age(now: now) == nil)
    }

    @Test func lockOnlyAllowsScrollAndHold() {
        let locked = AppLockState(isLocked: true)
        #expect(locked.allows(.scroll) && locked.allows(.holdToUnlock) && !locked.allows(nil))
        #expect(AppLockState(isLocked: false).allows(nil))
        #expect(AppLockState.holdToUnlock == .seconds(1))
    }

    @Test func pillShowsFromBoardingUntilTheLegEnds() {
        #expect(LegPhase.allCases.filter(\.showsPill) == [.onBoard, .approaching, .interchange], "the pill shows once on board, not while boarding")
        #expect(LegPhase.allCases.filter(\.isFinished) == [.arrived, .ended, .abandoned])
    }
}

@Suite("Trip contract: review fixes")
struct TripReviewFixTests {
    private let plan = PlannedTrip(id: "t1", legs: [leg()], origin: .legacyImOnThis, createdAt: now)

    // 1. Version guard
    @Test func aNewerSnapshotIsRefusedNotMisread() throws {
        let data = try #require(TripSnapshot(savedAt: now, plan: plan, legIndex: 0, legs: []).encoded())
        var obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["version"] = TripSnapshot.currentVersion + 1
        #expect(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: obj)) == nil)
        obj["version"] = TripSnapshot.currentVersion
        #expect(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: obj)) != nil)
    }

    @Test func aNewerNowModelIsRefusedAndASnapshotDropsOnlyIt() throws {
        let data = try TripSnapshot.encoder().encode(model())
        var obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["schemaVersion"] = NowModel.schemaVersion + 1
        #expect(NowModel.decode(try JSONSerialization.data(withJSONObject: obj)) == nil)
        #expect(NowModel.decode(data) == model())

        let snap = try #require(TripSnapshot(savedAt: now, plan: plan, legIndex: 0, legs: [], lastNow: model()).encoded())
        var s = try #require(try JSONSerialization.jsonObject(with: snap) as? [String: Any])
        s["lastNow"] = obj
        let back = try #require(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: s)))
        #expect(back.lastNow == nil && back.plan == plan)
    }

    // 2. Run identity
    @Test func busIdentityIgnoresTerminusAndAnUnknownDirection() {
        let fromBoard = RunKey.bus(line: "486", registration: "YX61DPF", direction: nil, terminus: nil)
        let learned = RunKey.bus(line: "486", registration: "yx61dpf", direction: "inbound", terminus: "490010374E")
        #expect(fromBoard.isSameRun(learned) && learned.isSameRun(fromBoard))
        #expect(fromBoard != learned, "== is storage, not identity")
        #expect(RunKey.bus(line: "486", registration: "YX61DPF", direction: "", terminus: nil).isSameRun(learned), "an empty direction is unknown")
        #expect(!learned.isSameRun(RunKey.bus(line: "486", registration: "YX61DPF", direction: "outbound", terminus: nil)), "the next trip")
        #expect(!learned.isSameRun(RunKey.bus(line: "380", registration: "YX61DPF", direction: "inbound", terminus: nil)))
        #expect(!learned.isSameRun(RunKey.bus(line: "486", registration: "LX11AAA", direction: "inbound", terminus: nil)))
    }

    @Test func oneTubeTrainUnderTwoLinesIsOneRun() {
        let met = RunKey.tube(line: "metropolitan", train: "403", alsoLines: ["hammersmith-city"])
        #expect(met.isSameRun(RunKey.tube(line: "hammersmith-city", train: "403")))
        #expect(!RunKey.tube(line: "jubilee", train: "211").isSameRun(RunKey.tube(line: "bakerloo", train: "211")), "numbers repeat across lines")
        #expect(!RunKey.tube(line: "jubilee", train: "361").isSameRun(RunKey.tube(line: "jubilee", train: "362")))
    }

    @Test func ridHeldAndOtherKinds() {
        #expect(RunKey.rail(rid: "202610146736991", mode: .elizabethLine).isSameRun(RunKey.rail(rid: "202610146736991", mode: .elizabethLine, line: "elizabeth")))
        #expect(!RunKey.rail(rid: "1").isSameRun(RunKey.rail(rid: "2")))
        let held = RunKey.held(boardingStopID: "940GZZDLWHM")
        #expect(held.isSameRun(RunKey.held(boardingStopID: "940GZZDLWHM")))
        #expect(!held.isSameRun(RunKey.held(boardingStopID: "940GZZDLCGT")))
        #expect(RunKey.tram(fleet: "2550", terminus: nil).isSameRun(RunKey.tram(fleet: "2550", terminus: "940GZZCRWMB")))
        #expect(!RunKey.rail(rid: "1").isSameRun(RunKey.tube(line: "jubilee", train: "1")), "different kinds are never one run")
        let unknown = RunKey(kind: .unknown, mode: .unknown, vehicle: "x")
        #expect(!unknown.isSameRun(unknown))
        #expect(!RunKey(kind: .tubeTrainNumber, mode: .tube, line: "jubilee", vehicle: "null").isSameRun(RunKey(kind: .tubeTrainNumber, mode: .tube, line: "jubilee", vehicle: "null")))
    }

    // 4. Styled runs
    @Test func runsMarkTheSignPlainFirstAndTheHeadingComputed() throws {
        let line = TripLine(.changeTo, TripLineArgs(time: now, minutes: 6, point: "3", pointKind: .platform, line: "Jubilee",
                                                    direction: DirectionLabel(sign: "Eastbound", heading: .n, basis: .routeGeometry)))
        let unsigned = TripLine(.changeTo, TripLineArgs(time: now, minutes: 6, point: "3", pointKind: .platform, line: "DLR",
                                                        direction: DirectionLabel(heading: .n, basis: .routeGeometry)))
        for variant in CopyVariant.allCases {
            let runs = line.runs(variant)
            #expect(runs.map(\.text).joined() == line.text(variant), "\(variant.rawValue): runs and text differ")
        }
        let runs = line.runs()
        let sign = try #require(runs.firstIndex { $0.style == .sign })
        #expect(runs[sign].text == "Eastbound" && !runs.contains { $0.style == .computed }, "the sign takes precedence")
        #expect(line.runs(.spoken).first { $0.style == .sign }?.text == "Eastbound, as signed")
        let computed = try #require(unsigned.runs().first { $0.style == .computed })
        #expect(computed.text == "NB")
        #expect(unsigned.runs(.spoken).first { $0.style == .computed }?.text == "heading north, worked out by the app")
        #expect(unsigned.runs().map(\.text).joined() == unsigned.text())
        #expect(TripLine(.delayed).runs() == [TripTextRun("Trip in progress", .plain)])
        for kind in TripLineKind.allCases {
            let l = TripLine(kind, allArgs)
            #expect(l.runs().map(\.text).joined() == l.text(), "\(kind.rawValue)")
        }
    }

    // 5. Leg memories by id
    @Test func memoriesMatchByLegIDNeverByPosition() throws {
        var second = leg()
        second.id = "leg-jubilee"
        let twoLegs = PlannedTrip(id: "t2", legs: [leg(), second], origin: .savedCommute, createdAt: now)
        let snap = TripSnapshot(savedAt: now, plan: twoLegs, legIndex: 1, legs: [
            LegMemory(legID: "leg-486", phase: .arrived), LegMemory(legID: "leg-jubilee", phase: .onBoard, lastExpected: now)])
        let encoded = try #require(snap.encoded())
        var obj = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var legs = try #require(obj["legs"] as? [Any])
        legs[0] = ["phase": "arrived"] // unreadable: no legID, dropped
        obj["legs"] = legs
        let back = try #require(TripSnapshot.decode(try JSONSerialization.data(withJSONObject: obj)))
        #expect(back.legs.count == 1)
        #expect(back.memory(for: "leg-486") == nil, "the dropped memory is missing, not replaced by the next one")
        #expect(back.memory(for: "leg-jubilee")?.phase == .onBoard)
    }

    // 6. Alighting stop unknown
    @Test func aLegWithNoAlightingStopRoundTrips() throws {
        var l = leg()
        l.alight = nil
        let back = try TripSnapshot.decoder().decode(TripPlanLeg.self, from: TripSnapshot.encoder().encode(l))
        #expect(back == l && back.alight == nil)
        let line = TripLine(.rideTowards, TripLineArgs(line: "486", towards: "North Greenwich"))
        #expect(line.text() == "On the 486 towards North Greenwich")
        #expect(TripLine(.pillOnBoardTowards, TripLineArgs(line: "486", towards: "North Greenwich")).text() == "On board · 486 towards North Greenwich")
        let p = TripProgress(stops: [TripProgressStop(id: "a", name: "A", status: .passed), TripProgressStop(id: "b", name: "B", status: .next),
                                     TripProgressStop(id: "c", name: "C", status: .upcoming)])
        #expect(p.alighting == nil && p.remainingToAlight == 2, "with no alighting stop every stop left counts")
    }

    // 3. Proposal kind decodes tolerantly
    @Test func proposalKindIsTolerant() throws {
        let p = TripProposal(kind: .cancelled, message: TripLine(.fallback))
        var obj = try #require(try JSONSerialization.jsonObject(with: try TripSnapshot.encoder().encode(p)) as? [String: Any])
        #expect(obj["kind"] as? String == "cancelled")
        obj["kind"] = "somethingNew"
        let back = try TripSnapshot.decoder().decode(TripProposal.self, from: JSONSerialization.data(withJSONObject: obj))
        #expect(back.kind == .unknown)
    }

    // 11. Total compass via Int(safe:)
    @Test func compassSurvivesHugeBearings() {
        #expect(CompassPoint8.from(bearing: 1e300) != nil)
        #expect(CompassPoint8.from(bearing: -1e300) != nil)
    }
}
