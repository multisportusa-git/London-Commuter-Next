@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing
@testable import ThemeWireframe

// Change 264 (K9 tooling): `-qaTripPhase <phase>` (DEBUG) puts the composition root on a fixture trip in that phase and
// opens the trip screen at launch, without building, resuming or polling the real trip session (JB's own trip and its
// snapshot are never touched). Labs `newTrip` still gates it: off, nothing happens. An invalid value is ignored.

@MainActor
private func services(newTrip: Bool) throws -> (AppServices, () -> Int) {
    let defaults = try #require(UserDefaults(suiteName: "qa-trip-phase-\(UUID().uuidString)"))
    let labs = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: []))
    labs.set(.newTrip, on: newTrip)
    var built = 0
    let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
    let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
        built += 1
        return TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(status: .denied), store: MemoryStore(),
                           autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
    }
    return (s, { built })
}

@MainActor
private func wired(_ args: [String], newTrip: Bool = true) throws -> (TripRoot, AppServices, () -> Int) {
    let (s, built) = try services(newTrip: newTrip)
    let r = TripRoot.wired(services: s, look: Look(theme: ThemeWireframe.theme), launch: DebugLaunch(arguments: ["app"] + args))
    return (r.root, s, built)
}

@Suite("-qaTripPhase opens the trip screen in a phase (Change 264)")
@MainActor
struct QATripPhaseLaunchTests {
    @Test func atStopShowsTheImOnPromptFromAFixtureAndNeverBuildsTheRealSession() async throws {
        let (r, _, built) = try wired(["-qaTripPhase", "atStop"])
        let session = try #require(r.session as? FixtureTripSession)
        #expect(session.current?.phase == .atStop)
        #expect(TripScreenModel.make(session.current).now.actions.contains(.imOn), "the at-stop prompt has I'm on")
        await r.resumeOnce()
        #expect(r.showsTripScreen, "the trip screen opens at launch")
        #expect(built() == 0, "the real trip session is never built, resumed or polled")
    }

    @Test func imOnMovesToOnBoardWhereTheStopRowsOpenTheirDetail() async throws {
        let (r, _, _) = try wired(["-qaTripPhase", "atStop"])
        await r.resumeOnce()
        #expect(r.send(.trip(.confirmBoarded)))
        let now = try #require(r.session?.current)
        #expect(now.phase == .onBoard)
        let rows = TripScreenModel.make(now).progress
        #expect(rows.count > 1, "stop rows to tap for the stop-detail panel")
        #expect(r.showsTripScreen)
    }

    @Test func everyPhaseStartsInThatPhase() throws {
        for phase in QATripPhase.allCases {
            let (r, _, built) = try wired(["-qaTripPhase", phase.rawValue])
            #expect(r.session?.current?.phase == phase.legPhase, "\(phase)")
            #expect(built() == 0)
        }
    }

    @Test func theFixtureIsSetAgainstTheLaunchClock() throws {
        let at = "2026-10-19T12:00:00Z"
        let (r, _, _) = try wired(["-qaTripPhase", "planned", "-now", at])
        let instant = try #require(ISO8601DateFormatter().date(from: at))
        #expect(r.session?.current?.generatedAt == instant)
    }

    @Test func anInvalidValueIsIgnored() async throws {
        let (r, s, built) = try wired(["-qaTripPhase", "sideways"])
        let session = try #require(r.session as? TripSession)
        #expect(session === s.trip && built() == 1, "the app's own session, as without the option")
        await r.resumeOnce()
        #expect(!r.showsTripScreen, "no trip: nothing opens")
    }

    @Test func withNewTripOffNothingHappens() async throws {
        let (r, _, built) = try wired(["-qaTripPhase", "atStop"], newTrip: false)
        #expect(r.session == nil)
        await r.resumeOnce()
        #expect(!r.showsTripScreen && built() == 0)
    }
}

// Sprint harness (31 Oct): `-qaTripMap` gives the fixture trip a map in the trip's phase; without it there is none, as before.
@Suite("-qaTripMap gives the fixture trip a map (sprint harness)")
@MainActor
struct QATripMapLaunchTests {
    @Test func noFlagNoMap() throws {
        let (r, _, _) = try wired(["-qaTripPhase", "planned"])
        let session = try #require(r.session as? FixtureTripSession)
        #expect(session.currentMap == nil)
    }

    @Test func bareFlagGivesAnEstimatedMapInTheTripsPhaseWithImOn() throws {
        let (r, _, _) = try wired(["-qaTripPhase", "planned", "-qaTripMap"])
        let session = try #require(r.session as? FixtureTripSession)
        let map = try #require(session.currentMap)
        #expect(map.phase == .planned)
        #expect(map.vehicle != nil, "a coming vehicle, so the tile carries I'm on")
    }

    @Test func namedFixtureAndUnknownName() throws {
        let (r, _, _) = try wired(["-qaTripPhase", "onBoard", "-qaTripMap", "onBoard"])
        #expect((r.session as? FixtureTripSession)?.currentMap?.phase == .onBoard)
        let (u, _, _) = try wired(["-qaTripPhase", "onBoard", "-qaTripMap", "nonsense"])
        #expect((u.session as? FixtureTripSession)?.currentMap == nil)
    }
}
