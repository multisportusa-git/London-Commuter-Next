import Testing
@testable import Domain

// Q5 review 1: choosing To Work or To Home flips the trip only when the trip now is the other direction; with no trip
// there is nothing to flip.

@Suite("Q5 commute choice")
struct CommuteChoiceTests {
    @Test func noCurrentTripNeverFlips() { #expect(!CommuteChoice.flipNeeded(current: nil, want: .toWork)) }
    @Test func sameDirectionDoesNotFlip() { #expect(!CommuteChoice.flipNeeded(current: .toHome, want: .toHome)) }
    @Test func otherDirectionFlips() { #expect(CommuteChoice.flipNeeded(current: .toWork, want: .toHome)) }
}
