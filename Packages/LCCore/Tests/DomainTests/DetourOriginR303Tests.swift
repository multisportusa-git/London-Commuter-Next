import Foundation
import Testing
@testable import Domain

// R303: Commute's one-off ("Going somewhere else today?") planned from the commute origin (Charlton) even when the rider
// stood at Aldgate. The origin is the board station nearest a usable fix, else the commute's own.
@Suite("R303: a one-off trip starts where the rider is")
struct DetourOriginR303Tests {
    private func station(_ id: String, _ name: String, _ lat: Double, _ lon: Double, modes: [String]? = ["tube"], distanceM: Int? = nil) -> Station {
        Station(id: id, name: name, modes: modes, lat: lat, lon: lon, distanceM: distanceM)
    }
    // Aldgate, Aldgate East, Tower Hill; the rider is by Aldgate.
    private let aldgate = Station(id: "940GZZLUADE", name: "Aldgate", modes: ["tube"], lat: 51.5143, lon: -0.0755)
    private let aldgateEast = Station(id: "940GZZLUADG", name: "Aldgate East", modes: ["tube"], lat: 51.5154, lon: -0.0726)
    private let towerHill = Station(id: "940GZZLUTWH", name: "Tower Hill", modes: ["tube"], lat: 51.5098, lon: -0.0766)
    private let fix = LocationFix(latitude: 51.5141, longitude: -0.0757)

    @Test func theNearestBoardStationWins() {
        #expect(DetourOrigin.nearest(to: fix, among: [towerHill, aldgateEast, aldgate])?.id == aldgate.id)
    }

    @Test func busStopsAndPiersAreNotAnOrigin() {
        let stop = Station(id: "490000001A", name: "Aldgate Stop A", modes: ["bus"], lat: 51.5142, lon: -0.0756)
        let pier = Station(id: "930GTWR", name: "Tower Pier", modes: nil, lat: 51.5142, lon: -0.0756)
        #expect(DetourOrigin.nearest(to: fix, among: [stop, pier, towerHill])?.id == towerHill.id)
    }

    @Test func nothingNearEnoughIsNil() {
        let far = Station(id: "CTN", name: "Charlton", modes: ["national-rail"], lat: 51.4866, lon: 0.0314)
        #expect(DetourOrigin.nearest(to: fix, among: [far]) == nil, "Charlton is not where an Aldgate rider stands")
        #expect(DetourOrigin.nearest(to: fix, among: []) == nil)
    }

    @Test func aStationWithoutACoordinateIsSkippedAndAGarbageFixIsNil() {
        let blind = Station(id: "X", name: "No coordinates", modes: ["tube"])
        #expect(DetourOrigin.nearest(to: fix, among: [blind, towerHill])?.id == towerHill.id)
        let bad = LocationFix(latitude: .nan, longitude: .nan)
        #expect(DetourOrigin.nearest(to: bad, among: [aldgate]) == nil)
    }
}
