@testable import Domain
@testable import TestSupport
import Testing

// Replay harness flake (lane R): the replay tests compare two separately computed MotionTargets. CLLocation.distance
// differs by ~1 mm between calls under parallel load, so the comparison must forgive that and nothing larger.

@Suite("Replay harness: evidence comparison tolerates float noise only")
struct EvidenceComparisonTests {
    let base = MotionTarget(chainage: 1234.5, speed: 8.2, upper: 1500, responseTime: 7)

    @Test func targetsDifferingByFloatNoiseAreTheSameEvidence() {
        let noisy = MotionTarget(chainage: 1234.5 + 1e-6, speed: 8.2 + 1e-6, upper: 1500 - 1e-6, responseTime: 7)
        #expect(base != noisy)
        #expect(sameEvidence(base, noisy))
        #expect(sameEvidence(noisy, base))
    }

    @Test func threeMillimetresIsStillNoise() {
        #expect(sameEvidence(base, MotionTarget(chainage: 1234.503, speed: 8.2, upper: 1500.003, responseTime: 7)))
    }

    @Test func aRealDifferenceInChainageIsAMismatch() {
        #expect(!sameEvidence(base, MotionTarget(chainage: 1236.5, speed: 8.2, upper: 1500, responseTime: 7)))
        #expect(!sameEvidence(base, MotionTarget(chainage: 1234.5 + 0.5, speed: 8.2, upper: 1500, responseTime: 7)))
    }

    @Test func aRealDifferenceInTheBoundIsAMismatch() {
        // A different next stop: hundreds of metres.
        #expect(!sameEvidence(base, MotionTarget(chainage: 1234.5, speed: 8.2, upper: 1700, responseTime: 7)))
    }

    @Test func aRealDifferenceInSpeedOrResponseIsAMismatch() {
        #expect(!sameEvidence(base, MotionTarget(chainage: 1234.5, speed: 8.4, upper: 1500, responseTime: 7)))
        #expect(!sameEvidence(base, MotionTarget(chainage: 1234.5, speed: 8.2, upper: 1500, responseTime: 3)))
    }

    @Test func aMissingTargetIsAMismatchAgainstAPresentOne() {
        #expect(!sameEvidence(base, nil))
        #expect(!sameEvidence(nil, base))
        #expect(sameEvidence(nil, nil))
    }

    @Test func theMessageNamesTheFieldAndBothValues() throws {
        let chain = try #require(evidenceDifference(base, MotionTarget(chainage: 1236.5, speed: 8.2, upper: 1500, responseTime: 7)))
        #expect(chain.contains("chainage") && chain.contains("1234.5") && chain.contains("1236.5"), "\(chain)")
        let bound = try #require(evidenceDifference(base, MotionTarget(chainage: 1234.5, speed: 8.2, upper: 1700, responseTime: 7)))
        #expect(bound.contains("upper") && bound.contains("1500") && bound.contains("1700"), "\(bound)")
        let speed = try #require(evidenceDifference(base, MotionTarget(chainage: 1234.5, speed: 8.4, upper: 1500, responseTime: 7)))
        #expect(speed.contains("speed") && speed.contains("8.2") && speed.contains("8.4"), "\(speed)")
        let response = try #require(evidenceDifference(base, MotionTarget(chainage: 1234.5, speed: 8.2, upper: 1500, responseTime: 3)))
        #expect(response.contains("responseTime"), "\(response)")
        #expect(try #require(evidenceDifference(base, nil)).contains("nil"))
        #expect(evidenceDifference(base, base) == nil)
    }
}
