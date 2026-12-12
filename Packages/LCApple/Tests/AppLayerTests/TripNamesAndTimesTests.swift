@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R48 (Change 125, seen on JB's phone 14 Oct evening): the trip screen drew TfL's raw names ("West Ham
// Underground Station", "Woolwich Arsenal DLR Station") where the board says "West Ham"; and the time on the vehicle
// slot disagreed with the boarding row by a minute (18:57 vs 18:58; 18:25 vs 18:26): the vehicle slot showed the
// departure the trip started with (the board row's minute), the row the run's own live time.

@Suite("R48: trip names as the board draws them; one departure time")
@MainActor
struct TripNamesAndTimesTests {
    @Test func linesSayTheCleanNameEverywhere() {
        let towards = TripLine(.rideTowards, TripLineArgs(line: "DLR", towards: "Woolwich Arsenal DLR Station"))
        #expect(towards.text() == "On the DLR towards Woolwich Arsenal")
        #expect(towards.text(.spoken) == "On the DLR towards Woolwich Arsenal")
        #expect(towards.runs().map(\.text).joined() == "On the DLR towards Woolwich Arsenal")
        let pill = TripLine(.pillOnBoardTowards, TripLineArgs(line: "Jubilee", towards: "West Ham Underground Station"))
        #expect(pill.text() == "On board · Jubilee towards West Ham")
        #expect(TripLine(.rideTo, TripLineArgs(count: 3, stop: "London Bridge Rail Station")).text() == "Ride to London Bridge · 3 stops")
        // A name that isn't a station's stays as it is (a bus stop; "Charlton Stn / Charlton Church Lane").
        #expect(TripLine(.getOffNext, TripLineArgs(stop: "Charlton Stn  / Charlton Church Lane")).text().contains("Charlton Stn  / Charlton Church Lane"))
        // Blank or only a suffix never becomes an empty name.
        #expect(TripLine(.getOffNext, TripLineArgs(stop: " Station")).text().contains("Station"))
    }

    @Test func theScreenDrawsAndSpeaksTheCleanNames() throws {
        var m = TripFixtures.make(.alightUnknown)
        m.leg.board.name = "West Ham Underground Station"
        m.leg.towards = "Woolwich Arsenal DLR Station"
        m.instruction = TripLine(.rideTowards, TripLineArgs(line: "DLR", towards: m.leg.towards))
        m.vehicle?.frontDisplay = "Woolwich Arsenal DLR Station"
        let renamed = (m.progress?.stops ?? []).enumerated().map { i, s in
            var x = s
            x.name = "Halt \(i) DLR Station"
            return x
        }
        m.progress?.stops = renamed
        let s = TripScreenModel.make(m)
        #expect(s.header?.from.value == "West Ham")
        #expect(s.header?.towards?.value == "Woolwich Arsenal")
        #expect(s.vehicle?.frontDisplay?.value == "Woolwich Arsenal")
        #expect(s.progress.allSatisfy { !$0.name.value.hasSuffix("Station") }, "\(s.progress.map(\.name.value))")
        #expect(s.nextStop.map { !$0.name.value.hasSuffix("Station") && !($0.label.text().hasSuffix("Station")) } ?? true)
        let spoken = [SlotID.tripHeader, .tripNow, .tripVehicle, .tripProgress, .tripNextStop].map { s.spoken($0, now: m.generatedAt) }
        #expect(!spoken.contains { $0.contains("DLR Station") || $0.contains("Underground Station") }, "\(spoken)")
        #expect(TripChassisParts.header(try #require(s.header)).to == "Woolwich Arsenal")
    }

    /// The phone case: Jubilee 336 started at 18:54 with the board row's 18:57 (17:57:08Z); TfL then said the train
    /// would be at North Greenwich at 17:58:08Z. The vehicle slot and the boarding row show one time.
    @Test func theVehicleSlotAndTheBoardingRowShowOneTime() async throws {
        let f = try #require(P6xFixture.shared)
        let seq = f.sequence
        let rig = Rig(now: f.at(72))
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(f.calls(at: clock.now), asOf: clock.now) }
        let station = Station(id: "940GZZLUNGW", name: "North Greenwich Underground Station")
        let row = T.row(line: "Jubilee", mode: .tube, at: f.at(f.due), platform: "3", direction: "Eastbound",
                        destination: f.destination, vehicle: f.train)
        rig.session.start(TripStartRequest(plan: TripBridge.plan(station: station, departure: row, lineID: "jubilee",
                                                                 origin: .legacyImOnThis, now: f.at(72), id: "p6"), alreadyOnBoard: true))
        var t = f.at(72)
        var compared = 0
        while t < f.at(f.arrivedWestHam) {
            await rig.at(t)
            let s = TripScreenModel.make(rig.session.current)
            if let board = s.progress.first(where: { $0.id == station.id })?.time?.value, let dep = s.vehicle?.departs?.value {
                #expect(BoardFormat.clock(dep) == BoardFormat.clock(board), "at \(BoardFormat.clock(t)): vehicle \(BoardFormat.clock(dep)), row \(BoardFormat.clock(board))")
                compared += 1
            }
            t = t.addingTimeInterval(20)
        }
        #expect(compared > 20)
        // Once the train has left, the departure is still a live time, not "Timetable".
        #expect(TripScreenModel.make(rig.session.current).vehicle?.departsHonesty == nil)
    }
}
