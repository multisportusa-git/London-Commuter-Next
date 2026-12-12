@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import Testing

// Change 351 (J6): while the rider is on board, the "YOU BOARD HERE" marker must be hidden.
// The TripProgressStop.isBoarding flag is suppressed when the phase is past beforeBoarding.

@Suite("J6: boarding marker hidden once on board")
struct TripBoardedMarkerJ6Tests {
    @Test func boardingMarkerIsHiddenWhenOnBoard() {
        let m = TripFixtures.make(.onBoard)
        // The fixture's first progress stop has isBoarding: true in the raw data (it is the boarding stop).
        // On board, TripScreenModel.make() must not carry the isBoarding flag through to the row model.
        #expect(TripScreenModel.make(m).progress.first?.markers.isEmpty == true)
    }
}
