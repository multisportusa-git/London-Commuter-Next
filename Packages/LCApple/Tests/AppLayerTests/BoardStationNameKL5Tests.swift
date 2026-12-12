@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KL5 (K55, KV's round-4 Circle shot on build 30): the Aldgate board's header said "940GZZLUALD", the station's raw id, where it
// must say "Aldgate". A raw id is never a name (robustness: nothing may show a wrong answer as if right). Wherever the name
// handed to the board is empty, is the id itself, or has the shape of a provider id, the board looks the place up in the
// app's own station list and shows its name as the board draws it; a place it does not know is named plainly, never by its id.

@MainActor
private func store(id: String, name: String) -> BoardStore {
    let p = StubProvider(boards: [:], caps: .baseline)
    return BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: nil, gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() })
}

@Suite("KL5: a board header never shows a raw station id")
@MainActor
struct BoardStationNameKL5Tests {
    @Test func theRawIdOfAnUndergroundStationIsReplacedByItsName() {
        #expect(store(id: "940GZZLUALD", name: "940GZZLUALD").model.station.value == "Aldgate")
    }

    @Test func anEmptyNameIsReplacedByTheStationsName() {
        #expect(store(id: "940GZZLUALD", name: "").model.station.value == "Aldgate")
    }

    @Test func aNameThatIsAnotherIdIsReplacedToo() {
        #expect(store(id: "940GZZLUALD", name: "940GZZLUEUS").model.station.value == "Aldgate")
    }

    @Test func aNationalRailCodeAsNameIsReplacedByTheStationsName() {
        let shown = store(id: "CTN", name: "CTN").model.station.value
        #expect(shown != "CTN" && shown.localizedCaseInsensitiveContains("Charlton"), "got '\(shown)'")
    }

    @Test func anIdTheAppDoesNotKnowIsNeverShownAsAName() {
        let shown = store(id: "490000999Z", name: "490000999Z").model.station.value
        #expect(shown != "490000999Z" && !shown.trimmingCharacters(in: .whitespaces).isEmpty, "got '\(shown)'")
    }

    @Test func aRealNameIsShownAsGiven() {
        #expect(store(id: "940GZZLUALD", name: "Aldgate").model.station.value == "Aldgate")
        #expect(store(id: "490000149L", name: "Nadine Street").model.station.value == "Nadine Street")
        #expect(store(id: "HUBKGX", name: "King's Cross St. Pancras").model.station.value == "King's Cross St. Pancras")
    }

    @Test func changingStationAppliesTheSameRule() {
        let s = store(id: "940GZZLUEUS", name: "Euston")
        s.applyStation(id: "940GZZLUALD", name: "940GZZLUALD", modes: nil)
        #expect(s.model.station.value == "Aldgate")
    }
}
