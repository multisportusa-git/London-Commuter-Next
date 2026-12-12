@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import Testing

// Change 351 (J7): a progress-stop row whose raw name is a TIPLOC or CRS code must show
// "Next stop" rather than the raw code or its title-cased form.
// fix560b: detection requires name == id; the nextStop slot must also mask/not-mask correctly.

@Suite("J7: TIPLOC stop name replaced with 'Next stop' in screen model")
struct TripTiplocNameJ7Tests {
    @Test func tiplocStopNameBecomesNextStop() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        // stop[3] is .upcoming in the onBoard fixture (busProgress passed:2); not boarding or alighting.
        // id == name: broker sent the TIPLOC as the unresolved stop name — must show "Next stop".
        stops[3] = TripProgressStop(id: "CRFDSPR", name: "CRFDSPR", status: stops[3].status,
                                    isBoarding: stops[3].isBoarding, isAlighting: stops[3].isAlighting)
        m.progress = TripProgress(stops: stops)
        let screen = TripScreenModel.make(m)
        #expect(screen.progress[3].name.value == "Next stop")
    }

    // Finding 2 (fix560b): the nextStop slot must also mask a raw code and must NOT mask a real name.
    @Test func rawCodeInNextStopSlotIsReplaced() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        // stop[2] has status .next in the onBoard fixture — this is the nextStop slot source.
        stops[2] = TripProgressStop(id: "CRFDSPR", name: "CRFDSPR", status: .next, isBoarding: false, isAlighting: false)
        m.progress = TripProgress(stops: stops)
        let screen = TripScreenModel.make(m)
        #expect(screen.nextStop?.name.value == "Next stop")
    }

    @Test func shoutedRealNameInNextStopSlotIsNotReplaced() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        // TfL sends "CHARLTON" all-caps but the id is the CRS code "CTN" — the broker resolved it.
        // name != id → not a raw code → must not be hidden (safety-floor).
        stops[2] = TripProgressStop(id: "CTN", name: "CHARLTON", status: .next, isBoarding: false, isAlighting: false)
        m.progress = TripProgress(stops: stops)
        let screen = TripScreenModel.make(m)
        #expect(screen.nextStop?.name.value != "Next stop")
    }

    // Finding 3 (fix560b): the nextStop label must say "Next stop" not "Next: Next stop" for a raw code.
    @Test func rawCodeNextStopLabelIsPlainNextStop() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        stops[2] = TripProgressStop(id: "CRFDSPR", name: "CRFDSPR", status: .next, isBoarding: false, isAlighting: false)
        m.progress = TripProgress(stops: stops)
        let screen = TripScreenModel.make(m)
        #expect(screen.nextStop?.label.text() == "Next stop")
    }
}
