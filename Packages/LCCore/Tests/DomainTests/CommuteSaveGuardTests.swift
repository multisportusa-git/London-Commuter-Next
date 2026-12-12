import Foundation
import Testing
@testable import Domain

// Ledger R104 (Change 159, code audit 15 Oct): on an evening trip the Route legs editor opens with Work->Home legs;
// picking "Morning commute" and saving made Home the work station and Work the home station. Saving a commute
// route must never change saved Home/Work the rider did not ask to change: a route the wrong way round is refused
// with copy, and a hand-built route whose ends are not the saved places is refused too (change them in Settings).

@Suite("Saving a commute route never swaps Home and Work (R104)")
struct CommuteSaveGuardTests {
    // Blackheath and Canary Wharf: about 3.5 km apart, so never "the same place".
    static let home = Station(id: "910GBLKHTH", name: "Blackheath", lat: 51.4655, lon: 0.0089)
    static let work = Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: 51.5035, lon: -0.0186)
    static let elsewhere = Station(id: "940GZZLUWLO", name: "Waterloo", lat: 51.5031, lon: -0.1132)
    /// A bus stop by the home station (about 150 m away), as a planner journey may start.
    static let byHome = Station(id: "490003963S", name: "Blackheath Station", lat: 51.4668, lon: 0.0094)

    private func check(_ slot: CommuteSaveGuard.Slot, _ origin: Station?, _ destination: Station?,
                       home: Station? = home, work: Station? = work, byHand: Bool = true) -> CommuteSaveGuard.Outcome {
        CommuteSaveGuard.check(slot: slot, origin: origin, destination: destination, home: home, work: work,
                               builtByHand: byHand)
    }

    /// Home and Work after applying an outcome the way CommuteStore does.
    private func places(after outcome: CommuteSaveGuard.Outcome,
                        home: Station? = home, work: Station? = work) -> (home: Station?, work: Station?) {
        guard case .save(let h, let w) = outcome else { return (home, work) }
        return (h ?? home, w ?? work)
    }

    // MARK: The R104 hole: an evening trip's legs saved from the Morning tab.

    @Test func eveningLegsOnTheMorningTabDoNotSwapHomeAndWork() {
        let outcome = check(.morning, Self.work, Self.home)
        let after = places(after: outcome)
        #expect(after.home == Self.home, "Home stays Blackheath")
        #expect(after.work == Self.work, "Work stays Canary Wharf")
        guard case .refuse(.wrongWay, let message) = outcome else {
            Issue.record("Work->Home legs saved as the morning commute: \(outcome)")
            return
        }
        #expect(message.contains("from Work to Home"))
        #expect(message.contains("Evening commute"))
    }

    @Test func morningLegsOnTheEveningTabDoNotSwapHomeAndWork() {
        let outcome = check(.evening, Self.home, Self.work)
        let after = places(after: outcome)
        #expect(after.home == Self.home)
        #expect(after.work == Self.work)
        guard case .refuse(.wrongWay, let message) = outcome else {
            Issue.record("Home->Work legs saved as the evening commute: \(outcome)")
            return
        }
        #expect(message.contains("from Home to Work"))
        #expect(message.contains("Morning commute"))
    }

    /// Settings › My saved routes "Use as morning commute" (not built by hand) has the same hole.
    @Test func aSavedRouteTheWrongWayIsRefusedToo() {
        #expect(check(.morning, Self.work, Self.home, byHand: false).refusal != nil)
        #expect(check(.evening, Self.home, Self.work, byHand: false).refusal != nil)
    }

    /// Only one saved place yet: a route starting at Work must not make Work the Home too.
    @Test func wrongWayIsRefusedWithOnlyOnePlaceSaved() {
        let outcome = check(.morning, Self.work, Self.elsewhere, home: nil, work: Self.work)
        #expect(outcome.refusal != nil, "\(outcome)")
        #expect(places(after: outcome, home: nil, work: Self.work).home != Self.work)
    }

    /// Legs between two other places, built by hand: saved Home/Work are kept and the rider is told why.
    @Test func handBuiltLegsElsewhereNeverMoveHomeOrWork() {
        let outcome = check(.morning, Self.elsewhere, Self.work)
        let after = places(after: outcome)
        #expect(after.home == Self.home)
        #expect(after.work == Self.work)
        guard case .refuse(.otherPlaces, let message) = outcome else {
            Issue.record("Hand-built legs from Waterloo moved Home: \(outcome)")
            return
        }
        #expect(message.contains("Blackheath"))
        #expect(message.contains("Settings"))
    }

    // MARK: Regressions: correct saves still save.

    @Test func aMorningRouteFromHomeToWorkSavesAndKeepsThePlaces() {
        let outcome = check(.morning, Self.home, Self.work)
        #expect(outcome.refusal == nil, "\(outcome)")
        let after = places(after: outcome)
        #expect(after.home == Self.home)
        #expect(after.work == Self.work)
    }

    @Test func anEveningRouteFromWorkToHomeSavesAndKeepsThePlaces() {
        let outcome = check(.evening, Self.work, Self.home)
        #expect(outcome.refusal == nil, "\(outcome)")
        let after = places(after: outcome)
        #expect(after.home == Self.home)
        #expect(after.work == Self.work)
    }

    /// A planner journey boarding at the bus stop by Home is the same place: saved, Home not moved to the stop.
    @Test func aMorningRouteFromAStopByHomeSavesWithoutMovingHome() {
        let outcome = check(.morning, Self.byHome, Self.work, byHand: false)
        #expect(outcome.refusal == nil, "\(outcome)")
        #expect(places(after: outcome).home == Self.home)
        let byHand = check(.morning, Self.byHome, Self.work)
        #expect(byHand.refusal == nil, "\(byHand)")
        #expect(places(after: byHand).home == Self.home, "the hand-built route does not move Home to the stop")
    }

    /// First setup: no Home or Work yet, so the route's ends become them.
    @Test func firstSaveFillsEmptyPlacesFromTheRoute() {
        let morning = check(.morning, Self.home, Self.work, home: nil, work: nil)
        #expect(morning == .save(home: Self.home, work: Self.work))
        let evening = check(.evening, Self.work, Self.home, home: nil, work: nil)
        #expect(evening == .save(home: Self.home, work: Self.work))
    }

    @Test func legsWithoutEndsAreRefused() {
        #expect(check(.morning, nil, Self.work).refusal != nil)
        #expect(check(.evening, Self.work, nil).refusal != nil)
    }
}
