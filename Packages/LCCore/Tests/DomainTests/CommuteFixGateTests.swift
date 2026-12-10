import Foundation
import Testing
@testable import Domain

// Change 214 (R25 + R28): the legacy Commute tab's direction and stage following must not act on a fix that cannot
// support the answer (coarse, (0,0), reduced accuracy, permission off). Change 202's rules (LeaveByFix) decide which fix
// is trusted; these suites check what the decisions do with it.

private let now = Date(timeIntervalSince1970: 1_791_590_100)   // a fixed instant; the hour comes from hourOverride

private func fix(_ lat: Double, _ lon: Double, accuracy: Double = 10, age: TimeInterval = 5) -> LocationFix {
    LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: accuracy,
               verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
}

@Suite("R25 Commute direction fix")
struct CommuteDirectionFixTests {
    let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    let work = Station(id: "LST", name: "Liverpool Street", lat: 51.5178, lon: -0.0823)
    /// 08:00: the clock alone says "to work, Morning".
    var morning: Date { Clock(fixed: now, hourOverride: 8).now() }

    @Test func accurateFixStillDecides() {
        let atWork = fix(51.5180, -0.0820, accuracy: 20)
        #expect(CommuteResolver.autoDirection(now: morning, location: atWork, home: home, work: work) == (.toHome, "You're near work"))
    }

    @Test func coarseFixMidwayUsesTheClock() {
        // Slightly nearer work, but a 2.5 km circle covers both answers.
        let midway = fix(51.5030, -0.0300, accuracy: 2500)
        #expect(CommuteResolver.autoDirection(now: morning, location: midway, home: home, work: work) == (.toWork, "Morning"))
    }

    @Test func accuracyCircleThatCouldFlipTheAnswerUsesTheClock() {
        // 80 m accuracy (trusted by Change 202), but Home and Work are within 160 m of being equally far.
        let h = LocationFix(latitude: 51.4866, longitude: 0.0314), w = LocationFix(latitude: 51.5178, longitude: -0.0823)
        var lo = 0.0, hi = 1.0   // the point on the line home->work where dWork - dHome == 50 m
        for _ in 0..<60 {
            let t = (lo + hi) / 2
            let p = LocationFix(latitude: 51.4866 + t * (51.5178 - 51.4866), longitude: 0.0314 + t * (-0.0823 - 0.0314))
            if p.distance(from: w) - p.distance(from: h) > 50 { lo = t } else { hi = t }
        }
        let t = (lo + hi) / 2
        let near = fix(51.4866 + t * (51.5178 - 51.4866), 0.0314 + t * (-0.0823 - 0.0314), accuracy: 80)
        #expect(CommuteResolver.autoDirection(now: Clock(fixed: now, hourOverride: 19).now(), location: near, home: home, work: work)
                == (.toHome, "Evening"))
    }

    @Test func nullIslandFixUsesTheClock() {
        #expect(CommuteResolver.autoDirection(now: morning, location: fix(0, 0), home: home, work: work) == (.toWork, "Morning"))
    }

    @Test func homeOrWorkAtNullIslandUsesTheClock() {
        let nullHome = Station(id: "CTN", name: "Charlton", lat: 0, lon: 0)
        let atWork = fix(51.5180, -0.0820)
        #expect(CommuteResolver.autoDirection(now: morning, location: atWork, home: nullHome, work: work) == (.toWork, "Morning"))
        let nullWork = Station(id: "LST", name: "Liverpool Street", lat: 0, lon: 0)
        #expect(CommuteResolver.autoDirection(now: Clock(fixed: now, hourOverride: 19).now(), location: fix(51.4870, 0.0310),
                                            home: home, work: nullWork) == (.toHome, "Evening"))
    }

    @Test func invalidOrPoorAccuracyUsesTheClock() {
        // CoreLocation: a negative accuracy means no position; worse than Change 202's 100 m is no position either.
        for accuracy in [-1.0, .nan, .infinity, 150] {
            let atWork = fix(51.5180, -0.0820, accuracy: accuracy)
            #expect(CommuteResolver.autoDirection(now: morning, location: atWork, home: home, work: work) == (.toWork, "Morning"))
        }
    }

    @Test func boundaryControls() {
        // The 2x rule just outside: 170 m apart at 80 m accuracy, the location decides; accuracy exactly 100 m is accepted.
        let h = LocationFix(latitude: 51.4866, longitude: 0.0314), w = LocationFix(latitude: 51.5178, longitude: -0.0823)
        func point(diff: Double) -> (Double, Double) {
            var lo = 0.0, hi = 1.0
            for _ in 0..<60 {
                let t = (lo + hi) / 2
                let p = LocationFix(latitude: 51.4866 + t * (51.5178 - 51.4866), longitude: 0.0314 + t * (-0.0823 - 0.0314))
                if p.distance(from: w) - p.distance(from: h) > diff { lo = t } else { hi = t }
            }
            let t = (lo + hi) / 2
            return (51.4866 + t * (51.5178 - 51.4866), 0.0314 + t * (-0.0823 - 0.0314))
        }
        let evening = Clock(fixed: now, hourOverride: 19).now()
        let (la, lo) = point(diff: -170)   // 170 m nearer work
        #expect(CommuteResolver.autoDirection(now: morning, location: fix(la, lo, accuracy: 80), home: home, work: work).0 == .toHome)
        let (lb, lob) = point(diff: 170)   // 170 m nearer home
        #expect(CommuteResolver.autoDirection(now: evening, location: fix(lb, lob, accuracy: 80), home: home, work: work).0 == .toWork)
        #expect(CommuteResolver.autoDirection(now: morning, location: fix(51.5180, -0.0820, accuracy: 100), home: home, work: work)
                == (.toHome, "You're near work"))
    }

    @Test func staleOrUntrustedFixNeverReachesTheResolver() {
        // The legacy tab passes `trustedFix()`: Change 202's gate drops a 20-minute-old fix, a reduced-accuracy one
        // and one without permission, so the direction comes from the clock.
        let atWork = fix(51.5180, -0.0820, age: 20 * 60)
        for (location, permission, precise) in [(atWork, LeaveByFix.Permission.allowed, true),
                                                 (fix(51.5180, -0.0820), .allowed, false),
                                                 (fix(51.5180, -0.0820), .off, true)] {
            let trusted = LeaveByFix.trusted(location, permission: permission, precise: precise, now: now)
            #expect(CommuteResolver.autoDirection(now: morning, location: trusted, home: home, work: work) == (.toWork, "Morning"))
        }
    }
}

@Suite("R28 Stage follow")
struct StageFollowTests {
    let start = Coordinate(latitude: 51.4866, longitude: 0.0314)       // Charlton
    let change = Coordinate(latitude: 51.5050, longitude: -0.0865)     // London Bridge
    var stages: [(id: Int, coordinate: Coordinate?)] { [(0, start), (1, change)] }

    /// A point `metres` north of `c`.
    private func north(of c: Coordinate, _ metres: Double, accuracy: Double) -> LocationFix {
        fix(c.latitude + metres / 111_200, c.longitude, accuracy: accuracy)
    }

    @Test func coarseFixFarFromStartDoesNotDropTheAimedTrain() {
        // 900 m away with a 1 km circle: the rider may still be on the platform.
        #expect(!StageFollow.isWellAway(north(of: start, 900, accuracy: 1000), from: start))
        #expect(!StageFollow.isWellAway(north(of: start, 850, accuracy: 100), from: start))
    }

    @Test func accurateFixFarFromStartStillDropsIt() {
        #expect(StageFollow.isWellAway(north(of: start, 1200, accuracy: 20), from: start))
    }

    @Test func coarseFixDoesNotSelectAStageOrEndOnTheWay() {
        // 250 m from London Bridge with a 100 m circle: maybe 350 m away, so not "at" it.
        let fixNear = north(of: change, 250, accuracy: 100)
        #expect(StageFollow.stage(at: fixNear, among: stages) == nil)
        #expect(!StageFollow.isAt(fixNear, change))
    }

    @Test func reducedAccuracyOrNoPermissionSelectsNothing() {
        let onPlatform = north(of: change, 20, accuracy: 10)
        for (permission, precise) in [(LeaveByFix.Permission.allowed, false), (.off, true), (.notAsked, true)] {
            let trusted = LeaveByFix.trusted(onPlatform, permission: permission, precise: precise, now: now)
            #expect(StageFollow.stage(at: trusted, among: stages) == nil)
            #expect(!StageFollow.isAt(trusted, change))
            #expect(!StageFollow.isWellAway(trusted, from: start))
        }
    }

    @Test func boundaryControls() {
        // isAt: distance + accuracy 299 vs 301; isWellAway: distance - accuracy 801 vs 799 (accuracy 50 m).
        #expect(StageFollow.isAt(north(of: change, 249, accuracy: 50), change))
        #expect(!StageFollow.isAt(north(of: change, 251, accuracy: 50), change))
        #expect(StageFollow.stage(at: north(of: change, 249, accuracy: 50), among: stages) == 1)
        #expect(StageFollow.stage(at: north(of: change, 251, accuracy: 50), among: stages) == nil)
        #expect(StageFollow.isWellAway(north(of: start, 851, accuracy: 50), from: start))
        #expect(!StageFollow.isWellAway(north(of: start, 849, accuracy: 50), from: start))
    }

    @Test func accurateFixSelectsTheStage() {
        let onPlatform = north(of: change, 20, accuracy: 10)
        #expect(StageFollow.stage(at: onPlatform, among: stages) == 1)
        #expect(StageFollow.isAt(onPlatform, change))
    }

    @Test func invalidFixOrPointDecidesNothing() {
        for bad in [fix(0, 0), fix(51.5051, -0.0865, accuracy: -1), fix(51.5051, -0.0865, accuracy: .nan)] {
            #expect(StageFollow.stage(at: bad, among: stages) == nil)
            #expect(!StageFollow.isAt(bad, change))
            #expect(!StageFollow.isWellAway(bad, from: start))
        }
        let here = north(of: start, 2000, accuracy: 10)
        let nullIsland = Coordinate(latitude: 0, longitude: 0)
        #expect(!StageFollow.isWellAway(here, from: nullIsland))
        #expect(StageFollow.stage(at: fix(0.0001, 0), among: [(0, nullIsland)]) == nil)
    }
}
