import Foundation
import Testing
@testable import Domain

/// Change 100 (F5): rail is drawn on the planner's track, not straight lines between stations.
@Suite("Rail track (F5)")
struct RailTrackTests {
    /// A curving track from (0,0) east then north-east, 80 points, and three stations on it.
    private let track: [[Double]] = (0..<80).map { i in
        let t = Double(i) / 79
        return [51.50 + 0.01 * t * t, 0.00 + 0.03 * t]
    }
    private var stations: [Coordinate?] {
        [0, 40, 79].map { Coordinate(latitude: track[$0][0], longitude: track[$0][1]) }
    }
    private func route(_ legs: [JourneyLeg]) -> JourneyRoute {
        JourneyRoute(durationMinutes: 20, departureTime: "", arrivalTime: "", legs: legs, transferNote: "")
    }
    private func leg(_ line: String, _ path: [[Double]], id: String? = nil) -> JourneyLeg {
        JourneyLeg(label: line, color: "#00A4A7", mode: "dlr", path: path, lineId: id, lineName: line)
    }

    @Test func theLinesOwnTrackIsUsed() {
        let picked = RailTrack.pick(routes: [route([leg("DLR", track, id: "dlr")])], lineId: "dlr", lineName: "DLR", stations: stations)
        #expect(picked?.count == 80)
    }

    @Test func twoLegsOnTheSameLineAreJoined() {
        let a = Array(track[0...40]), b = Array(track[40...])
        let picked = RailTrack.pick(routes: [route([leg("DLR", a), JourneyLeg(label: "Walk", color: "", mode: "walking"), leg("DLR", b)])],
                                    lineId: nil, lineName: "DLR", stations: stations)
        #expect(picked?.count == 80, "the shared point is not doubled")
    }

    @Test func aJourneyThatChangesLineIsSkipped() {
        let other = route([leg("DLR", Array(track[0...40])), leg("Jubilee", Array(track[40...]))])
        let mine = route([leg("DLR", track)])
        #expect(RailTrack.pick(routes: [other], lineId: "dlr", lineName: "DLR", stations: stations) == nil)
        #expect(RailTrack.pick(routes: [other, mine], lineId: "dlr", lineName: "DLR", stations: stations)?.count == 80)
    }

    @Test func stationsOffTheTrackOrOutOfOrderAreRejected() {
        var off = stations
        off[1] = Coordinate(latitude: 51.52, longitude: 0.0)
        #expect(RailTrack.pick(routes: [route([leg("DLR", track)])], lineId: nil, lineName: "DLR", stations: off) == nil)
        #expect(RailTrack.pick(routes: [route([leg("DLR", track)])], lineId: nil, lineName: "DLR", stations: stations.reversed()) == nil)
        let chords = [track[0], track[40], track[79]]
        #expect(RailTrack.pick(routes: [route([leg("DLR", chords)])], lineId: nil, lineName: "DLR", stations: stations) == nil,
                "no denser than the stations: not a track")
    }

    @Test func planTrackIsTheDrawnLine() {
        let seq = LineSequence(lineId: "dlr", lineName: "DLR", direction: "",
                               stations: stations.enumerated().map { LineStation(id: "S\($0.offset)", name: "S\($0.offset)",
                                                                                  lat: $0.element!.latitude, lon: $0.element!.longitude) },
                               stationIndex: 1, path: [track[0], track[40], track[79]])
        let line = track.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        let geo = RouteGeometry.build(sequence: seq, refined: line, refinedSource: .plannerTrack)
        #expect(geo.source == .plannerTrack)
        // The middle station sits on the curve, not on a chord between the ends.
        let mid = geo.snapped[1]!
        let chordMid = Coordinate(latitude: (track[0][0] + track[79][0]) / 2, longitude: (track[0][1] + track[79][1]) / 2)
        let onCurve = LocationFix(latitude: mid.latitude, longitude: mid.longitude)
            .distance(from: LocationFix(latitude: track[40][0], longitude: track[40][1]))
        #expect(onCurve < 15)
        #expect(LocationFix(latitude: chordMid.latitude, longitude: chordMid.longitude)
            .distance(from: LocationFix(latitude: mid.latitude, longitude: mid.longitude)) > 100)
    }

    /// The 13 Oct Thameslink: TfL sent its Woolwich Arsenal-Charlton leg as 2 points; Southeastern's journey
    /// over the same rails carries the track.
    @Test func nationalRailTakesAnyOperatorsTrackOverTheSameRails() {
        let southeastern = JourneyLeg(label: "Southeastern", color: "", mode: "national-rail", path: track, lineName: "Southeastern")
        let bus = JourneyLeg(label: "177 bus", color: "", mode: "bus", path: track, lineName: "177")
        #expect(RailTrack.isChords([Coordinate(latitude: 51.49, longitude: 0.069), Coordinate(latitude: 51.4866, longitude: 0.031)], stops: 2))
        #expect(!RailTrack.isChords(track.map { Coordinate(latitude: $0[0], longitude: $0[1]) }, stops: 3))
        #expect(RailTrack.pick(routes: [route([southeastern])], lineId: nil, lineName: "Thameslink", stations: stations) == nil,
                "same line required by default")
        #expect(RailTrack.pick(routes: [route([bus]), route([southeastern])], lineId: nil, lineName: "Thameslink",
                               stations: stations, sameLine: false)?.count == 80, "never a bus's road")
        #expect(RailTrack.plannerMode("national-rail") == "rail" && RailTrack.plannerMode("dlr") == "dlr")
    }
}
