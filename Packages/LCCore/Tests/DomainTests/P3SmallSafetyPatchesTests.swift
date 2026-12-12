import Foundation
import Testing
@testable import Domain

// L0 phase 3, lane P, PR 1: small planner/application safety patches. Each test failed on the code before its fix.

@Suite("R177: place names match across apostrophes and ampersands")
struct PlaceKeyPunctuationR177Tests {
    @Test func apostrophesAndAmpersandsDoNotSplitAPlace() {
        let pairs = [("King's Cross", "Kings Cross"), ("King\u{2019}s Cross St. Pancras", "Kings Cross St Pancras"),
                     ("Shepherd's Bush", "Shepherds Bush"), ("Elephant & Castle", "Elephant and Castle"),
                     ("Heathrow Terminals 2 & 3", "Heathrow Terminals 2 and 3")]
        for (a, b) in pairs {
            #expect(TripPlan.placeKey(a) == TripPlan.placeKey(b), "\(a) / \(b)")
            #expect(TripPlan.containmentKey(a) == TripPlan.containmentKey(b), "containment \(a) / \(b)")
        }
    }

    @Test func wholeWordMatchingStillWorks() {
        #expect(TripPlan.placeWords(TripPlan.containmentKey("Kings Cross"), contain: TripPlan.containmentKey("King's Cross")))
        #expect(!TripPlan.placeWords(TripPlan.containmentKey("Tonbridge"), contain: TripPlan.containmentKey("Bridge")))
    }
}

@Suite("R256: two trains with the same line, platform, destination and time have different ids")
struct DepartureIdServiceR256Tests {
    private func train(_ rid: String?) -> Departure {
        Departure(line: "Southeastern", mode: "national-rail", platform: "2", direction: "", destination: "Cannon Street",
                  expectedAt: "2026-10-20T08:12:00Z", scheduledAt: "2026-10-20T08:12:00Z", secondsToArrive: 300,
                  operatorName: nil, status: nil, serviceId: rid)
    }

    @Test func theServiceTellsThemApart() {
        #expect(train("A1").id != train("B2").id)
        #expect(train("A1").id == train("A1").id)
    }

    @Test func noServiceIdReadsAsBefore() {
        #expect(train(nil).id == train("").id)
        #expect(train(nil).id == "Southeastern-2-Cannon Street-2026-10-20T08:12:00Z")
    }

    @Test func aBoardKeepsBothTrains() {
        let rows = LeaveBy.rows(departures: [train("A1"), train("B2")], plan: .empty, hasDestination: false, walk: nil,
                                earliest: nil, showAll: true, now: Date(timeIntervalSince1970: 1_792_483_000)).rows
        #expect(rows.count == 2)
    }
}

@Suite("R138: Home and Work closer than the near radius are still told apart")
struct CommuteSaveGuardCloseHomeWorkR138Tests {
    private func place(_ id: String, _ name: String, _ lat: Double, _ lon: Double) -> Station {
        Station(id: id, name: name, lat: lat, lon: lon)
    }
    // About 240 m apart (Nadine Street / Charlton, as the Change 158 fixtures).
    private let home = Station(id: "H", name: "Nadine Street", lat: 51.4880, lon: 0.0400)
    private let work = Station(id: "W", name: "Charlton", lat: 51.4880, lon: 0.0435)

    @Test func theFixtureIsCloserThanTheNearRadius() {
        let d = LocationFix(latitude: 51.4880, longitude: 0.0400).distance(from: LocationFix(latitude: 51.4880, longitude: 0.0435))
        #expect(d < CommuteSaveGuard.nearMetres && d > 100)
    }

    @Test func workToHomeLegsAreRefusedAsMorning() {
        // Origin: a stop by Work (new id and name, 30 m from it); destination: a stop by Home.
        let byWork = place("X1", "Charlton Rail Stop", 51.4880, 0.0439)
        let byHome = place("X2", "Nadine St Stop", 51.4880, 0.0397)
        let out = CommuteSaveGuard.check(slot: .morning, origin: byWork, destination: byHome, home: home, work: work, builtByHand: false)
        guard case .refuse(.wrongWay, _) = out else { Issue.record("expected wrongWay, got \(out)"); return }
    }

    @Test func homeToWorkLegsStillSave() {
        let byHome = place("X2", "Nadine St Stop", 51.4880, 0.0397)
        let byWork = place("X1", "Charlton Rail Stop", 51.4880, 0.0439)
        let out = CommuteSaveGuard.check(slot: .morning, origin: byHome, destination: byWork, home: home, work: work, builtByHand: false)
        guard case .save = out else { Issue.record("expected save, got \(out)"); return }
    }

    @Test func farApartPlacesKeepTheOldRadius() {
        // Work is 4 km from Home: a stop 400 m from Work is still "at Work", so a morning leg starting there is wrong way.
        let far = Station(id: "W2", name: "Canary Wharf", lat: 51.5054, lon: -0.0235)
        let nearFar = place("X3", "Canary Wharf Stop", 51.5090, -0.0235)
        let byHome = place("X2", "Nadine St Stop", 51.4880, 0.0397)
        let out = CommuteSaveGuard.check(slot: .morning, origin: nearFar, destination: byHome, home: home, work: far, builtByHand: false)
        guard case .refuse(.wrongWay, _) = out else { Issue.record("expected wrongWay, got \(out)"); return }
    }
}

@Suite("R126: a stop shows its sign or its compass point, never both")
struct StopSideLabelR126Tests {
    @Test func theSignAloneWhenThereIsOne() {
        var s = Station(id: "490N", name: "Belmarsh", modes: ["bus"])
        s.stopLetter = "B"; s.towards = "Woolwich"; s.heading = "E"
        #expect(s.sideLabel == "Stop B · towards Woolwich")
    }

    @Test func theHeadingWhenThereIsNoSign() {
        var s = Station(id: "490N", name: "Belmarsh", modes: ["bus"])
        s.stopLetter = "N"; s.heading = "W"
        #expect(s.sideLabel == "Stop N · W")
        s.towards = ""
        #expect(s.sideLabel == "Stop N · W")
    }
}

@Suite("R65: a shouted name is drawn like the others")
struct ShoutedNameR65Tests {
    @Test func dlrShortWorkingIsTitleCased() {
        #expect(StationSearchCleanup.displayName("CANNING TOWN") == "Canning Town")
        #expect(StationSearchCleanup.shownName("CANNING TOWN") == "Canning Town")
        #expect(StationSearchCleanup.displayName("KING'S CROSS") == "King's Cross")
        #expect(StationSearchCleanup.displayName("WOOLWICH ARSENAL DLR STATION") == "Woolwich Arsenal")
    }

    @Test func mixedCaseShortWordsAndDigitsAreLeftAlone() {
        #expect(StationSearchCleanup.displayName("Canning Town") == "Canning Town")
        #expect(StationSearchCleanup.displayName("DLR") == "DLR")
        #expect(StationSearchCleanup.displayName("ExCeL") == "ExCeL")
        #expect(StationSearchCleanup.displayName("HEATHROW T5") == "Heathrow T5")
        #expect(StationSearchCleanup.displayName("Stratford International DLR Station") == "Stratford International")
    }

    @Test func aBoardRowShowsItTitleCased() {
        let d = Departure(line: "DLR", mode: "dlr", platform: "1", direction: "", destination: "CANNING TOWN",
                          expectedAt: "2026-10-20T08:12:00Z", scheduledAt: "2026-10-20T08:12:00Z", secondsToArrive: 60,
                          operatorName: nil, status: nil)
        #expect(d.destinationWithDirection == "Canning Town")
    }
}

@Suite("R184: TfL's \"or\" is not a place's capital")
struct TowardsOrR184Tests {
    @Test func orIsLowercaseInTowards() {
        #expect(Placeholder.destination("Blackheath Village Or North Greenwich") == "Blackheath Village or North Greenwich")
        #expect(Placeholder.destination("Woolwich Or Queen Elizabeth Hospital") == "Woolwich or Queen Elizabeth Hospital")
    }

    @Test func otherNamesUntouched() {
        #expect(Placeholder.destination("Orpington") == "Orpington")
        #expect(Placeholder.destination("Or") == "Or")
        #expect(Placeholder.destination("null") == nil)
    }

    @Test func matchingStillFindsEachSide() {
        let key = TripPlan.containmentKey(Placeholder.destination("Blackheath Village Or North Greenwich") ?? "")
        #expect(TripPlan.placeWords(key, contain: TripPlan.containmentKey("North Greenwich")))
    }
}
