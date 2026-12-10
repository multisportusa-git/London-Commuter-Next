import Foundation
import Testing
@testable import Domain

/// Change 101: London's rail track, shipped with the app, draws every stretch between two known stations.
@Suite("Rail network (Change 101)")
struct RailNetworkTests {
    /// Three stations in a row, A-B-C, with curving track between each pair, plus an unconnected D.
    private static func encode(_ path: [(Double, Double)]) -> String {
        var out = "", plat = 0, plon = 0
        for (lat, lon) in path {
            let ilat = Int((lat * 1e5).rounded()), ilon = Int((lon * 1e5).rounded())
            for v0 in [ilat - plat, ilon - plon] {
                var v = v0 < 0 ? ~(v0 << 1) : v0 << 1
                while v >= 0x20 { out.append(Character(UnicodeScalar(UInt8((0x20 | (v & 0x1F)) + 63)))); v >>= 5 }
                out.append(Character(UnicodeScalar(UInt8(v + 63))))
            }
            plat = ilat; plon = ilon
        }
        return out
    }
    private static let ab: [(Double, Double)] = (0...20).map { i -> (Double, Double) in
        let x = Double(i)
        let lat: Double = 51.50 + 0.0005 * x
        let lon: Double = 0.0010 * x + 0.0003 * sin(x / 3)
        return (lat, lon)
    }
    private static let bc: [(Double, Double)] = (0...20).map { i -> (Double, Double) in
        let x = Double(i)
        let lat: Double = 51.51 + 0.0002 * x
        let lon: Double = 0.020 + 0.0003 * sin(20.0 / 3) + 0.0010 * x
        return (lat, lon)
    }
    private static let network: RailNetwork = {
        let json: [String: Any] = [
            "stations": [["A", ab.first!.0, ab.first!.1], ["B", ab.last!.0, ab.last!.1], ["C", bc.last!.0, bc.last!.1], ["D", 51.60, 0.10]],
            "stationIds": ["910GA", "910GB", "910GC", "910GD"],
            "segments": [[0, 1, encode(ab)], [1, 2, encode(bc)]],
        ]
        return RailNetwork(json: try! JSONSerialization.data(withJSONObject: json))!
    }()
    private func at(_ p: (Double, Double)) -> Coordinate { Coordinate(latitude: p.0, longitude: p.1) }

    @Test func decodesTheStoredTrack() {
        #expect(Self.network.segmentCount == 2)
        let decoded = RailNetwork.decode(Self.encode(Self.ab))
        #expect(decoded.count == Self.ab.count && abs(decoded[7].latitude - Self.ab[7].0) < 1e-5)
    }

    @Test func eachStretchIsTheStoredTrackByIdOrByPlace() {
        let byId = Self.network.track(ids: ["910GA", "910GB", "910GC"], coordinates: [nil, nil, nil])
        #expect(byId.onTrack == 2 && byId.stretches == 2 && byId.path.count == Self.ab.count + Self.bc.count - 1)
        // Darwin calls: no NaPTAN id, a place 60 m off the station point.
        let byPlace = Self.network.track(ids: [nil, nil], coordinates: [at((Self.ab.first!.0 + 0.0005, Self.ab.first!.1)), at(Self.ab.last!)])
        #expect(byPlace.onTrack == 1 && byPlace.path.count == Self.ab.count)
    }

    @Test func aFastTrainPastAStationStaysOnTheTrack() {
        let run = Self.network.track(ids: ["910GA", "910GC"], coordinates: [nil, nil])
        #expect(run.onTrack == 1, "A to C runs through B on the track, not straight")
        #expect(run.path.count == Self.ab.count + Self.bc.count - 1)
    }

    @Test func straightOnlyWhereThereIsNoTrack() {
        let run = Self.network.track(ids: ["910GB", "910GD"], coordinates: [nil, nil])
        #expect(run.onTrack == 0 && run.stretches == 1 && run.path.count == 2)
    }
}
