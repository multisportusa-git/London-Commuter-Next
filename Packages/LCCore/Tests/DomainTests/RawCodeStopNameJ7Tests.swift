import Domain
import Testing

// Change 351 (J7): TIPLOCs and CRS codes that reach the progress strip as raw unresolved names
// (e.g. "CRFDSPR") must be detected and replaced with "Next stop".
// fix560b: detection requires the stop id; name == id means the broker sent the code as the name.

@Suite("J7: raw TIPLOC/CRS codes detected as unresolved stop names")
struct RawCodeStopNameJ7Tests {
    @Test func tiplocIsDetectedAsRawCode() {
        // Unresolved: broker sent the TIPLOC/CRS as both id and name.
        #expect(StationSearchCleanup.isRawCode(name: "CRFDSPR", id: "CRFDSPR"))
        #expect(StationSearchCleanup.isRawCode(name: "CTN", id: "CTN"))
        // Resolved mixed-case names are never raw codes.
        #expect(!StationSearchCleanup.isRawCode(name: "Charlton", id: "CTN"))
        #expect(!StationSearchCleanup.isRawCode(name: "New Cross", id: "NWCRS"))
        // Shape guards: too short or too long.
        #expect(!StationSearchCleanup.isRawCode(name: "AB", id: "AB"))
        #expect(!StationSearchCleanup.isRawCode(name: "NINECHARSS", id: "NINECHARSS"))
        // Real shouted SE-London names: TfL sends all-caps but the id differs from the name — not raw codes.
        // (Safety-floor: never hide a name the broker resolved, even if it looks like a code.)
        #expect(!StationSearchCleanup.isRawCode(name: "CHARLTON", id: "CTN"))
        #expect(!StationSearchCleanup.isRawCode(name: "WOOLWICH", id: "WWA"))
        #expect(!StationSearchCleanup.isRawCode(name: "ERITH", id: "ETH"))
        #expect(!StationSearchCleanup.isRawCode(name: "LEWISHAM", id: "LEW"))
    }
}
