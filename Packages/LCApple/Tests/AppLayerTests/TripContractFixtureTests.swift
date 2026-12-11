@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import SwiftUI
import Testing

// Cycle 1 trip contract: the fixture catalogue covers every leg phase, every Murphy row and every honesty state;
// every fixture's words are complete; the screen model builds for each; the fixture session answers PR-C's flows.

@Suite("Trip contract: fixtures")
@MainActor
struct TripContractFixtureTests {
    let all = TripFixtures.all()

    @Test func everyPhaseHasAFixture() {
        let covered = Set(all.map(\.1.phase))
        for phase in LegPhase.allCases {
            #expect(covered.contains(phase), "no TripFixture shows phase .\(phase.rawValue)")
        }
    }

    @Test func everyMurphyRowHasAFixture() {
        let covered = Set(all.flatMap { $0.1.issues.map(\.kind) })
        for kind in TripIssueKind.allCases {
            #expect(covered.contains(kind), "no TripFixture shows issue .\(kind.rawValue)")
        }
    }

    @Test func everyHonestyStateHasAFixture() {
        let covered = Set(all.map(\.1.freshness.kind))
        for kind in TripFreshnessKind.allCases {
            #expect(covered.contains(kind), "no TripFixture shows freshness .\(kind.rawValue)")
        }
    }

    /// Change 154: a "Ride to … · N stops" line counts the same stops as the progress it sits over (the on-board
    /// fixture said 4 while its strip and "stops left" said 5, so the skins-only trip goldens showed both).
    @Test func rideToCountMatchesTheProgress() {
        for (f, m) in all where m.instruction.kind == .rideTo {
            // TripNowBuilder says "Ride to" only over a stop list; without one it says "Ride … towards …".
            #expect(m.progress != nil, "\(f.rawValue): Ride to with no stop list")
            #expect(m.instruction.args.count == m.progress?.remainingToAlight,
                    "\(f.rawValue): Ride to says \(m.instruction.args.count ?? -1) stops, the progress \(m.progress?.remainingToAlight ?? -1)")
        }
    }

    @Test func everyFixtureSpeaksCompleteWords() {
        for (f, m) in all {
            var lines = [m.instruction] + m.issues.map(\.message)
            if let t = m.then { lines.append(t) }
            if let p = m.pill { lines.append(p.title); if let h = p.handsOverTo { lines.append(h) } }
            if let p = m.proposal { lines.append(p.message) }
            for line in lines {
                let fallbackAllowed = f == .futureUnknown
                #expect(line.isComplete || fallbackAllowed, "\(f.rawValue): \(line.kind.rawValue) is missing a value")
                for v in CopyVariant.allCases {
                    #expect(!line.text(v).contains("{"), "\(f.rawValue) \(v.rawValue): \(line.text(v))")
                }
            }
        }
    }

    @Test func everyFixtureRoundTripsThroughCodable() throws {
        for (f, m) in all {
            let data = try TripSnapshot.encoder().encode(m)
            let back = try TripSnapshot.decoder().decode(NowModel.self, from: data)
            #expect(back == m, "\(f.rawValue) changed through Codable")
        }
    }

    @Test func screenModelBuildsForEveryFixture() {
        let t = TripFixtures.referenceNow
        for (f, m) in all {
            let s = TripScreenModel.make(m)
            #expect(s.slots.contains(.tripNow) && s.slots.contains(.tripFooter), "\(f.rawValue)")
            #expect(!s.now.instruction.text().isEmpty)
            if m.freshness.kind != .live || m.phase == .ended || m.phase == .abandoned {
                #expect(s.stateLine(now: t) != nil || m.freshness.kind == .live, "\(f.rawValue): non-live data with no state line")
            } else {
                #expect(s.stateLine(now: t) == nil, "\(f.rawValue): live data must not show a state line")
            }
        }
        #expect(TripScreenModel.make(nil).slots == [.tripNow], "no trip: the sentence alone, no empty footer")
    }

    @Test func vehicleSlotKeepsSignAndHeadingApart() throws {
        let inter = TripScreenModel.make(TripFixtures.make(.interchange))
        let dir = try #require(inter.vehicle?.direction)
        // The sign takes precedence (JB, 14 Oct): "Eastbound" alone, no worked-out NB.
        #expect(dir.sign?.text() == "Eastbound" && dir.heading == nil && dir.headingPoint == nil)
        #expect(inter.vehicle?.place?.text() == "Platform 3")

        let rail = TripScreenModel.make(TripFixtures.make(.eitherWorks))
        #expect(rail.vehicle?.direction?.heading == nil, "a heading from the sign word is not repeated")
        #expect(rail.vehicle?.eitherWorks?.text() == "Southeastern · Thameslink · either works")

        #expect(TripScreenModel.make(TripFixtures.make(.secondTrain)).vehicle?.whichOne?.text() == "The 2nd train, not the next")
        #expect(TripScreenModel.make(TripFixtures.make(.platformChange)).vehicle?.platformChange?.text() == "Now platform 2 (was 1)")
        let bus = TripScreenModel.make(TripFixtures.make(.atStop))
        #expect(bus.vehicle?.place?.text() == "Stop M" && bus.vehicle?.side?.text() == "Across the road")
        #expect(bus.vehicle?.direction?.sign == nil && bus.vehicle?.direction?.heading?.text() == "NB")
        #expect(bus.vehicle?.direction?.heading?.text(.spoken) == "heading north, worked out by the app")
        #expect(bus.vehicle?.direction?.headingPoint == .n)
    }

    @Test func proposalOffersMadeItAndKeepsThePlan() {
        let s = TripScreenModel.make(TripFixtures.make(.missedConnection))
        #expect(s.now.actions.prefix(3) == [.madeIt, .accept, .decline])
        #expect(s.now.emphasis == .alert)
        #expect(s.now.instruction.text() == "You'll miss the 09:07 · next 09:11 · Charlton 09:17")
    }

    @Test func fixtureSessionAnswersThePillFlow() async {
        let session = FixtureTripSession(.onBoard)
        #expect(session.isActive && session.pill != nil)
        session.send(.requestClose)
        #expect(session.pill?.isConfirmingClose == true)
        session.send(.cancelClose)
        #expect(session.pill?.isConfirmingClose == false)
        session.userClosed()
        #expect(!session.isActive && session.current?.phase == .abandoned)
        #expect(session.sent == [.requestClose, .cancelClose, .confirmClose])

        let plan = PlannedTrip(id: "p", legs: [TripFixtures.busLeg(TripFixtures.referenceNow)], origin: .legacyImOnThis, createdAt: TripFixtures.referenceNow)
        session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        #expect(session.started.count == 1 && session.current?.phase == .onBoard)
        await session.resumeIfNeeded()
        #expect(session.resumeCalls == 1)

        let lock = FixtureAppLock()
        lock.lock()
        #expect(lock.state.isLocked && !lock.state.allows(nil))
        lock.unlock()
        #expect(!lock.state.isLocked)
    }

    @Test func aCancelledAlternativeOffersTakeItOrKeepNotMadeIt() {
        let s = TripScreenModel.make(TripFixtures.make(.cancelled))
        #expect(s.now.actions.contains(.accept) && s.now.actions.contains(.decline))
        #expect(!s.now.actions.contains(.madeIt), "I made it answers a missed connection only")
    }

    @Test func noPillWhileBoarding() {
        #expect(TripFixtures.make(.boarding).pill == nil)
        for (f, m) in all where m.pill != nil {
            #expect(m.phase.showsPill || m.phase == .unknown, "\(f.rawValue) shows the pill in .\(m.phase.rawValue)")
        }
    }

    @Test func screenDrawsALegWithNoAlightingStop() {
        let m = TripFixtures.make(.alightUnknown)
        #expect(m.leg.alight == nil && m.legArrival == nil)
        let s = TripScreenModel.make(m)
        #expect(s.header?.to == nil && s.header?.towards?.value == "North Greenwich")
        #expect(s.slots.contains(.tripVehicle) && s.slots.contains(.tripProgress) && !s.slots.contains(.tripETA))
        #expect(s.now.instruction.text() == "On the 486 towards North Greenwich")
        #expect(m.pill?.title.text() == "On board · 486 towards North Greenwich · NB", "direction last (JB, 20 Oct, decision 1)")
        #expect(!s.progress.contains { $0.isAlighting })
    }

    @Test func lockReachesScreensThroughTheEnvironment() {
        var env = EnvironmentValues()
        #expect(env.appLock.isLocked == false)
        env.appLock = AppLockState(isLocked: true)
        #expect(env.appLock.isLocked && !env.appLock.allows(nil))
    }

    @Test func fetchResultMapsToTripFreshness() {
        let t = TripFixtures.referenceNow
        #expect(FetchResult.fresh(1, asOf: t).tripFreshness(now: t).kind == .live)
        let stale = FetchResult.stale(1, age: .seconds(90), because: Reason("upstream")).tripFreshness(now: t)
        #expect(stale.kind == .stale && stale.age(now: t) == 90 && stale.reasonCode == "upstream")
        #expect(FetchResult<Int>.refused(Reason("no_journey")).tripFreshness(now: t).reasonCode == "no_journey")
        let off = FetchResult<Int>.offline(lastGood: nil, since: nil).tripFreshness(now: t)
        #expect(off.kind == .offline && off.asOf == nil)
    }

    @Test func tripIntentsReachTheSessionThroughIntent() {
        for action in TripAction.allCases {
            guard case .trip = action.intent else { Issue.record("\(action) does not send a trip intent"); continue }
            #expect(!action.title.text().isEmpty)
        }
    }
}
