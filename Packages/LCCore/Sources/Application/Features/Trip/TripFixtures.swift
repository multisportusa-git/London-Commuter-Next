import Domain
import Foundation
import Observation

#if DEBUG

// Cycle 1 trip contract: one fixture per leg phase, per Murphy row (plan section 5) and per data-honesty state, on
// JB's commute (Nadine Street → North Greenwich 486 → West Ham Jubilee → Woolwich Arsenal DLR → Charlton). Times are
// fixed against `TripFixtures.referenceNow` (a deterministic Clock), so Theme Lab exports and tests are repeatable.
// PR-B draws every fixture in every theme (Theme Lab); PR-C uses them for previews and tests. A test fails if a
// phase, an issue kind or a freshness kind has no fixture.

public enum TripFixture: String, CaseIterable, Sendable {
    // Leg phases
    case planned, walking, atStop, boarding, onBoard, approaching, interchange, arrived, ended, abandoned
    // Murphy (section 5)
    case delayed, delayedNoEstimate, earlierHurry, later, ghost, curtailed, skipsYourStop, cancelled, missedConnection
    case wrongVehicle, platformChange, noGPSUnderground, firstTrainFull
    // Data honesty
    case loading, stale, offline, offlineNoData, offlineFromGPS, refused, timetable
    // Identification and pill
    case secondTrain, eitherWorks, dlrHeld, closeConfirm, handover
    /// Started from a legacy board row ("I'm on this"): where the rider gets off is unknown.
    case alightUnknown
    /// A model from a newer build: unknown phase, line, issue and freshness (drawn as the fallback, never blank).
    case futureUnknown
    // PR-A3: the Murphy rows with no next departure to offer.
    case ghostNoNext, cancelledNoNext, curtailedNoNext
    /// The bus left with no evidence the rider got on: asked, never assumed.
    case didYouBoard
}

public enum TripFixtures {
    /// 14 Oct 2026 08:05 London (07:05 UTC).
    public static let referenceNow = Date(timeIntervalSince1970: 1_791_961_500)
    public static let clock = Clock(fixed: referenceNow)

    static func t(_ now: Date, _ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    // MARK: Legs

    static func busLeg(_ now: Date) -> TripPlanLeg {
        TripPlanLeg(
            id: "leg-486", mode: .bus, line: LineRef(id: "486", name: "486"),
            board: StopRef(id: "490010146N", name: "Nadine Street", point: "M", pointKind: .stopLetter, side: .acrossTheRoad,
                           latitude: 51.4846, longitude: 0.0390),
            alight: StopRef(id: "490010374E", name: "North Greenwich", point: "E", pointKind: .stopLetter),
            direction: DirectionLabel(sign: nil, heading: .n, basis: .stopBearing, bearing: 336),
            towards: "North Greenwich", plannedDeparture: t(now, 8), plannedArrival: t(now, 28), walkSeconds: 240,
            run: .bus(line: "486", registration: "YX61DPF", direction: "inbound", terminus: "490010374E"))
    }

    static func jubileeLeg(_ now: Date) -> TripPlanLeg {
        TripPlanLeg(
            id: "leg-jubilee", mode: .tube, line: LineRef(id: "jubilee", name: "Jubilee"),
            board: StopRef(id: "940GZZLUNGW", name: "North Greenwich", point: "3", pointKind: .platform),
            alight: StopRef(id: "940GZZLUWHM", name: "West Ham", point: "3", pointKind: .platform),
            direction: DirectionLabel(sign: "Eastbound", heading: .n, basis: .routeGeometry, bearing: 10),
            towards: "Stratford", plannedDeparture: t(now, 31), plannedArrival: t(now, 37),
            run: .tube(line: "jubilee", train: "361"))
    }

    static func dlrLeg(_ now: Date) -> TripPlanLeg {
        TripPlanLeg(
            id: "leg-dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"),
            board: StopRef(id: "940GZZDLWHM", name: "West Ham", point: "3", pointKind: .platform),
            alight: StopRef(id: "940GZZDLWLA", name: "Woolwich Arsenal", point: "1", pointKind: .platform),
            direction: DirectionLabel(sign: nil, heading: .se, basis: .routeGeometry, bearing: 140),
            towards: "Woolwich Arsenal", plannedDeparture: t(now, 42), plannedArrival: t(now, 58),
            run: .held(boardingStopID: "940GZZDLWHM"))
    }

    static func railLeg(_ now: Date) -> TripPlanLeg {
        TripPlanLeg(
            id: "leg-rail", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
            board: StopRef(id: "WWA", name: "Woolwich Arsenal", point: "1", pointKind: .platform),
            alight: StopRef(id: "CTN", name: "Charlton", point: "2", pointKind: .platform),
            direction: DirectionLabel(sign: "Westbound", heading: .w, basis: .signWord),
            towards: "London Cannon Street", plannedDeparture: t(now, 62), plannedArrival: t(now, 67),
            run: .rail(rid: "202610146736991"))
    }

    // MARK: Building blocks

    static func live(_ now: Date, nr: Bool = false) -> TripFreshness { TripFreshness(kind: .live, asOf: now, isNationalRail: nr) }

    static func vehicle(for leg: TripPlanLeg, departs: TripTime?, whichOne: Int? = nil) -> VehicleIdentification {
        VehicleIdentification(mode: leg.mode, line: leg.line ?? LineRef(id: "", name: ""), frontDisplay: leg.towards,
                              boardingPoint: leg.board, direction: leg.direction, departs: departs, whichOne: whichOne, run: leg.run)
    }

    static func busProgress(_ now: Date, passed: Int, alightNext: Bool = false) -> TripProgress {
        let names = ["Nadine Street", "Charlton Church Lane", "Charlton Village", "Westcombe Park", "Woolwich Road",
                     "Blackwall Lane", "North Greenwich"]
        let ids = ["490010146N", "490005147S", "490005158N", "490014384N", "490015312W", "490003993N", "490010374E"]
        let current = alightNext ? names.count - 2 : passed
        return TripProgress(stops: names.indices.map { i in
            let status: StopStatus = i < current ? .passed : (i == current ? .next : .upcoming)
            return TripProgressStop(id: ids[i], name: names[i],
                                    time: TripTime(scheduled: t(now, 8 + Double(i) * 3.3), expected: t(now, 8 + Double(i) * 3.3), basis: .live, precision: .seconds),
                                    status: status, isBoarding: i == 0, isAlighting: i == names.count - 1)
        })
    }

    /// Change 266 (K18): the 486's route before boarding, Nadine Street to North Greenwich, as the engine shows it: every
    /// stop `upcoming` (nothing places the rider on it yet); the bus's own predicted times for the first four stops, the
    /// rest past TfL's horizon with no time (from the line's sequence).
    static func busRoute(_ now: Date) -> TripProgress {
        var route = busProgress(now, passed: 0)
        route.stops = route.stops.enumerated().map { i, s in
            var s = s
            s.status = .upcoming
            if i >= 4 { s.time = nil }
            return s
        }
        return route
    }

    static func base(_ now: Date, leg: TripPlanLeg, index: Int, phase: LegPhase, instruction: TripLine) -> NowModel {
        let next: TripPlanLeg? = switch leg.id {
        case "leg-486": jubileeLeg(now)
        case "leg-jubilee": dlrLeg(now)
        case "leg-dlr": railLeg(now)
        default: nil
        }
        let departs = TripTime(scheduled: leg.plannedDeparture, expected: leg.plannedDeparture, basis: .live,
                               precision: leg.mode == .bus ? .seconds : .wholeMinutes)
        return NowModel(
            tripID: "fixture-commute", generatedAt: now, legIndex: index, legCount: 4, leg: leg, phase: phase,
            instruction: instruction,
            then: next.map { TripLine(.thenLeg, TripLineArgs(time: $0.plannedDeparture, stop: $0.board.name, line: $0.line?.name)) }
                ?? TripLine(.thenArrive, TripLineArgs(arrive: leg.plannedArrival)),
            vehicle: leg.mode == .walking ? nil : vehicle(for: leg, departs: departs),
            legArrival: TripTime(scheduled: leg.plannedArrival, expected: leg.plannedArrival, basis: .live),
            tripArrival: TripTime(scheduled: t(now, 67), expected: t(now, 67), basis: .timetable),
            nextLeg: next, freshness: live(now, nr: leg.mode == .nationalRail))
    }

    static func onBoardPill(_ leg: TripPlanLeg, index: Int, legCount: Int = 4) -> TripPill {
        // The same title TripNowBuilder.pill() builds, direction included (P9 fail, 20 Oct: the fixture pill had none, so the phone's
        // `-qaTripPhase` pill showed no bound beside the header's "NB").
        let title = leg.alight.map { TripLine(.pillOnBoard, TripLineArgs(stop: $0.name, line: leg.line?.name, direction: leg.direction)) }
            ?? TripLine(.pillOnBoardTowards, TripLineArgs(line: leg.line?.name, towards: leg.towards, direction: leg.direction))
        return TripPill(title: title, legIndex: index, legCount: legCount)
    }

    static func issue(_ kind: TripIssueKind, _ severity: TripSeverity, _ line: TripLine, _ now: Date) -> TripIssue {
        TripIssue(kind: kind, severity: severity, message: line, since: now)
    }

    // MARK: The catalogue

    public static func make(_ f: TripFixture, now: Date = referenceNow) -> NowModel {
        let bus = busLeg(now), jub = jubileeLeg(now), dlr = dlrLeg(now), rail = railLeg(now)
        let busStop = TripLineArgs(point: "M", pointKind: .stopLetter)
        func busAt(_ phase: LegPhase, _ line: TripLine) -> NowModel {
            var m = base(now, leg: bus, index: 0, phase: phase, instruction: line)
            // Change 266 (K18): before boarding the leg's route is shown too.
            if [.planned, .walking, .atStop, .boarding].contains(phase) { m.progress = busRoute(now) }
            return m
        }
        func riding(_ phase: LegPhase = .onBoard, passed: Int = 2) -> NowModel {
            // The count comes from the strip itself, as TripNowBuilder does (Change 154: "6 - passed" said 4 over a strip of 5).
            let progress = busProgress(now, passed: passed)
            var m = busAt(phase, TripLine(.rideTo, TripLineArgs(count: progress.remainingToAlight, stop: bus.alight?.name)))
            m.progress = progress
            m.pill = onBoardPill(bus, index: 0)
            return m
        }
        func railAt(_ phase: LegPhase, _ line: TripLine) -> NowModel { base(now, leg: rail, index: 3, phase: phase, instruction: line) }

        switch f {
        case .planned:
            return busAt(.planned, TripLine(.leaveBy, TripLineArgs(time: t(now, 4), stop: "Stop M")))
        case .walking:
            return busAt(.walking, TripLine(.walkMakeIt, TripLineArgs(time: t(now, 8), point: busStop.point, pointKind: .stopLetter)))
        case .atStop:
            return busAt(.atStop, TripLine(.waitAt, TripLineArgs(minutes: 4, point: "M", pointKind: .stopLetter, line: "486")))
        case .boarding:
            return busAt(.boarding, TripLine(.boardNow, busStop))
        case .onBoard:
            return riding()
        case .approaching:
            var m = riding(.approaching, passed: 5)
            m.instruction = TripLine(.getOffNext, TripLineArgs(stop: bus.alight?.name))
            m.progress = busProgress(now, passed: 5, alightNext: true)
            return m
        case .interchange:
            var m = base(now, leg: jub, index: 1, phase: .interchange, instruction: TripLine(.changeTo, TripLineArgs(
                time: t(now, 31), minutes: 6, point: "3", pointKind: .platform, line: "Jubilee", direction: jub.direction)))
            m.pill = TripPill(title: TripLine(.pillNextLeg, TripLineArgs(stop: jub.board.name, line: "Jubilee")), legIndex: 1, legCount: 4)
            return m
        case .arrived:
            var m = railAt(.arrived, TripLine(.arrived, TripLineArgs(stop: rail.alight?.name)))
            m.then = nil; m.vehicle = nil
            return m
        case .ended:
            var m = railAt(.ended, TripLine(.ended))
            m.then = nil; m.vehicle = nil
            return m
        case .abandoned:
            var m = busAt(.abandoned, TripLine(.abandoned))
            m.then = nil; m.vehicle = nil
            return m

        case .delayed:
            var m = railAt(.atStop, TripLine(.delayed, TripLineArgs(time: t(now, 64))))
            m.issues = [issue(.delayed, .warning, m.instruction, now)]
            m.vehicle?.departs = TripTime(scheduled: t(now, 62), lastExpected: t(now, 64), basis: .live, isDelayedNoEstimate: true)
            return m
        case .delayedNoEstimate:
            var m = railAt(.atStop, TripLine(.delayedNoEstimate))
            m.issues = [issue(.delayed, .warning, m.instruction, now)]
            m.vehicle?.departs = TripTime(scheduled: t(now, 62), basis: .live, isDelayedNoEstimate: true)
            return m
        case .earlierHurry:
            var m = busAt(.walking, TripLine(.earlierHurry, TripLineArgs(time: t(now, 6), was: t(now, 8))))
            m.issues = [issue(.earlier, .warning, m.instruction, now)]
            return m
        case .later:
            var m = busAt(.atStop, TripLine(.later, TripLineArgs(time: t(now, 10), was: t(now, 8))))
            m.issues = [issue(.later, .info, m.instruction, now)]
            return m
        case .ghost:
            var m = busAt(.atStop, TripLine(.ghost, TripLineArgs(time: t(now, 1), next: t(now, 9))))
            m.issues = [issue(.ghost, .warning, m.instruction, now)]
            return m
        case .curtailed:
            var m = riding()
            m.instruction = TripLine(.curtailed, TripLineArgs(minutes: 6, stop: "Woolwich Road", line: "486", mode: .bus))
            m.issues = [issue(.curtailed, .alert, m.instruction, now)]
            return m
        case .skipsYourStop:
            var m = railAt(.onBoard, TripLine(.skipsYourStop, TripLineArgs(stop: rail.alight?.name, mode: .nationalRail)))
            m.issues = [issue(.skipsYourStop, .alert, m.instruction, now)]
            m.pill = onBoardPill(rail, index: 3)
            return m
        case .cancelled:
            var m = railAt(.atStop, TripLine(.cancelled, TripLineArgs(time: t(now, 62), next: t(now, 77))))
            m.issues = [issue(.cancelled, .alert, m.instruction, now)]
            m.vehicle?.departs = TripTime(scheduled: t(now, 62), basis: .live, isCancelled: true)
            m.proposal = TripProposal(kind: .cancelled, message: TripLine(.thenLeg, TripLineArgs(time: t(now, 64), stop: "Woolwich Arsenal", line: "Thameslink")),
                                      arriveAt: t(now, 70))
            return m
        case .missedConnection:
            var m = base(now, leg: dlr, index: 2, phase: .onBoard, instruction: TripLine(.missedConnection, TripLineArgs(
                time: t(now, 62), next: t(now, 66), arrive: t(now, 72), stop: rail.alight?.name)))
            m.issues = [issue(.missedConnection, .alert, m.instruction, now)]
            m.proposal = TripProposal(kind: .missedConnection, message: m.instruction, arriveAt: t(now, 72))
            m.pill = onBoardPill(dlr, index: 2)
            return m
        case .wrongVehicle:
            var m = riding()
            m.instruction = TripLine(.wrongVehicle, TripLineArgs(stop: bus.alight?.name, line: "380", plannedLine: "486"))
            m.issues = [issue(.wrongVehicle, .alert, m.instruction, now)]
            return m
        case .platformChange:
            var m = railAt(.atStop, TripLine(.platformChange, TripLineArgs(point: "2", wasPoint: "1")))
            m.issues = [issue(.platformChange, .alert, m.instruction, now)]
            m.vehicle?.boardingPoint.point = "2"
            m.vehicle?.wasPoint = "1"
            return m
        case .noGPSUnderground:
            var m = base(now, leg: jub, index: 1, phase: .onBoard, instruction: TripLine(.noGPSUnderground))
            m.issues = [issue(.noGPSUnderground, .info, m.instruction, now)]
            m.legArrival?.basis = .carried
            m.pill = onBoardPill(jub, index: 1)
            return m
        case .firstTrainFull:
            var m = base(now, leg: jub, index: 1, phase: .onBoard, instruction: TripLine(.firstTrainFull, TripLineArgs(time: t(now, 34))))
            m.issues = [issue(.firstTrainFull, .warning, m.instruction, now)]
            m.pill = onBoardPill(jub, index: 1)
            return m

        case .loading:
            var m = busAt(.planned, TripLine(.starting))
            m.freshness = TripFreshness(kind: .loading)
            m.progress = nil // nothing has answered yet: no line, no calls
            return m
        case .stale:
            var m = riding()
            m.freshness = TripFreshness(kind: .stale, asOf: t(now, -2), reasonCode: "upstream")
            return m
        case .offline:
            var m = riding()
            m.freshness = TripFreshness(kind: .offline, asOf: t(now, -3))
            return m
        case .offlineNoData:
            var m = busAt(.planned, TripLine(.leaveBy, TripLineArgs(time: t(now, 4), stop: "Stop M")))
            m.freshness = TripFreshness(kind: .offline)
            m.progress = nil // offline before anything answered: no route to show
            return m
        case .offlineFromGPS:
            var m = riding()
            m.freshness = TripFreshness(kind: .offlineFromGPS, asOf: t(now, -4))
            m.legArrival?.basis = .fromYourGPS
            return m
        case .refused:
            var m = busAt(.planned, TripLine(.leaveBy, TripLineArgs(time: t(now, 4), stop: "Stop M")))
            m.freshness = TripFreshness(kind: .refused, reasonCode: "no_journey")
            m.progress = nil
            return m
        case .timetable:
            var m = base(now, leg: dlr, index: 2, phase: .atStop, instruction: TripLine(.waitAt, TripLineArgs(
                minutes: 3, point: "3", pointKind: .platform, line: "DLR")))
            m.freshness = TripFreshness(kind: .timetable)
            m.vehicle?.departs?.basis = .timetable
            return m

        case .secondTrain:
            var m = base(now, leg: dlr, index: 2, phase: .atStop, instruction: TripLine(.waitAt, TripLineArgs(
                minutes: 5, point: "3", pointKind: .platform, line: "DLR")))
            m.vehicle?.whichOne = 2
            return m
        case .eitherWorks:
            var m = railAt(.atStop, TripLine(.waitAt, TripLineArgs(minutes: 4, point: "1", pointKind: .platform, line: "Southeastern")))
            m.vehicle?.lookAlikes = [LineRef(id: "TL", name: "Thameslink")]
            m.vehicle?.eitherWorks = true
            return m
        case .dlrHeld:
            // No stop list for a held DLR: the builder's words without a reading (Change 154; it said "7 stops" with no strip).
            var m = base(now, leg: dlr, index: 2, phase: .onBoard, instruction: TripLine(.rideTowards, TripLineArgs(line: dlr.line?.name, towards: dlr.alight?.name)))
            m.legArrival?.basis = .estimated
            m.pill = onBoardPill(dlr, index: 2)
            return m
        case .closeConfirm:
            var m = riding()
            m.pill?.isConfirmingClose = true
            m.isConfirmingClose = true
            return m
        case .handover:
            var m = riding(.approaching, passed: 6)
            m.instruction = TripLine(.arrived, TripLineArgs(stop: bus.alight?.name))
            m.pill?.handsOverTo = TripLine(.pillNextLeg, TripLineArgs(stop: jub.board.name, line: "Jubilee"))
            return m
        case .alightUnknown:
            var leg = bus
            leg.alight = nil
            leg.id = "leg-legacy"
            var m = NowModel(tripID: "fixture-legacy", generatedAt: now, legIndex: 0, legCount: 1, leg: leg, phase: .onBoard,
                             instruction: TripLine(.rideTowards, TripLineArgs(line: "486", towards: leg.towards)),
                             vehicle: vehicle(for: leg, departs: TripTime(scheduled: leg.plannedDeparture, basis: .live, precision: .seconds)),
                             freshness: live(now))
            var progress = busProgress(now, passed: 2)
            progress.stops = progress.stops.map { var x = $0; x.isAlighting = false; return x }
            m.progress = progress
            m.pill = onBoardPill(leg, index: 0, legCount: 1)
            return m
        case .ghostNoNext:
            var m = busAt(.atStop, TripLine(.ghostNoNext, TripLineArgs(time: t(now, 1))))
            m.issues = [issue(.ghost, .warning, m.instruction, now)]
            return m
        case .cancelledNoNext:
            var m = railAt(.atStop, TripLine(.cancelledNoNext, TripLineArgs(time: t(now, 62))))
            m.issues = [issue(.cancelled, .alert, m.instruction, now)]
            m.vehicle?.departs = TripTime(scheduled: t(now, 62), basis: .live, isCancelled: true)
            return m
        case .curtailedNoNext:
            var m = riding()
            m.instruction = TripLine(.curtailedNoNext, TripLineArgs(stop: "Woolwich Road", mode: .bus))
            m.issues = [issue(.curtailed, .alert, m.instruction, now)]
            return m
        case .didYouBoard:
            var m = busAt(.boarding, TripLine(.didYouBoard, TripLineArgs(time: t(now, 8))))
            m.issues = [issue(.didYouBoard, .warning, m.instruction, now)]
            m.proposal = TripProposal(kind: .didYouBoard, message: TripLine(.thenLeg, TripLineArgs(time: t(now, 16), stop: "Nadine Street", line: "486")))
            return m
        case .futureUnknown:
            var m = riding()
            m.phase = .unknown
            m.instruction = TripLine(.unknown)
            m.issues = [TripIssue(kind: .unknown, severity: .unknown, message: TripLine(.unknown))]
            m.freshness = TripFreshness(kind: .unknown, asOf: t(now, -1))
            return m
        }
    }

    public static func all(now: Date = referenceNow) -> [(TripFixture, NowModel)] {
        TripFixture.allCases.map { ($0, make($0, now: now)) }
    }
}

/// A session that shows fixtures (PR-B's Theme Lab, PR-C's previews and tests). It records what it is asked and
/// answers the pill's close confirm, so the overlay can be exercised before PR-A3 lands. No tracking.
@MainActor
@Observable
public final class FixtureTripSession: TripSessionProviding {
    public private(set) var current: NowModel?
    /// Sprint harness (`-qaTripMap`): the map the trip screen's tile draws (nil: no map, as before).
    public var map: TripMapModel?
    public var currentMap: TripMapModel? { map }
    public private(set) var sent: [TripIntent] = []
    public private(set) var started: [TripStartRequest] = []
    public private(set) var resumeCalls = 0
    @ObservationIgnored private let now: Date

    public init(_ fixture: TripFixture? = nil, now: Date = TripFixtures.referenceNow) {
        self.now = now
        self.current = fixture.map { TripFixtures.make($0, now: now) }
    }

    public func show(_ fixture: TripFixture?) {
        current = fixture.map { TripFixtures.make($0, now: now) }
    }

    public func start(_ request: TripStartRequest) {
        started.append(request)
        current = TripFixtures.make(request.alreadyOnBoard ? .onBoard : .planned, now: now)
    }

    public func send(_ intent: TripIntent) {
        sent.append(intent)
        switch intent {
        case .requestClose: current?.pill?.isConfirmingClose = true; current?.isConfirmingClose = true
        case .cancelClose: current?.pill?.isConfirmingClose = false; current?.isConfirmingClose = false
        case .confirmClose: current = TripFixtures.make(.abandoned, now: now)
        case .confirmBoarded: current = TripFixtures.make(.onBoard, now: now)
        default: break
        }
    }

    public func resumeIfNeeded() async { resumeCalls += 1 }

    public private(set) var endCalls = 0

    public func end() {
        endCalls += 1
        current = nil
    }
}

/// A lock for previews and tests.
@MainActor
@Observable
public final class FixtureAppLock: AppLockProviding {
    public private(set) var state: AppLockState

    public init(locked: Bool = false) { state = AppLockState(isLocked: locked) }

    public func lock() { state.isLocked = true }
    public func unlock() { state.isLocked = false }
}

#endif
