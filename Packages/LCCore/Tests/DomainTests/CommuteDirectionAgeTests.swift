import Foundation
import Testing
@testable import Domain

// Change 214 review 1: the direction has its own fix gate (Change 202's permission, precise and 100 m rules, up to
// 15 min old), so going underground does not flip the trip; and a planner's (0,0) coordinate is no place.

private let now = Date(timeIntervalSince1970: 1_791_590_100)

private func fix(_ lat: Double, _ lon: Double, accuracy: Double = 20, age: TimeInterval) -> LocationFix {
    LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: accuracy,
               verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
}

@Suite("R25 Commute direction fix age")
struct CommuteDirectionAgeTests {
    let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    let work = Station(id: "LST", name: "Liverpool Street", lat: 51.5178, lon: -0.0823)
    var eleven: Date { Clock(fixed: now, hourOverride: 11).now() }

    private func direction(_ location: LocationFix, permission: LeaveByFix.Permission = .allowed, precise: Bool = true) -> (CommuteDirection, String) {
        CommuteResolver.autoDirection(now: eleven, location: CommuteResolver.directionFix(location, permission: permission, precise: precise, now: now),
                                      home: home, work: work)
    }

    @Test func fiveMinuteOldFixAtWorkStillSaysHome() {
        // Underground for 5 min at 11:00: the walk's 2-min gate has dropped it, the direction keeps it.
        let atWork = fix(51.5180, -0.0820, age: 5 * 60)
        #expect(LeaveByFix.trusted(atWork, permission: .allowed, precise: true, now: now) == nil)
        #expect(direction(atWork) == (.toHome, "You're near work"))
        #expect(direction(fix(51.5180, -0.0820, age: 10 * 60)) == (.toHome, "You're near work"), "the Change 97 seed")
    }

    @Test func overFifteenMinutesOrUntrustedUsesTheClock() {
        let atWork = fix(51.5180, -0.0820, age: 5 * 60)
        #expect(direction(fix(51.5180, -0.0820, age: 15 * 60)) == (.toWork, "Morning"))
        #expect(direction(fix(51.5180, -0.0820, age: -5 * 60)) == (.toWork, "Morning"), "a fix from the future")
        #expect(direction(atWork, precise: false) == (.toWork, "Morning"))
        #expect(direction(atWork, permission: .off) == (.toWork, "Morning"))
        #expect(direction(atWork, permission: .notAsked) == (.toWork, "Morning"))
        for accuracy in [0.0, -1, 150, .nan] {
            #expect(direction(fix(51.5180, -0.0820, accuracy: accuracy, age: 60)) == (.toWork, "Morning"))
        }
        #expect(direction(fix(0, 0, age: 60)) == (.toWork, "Morning"))
    }

    @Test func resolverSaysWhatDecided() {
        #expect(CommuteResolver.resolve(now: eleven, location: fix(51.5180, -0.0820, age: 0), home: home, work: work).byLocation)
        #expect(!CommuteResolver.resolve(now: eleven, location: fix(0, 0, age: 0), home: home, work: work).byLocation)
        #expect(!CommuteResolver.resolve(now: eleven, location: nil, home: home, work: work).byLocation)
    }
}

@Suite("R25 planner coordinates")
struct PlannerCoordinateTests {
    @Test func unusablePairsAreNoPlace() {
        #expect(Coordinate.usablePlace(lat: 0, lon: 0) == nil)
        #expect(Coordinate.usablePlace(lat: nil, lon: 0.03) == nil)
        #expect(Coordinate.usablePlace(lat: 51.48, lon: nil) == nil)
        #expect(Coordinate.usablePlace(lat: .nan, lon: 0.03) == nil)
        #expect(Coordinate.usablePlace(lat: 91, lon: 0.03) == nil)
        let ok = Coordinate.usablePlace(lat: 51.4866, lon: 0.0314)
        #expect(ok?.latitude == 51.4866 && ok?.longitude == 0.0314)
    }
}
