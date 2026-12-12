@testable import Presentation
@testable import Application
import Testing

// R189: the spoken ages said "1 minutes" and "1 hours". One of each is singular; the written forms are unchanged.
@Suite("R189: spoken ages have a singular")
struct AgeSingularR189Tests {
    @Test func oneMinuteAndOneHour() {
        #expect(BoardFormat.age(60).text(.spoken) == "1 minute")
        #expect(BoardFormat.age(119).text(.spoken) == "1 minute")
        #expect(BoardFormat.age(3_600).text(.spoken) == "1 hour")
        #expect(BoardFormat.age(7_199).text(.spoken) == "1 hour")
    }

    @Test func manyStayPlural() {
        #expect(BoardFormat.age(120).text(.spoken) == "2 minutes")
        #expect(BoardFormat.age(7_200).text(.spoken) == "2 hours")
    }

    @Test func writtenFormsAreUnchanged() {
        #expect(BoardFormat.age(60).text() == "1\u{00A0}min" && BoardFormat.age(60).text(.short) == "1m")
        #expect(BoardFormat.age(3_600).text() == "1\u{00A0}h" && BoardFormat.age(3_600).text(.short) == "1h")
        #expect(BoardFormat.age(180).text() == "3\u{00A0}min")
    }
}
