import Foundation
import Testing
@testable import Domain

/// Change 101: the shipped network (`rail-track.json`, built by
/// scripts/build-rail-track.py from OpenStreetMap's rail lines) on JB's own
/// lines, and his 13 Oct Thameslink ride replayed against it.
///
/// `rail-lines-jb.json` holds each line's stations in order inside Greater
/// London, from TfL's Line/{id}/Route/Sequence/all (2026-10-14).
/// `ride-thameslink-wwa-charlton-2026-10-13.json` holds only the fixes taken on
/// the train between Woolwich Arsenal and Charlton that were good to 100 m;
/// no times, nothing before or after the train.
@Suite("Rail network on JB's lines (Change 101)")
struct RailCoverageTests {
    static let network = RailNetwork.shared

    static func fixture(_ name: String) -> [String: Any] {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    static let lines = fixture("rail-lines-jb")["lines"] as! [String: [[String]]]

    @Test func theShippedNetworkLoads() throws {
        let network = try #require(Self.network)
        #expect(network.stations.count > 700)
        #expect(network.segmentCount > 900)
    }

    /// Every stretch between neighbouring stations on JB's lines is drawn on
    /// stored track, never as a straight line between the two stations.
    @Test(arguments: ["Southeastern, Greenwich line", "Thameslink", "DLR", "Jubilee", "Hammersmith & City"])
    func noStraightStretchOn(_ line: String) throws {
        let network = try #require(Self.network)
        let runs = try #require(Self.lines[line])
        var straight: [String] = []
        var spiked: [String] = []
        var stretches = 0
        for run in runs {
            for (a, b) in zip(run, run.dropFirst()) {
                stretches += 1
                let piece = network.track(ids: [a, b], coordinates: [nil, nil])
                let name = { (id: String) in network.station(id: id, coordinate: nil).map { network.stations[$0].name } ?? id }
                if piece.onTrack != 1 {
                    straight.append("\(name(a)) - \(name(b))")
                } else if let turn = Self.sharpestTurn(piece.path), turn > 120 {
                    // Track never doubles back between two stations: a spike
                    // is bad data (TfL's planner had them on a fifth of stretches).
                    spiked.append("\(name(a)) - \(name(b)) (\(Int(turn))°)")
                }
            }
        }
        #expect(stretches > 0)
        #expect(Set(straight).isEmpty, "\(line): straight between \(Set(straight).sorted())")
        #expect(Set(spiked).isEmpty, "\(line): track doubles back between \(Set(spiked).sorted())")
    }

    /// The sharpest change of direction along a path, in degrees, between
    /// pieces at least 40 m long (a crossover's few metres are not counted).
    static func sharpestTurn(_ path: [Coordinate]) -> Double? {
        var points: [Coordinate] = []
        for p in path where points.last.map({ RailNetwork.metres($0, p) >= 40 }) ?? true { points.append(p) }
        guard points.count > 2 else { return nil }
        var worst = 0.0
        for i in 1..<(points.count - 1) {
            let a = Heading.bearing(points[i - 1], points[i]), b = Heading.bearing(points[i], points[i + 1])
            worst = max(worst, abs((b - a + 540).truncatingRemainder(dividingBy: 360) - 180))
        }
        return worst
    }

    /// JB's 13 Oct Thameslink, Woolwich Arsenal to Charlton. TfL's planner
    /// sent this leg as 2 points: his GPS was a median 52 m and up to 432 m
    /// from that line. The shipped track (rounded as the map rounds it) must
    /// carry his train. TfL's point for Charlton is the east end of its
    /// platforms and the train stopped about 120 m past it, so the fixes are
    /// measured on the line through Charlton (on to Westcombe Park, `next`).
    @Test func thameslinkRideOfThirteenOctoberIsOnTheDrawnTrack() throws {
        let network = try #require(Self.network)
        let ride = Self.fixture("ride-thameslink-wwa-charlton-2026-10-13")
        let fixes = (ride["fixes"] as! [[Double]]).map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        #expect(fixes.count >= 20)
        let from = ride["from"] as? String, to = ride["to"] as? String, next = ride["next"] as? String

        // The leg as JourneyView.networkTrack draws it: on the track all the way.
        let leg = network.track(ids: [from, to], coordinates: [nil, nil])
        try #require(leg.onTrack == leg.stretches && leg.path.count > 1)

        let line = network.track(ids: [from, to, next], coordinates: [nil, nil, nil])
        try #require(line.onTrack == line.stretches)
        let drawn = RoutePath(RouteSmoothing.rounded(RouteSmoothing.dedupe(line.path), spacing: 3, maxCut: 20))
        let offsets = fixes.compactMap { drawn.project($0)?.offset }.sorted()
        let median = offsets[offsets.count / 2], worst = offsets.last!
        #expect(median < 20, "median \(Int(median)) m")
        #expect(worst < 60, "worst \(Int(worst)) m")

        // The chord TfL sent, for the record: the same fixes are far off it.
        let chord = RoutePath([leg.path.first!, leg.path.last!])
        let chordWorst = fixes.compactMap { chord.project($0)?.offset }.max()!
        #expect(chordWorst > 200)
    }
}
