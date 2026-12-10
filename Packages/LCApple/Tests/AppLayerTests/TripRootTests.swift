@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Observation
import SwiftUI
import Testing

// Cycle 1, PR-C: the composition root. The lock gate and the one router, the hold-to-unlock rule, the On board pill
// (open, close with confirm, auto-close at the leg's end, handover, the last leg), the Labs `newTrip` bridge
// (the plan it builds per mode, the question before a running trip is replaced) and "newTrip off = today's app".

@MainActor
private func makeRoot(_ session: (any TripSessionProviding)?, on: Bool = true, locked: Bool = false) -> (TripRoot, FlagBox) {
    let flag = FlagBox(on)
    let root = TripRoot(session: { session }, lock: AppLock(locked: locked), isEnabled: { flag.on }, now: { Date() })
    return (root, flag)
}

private func dep(line: String, mode: String, platform: String = "", direction: String = "", destination: String,
                 vehicleId: String? = nil, serviceId: String? = nil) -> Departure {
    Departure(line: line, mode: mode, platform: platform, direction: direction, destination: destination,
              expectedAt: "2026-10-14T08:13:00Z", scheduledAt: "2026-10-14T08:12:00Z", secondsToArrive: 480,
              operatorName: nil, status: nil, vehicleId: vehicleId, serviceId: serviceId)
}

// MARK: The lock

@Suite("PR-C: the lock")
@MainActor
struct AppLockTests {
    let t0 = TripFixtures.referenceNow

    @Test func lockedAllowsOnlyScrollAndTheHold() {
        let locked = AppLockState(isLocked: true)
        #expect(locked.allows(.scroll) && locked.allows(.holdToUnlock))
        #expect(!locked.allows(nil), "a tap, a button, the tab bar, back and the pill are all 'no input kind'")
        #expect(AppLockState(isLocked: false).allows(nil))
    }

    @Test func lockedRouterDeliversNoIntentAtAll() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session, locked: true)
        let boardIntents: [Intent] = [.selectTab(.departures), .setFilter(.all), .refresh, .retry, .selectRow(id: "x"),
                                      .openService(serviceId: "s"), .openRoute(line: "486", vehicleId: nil), .search,
                                      .toggleFavourite, .toggleLock, .openPlatform("1"), .closePlatform, .setQuery("a"),
                                      .openBoard(stationID: "s", name: "n"), .dismiss]
        let tripIntents: [Intent] = [.confirmBoarded, .madeIt, .undo, .acceptProposal, .declineProposal, .requestClose,
                                     .confirmClose, .cancelClose, .openTrip, .refresh].map { .trip($0) }
        for intent in boardIntents + tripIntents {
            #expect(root.send(intent) == false, "\(intent) got through the lock")
        }
        #expect(session.sent.isEmpty && !root.isTripOpen && root.lock.state.isLocked)
        root.closeTripScreen()
        root.confirmReplacement()
        #expect(session.started.isEmpty)
    }

    @Test func unlockedRouterActsOnTripAndLockIntents() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        #expect(root.send(.trip(.requestClose)))
        #expect(session.sent == [.requestClose])
        #expect(root.send(.trip(.openTrip)) && root.isTripOpen)
        #expect(session.sent == [.requestClose, .openTrip])
        #expect(root.send(.dismiss) && !root.isTripOpen)
        #expect(root.send(.refresh) == false, "the board's own intents are BoardStore's")
        #expect(root.send(.toggleLock) && root.lock.state.isLocked)
        #expect(root.send(.trip(.openTrip)) == false)
    }

    @Test func releaseAtNineTenthsOfASecondDoesNotUnlock() {
        // A lift (or cancel) before one second: the recogniser never calls its action, only "pressing ended" arrives.
        let lock = AppLock(locked: true)
        #expect(lock.holdBegan() && lock.isHolding)
        lock.holdEnded()
        #expect(lock.state.isLocked && !lock.isHolding)
    }

    @Test func aCancelledTouchNeverUnlocks() {
        let lock = AppLock(locked: true)
        lock.holdBegan()
        lock.holdEnded()                // cancelled: the action is not called
        lock.holdBegan()
        lock.holdEnded()
        #expect(lock.state.isLocked)
    }

    @Test func aFullSecondHoldUnlocksInEitherOrderOfCallbacks() {
        // Order 1: the action, then "pressing ended".
        let a = AppLock(locked: true)
        a.holdBegan()
        #expect(a.holdRecognized())
        a.holdEnded()
        #expect(!a.state.isLocked && !a.isHolding)
        // Order 2: "pressing ended" arrives first, then the action at one second: must still unlock.
        let b = AppLock(locked: true)
        b.holdBegan()
        b.holdEnded()
        #expect(b.holdRecognized())
        #expect(!b.state.isLocked)
        // Not locked: nothing to do.
        #expect(b.holdRecognized() == false && b.holdBegan() == false)
        #expect(HoldToUnlock.duration == 1)
    }

    @Test func voiceOverUnlockAction() {
        let lock = AppLock(locked: true)
        #expect(lock.voiceOverUnlock() && !lock.state.isLocked)
        #expect(lock.voiceOverUnlock() == false, "nothing to unlock")
        #expect(!CopyKey.lockUnlockAction.text(.full).isEmpty && !CopyKey.lockUnlocked.text(.spoken).isEmpty)
    }

    /// Review fix (Change 168): a replan is a rider action like the others, so the lock gate holds it too.
    @Test func lockedRouterDeliversNoReplan() {
        let route = JourneyRoute(durationMinutes: 5, departureTime: "", arrivalTime: "", legs: [], transferNote: "")
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session, locked: true)
        #expect(!root.replan(with: route) && session.replans.isEmpty, "locked: nothing is delivered")
        root.lock.unlock()
        #expect(root.replan(with: route) && session.replans.count == 1, "unlocked: delivered")
        let (off, _) = makeRoot(session, on: false)
        #expect(!off.replan(with: route) && session.replans.count == 1, "newTrip off: never")
    }

    @Test func lockSurvivesTripChangesAndIsNotPersisted() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        root.lock.lock()
        session.current = TripFixtures.make(.interchange)
        session.current = nil
        #expect(root.lock.state.isLocked, "the lock lives at the root, not in a tab")
        #expect(AppLock().state.isLocked == false, "a new launch starts unlocked")
    }

    @Test func locationOfTouchDecidesWhoTakesItWhileLocked() {
        let badge = CGRect(x: 300, y: 60, width: 70, height: 100)
        let pill = CGRect(x: 20, y: 50, width: 260, height: 44)
        func decide(_ p: CGPoint, locked: Bool, covers: Bool = false) -> OverlayHit {
            OverlayHitPolicy.decide(isLocked: locked, point: p, interactive: [pill], lockBadge: badge, overlayCoversScreen: covers)
        }
        // locked: the badge only (the app windows' shields kill taps and let scroll views pan)
        #expect(decide(CGPoint(x: 320, y: 100), locked: true) == .interactive, "the lock itself")
        #expect(decide(CGPoint(x: 100, y: 70), locked: true) == .passThrough, "the pill gets nothing: the shield takes it")
        #expect(decide(CGPoint(x: 100, y: 400), locked: true) == .passThrough, "scrolling and taps both go to the app, where the shield decides")
        // locked with the overlay's own screen up: the overlay takes everything (its own shield decides)
        #expect(decide(CGPoint(x: 100, y: 400), locked: true, covers: true) == .interactive)
        // unlocked: only the overlay's own controls
        #expect(decide(CGPoint(x: 100, y: 70), locked: false) == .interactive)
        #expect(decide(CGPoint(x: 100, y: 400), locked: false) == .passThrough)
        #expect(decide(CGPoint(x: 320, y: 100), locked: false) == .passThrough, "no badge when unlocked")
    }

    @Test func theShieldAllowsOnlyAScrollViewPanBesideIt() {
        let page = LockScrollGeometry(contentSize: CGSize(width: 390, height: 3_000), boundsSize: CGSize(width: 390, height: 700))
        #expect(LockShieldPolicy.allowsSimultaneous(.scrollViewPan(page, insideMap: false)))
        #expect(!LockShieldPolicy.allowsSimultaneous(.other),
                "taps, long presses, swipe actions, context menus and the back swipe must fail")
        let badge = CGRect(x: 300, y: 60, width: 70, height: 100)
        #expect(LockShieldPolicy.shouldReceive(touch: CGPoint(x: 100, y: 100), exclusion: badge))
        #expect(!LockShieldPolicy.shouldReceive(touch: CGPoint(x: 320, y: 100), exclusion: badge), "the hold must reach the badge")
        #expect(LockShieldPolicy.shouldReceive(touch: CGPoint(x: 320, y: 100), exclusion: nil))
    }

    @Test func aSheetAndTheRootViewShareOneLedger() {
        // Root view and each presented controller's view are hidden from VoiceOver and put back separately.
        var ledger = PriorValueLedger<ObjectIdentifier>()
        let rootView = NSObject(), sheet = NSObject(), nested = NSObject()
        ledger.remember(ObjectIdentifier(rootView), previous: false)
        ledger.remember(ObjectIdentifier(sheet), previous: false)
        ledger.remember(ObjectIdentifier(nested), previous: true)   // was already hidden by the app
        ledger.remember(ObjectIdentifier(sheet), previous: true)    // a second pass sees our own value: ignored
        let back = Dictionary(uniqueKeysWithValues: ledger.drain().map { ($0.key, $0.previous) })
        #expect(back.count == 3 && back[ObjectIdentifier(sheet)] == false && back[ObjectIdentifier(nested)] == true)
    }

    @Test func priorValuesAreRestoredExactlyOnce() {
        // Sheets' isModalInPresentation and the root views' accessibilityElementsHidden: the lock remembers what
        // each was, and a second lock pass (a window appearing) must not overwrite the memory with its own value.
        var ledger = PriorValueLedger<Int>()
        ledger.remember(1, previous: false)
        ledger.remember(2, previous: true)
        ledger.remember(1, previous: true)   // already locked by the first pass: ignored
        let back = Dictionary(uniqueKeysWithValues: ledger.drain().map { ($0.key, $0.previous) })
        #expect(back == [1: false, 2: true])
        #expect(ledger.isEmpty && ledger.drain().isEmpty)
    }
}

// MARK: The pill

@Suite("PR-C: the On board pill")
@MainActor
struct OnBoardPillTests {
    @Test func opensTheTripScreenAndComesBackWhenItCloses() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        let pill = root.pillPresentation
        #expect(pill?.title == "On board · 486 to North Greenwich · NB")
        #expect(pill?.hint == "Opens your trip" && pill?.closeLabel == "Close trip")
        #expect(root.send(.trip(.openTrip)))
        #expect(root.isTripOpen && root.pillPresentation == nil, "the trip screen is the pill's destination")
        #expect(session.sent == [.openTrip])
        root.closeTripScreen()
        #expect(!root.isTripOpen && root.pillPresentation != nil)
    }

    @Test func closeAsksThenEnds() {
        let session = FixtureTripSession(.onBoard)
        let (root, _) = makeRoot(session)
        root.send(.trip(.requestClose))
        let confirm = root.pillPresentation?.confirm
        #expect(confirm?.prompt == "End this trip?" && confirm?.endLabel == "End trip" && confirm?.keepLabel == "Keep tracking")
        root.send(.trip(.cancelClose))
        #expect(root.pillPresentation?.confirm == nil && root.pillPresentation != nil, "keep tracking leaves the pill")
        root.send(.trip(.requestClose))
        root.send(.trip(.confirmClose))
        #expect(root.pillPresentation == nil, "the rider closed it: abandoned trips show no pill")
        #expect(session.sent == [.requestClose, .cancelClose, .requestClose, .confirmClose])
    }

    @Test func closesItselfWhenTheLegEnds() {
        let session = ScriptedTripSession(TripFixtures.make(.approaching))
        let (root, _) = makeRoot(session)
        #expect(root.pillPresentation != nil)
        session.current = TripFixtures.make(.arrived)
        #expect(root.pillPresentation == nil)
        session.current = TripFixtures.make(.ended)
        #expect(root.pillPresentation == nil)
        session.current = nil
        #expect(root.pillPresentation == nil)
    }

    @Test func handsOverToTheNextLegsPill() {
        let session = ScriptedTripSession(TripFixtures.make(.handover))
        let (root, _) = makeRoot(session)
        let ending = root.pillPresentation
        #expect(ending?.title == "On board · 486 to North Greenwich · NB")
        #expect(ending?.handoverTitle == "Next: Jubilee from North Greenwich")
        #expect(ending?.spokenHandover?.isEmpty == false)

        session.current = TripFixtures.make(.interchange)
        #expect(root.pillPresentation?.title == "Next: Jubilee from North Greenwich", "the pill is already the next leg's")
        #expect(root.pillPresentation?.legIndex == 1)

        // The next leg, on board: its own pill.
        var next = TripFixtures.make(.onBoard)
        next.legIndex = 1
        next.pill = TripPill(title: TripLine(.pillOnBoard, TripLineArgs(stop: "West Ham", line: "Jubilee")), legIndex: 1, legCount: 4)
        session.current = next
        #expect(root.pillPresentation?.title == "On board · Jubilee to West Ham")
        #expect(root.pillPresentation?.handoverTitle == nil)
    }

    @Test func theLastLegClosesItselfWithNothingToHandOverTo() {
        let session = ScriptedTripSession(TripFixtures.make(.alightUnknown))
        let (root, _) = makeRoot(session)
        let only = root.pillPresentation
        #expect(only?.legCount == 1 && only?.handoverTitle == nil)
        #expect(only?.title == "On board · 486 towards North Greenwich · NB")
        session.current = TripFixtures.make(.arrived)
        #expect(root.pillPresentation == nil)
        // Even if a session left a pill behind, a finished trip shows none.
        var stale = TripFixtures.make(.arrived)
        stale.pill = TripFixtures.make(.onBoard).pill
        #expect(OnBoardPillPresentation.make(stale, at: Date()) == nil)
        stale.phase = .abandoned
        #expect(OnBoardPillPresentation.make(stale, at: Date()) == nil)
    }

    @Test func neverWhileBoardingOrBeforeBoarding() {
        for phase in [TripFixture.planned, .walking, .atStop, .boarding, .arrived, .ended, .abandoned, .futureUnknown] {
            #expect(OnBoardPillPresentation.make(TripFixtures.make(phase), at: Date()) == nil, "pill shown for \(phase.rawValue)")
        }
        for phase in [TripFixture.onBoard, .approaching, .interchange] {
            #expect(OnBoardPillPresentation.make(TripFixtures.make(phase), at: Date()) != nil, "no pill for \(phase.rawValue)")
        }
    }

    @Test func everyFixtureWithAPillSpeaksCompleteWords() {
        for (f, m) in TripFixtures.all() {
            guard let pill = OnBoardPillPresentation.make(m, at: Date()) else { continue }
            for text in [pill.title, pill.spokenTitle, pill.hint, pill.closeLabel, pill.handoverTitle ?? "", pill.confirm?.prompt ?? ""] {
                #expect(!text.contains("{"), "\(f.rawValue): \(text)")
            }
        }
    }

    @Test func inertWhileLocked() {
        let session = FixtureTripSession(.onBoard)
        let (root, _) = makeRoot(session, locked: true)
        #expect(root.pillPresentation != nil, "still drawn under the cover")
        for t: TripIntent in [.openTrip, .requestClose, .confirmClose, .cancelClose] { #expect(root.send(.trip(t)) == false) }
        #expect(session.sent.isEmpty && session.current?.phase == .onBoard && !root.isTripOpen)
        root.lock.unlock()
        #expect(root.send(.trip(.openTrip)))
    }
}

// MARK: The bridge

@Suite("PR-C: the newTrip bridge")
@MainActor
struct TripBridgeTests {
    let station = Station(id: "490010146N", name: "Nadine Street", lat: 51.4846, lon: 0.0390)
    let now = TripFixtures.referenceNow

    private func plan(_ d: Departure, lineID: String? = nil, station s: Station? = nil, origin: TripOrigin = .legacyTrack) -> PlannedTrip {
        TripBridge.plan(station: s ?? station, departure: d, lineID: lineID, origin: origin, now: now, id: "trip-1")
    }

    @Test func busRowBuildsABusPlan() throws {
        let p = plan(dep(line: "486", mode: "bus", platform: "M", direction: "Northbound", destination: "North Greenwich", vehicleId: "YX61DPF"), lineID: "486")
        let leg = try #require(p.legs.first)
        #expect(p.legs.count == 1 && p.origin == .legacyTrack && p.createdAt == now && p.id == "trip-1")
        #expect(leg.mode == .bus && leg.line == LineRef(id: "486", name: "486"))
        #expect(leg.board.id == "490010146N" && leg.board.point == "M" && leg.board.pointKind == .stopLetter)
        #expect(leg.board.latitude == 51.4846)
        #expect(leg.alight == nil, "the row doesn't say where the rider gets off")
        #expect(leg.towards == "North Greenwich" && leg.plannedDeparture != nil)
        #expect(leg.direction?.sign == "Northbound" && leg.direction?.heading == .n && leg.direction?.basis == .signWord)
        let run = try #require(leg.run)
        #expect(run.kind == .busRegistration && run.line == "486" && run.vehicle == "YX61DPF")
        #expect(run.direction == nil, "'Northbound' is a sign word, not the trip direction")
        #expect(run.stopFollowingAt == nil)
        #expect(run.isSameRun(.bus(line: "486", registration: "YX61DPF", direction: "inbound", terminus: "490010374E")),
                "A3 adds the direction and terminus later; it is still the same run")
    }

    @Test func busRowWithATripDirectionKeepsIt() {
        let leg = plan(dep(line: "486", mode: "bus", direction: "inbound", destination: "X", vehicleId: "YX61DPF")).legs[0]
        #expect(leg.run?.direction == "inbound")
    }

    @Test func tubeRowBuildsALineAndTrainKey() throws {
        let s = Station(id: "940GZZLUNGW", name: "North Greenwich")
        let leg = try #require(plan(dep(line: "Jubilee", mode: "tube", platform: "3", direction: "Eastbound", destination: "Stratford", vehicleId: "361"),
                                    lineID: "jubilee", station: s).legs.first)
        #expect(leg.mode == .tube && leg.line == LineRef(id: "jubilee", name: "Jubilee"))
        #expect(leg.board.point == "3" && leg.board.pointKind == .platform)
        #expect(leg.run?.kind == .tubeTrainNumber && leg.run?.line == "jubilee" && leg.run?.vehicle == "361")
        #expect(leg.run?.wire == "tube:jubilee:361")
        #expect(leg.direction?.heading == .e)
        #expect(leg.alight == nil)
    }

    @Test func nationalRailRowBuildsADarwinRIDKey() throws {
        let s = Station(id: "WWA", name: "Woolwich Arsenal")
        let leg = try #require(plan(dep(line: "Southeastern", mode: "national-rail", platform: "1", destination: "London Cannon Street", serviceId: "202610146736991"),
                                    station: s).legs.first)
        #expect(leg.mode == .nationalRail && leg.line?.name == "Southeastern" && leg.line?.id == "southeastern")
        #expect(leg.run?.kind == .darwinRID && leg.run?.vehicle == "202610146736991")
        #expect(leg.run?.wire == "rail:202610146736991")
        #expect(leg.direction == nil, "no direction word on the row: none invented")
        #expect(leg.alight == nil)
        // Overground and Elizabeth: TfL's vehicleId is the RID.
        let og = plan(dep(line: "Windrush", mode: "overground", destination: "X", vehicleId: "202610140000001"), lineID: "windrush").legs[0]
        #expect(og.run?.kind == .darwinRID && og.run?.vehicle == "202610140000001" && og.run?.mode == .overground)
    }

    @Test func dlrRowIsHeldOnTheBoardingStop() throws {
        let s = Station(id: "940GZZDLWHM", name: "West Ham")
        let leg = try #require(plan(dep(line: "DLR", mode: "dlr", platform: "3", destination: "Woolwich Arsenal", vehicleId: "ignored-by-spike"),
                                    lineID: "dlr", station: s, origin: .legacyImOnThis).legs.first)
        #expect(leg.run?.kind == .held && leg.run?.boardingStopID == "940GZZDLWHM" && leg.run?.wire == nil)
        #expect(leg.run?.isHeld == true && leg.alight == nil)
    }

    @Test func placeholdersAndMissingIdsAreNotKeys() {
        let noVehicle = plan(dep(line: "486", mode: "bus", platform: "null", destination: "null")).legs[0]
        #expect(noVehicle.run == nil, "nothing to follow: the session finds the run")
        #expect(noVehicle.board.point == nil && noVehicle.towards == nil)
        #expect(plan(dep(line: "486", mode: "bus", destination: "X", vehicleId: "null")).legs[0].run == nil)
        #expect(plan(dep(line: "Southeastern", mode: "national-rail", destination: "X", serviceId: "")).legs[0].run == nil)
        let unknownMode = plan(dep(line: "?", mode: "hovercraft", destination: "X", vehicleId: "1")).legs[0]
        #expect(unknownMode.mode == .unknown && unknownMode.run == nil)
    }

    @Test func trackStartsNotYetOnBoardAndOpensTheTripScreen() {
        let session = ScriptedTripSession()
        let (root, _) = makeRoot(session)
        let outcome = root.bridge.track(station: station, departure: dep(line: "486", mode: "bus", destination: "North Greenwich", vehicleId: "YX61DPF"), lineID: "486")
        #expect(outcome == .started && outcome.replacesLegacy)
        let request = session.started.first
        #expect(session.started.count == 1 && request?.alreadyOnBoard == false && request?.plan.origin == .legacyTrack)
        #expect(request?.plan.legs.count == 1, "a single-leg legacy start")
        #expect(root.isTripOpen)
    }

    @Test func imOnThisStartsAlreadyOnBoard() {
        let session = ScriptedTripSession()
        let (root, _) = makeRoot(session)
        let outcome = root.bridge.imOnThis(station: station, departure: dep(line: "486", mode: "bus", destination: "North Greenwich", vehicleId: "YX61DPF"), lineID: "486")
        #expect(outcome == .started)
        #expect(session.started.first?.alreadyOnBoard == true && session.started.first?.plan.origin == .legacyImOnThis)
        #expect(session.current?.phase == .onBoard && root.pillPresentation == nil, "the trip screen is open, so no pill over it")
        root.closeTripScreen()
        #expect(root.pillPresentation != nil)
    }

    @Test func aRunningTripIsNotReplacedWithoutAsking() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        let d = dep(line: "Jubilee", mode: "tube", destination: "Stratford", vehicleId: "361")
        let outcome = root.bridge.imOnThis(station: station, departure: d, lineID: "jubilee")
        #expect(outcome == .awaitingReplacementConfirm && outcome.replacesLegacy)
        #expect(session.started.isEmpty && root.pendingStart != nil && !root.isTripOpen)

        root.keepCurrentTrip()
        #expect(root.pendingStart == nil && session.started.isEmpty, "keep tracking: nothing changed")

        _ = root.bridge.imOnThis(station: station, departure: d, lineID: "jubilee")
        root.confirmReplacement()
        #expect(session.started.count == 1 && root.pendingStart == nil && root.isTripOpen)
    }

    @Test func trackAndImOnThisDoNothingWhileLocked() {
        let session = ScriptedTripSession()
        let (root, _) = makeRoot(session, locked: true)
        let d = dep(line: "486", mode: "bus", destination: "X", vehicleId: "A")
        let track = root.bridge.track(station: station, departure: d)
        let onBoard = root.bridge.imOnThis(station: station, departure: d)
        #expect(track == .ignoredWhileLocked && onBoard == .ignoredWhileLocked)
        #expect(track.replacesLegacy && !track.closesLegacyScreen, "the legacy tracker doesn't run and its screen stays")
        #expect(session.started.isEmpty && !root.isTripOpen && root.pendingStart == nil)
        root.lock.unlock()
        #expect(root.bridge.track(station: station, departure: d) == .started)
        #expect(TripBridgeOutcome.started.closesLegacyScreen && TripBridgeOutcome.awaitingReplacementConfirm.closesLegacyScreen)
        #expect(!TripBridgeOutcome.unavailable.closesLegacyScreen)
    }

    @Test func theQuestionIsDeadWhileLocked() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        _ = root.bridge.track(station: station, departure: dep(line: "486", mode: "bus", destination: "X", vehicleId: "A"))
        root.lock.lock()
        root.confirmReplacement()
        #expect(session.started.isEmpty && root.pendingStart != nil)
    }

    @Test func newTripOffMeansTheBridgeIsNotUsed() async {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, flag) = makeRoot(session, on: false, locked: true)
        let d = dep(line: "486", mode: "bus", destination: "X", vehicleId: "A")
        #expect(!root.bridge.isAvailable && !root.isOn && !root.isBridgeAvailable)
        #expect(root.bridge.track(station: station, departure: d) == .unavailable)
        #expect(root.bridge.imOnThis(station: station, departure: d) == .unavailable)
        #expect(!TripBridgeOutcome.unavailable.replacesLegacy, "the legacy tracker runs as today")
        #expect(session.started.isEmpty && root.pendingStart == nil && !root.isTripOpen)
        // The trip overlay is inert: no pill, no trip routing. R136: the lock is every rider's, so the screens below
        // read it locked even with the flag off.
        #expect(root.pillPresentation == nil)
        #expect(root.send(.trip(.openTrip)) == false && root.send(.toggleLock) == false, "locked: nothing is routed")
        #expect(session.sent.isEmpty)
        #expect(root.environmentLock.isLocked && root.showsLockCover)
        root.closeTripScreen()
        // Turning it on makes the same objects live.
        flag.on = true
        #expect(root.bridge.isAvailable && root.pillPresentation != nil && root.environmentLock.isLocked)
    }

    @Test func noSessionMeansNoBridgeEvenWithTheFlagOn() {
        // Release before PR-A3: `TripRoot.unwired(now: { Date() })` has no session, so the legacy tracker keeps running.
        let (root, _) = makeRoot(nil)
        #expect(root.isOn && !root.isBridgeAvailable && !root.bridge.isAvailable)
        #expect(root.bridge.track(station: station, departure: dep(line: "486", mode: "bus", destination: "X")) == .unavailable)
        #expect(root.pillPresentation == nil)
    }

    @Test func f2RefusalStillStopsAFarVehicleBeforeAnyStart() {
        // The refusal runs in the legacy button, before the bridge: a vehicle 5 km away is refused.
        let fix = RiderFix(LocationFix(coordinate: Coordinate(latitude: 51.4846, longitude: 0.039), altitude: 0,
                                     horizontalAccuracy: 10, verticalAccuracy: -1, course: 0, speed: 0, timestamp: Date()))
        let gap = OnBoardDetector.refusal(rider: fix, onPath: (chainage: 1_000, offset: 5), vehicleChainage: 6_000, isLive: true, now: Date())
        #expect(gap != nil && (gap ?? 0) >= 4_000)
        #expect(OnBoardDetector.refusal(rider: fix, onPath: (chainage: 1_000, offset: 5), vehicleChainage: 1_100, isLive: true, now: Date()) == nil)
    }
}

// MARK: One lock, and newTrip off

@Suite("PR-C: legacy lock and newTrip off")
@MainActor
struct LegacyLockMappingTests {
    @Test func aLegacyLockPressLocksTheRoot() {
        let (root, _) = makeRoot(ScriptedTripSession())
        #expect(root.legacyLockChanged(to: true) == true && root.lock.state.isLocked)
        #expect(root.environmentLock.isLocked, "screens below read the same lock")
    }

    @Test func theLegacyFlagCannotUnlockTheRoot() {
        let (root, _) = makeRoot(ScriptedTripSession(), locked: true)
        root.isCoverInstalled = true    // R136: with no cover installed the fail-safe lets the tap unlock
        #expect(root.legacyLockChanged(to: false) == true, "put back to locked: only the hold unlocks")
        #expect(root.lock.state.isLocked)
        root.lock.unlock()
        #expect(root.legacyLockChanged(to: false) == false)
    }

    @Test func theHoldUnlocksBothBecauseTheHookMirrorsTheRoot() {
        // The hook sets the legacy flag from `lock.state.isLocked`; this is the round trip it performs.
        let (root, _) = makeRoot(ScriptedTripSession())
        var legacy = false
        legacy = root.legacyLockChanged(to: true)
        root.lock.holdBegan()
        root.lock.holdRecognized()
        legacy = root.lock.state.isLocked
        #expect(legacy == false && root.legacyLockChanged(to: legacy) == false)
    }

    @Test func offMeansEverythingIsAsToday() async {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session, on: false)
        #expect(root.environmentLock == AppLockState(isLocked: false))
        #expect(root.pillPresentation == nil && root.send(.trip(.requestClose)) == false)
        // R136: the lock is the one thing that is not behind the flag.
        root.lock.lock()
        #expect(root.environmentLock == AppLockState(isLocked: true) && root.showsLockCover)
        #expect(session.sent.isEmpty && session.started.isEmpty && session.resumeCalls == 0)
    }

    @Test func withNewTripOffNoSessionIsEverBuilt() {
        var built = 0
        let flag = FlagBox(false)
        let root = TripRoot(session: { built += 1; return ScriptedTripSession(TripFixtures.make(.onBoard)) }, isEnabled: { flag.on }, now: { Date() })
        _ = root.session
        _ = root.isBridgeAvailable
        _ = root.pillPresentation
        _ = root.environmentLock
        _ = root.send(.trip(.openTrip))
        _ = root.bridge.track(station: Station(id: "s", name: "n"), departure: dep(line: "486", mode: "bus", destination: "X", vehicleId: "A"))
        root.confirmReplacement()
        root.closeTripScreen()
        #expect(built == 0, "newTrip off: the session is never built")
        flag.on = true
        #expect(root.session != nil && built == 1)
        _ = root.session
        #expect(built == 1, "built once")
    }

    @Test func unwiredRootHasNoSessionInRelease() {
        let root = TripRoot.unwired(isEnabled: { true }, now: { Date() })
        #if DEBUG
        #expect(root.session is FixtureTripSession)
        #else
        #expect(root.session == nil)
        #endif
        #expect(root.lock.state.isLocked == false)
    }
}
