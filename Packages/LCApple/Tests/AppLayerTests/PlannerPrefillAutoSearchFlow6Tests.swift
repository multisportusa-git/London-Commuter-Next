@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// FLOW-6 (2026-10-27): Landing → Planner tab left the rider at a bare form: the places the landing page left were looked
// up but never searched for. And its race (2026-10-30): a destination left without a start needs the phone's position
// first. These read the view's text until the rules moved to `PlannerStore`; now they run them.

@MainActor
@Suite("FLOW-6: landing prefill auto-runs search when both ends are known")
struct PlannerPrefillAutoSearchFlow6Tests {
    let fix = LocationFix(latitude: 51.5, longitude: -0.1)
    let bank = Station(id: "940GZZLUBNK", name: "Bank"), bankside = Station(id: "490G00000", name: "Bankside Pier")
    let holborn = Station(id: "940GZZLUHBN", name: "Holborn")
    func broker() -> ScriptedBroker { ScriptedBroker(search: { [bank, bankside, holborn] in $0 == "Bank" ? [bankside, bank] : ($0 == "Holborn" ? [holborn] : []) }) }

    @Test("F1, F3: a destination alone starts from the phone's position, and is searched for")
    func destinationOnly() async {
        let defaults = RecordingKeyValueStore(["planner.prefillDestination": "Holborn"])
        let s = PlannerStore(broker: broker(), defaults: defaults)
        #expect(await s.open(at: fix))
        #expect(s.trip?.origin.name == "Current location" && s.trip?.origin.lat == 51.5 && s.trip?.destination == holborn)
        #expect(s.trip?.isDetour == true && s.trip?.reason == "One-off trip")
        #expect(defaults.writes == ["-planner.prefillDestination"], "taken once")
        #expect(await s.open(at: fix) == false)
    }

    @Test("F2: with nothing left by the landing page it never searches by itself")
    func noPrefill() async {
        let s = PlannerStore(broker: broker(), defaults: MemoryKeyValueStore())
        s.chooseDestination(holborn)
        #expect(await s.open(at: fix) == false)
        #expect(s.trip != nil, "both ends are known all the same")
    }

    @Test("F4: no position and no start: the form stays, with the destination filled")
    func noOrigin() async {
        let s = PlannerStore(broker: broker(), defaults: MemoryKeyValueStore(["planner.prefillDestination": "Holborn"]))
        #expect(await s.open(at: nil) == false)
        #expect(s.destination == holborn && s.origin == nil && s.trip == nil)
    }

    @Test("a start left by name replaces the position, by its exact name, and the position no longer moves it")
    func namedStart() async {
        let s = PlannerStore(broker: broker(), defaults: MemoryKeyValueStore(["planner.prefillDestination": "Holborn", "planner.prefillStart": "Bank"]))
        #expect(await s.open(at: fix))
        #expect(s.origin == bank)
        s.follow(fix)
        #expect(s.origin == bank)
    }

    @Test("a place that can't be looked up is said and kept for next time; a chosen destination is never overwritten")
    func lookupFails() async {
        let defaults = RecordingKeyValueStore(["planner.prefillDestination": "Holborn"])
        let offline = PlannerStore(broker: ScriptedBroker(), defaults: defaults)
        #expect(await offline.open(at: fix) == false)
        #expect(offline.notice == "Couldn't look up Holborn. Search for it in To." && defaults.writes.isEmpty)
        let s = PlannerStore(broker: broker(), defaults: defaults)
        s.chooseDestination(bank)
        _ = await s.open(at: fix)
        #expect(s.destination == bank)
    }
}
