@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 166: a trip started from a Commute board row ("Track", "I'm on this") carries the tab's journey context, so
// the trip screen, the pill and a resumed trip name the same trip as the header, card and hero.

@MainActor
@Suite("Change 166: the trip carries the journey context")
struct JourneyContextBridgeTests {
    private let station = Station(id: "490005135Q", name: "Charlton Park Road", lat: 51.4826, lon: 0.0398)
    private let destination = Station(id: "490014820W", name: "Wyndcliff Road", lat: 51.4812, lon: 0.0362)

    private func context() -> JourneyContext {
        let pin = ThisTripOverride.Pin(tripKey: ThisTripOverride.key(station, destination), origin: station,
                                       destination: destination, setAt: Date(), oneOff: true)
        return JourneyContext.make(base: nil, pin: pin, saved: nil, now: Date())!.following(planned: true)
    }

    private func departure() -> Departure {
        Departure(line: "380", mode: "bus", platform: "", direction: "", destination: "Belmarsh",
                  expectedAt: "2026-10-15T08:39:00Z", scheduledAt: "2026-10-15T08:39:00Z", secondsToArrive: 240,
                  operatorName: nil, status: nil, vehicleId: "LX11AAA", serviceId: nil)
    }

    private func root(_ session: ScriptedTripSession) -> TripRoot {
        TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
    }

    @Test("Track from the Commute board: the trip is the tab's trip")
    func trackCarriesContext() {
        let session = ScriptedTripSession()
        let r = root(session)
        let c = context()
        #expect(r.bridge.track(station: station, departure: departure(), lineID: "380", context: c) == .started)
        let plan = session.started.first?.plan
        #expect(plan?.context == c)
        #expect(plan?.origin == .legacyTrack, "the starter's own origin is kept")
        #expect(plan.map { c.disagreements(trip: $0) } == [])
    }

    @Test("I'm on this from the Commute board: the trip is the tab's trip")
    func imOnThisCarriesContext() {
        let session = ScriptedTripSession()
        let r = root(session)
        let c = context()
        #expect(r.bridge.imOnThis(station: station, departure: departure(), lineID: "380", context: c) == .started)
        #expect(session.started.first?.plan.context == c)
    }

    @Test("a plain station board's row carries no context (it isn't a Commute trip)")
    func plainBoardHasNone() {
        let session = ScriptedTripSession()
        let r = root(session)
        #expect(r.bridge.track(station: station, departure: departure()) == .started)
        #expect(session.started.first?.plan.context == nil)
    }
}
