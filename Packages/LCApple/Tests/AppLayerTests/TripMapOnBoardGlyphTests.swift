import Device
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// T2 (JB 27 Oct, Southeastern Charlton→London Bridge and District Monument→Whitechapel): on board, the rider's GPS
// tracked but no vehicle glyph was ever drawn. A National Rail or tube leg with no line to fetch (`live.sequence` nil
// and no Darwin run line) is drawn from its own two stops as a straight chord (`TripMapBuilder.legSequence`). The map
// used to suppress every on-board glyph on such a chord (K82B: a chord is a guess, so no vehicle is placed on it) — but
// that also threw away the rider's own GPS, which is not a guess. And the rider on the real (curved) track is far from
// the straight chord as a matter of course, so `VehicleMapPosition.place` rejected the fix as "off route".
//
// The fix places the glyph from the rider's GPS even on a from-leg chord (labelled "your position"), and keeps
// suppressing only the TfL-timed estimate (a real guess) there. Pre-board behaviour (#510) is untouched.
//
// Each red test below was checked red first against the pre-fix code: the glyph was nil.

@Suite("T2: on-board glyph for rail and Underground")
struct TripMapOnBoardGlyphTests {
    private let t0 = T.t0

    /// A National Rail (or tube) leg drawn from its own two stops: a straight chord between `board` and `alight`.
    private func chordInput(mode: WireMode, boardAt: (lat: Double, lon: Double), alightAt: (lat: Double, lon: Double),
                            phase: LegPhase = .onBoard, calls: [VehicleCall]? = nil, departure: Date? = nil,
                            rider: RiderFix? = nil, fromLegStops: Bool = true) -> TripMapBuilder.Input {
        let board = StopRef(id: "BRD", name: "Charlton", latitude: boardAt.lat, longitude: boardAt.lon)
        let alight = StopRef(id: "ALT", name: "London Bridge", latitude: alightAt.lat, longitude: alightAt.lon)
        let sequence = LineSequence(lineId: mode == .nationalRail ? "" : "district",
                                    lineName: mode == .nationalRail ? "" : "District", direction: "London Bridge",
                                    stations: [LineStation(id: board.id, name: board.name, lat: boardAt.lat, lon: boardAt.lon),
                                               LineStation(id: alight.id, name: alight.name, lat: alightAt.lat, lon: alightAt.lon)],
                                    stationIndex: 0)
        let leg = TripPlanLeg(id: "rail", mode: mode, line: mode == .nationalRail ? nil : LineRef(id: "district", name: "District"),
                              board: board, alight: alight, towards: "London Bridge",
                              plannedDeparture: departure, plannedArrival: departure?.addingTimeInterval(900))
        let riderCtx = rider.map { RiderContext(fix: $0, status: .authorized, now: t0) } ?? .none(t0)
        return TripMapBuilder.Input(tripID: "trip", legIndex: 0, leg: leg, phase: phase, sequence: sequence, geometry: nil,
                                    calls: calls, lastPredicted: [:], network: RailNetwork.shared, departure: departure, listStops: [], rider: riderCtx,
                                    freshness: TripFreshness(kind: .live, asOf: t0), now: t0, fromLegStops: fromLegStops)
    }

    // Charlton and London Bridge, made-up but ~4.4 km apart along lon 0.030 (not adjacent shipped track: a chord).
    private let boardAt = (lat: 51.480, lon: 0.030)
    private let alightAt = (lat: 51.520, lon: 0.030)
    // A fix near the midpoint of the straight chord.
    private var onChord: RiderFix { RiderFixGate.fix(latitude: 51.500, longitude: 0.030, accuracy: 10, at: t0) }
    // The same progress along the leg but ~500 m east of the straight chord — where a rider on the real track sits.
    private var offChord: RiderFix { RiderFixGate.fix(latitude: 51.500, longitude: 0.030 + 0.0072, accuracy: 10, at: t0) }

    /// RED before the fix: the glyph was suppressed on the from-leg chord even with a fix on it.
    @Test func nrOnBoardWithRiderGPSOnTheChordShowsGlyphAsYourPosition() throws {
        let input = chordInput(mode: .nationalRail, boardAt: boardAt, alightAt: alightAt, rider: onChord)
        let map = try #require(TripMapBuilder.make(input))
        #expect(map.geometry == .chords, "no line to fetch: a straight chord through the leg's own stops")
        let v = try #require(map.vehicle, "the rider's GPS places the glyph, even on a chord")
        #expect(v.basis == .riderGPS && v.source == .fromYourGPS, "labelled as your position, never a guess")
        #expect(map.rider != nil, "and the blue dot still tracks")
    }

    /// RED before the fix: the real journey — the rider on the curved track is ~500 m off the straight chord, so the
    /// off-route gate rejected the fix and the glyph never appeared, though the dot tracked (JB's report).
    @Test func nrOnBoardWithRiderGPSOffTheStraightChordStillShowsGlyph() throws {
        let input = chordInput(mode: .nationalRail, boardAt: boardAt, alightAt: alightAt, rider: offChord)
        let map = try #require(TripMapBuilder.make(input))
        let v = try #require(map.vehicle, "a straight chord is no basis for 'off route': the GPS still places the glyph")
        #expect(v.basis == .riderGPS && v.source == .fromYourGPS)
        #expect(map.rider != nil, "the dot is at the real position, off the straight line")
    }

    /// RED before the fix: the District leg that fell back to its own two stops behaved the same as rail.
    @Test func tubeOnBoardFallenBackToLegStopsWithRiderGPSShowsGlyph() throws {
        let input = chordInput(mode: .tube, boardAt: boardAt, alightAt: alightAt, rider: offChord)
        let map = try #require(TripMapBuilder.make(input))
        let v = try #require(map.vehicle)
        #expect(v.basis == .riderGPS && v.source == .fromYourGPS)
    }

    /// Unchanged (regression guard): with no GPS and no live calls, a chord through the leg's own stops is a pure guess,
    /// so no made-up (interpolated) glyph is drawn on it. Only the rider's own GPS earns the glyph here.
    @Test func nrOnBoardWithoutGPSDrawsNoGuessedGlyphOnTheChord() throws {
        let input = chordInput(mode: .nationalRail, boardAt: boardAt, alightAt: alightAt,
                               departure: t0.addingTimeInterval(-120), rider: nil)
        let map = try #require(TripMapBuilder.make(input))
        #expect(map.geometry == .chords)
        #expect(map.vehicle == nil, "no GPS, no TfL vehicle position: no glyph guessed along a straight line")
    }

    /// Unchanged control: a leg with a real fetched line (not from its own stops) keeps the off-route gate — a rider far
    /// off a real line is the wrong vehicle, so TfL (here nothing) places it, not the GPS.
    @Test func railWithARealLineKeepsTheOffRouteGate() throws {
        var input = chordInput(mode: .tube, boardAt: boardAt, alightAt: alightAt, rider: offChord, fromLegStops: false)
        input.sequence = LineSequence(lineId: "district", lineName: "District", direction: "London Bridge", stations: [
            LineStation(id: "BRD", name: "Charlton", lat: boardAt.lat, lon: boardAt.lon),
            LineStation(id: "MID", name: "Mid", lat: 51.500, lon: 0.030),
            LineStation(id: "ALT", name: "London Bridge", lat: alightAt.lat, lon: alightAt.lon),
        ], stationIndex: 0)
        let map = try #require(TripMapBuilder.make(input))
        #expect(map.vehicle?.basis != .riderGPS, "500 m off a real line is not the rider's own train")
    }

    /// J4 caption: the fix places the glyph, so the position-source line must say "GPS" not "Position not known".
    /// Glyph and caption are driven by the same vehicle field — if the vehicle is set, the caption is correct (J4).
    @Test func nrOnBoardWithRiderGPSShowsGPSCaptionNotPositionNotKnown() throws {
        let input = chordInput(mode: .nationalRail, boardAt: boardAt, alightAt: alightAt, rider: offChord)
        let map = try #require(TripMapBuilder.make(input))
        #expect(map.vehicle?.basis == .riderGPS)
        let phrase = MapScene.positionSource(map, now: t0)
        #expect(phrase.key == .mapSourceGPS, "GPS placed the glyph: caption is 'From your GPS' not 'Position not known'")
    }
}
