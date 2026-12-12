import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// R392 (Change 231, JB 17 Oct, 486 bus Nadine Street to Charlton): the legacy route view's pill said "Your train · 1 min
// from Nadine Street" for a bus. The headline names the active leg's own vehicle; an unknown mode says "service", never
// "train".

@Suite("Headline names the vehicle (R392)")
struct HeadlineVehicleWordR392Tests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func leg(_ index: Int, mode: String?, start: TimeInterval) -> TrainProgress.Leg {
        let calls = [
            TrainProgress.Call(name: "Nadine Street", time: t0.addingTimeInterval(start), exact: true, chainage: 0),
            TrainProgress.Call(name: "Anchor and Hope Lane", time: t0.addingTimeInterval(start + 300), exact: true, chainage: 1000),
        ]
        return mode.map { TrainProgress.Leg(legIndex: index, calls: calls, vehicle: VehicleWord.word(forMode: $0)) }
            ?? TrainProgress.Leg(legIndex: index, calls: calls)
    }

    @Test("a bus leg before departure says bus, not train")
    func busBeforeDeparture() {
        let p = TrainProgress(legs: [leg(0, mode: "bus", start: 600)], now: t0, liveLocation: nil)
        #expect(p.headline == "Your bus · 10 min from Nadine Street")
    }

    @Test("every wire mode has its own word")
    func words() {
        let expected: [String?: String] = [
            "bus": "bus", "replacement-bus": "bus", "tram": "tram", "river-bus": "boat", "cable-car": "cabin",
            "tube": "train", "dlr": "train", "overground": "train", "elizabeth-line": "train", "national-rail": "train",
            "walking": "service", "nonsense": "service", nil: "service",
        ]
        for (mode, word) in expected { #expect(VehicleWord.word(forMode: mode) == word, "\(mode ?? "nil")") }
    }

    @Test("a leg built without a mode keeps the old 'train' wording")
    func defaultIsTrain() {
        let p = TrainProgress(legs: [leg(0, mode: nil, start: 600)], now: t0, liveLocation: nil)
        #expect(p.headline == "Your train · 10 min from Nadine Street")
    }

    @Test("on a bus leg the moving and standing headlines say bus; the changing line is mode-neutral for mixed legs")
    func movingAndChanging() {
        let bus = leg(0, mode: "bus", start: 0)
        let mid = TrainProgress(legs: [bus], now: t0.addingTimeInterval(150), liveLocation: nil)
        #expect(mid.headline.hasPrefix("Your bus · ") && !mid.headline.contains("train"))
        let tube = leg(1, mode: "tube", start: 600)
        let gap = TrainProgress(legs: [bus, tube], now: t0.addingTimeInterval(500), liveLocation: nil)
        #expect(gap.headline == "Changing vehicles")
        let two = TrainProgress(legs: [bus, leg(1, mode: "bus", start: 600)], now: t0.addingTimeInterval(500), liveLocation: nil)
        #expect(two.headline == "Changing buses")
    }

    @Test("a tram leg says tram and a train leg still says train")
    func tramAndTrain() {
        #expect(TrainProgress(legs: [leg(0, mode: "tram", start: 600)], now: t0, liveLocation: nil).headline.hasPrefix("Your tram · "))
        #expect(TrainProgress(legs: [leg(0, mode: "national-rail", start: 600)], now: t0, liveLocation: nil).headline.hasPrefix("Your train · "))
    }

    @Test("sentence helpers: capital, and a bus waits at a stop, a train at a platform, a boat at a pier")
    func helpers() {
        #expect(VehicleWord.capitalised("bus") == "Bus" && VehicleWord.capitalised("") == "")
        #expect(VehicleWord.boardingPlace("train") == "platform" && VehicleWord.boardingPlace("bus") == "stop")
        #expect(VehicleWord.boardingPlace("tram") == "stop" && VehicleWord.boardingPlace("boat") == "pier")
        #expect(VehicleWord.plural("bus") == "buses" && VehicleWord.plural("train") == "trains")
    }

    /// The legacy screens are in the app target, which `swift test` does not compile: the wiring is checked in the source
    /// (the app build compiles it).
    @Test("the legacy trip screen never hard-codes 'train' for a vehicle")
    func legacyTripScreenWording() throws {
        // The screen draws; its tracker legs are built by JourneyTrackingStore (moved there 11 Dec, b598101).
        let journey = try String(contentsOf: try SourceTree.url("JourneyView.swift"), encoding: .utf8)
        let tracking = try String(contentsOf: try SourceTree.url("JourneyTrackingStore.swift"), encoding: .utf8)
        for hard in ["\"Train is here\"", "\"Train is at the platform\"", "train on its way", "this train's departure", "the train is here\""] {
            #expect(!journey.contains(hard), "JourneyView still says \(hard)")
            #expect(!tracking.contains(hard), "JourneyTrackingStore says \(hard)")
        }
        #expect(tracking.contains("vehicle: VehicleWord.word(forMode: leg.mode)"), "each tracker leg carries its vehicle")
        #expect(journey.contains("vehicleNoun: timed.vehicle"), "the map's vehicle marker says which vehicle")
    }
}
