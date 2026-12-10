@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import Testing

// Change 351 (J7 fix): isRawCode masking must NOT affect the header origin/destination/towards,
// the vehicle front display, passed stops, or the alighting stop — only upcoming non-alighting
// progress rows and the nextStop slot. (Reviewer finding: place() was too broad.)

@Suite("J7 fix: raw-code masking scope — header, vehicle, passed, alighting must not say 'Next stop'")
struct TripRawCodeScopeJ7Tests {

    @Test func headerOriginWithRawCodeIsNotMasked() {
        var m = TripFixtures.make(.onBoard)
        m.leg.board.name = "ABCDE"
        let s = TripScreenModel.make(m)
        #expect(s.header?.from.value != "Next stop")
    }

    @Test func vehicleFrontDisplayWithRawCodeIsNotMasked() {
        var m = TripFixtures.make(.onBoard)
        m.vehicle?.frontDisplay = "ABCDE"
        let s = TripScreenModel.make(m)
        #expect(s.vehicle?.frontDisplay?.value != "Next stop")
    }

    @Test func passedStopWithRawCodeIsNotNextStop() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        // stop[1] is .passed in the onBoard fixture (busProgress passed:2); not boarding or alighting.
        // id == name: an unresolved code that happens to be in a passed row must not be masked.
        stops[1] = TripProgressStop(id: "CRFDSPR", name: "CRFDSPR", status: .passed,
                                    isBoarding: false, isAlighting: false)
        m.progress = TripProgress(stops: stops)
        let s = TripScreenModel.make(m)
        #expect(s.progress[1].name.value != "Next stop")
    }

    @Test func alightingStopWithRawCodeIsNotNextStop() {
        var m = TripFixtures.make(.onBoard)
        var stops = m.progress!.stops
        let last = stops.count - 1
        // id == name: an unresolved CRS code at the alighting stop must not be masked.
        stops[last] = TripProgressStop(id: "CTN", name: "CTN", status: stops[last].status,
                                       isBoarding: false, isAlighting: true)
        m.progress = TripProgress(stops: stops)
        let s = TripScreenModel.make(m)
        #expect(s.progress[last].name.value != "Next stop")
    }
}
