@testable import Presentation
@testable import Application
import Testing

// F1: the trip card said "1 stops" (and "1 stops to go" aloud). One stop is singular in every variant; plural unchanged.
@Suite("F1: stop counts have a singular")
struct StopSingularF1Tests {
    private func left(_ n: String, _ v: CopyVariant) -> String { Phrase(.tripStopsLeft, text: ["count": n]).text(v) }
    private func ride(_ n: String, _ v: CopyVariant) -> String {
        Phrase(.tripRideTo, text: ["count": n, "stop": "Greenwich"]).text(v)
    }

    @Test func stopsLeftOne() {
        #expect(left("1", .full) == "1 stop")
        #expect(left("1", .spoken) == "1 stop to go")
        #expect(left("1", .short) == "1")
    }

    @Test func rideToOne() {
        #expect(ride("1", .full) == "Ride to Greenwich · 1 stop")
        #expect(ride("1", .short) == "1 stop to Greenwich")
        #expect(ride("1", .spoken) == "Stay on to Greenwich, 1 stop")
    }

    @Test func manyAndZeroStayPlural() {
        #expect(left("2", .full) == "2 stops")
        #expect(left("0", .spoken) == "0 stops to go")
        #expect(left("11", .full) == "11 stops")
        #expect(ride("4", .full) == "Ride to Greenwich · 4 stops")
        #expect(ride("4", .spoken) == "Stay on to Greenwich, 4 stops")
    }
}
