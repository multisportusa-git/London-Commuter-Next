@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// K82A (a): with the rider on the vehicle the Commute tab judged the walk to the boarding stop ("Too tight" hero and rows) for the bus
// they were riding: a wrong answer shown as right. While riding no row carries a reach verdict, there is no hero to catch, and the
// rows cannot start a second trip. Not riding is as before.
// Failure modes: F1 riding clears every row's reach; F2 riding has no catch hero; F3 not riding unchanged; F4 rows cannot be tracked.

@Suite("K82A: Commute tab while riding")
@MainActor
struct CommuteWhileRidingK82Tests {
    @Test("F1/F2/F4: riding clears reach, hero and track")
    func riding() {
        let s = CommuteBadgePlainInkP2Tests.screen()
        let riding = CommuteScreenModel.make(s, now: GoldenRender.now, riding: true)
        #expect(!riding.departures.isEmpty)
        #expect(riding.departures.allSatisfy { $0.reach == nil && !$0.isHero && !$0.canTrack })
        if case .none = riding.hero {} else { Issue.record("riding must have no catch hero") }
    }

    @Test("F3: not riding is unchanged")
    func notRiding() {
        let s = CommuteBadgePlainInkP2Tests.screen()
        let a = CommuteScreenModel.make(s, now: GoldenRender.now)
        let b = CommuteScreenModel.make(s, now: GoldenRender.now, riding: false)
        #expect(a.departures.map(\.reach) == b.departures.map(\.reach))
        #expect(a.departures.map(\.isHero) == b.departures.map(\.isHero))
    }

    @Test("wiring: the store asks the root whether the rider is riding")
    func wiring() throws {
        let src = try SourceTree.read("AppFeature/CommuteView.swift")   // rk: shared locator
        #expect(src.contains("isRiding: { root?.isRiding == true }"))
    }
}

@Suite("K82A (b): Landing, Station board and the rest of the legacy screens take the live look")
struct LegacyScreensLiveK82Tests {
    @Test("no legacy screen draws with ThemeManager.tokens")
    func noLegacyTokens() throws {
        let dir = try SourceTree.layer("AppFeature")   // rk: shared locator
        for f in ["LandingPage.swift", "StationSearchView.swift", "PlatformBoardView.swift", "CountdownView.swift", "RouteSetupView.swift", "ContentView.swift"] {
            let src = try String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8)
            #expect(!src.contains("ThemeManager.tokens("), "\(f)")
        }
    }
}
