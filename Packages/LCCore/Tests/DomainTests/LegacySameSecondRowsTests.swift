import Foundation
import Testing
@testable import Domain

// Change 177, R51 (legacy Stations board): at West Ham, 14 Oct 20:48, TfL listed westbound Jubilee 362 to Wembley Park
// (Platform 5) and eastbound 326 to Stratford at the same second (20:50:31). A rider going west must see the
// westbound train. The legacy boards list `LeaveBy.rows`, which drops a departure whose `Departure.id` it has already
// seen (a hub lists the same train once per child stop), and SwiftUI draws rows by that id. So the id must tell two
// trains apart by vehicle and direction/platform, never by line and time alone.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let now = iso.date(from: "2026-10-14T19:48:50Z")!

private func jubilee(_ vehicle: String?, to destination: String, platform: String, direction: String,
                     at: String = "2026-10-14T19:50:31Z") -> Departure {
    Departure(line: "Jubilee", mode: "tube", platform: platform, direction: direction, destination: destination,
              expectedAt: at, scheduledAt: at, secondsToArrive: 101, operatorName: nil, status: nil, vehicleId: vehicle)
}

private func listed(_ d: [Departure]) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: d, plan: .empty, hasDestination: false, walk: nil, earliest: nil, showAll: false, now: now).rows
}

@Suite("R51: legacy board keeps same-second trains apart")
struct LegacySameSecondRowsTests {
    @Test func bothJubileeDirectionsAtTheSameSecondAreListed() {
        let rows = listed([jubilee("326", to: "Stratford", platform: "3", direction: "Eastbound"),
                           jubilee("362", to: "Wembley Park", platform: "5", direction: "Westbound")])
        #expect(rows.map(\.departure.destination) == ["Stratford", "Wembley Park"])
        #expect(Set(rows.map(\.id)).count == 2)
    }

    @Test func twoTrainsWithTheSameWordsAtTheSameSecondAreTwoRows() {
        // Two different trains whose line, platform, destination and second all read the same (TfL lists a stop's
        // trains to one terminus on one platform): only the vehicle tells them apart, and neither may vanish.
        let rows = listed([jubilee("362", to: "Wembley Park", platform: "5", direction: "Westbound"),
                           jubilee("364", to: "Wembley Park", platform: "5", direction: "Westbound")])
        #expect(rows.map(\.departure.vehicleId) == ["362", "364"])
    }

    @Test func twoDirectionsWithNoPlatformAtTheSameSecondAreTwoRows() {
        // No platform and no vehicle (an older broker): the direction keeps a loop line's two trains to one place apart.
        let rows = listed([jubilee(nil, to: "Edgware Road", platform: "", direction: "Clockwise"),
                           jubilee(nil, to: "Edgware Road", platform: "", direction: "Anti-Clockwise")])
        #expect(rows.count == 2)
    }

    @Test func theSameTrainListedTwiceByAHubIsOneRow() {
        // A hub lists one train once per child stop: same vehicle, same everything. Still one row (unchanged).
        let rows = listed([jubilee("362", to: "Wembley Park", platform: "5", direction: "Westbound"),
                           jubilee("362", to: "Wembley Park", platform: "5", direction: "Westbound")])
        #expect(rows.count == 1)
    }

    @Test func aTrainNumbered000IsNoVehicle() {
        // "000" names no train (R127): two such rows that read the same are one row, as before.
        let rows = listed([jubilee("000", to: "Wembley Park", platform: "5", direction: "Westbound"),
                           jubilee("000", to: "Wembley Park", platform: "5", direction: "Westbound")])
        #expect(rows.count == 1)
    }

    @Test func anIdWithNoVehicleOrDirectionReadsAsBefore() {
        let d = jubilee(nil, to: "Stanmore", platform: "3", direction: "", at: "2026-10-11T02:26:00Z")
        #expect(d.id == "Jubilee-3-Stanmore-2026-10-11T02:26:00Z")
    }
}
