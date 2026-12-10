import Testing
@testable import Domain

// R208 review: an arrivals answer missing a mode (`ProviderError.partial`) is the broker not getting that part from
// TfL. The trip footer must say "Couldn't reach TfL", never "Can't follow this train live" (R53: refused).
@Suite("A partial answer is TfL not reached (R208)")
struct PartialIsUnreachableR208Tests {
    @Test func partialIsUnreachable() {
        #expect(TripFreshness.unreachableReasons.contains("partial"))
    }
}
