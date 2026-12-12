@testable import Application
import Foundation
import Testing

// KL2's review of #416 (LOW): the board ages keep "9 s ago" whole, but the map's GPS lines ("From your GPS, 40 s ago") and
// the commute plan's age ("Route planned 20 min ago") still had an ASCII space before "ago", a place a line can break.
// Every written (full and short) wording that ends an age with "ago" binds it to the age with a no-break space; the
// spoken wording is read aloud, not wrapped.

@Suite("KL4: 'ago' stays with its age in every written wording")
struct AgoNeverBreaksKL4Tests {
    @Test func noWrittenWordingBreaksBeforeAgo() {
        var offenders: [String] = []
        for key in CopyKey.allCases {
            for variant in [CopyVariant.full, .short] {
                let text = key.text(variant)
                if text.contains(" ago") { offenders.append("\(key.rawValue) \(variant): \(text.debugDescription)") }
            }
        }
        #expect(offenders.isEmpty, "a line can break before 'ago' in: \(offenders)")
    }

    @Test func theCommutePlanAgeKeepsItsAgoWithItsNumber() {
        let plan = CopyKey.commutePlanAge.text(.full, ["age": "20\u{00A0}min"])
        #expect(plan == "Route planned 20\u{00A0}min\u{00A0}ago", "got \(plan.debugDescription)")
    }
}
