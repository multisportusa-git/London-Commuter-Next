@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
import ThemeWayfinder
import ThemeWireframe

// Wiring PR (Change 120): the real trip session and PR-B's trip screen in the composition root: the root uses
// `AppServices.trip`, resumes once, draws the trip screen in the app's theme in the overlay window and closes that screen
// when the trip goes.

@MainActor
private func root(_ session: ScriptedTripSession?, locked: Bool = false) -> TripRoot {
    TripRoot(session: { session }, lock: AppLock(locked: locked), now: { Date() })
}

/// The app's services with a counted, faked trip session.
@MainActor
private func services() -> (AppServices, () -> Int) {
    var built = 0
    let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
    let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t")) { _ in
        built += 1
        return TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(status: .denied), store: MemoryStore(),
                           autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
    }
    return (s, { built })
}

@Suite("Wiring: the app's trip session")
@MainActor
struct WiringSessionTests {
    @Test func theRootUsesTheAppsTripSession() throws {
        let (s, built) = services()
        let w = TripRoot.wired(services: s, theme: ThemeWireframe.theme); let r = w.root
        let session = try #require(r.session as? TripSession)
        #expect(session === s.trip && built() == 1)
        _ = r.session
        #expect(built() == 1, "built once, then cached")
        #expect(w.screen != nil, "PR-B's trip screen is plugged in")
        #expect(r.isBridgeAvailable)
    }

    @Test func resumeRunsExactlyOnce() async {
        let session = ScriptedTripSession()
        let r = root(session)
        await r.resumeOnce()
        await r.resumeOnce()
        #expect(session.resumeCalls == 1)
    }
}

@Suite("Wiring: the trip screen in the overlay")
@MainActor
struct WiringTripScreenTests {
    @Test func theFactoryInjectsTheThemeAndTheModel() throws {
        let now = TripFixtures.make(.onBoard)
        let launch = ThemeRegistry.launch(DebugLaunch(arguments: []))
        let view = TripRoot.tripScreenView(now, theme: launch, send: { _ in }, close: {})
        #expect(view.theme.id == launch.id && view.model == TripScreenModel.make(now))
        let wire = TripRoot.tripScreenView(now, theme: ThemeWireframe.theme, send: { _ in }, close: {})
        #expect(wire.theme.id == ThemeWireframe.theme.id)
        #expect(ImageRenderer(content: wire.frame(width: 390, height: 844)).cgImage != nil)
        #expect(ImageRenderer(content: TripRoot.tripScreenView(nil, theme: launch, send: { _ in }, close: {}).frame(width: 390, height: 844)).cgImage != nil)
    }

    /// The screen's intents go through the root's router: delivered when unlocked, dropped while locked.
    @Test func theScreensIntentsGoThroughTheLockGate() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        let view = TripRoot.tripScreenView(session.current, theme: ThemeWireframe.theme, send: { _ = r.send($0) }, close: { r.closeTripScreen() })
        view.send(.trip(.confirmBoarded))
        #expect(session.sent == [.confirmBoarded])
        r.lock.lock()
        view.send(.trip(.undo))
        #expect(session.sent == [.confirmBoarded], "nothing gets through the lock")
    }

    @Test func theScreenClosesItselfWhenTheTripGoes() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let r = root(session)
        _ = r.send(.trip(.openTrip))
        #expect(r.showsTripScreen && r.pillPresentation == nil)
        session.current = TripFixtures.make(.abandoned)
        #expect(!r.showsTripScreen, "closed by the rider")
        session.current = nil
        #expect(!r.showsTripScreen, "ended and cleared")
        session.current = TripFixtures.make(.arrived)
        #expect(r.showsTripScreen, "an arrived trip stays until Back")
        r.closeTripScreen()
        #expect(!r.showsTripScreen)
    }

    /// Back works in every state, the no-trip one included; never while locked.
    @Test func backWorksAndIsGated() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        _ = r.send(.trip(.openTrip))
        r.lock.lock()
        r.closeTripScreen()
        #expect(r.showsTripScreen, "Back does nothing while locked")
        r.lock.unlock()
        r.closeTripScreen()
        #expect(!r.showsTripScreen)
    }
}

@Suite("Wiring: the running trip and its row")
@MainActor
struct WiringRunningTripTests {
    @Test func onlyAnUnfinishedTripIsRunning() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        #expect(r.isTripRunning)
        for finished in [TripFixture.arrived, .abandoned] {
            session.current = TripFixtures.make(finished)
            #expect(!r.isTripRunning, "\(finished)")
        }
        session.current = nil
        #expect(!r.isTripRunning, "no trip")
    }

    @Test func noSessionWiredMeansNoGate() {
        let r = root(nil)
        #expect(!r.isTripRunning && !r.showsInProgressRow)
    }

    /// K82A D5: `isRiding` is true only once on board (the pill case), whether or not the trip screen is open; before boarding,
    /// and with no trip, it is false, so the Commute hero only stops judging the walk to the stop when the rider is on the vehicle.
    @Test func isRidingOnlyOnBoard() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        #expect(!r.isRiding)
        session.current = TripFixtures.make(.onBoard)
        #expect(r.isRiding)
        _ = r.send(.trip(.openTrip))
        #expect(r.isRiding, "the open trip screen does not make the rider walk to the stop again")
        session.current = nil
        #expect(!r.isRiding)
    }

    /// Before boarding there is no pill: the row says a trip is running. On board the pill does; with the screen open,
    /// neither is needed.
    @Test func theInProgressRowShowsOnlyWhenNothingElseDoes() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        #expect(r.pillPresentation == nil && r.showsInProgressRow)
        session.current = TripFixtures.make(.onBoard)
        #expect(r.pillPresentation != nil && !r.showsInProgressRow)
        session.current = TripFixtures.make(.atStop)
        _ = r.send(.trip(.openTrip))
        #expect(!r.showsInProgressRow)
        r.closeTripScreen()
        #expect(r.showsInProgressRow)
    }

    /// The row's tap is `.trip(.openTrip)` through the router: it opens the screen; locked, nothing happens.
    @Test func theRowOpensTheTripAndRespectsTheLock() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session, locked: true)
        #expect(r.send(.trip(.openTrip)) == false && !r.showsTripScreen)
        r.lock.unlock()
        #expect(r.send(.trip(.openTrip)) && r.showsTripScreen)
        #expect(CopyKey.tripInProgressOpen.text(.full) == "Trip in progress \u{00B7} Open")
        #expect(!CopyKey.tripInProgressOpen.text(.spoken).isEmpty)
    }

    /// The row and the inset render with and without a root (no root: nothing drawn, today's screen).
    @Test func theRowRendersInEveryState() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        let shown = Color.clear.frame(width: 390, height: 200).tripInProgressInset().tripRoot(r)
        #expect(ImageRenderer(content: shown).cgImage != nil)
        let none = Color.clear.frame(width: 390, height: 200).tripInProgressInset()
        #expect(ImageRenderer(content: none).cgImage != nil)
    }
}

// MARK: Review fixes (independent review, 14 Oct)

@Suite("Wiring: review fixes", .endsAHangInTheSnapshotRun)
@MainActor
struct WiringReviewFixTests {
    /// Nit 8: once the trip goes, the screen is closed for good, and `.dismiss` has nothing to dismiss.
    @Test func theOpenFlagClearsWhenTheTripGoes() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let r = root(session)
        _ = r.send(.trip(.openTrip))
        session.current = nil
        _ = r.send(.trip(.refresh))
        #expect(!r.isTripOpen)
        #expect(r.send(.dismiss) == false)
        session.current = TripFixtures.make(.onBoard)
        #expect(!r.showsTripScreen, "a later trip does not pop the screen open by itself")
        #expect(r.pillPresentation != nil, "its pill shows instead")
    }

    /// Should-fix 5: the overlay window's screen draws in the theme it is given, whatever its parent says.
    @Test func theInjectedThemeWinsOverTheParents() throws {
        let now = TripFixtures.make(.onBoard)
        // The top of the screen only (the Back bar and the trip header): further down, live clocks tick (the footer's
        // "Updated N s", countdowns), so two renders a moment apart differ (flakes 14 Oct 17:20 and 19:10). The header
        // alone shows the theme: Wireframe boxes and labels it, the Chassis layout doesn't.
        // P0 (ADR-032): drawn with the fixed Chassis clock through Core Graphics (GoldenRender), which also removed the
        // ±1 corner noise of `ImageRenderer.cgImage` that made this test flake (it failed on main before P0).
        func pixels(_ v: some View) throws -> Data {
            try #require(GoldenRender.png(v.frame(width: 390, height: 220, alignment: .top).clipped()))
        }
        // The two themes draw this trip differently (each has its own trip skins: Wireframe since PR-B, Wayfinder since P4).
        let wire = try pixels(TripScreen(model: TripScreenModel.make(now), send: { _ in }).environment(\.theme, ThemeWireframe.theme))
        let way = try pixels(TripScreen(model: TripScreenModel.make(now), send: { _ in }).environment(\.theme, ThemeWayfinder.theme))
        #expect(wire != way)
        let injected = TripRoot.tripScreenView(now, theme: ThemeWireframe.theme, send: { _ in }, close: {})
        let underWayfinder = try pixels(injected.environment(\.theme, ThemeWayfinder.theme))
        let underWireframe = try pixels(injected.environment(\.theme, ThemeWireframe.theme))
        #expect(underWayfinder == underWireframe, "the parent's theme leaked into the overlay's screen")
    }

    /// Should-fix 6: with no root or no trip, the inset adds nothing.
    @Test func theInsetAddsNothingWhenOff() throws {
        func size(_ v: some View) throws -> CGSize {
            let image = try #require(ImageRenderer(content: v).cgImage)
            return CGSize(width: image.width, height: image.height)
        }
        let plain = try size(Text("Charlton").padding())
        #expect(try size(Text("Charlton").padding().tripInProgressInset()) == plain, "no root")
        let idle = root(ScriptedTripSession())
        #expect(try size(Text("Charlton").padding().tripInProgressInset().tripRoot(idle)) == plain, "no trip")
        let on = root(ScriptedTripSession(TripFixtures.make(.atStop)))
        #expect(try size(Text("Charlton").padding().tripInProgressInset().tripRoot(on)).height > plain.height, "the row shows")
    }

    /// Nit 9: an intent sent off the main thread is delivered on the main actor, never a trap.
    @Test func anIntentFromOffTheMainThreadIsDelivered() async {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let r = root(session)
        let send: @MainActor (Intent) -> Void = { _ = r.send($0) }
        await Task.detached { WiredTripScreen.deliver(.trip(.confirmBoarded), to: send) }.value
        await waitUntil { !session.sent.isEmpty }
        #expect(session.sent == [.confirmBoarded])
        WiredTripScreen.deliver(.trip(.undo), to: send)
        #expect(session.sent == [.confirmBoarded, .undo], "on the main thread it is delivered at once")
    }
}
