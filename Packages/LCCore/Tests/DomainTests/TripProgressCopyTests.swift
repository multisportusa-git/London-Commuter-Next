import Application
import Domain
import Testing

// PR-A3 (for PR-B): the progress list's stop words, the board/alight markers and "Leg n of m" exist in all three
// variants and render completely.
@Suite("Trip copy: progress words")
struct TripProgressCopyTests {
    static let keys: [CopyKey] = [.tripStopPassed, .tripStopCurrent, .tripStopNext, .tripStopUpcoming, .tripStopSkipped,
                                  .tripMarkerBoard, .tripMarkerAlight, .tripLegOf, .tripInProgressOpen, .tripDidYouBoard]
    static let values = ["stop": "Charlton", "n": "2", "m": "4", "time": "08:13"]

    @Test func everyKeyRendersInEveryVariant() {
        for key in Self.keys {
            for v in CopyVariant.allCases {
                let text = key.text(v, Self.values)
                #expect(!text.isEmpty && !text.contains("{"), "\(key.rawValue) \(v.rawValue): \(text)")
            }
        }
    }

    @Test func theDesignsWords() {
        #expect(CopyKey.tripStopPassed.text(.full, Self.values) == "Charlton, passed")
        #expect(CopyKey.tripMarkerBoard.text() == "You board here" && CopyKey.tripMarkerAlight.text() == "You get off here")
        #expect(CopyKey.tripLegOf.text(.full, Self.values) == "Leg 2 of 4")
        #expect(CopyKey.tripStopCurrent.text(.spoken, Self.values) == "Charlton, at this stop now")
        #expect(CopyKey.tripInProgressOpen.text() == "Trip in progress · Open")
        #expect(CopyKey.tripInProgressOpen.text(.spoken) == "A trip is in progress. Double-tap to open it.")
    }

    @Test func everyStopStatusHasItsWord() {
        for s in StopStatus.allCases where s != .unknown {
            #expect(s.copyKey.map { Self.keys.contains($0) } == true, "\(s.rawValue)")
        }
        #expect(StopStatus.unknown.copyKey == nil)
    }

    // Change 351 (J6): "left" past-tense label for the on-board departure slot.
    @Test func lineLeftKeyRendersAsLeft() {
        #expect(CopyKey.lineLeft.text() == "left")
    }
}
