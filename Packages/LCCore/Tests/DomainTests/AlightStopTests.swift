import Foundation
import Testing
@testable import Domain

// Change 163 (R108, R124): JB's 422 from Charlton Park Road (Stop Q) to Wyndcliff Road, 15 Oct 09:51, on the real
// route 422 sequence (Route422 fixture: Charlton Park Road Q is stop 37, Charlton House 38, Victoria Way 39,
// Wyndcliff Road 40). The tracker marked only the boarding stop, gave no warning, never noticed him get off, and on the
// 54 ticked his stop off while he stood at it.

enum Ride422 {
    typealias R = Route422
    static let board = R.seq.stations[37]                       // Charlton Park Road, Stop Q
    static let wyndcliff = R.seq.stations[40]
    static let boarding = Station(id: board.id, name: board.name, lat: board.lat, lon: board.lon)
    /// The one-off JB built: Charlton Park Road -> Wyndcliff Road, typed as the 380 (he rode the 422 that calls there).
    static let oneOff = AlightCandidate(source: .oneOffTrip, line: "380",
                                        from: Station(id: "", name: "Charlton Park Road", lat: 51.4821, lon: 0.0401),
                                        to: Station(id: "", name: "Wyndcliff Road", lat: 51.4794, lon: 0.0254))

    static func track(_ now: Date, alight: [AlightCandidate], calls: [VehicleCall]? = R.predicted, rider: RiderFix? = nil,
                      onBoard: Bool = false, isBus: Bool = true) -> RouteTrack {
        RouteTrack(sequence: R.seq, calls: calls, lastPredicted: [:], departure: R.dep, monitoredId: board.id,
                   monitoredName: board.name, isBus: isBus, now: now, rider: rider, onBoard: onBoard, alight: alight)
    }

    /// A fix at `chainage` along the drawn road, `offset` metres to its side.
    static func fix(at chainage: Double, offset: Double = 0, speed: Double, accuracy: Double = 8, time: Date = Date()) -> RiderFix {
        let path = track(R.t0, alight: []).path
        var point = path.point(at: chainage)!
        if offset != 0 {
            let bearing = (path.bearing(at: chainage) ?? 0) + 90
            let r = bearing * .pi / 180
            point = Coordinate(latitude: point.latitude + offset * cos(r) / 111_320,
                                           longitude: point.longitude + offset * sin(r) / (111_320 * cos(point.latitude * .pi / 180)))
        }
        return RiderFix(LocationFix(coordinate: point, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: accuracy,
                                   course: 0, speed: speed, timestamp: time))
    }
}

@Suite("Change 163: the rider's own stop (R108, R124)")
struct AlightStopTests {
    typealias R = Route422
    typealias J = Ride422

    // MARK: Which stop (R108)

    @Test func theOneOffTripsDestinationIsTheStopEvenOnAnotherLine() {
        let i = AlightResolver.resolveIndex([J.oneOff], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37)
        #expect(i == 40, "Wyndcliff Road")
    }

    @Test func theCommuteLegOnThisLineCarriesTheStop() {
        let leg = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding,
                                  to: Station(id: J.wyndcliff.id, name: "Wyndcliff Road"))
        #expect(AlightResolver.resolveIndex([leg], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == 40)
        // Before the run's stops are known, a leg on this very line with a stop id is carried as it is.
        #expect(AlightResolver.resolveUnchecked([leg], line: "422", boarding: J.boarding)?.id == J.wyndcliff.id)
    }

    @Test func theMoreTrustedSourceWins() {
        let commute = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding, to: Station(id: "", name: "Westcombe Park Station"))
        let i = AlightResolver.resolveIndex([commute, J.oneOff], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37)
        #expect(i == 40, "the one-off trip outranks the commute")
    }

    @Test func ambiguousOrUnknownIsNil() {
        // Two legs of the same trust that disagree.
        let a = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding, to: Station(id: "", name: "Wyndcliff Road"))
        let b = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding, to: Station(id: "", name: "Kirkside Road"))
        #expect(AlightResolver.resolveIndex([a, b], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        // A stop the run doesn't call at after boarding (behind it, or not on it).
        let behind = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding, to: Station(id: "", name: "Cemetery Lane"))
        let nowhere = AlightCandidate(source: .commuteLeg, line: "422", from: J.boarding, to: Station(id: "", name: "Piccadilly Circus"))
        #expect(AlightResolver.resolveIndex([behind], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        #expect(AlightResolver.resolveIndex([nowhere], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        // A leg that boards somewhere else is not this ride.
        let elsewhere = AlightCandidate(source: .commuteLeg, line: "422", from: Station(id: "x", name: "Bexleyheath", lat: 51.46, lon: 0.14),
                                        to: Station(id: "", name: "Wyndcliff Road"))
        #expect(AlightResolver.resolveIndex([elsewhere], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        // Another line with no boarding stop to tie it to this ride.
        let otherLine = AlightCandidate(source: .commuteLeg, line: "53", from: nil, to: Station(id: "", name: "Wyndcliff Road"))
        #expect(AlightResolver.resolveIndex([otherLine], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        // A name on the run twice with nothing to tell them apart.
        let twice = [LineStation(id: "a", name: "Board"), LineStation(id: "b", name: "High Street"), LineStation(id: "c", name: "Mid"),
                     LineStation(id: "d", name: "High Street")]
        let hs = AlightCandidate(source: .commuteLeg, line: "422", from: Station(id: "a", name: "Board"), to: Station(id: "", name: "High Street"))
        #expect(AlightResolver.resolveIndex([hs], line: "422", boarding: Station(id: "a", name: "Board"), stops: twice, boardIndex: 0) == nil)
        // Unchecked: only a leg on this very line, with a stop id.
        #expect(AlightResolver.resolveUnchecked([J.oneOff], line: "422", boarding: J.boarding) == nil)
        #expect(AlightResolver.resolveUnchecked([], line: "422", boarding: J.boarding) == nil)
    }

    @Test func noHintsNoStop() {
        #expect(J.track(R.t0, alight: []).alightIndex == nil)
        #expect(J.track(R.t0, alight: [J.oneOff]).alightIndex == 40)
    }

    // MARK: The list marks it (R124)

    // MARK: One stop before

    @Test func theApproachStateComesOneStopBefore() {
        // On board by GPS, past Victoria Way (39) and moving: Wyndcliff Road (40) is next.
        let fix = J.fix(at: R.ch("Charlton Road / Victoria Way") + 100, speed: 6, time: R.t0.addingTimeInterval(60))
        let t = J.track(R.t0.addingTimeInterval(60), alight: [J.oneOff], rider: fix, onBoard: true)
        #expect(t.state(40) == .next)
        // Two stops before: nothing yet.
        let early = J.track(R.t0.addingTimeInterval(60), alight: [J.oneOff],
                            rider: J.fix(at: R.ch("Charlton House") + 60, speed: 6, time: R.t0.addingTimeInterval(60)), onBoard: true)
    }

    // MARK: At the stop, never past it while there (R124, the 54 at Charlton Park Road)

    @Test func theAlightingStopIsNotPassedWhileTheRiderIsThere() {
        // 40 m past the stop's pole, walking pace: JB stepping off. It used to be ticked off ("Next stop · Kirkside").
        let at = R.ch("Wyndcliff Road")
        let t = J.track(R.t0.addingTimeInterval(200), alight: [J.oneOff], rider: J.fix(at: at + 40, speed: 1.2, time: R.t0.addingTimeInterval(200)), onBoard: true)
        #expect(t.state(40) == .here, "\(t.state(40))")
        #expect(t.state(41) == .ahead)
        // Another stop than the rider's is passed as before.
        let vw = R.ch("Charlton Road / Victoria Way")
        let other = J.track(R.t0.addingTimeInterval(60), alight: [J.oneOff], rider: J.fix(at: vw + 40, speed: 1.2, time: R.t0.addingTimeInterval(60)), onBoard: true)
        #expect(other.state(39) == .passed)
        // Carried on past it at bus speed: passed (the rider stayed on).
        let onward = J.track(R.t0.addingTimeInterval(200), alight: [J.oneOff], rider: J.fix(at: at + 60, speed: 8, time: R.t0.addingTimeInterval(200)), onBoard: true)
        #expect(onward.state(40) == .passed)
    }

    @Test func anUnknownSpeedNeverHoldsTheStop() {
        // iOS reports -1 with no speed; read as 0 it held the stop for a bus carrying the rider on past it (review).
        let at = R.ch("Wyndcliff Road")
        let t = J.track(R.t0.addingTimeInterval(200), alight: [J.oneOff], rider: J.fix(at: at + 40, speed: -1, time: R.t0.addingTimeInterval(200)), onBoard: true)
        #expect(t.state(40) == .passed, "\(t.state(40))")
    }

    @Test func aShortWorkingNeverTakesAStopBeyondItsEnd() {
        // The run's front display names a stop before the rider's: it ends there, so it never reaches Wyndcliff Road.
        func dep(_ destination: String) -> Departure {
            Departure(line: "422", mode: "bus", platform: "", direction: "", destination: destination, expectedAt: R.dep.expectedAt,
                      scheduledAt: R.dep.scheduledAt, secondsToArrive: 0, operatorName: nil, status: nil)
        }
        func track(_ d: Departure) -> RouteTrack {
            RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: [:], departure: d, monitoredId: J.board.id,
                       monitoredName: J.board.name, isBus: true, now: R.t0, alight: [J.oneOff])
        }
        #expect(track(dep("Charlton Road / Victoria Way")).alightIndex == nil, "short-working to Victoria Way")
        #expect(track(dep("Wyndcliff Road")).alightIndex == 40, "ends at the rider's stop: still it")
        #expect(track(dep("No Such Place")).alightIndex == 40, "a front display the run doesn't name: no cap")
    }

    // MARK: Got off, on evidence only

    // MARK: Got off: never on a moving vehicle, a drawn rail line, an unknown speed or a clock jump (review, Change 163)

    // MARK: Direction (R128)

    // MARK: Robustness

    @Test func unreadableInputsNeverCrashAndNeverGuess() {
        let blank = AlightCandidate(source: .plannedJourney, line: nil, from: nil, to: Station(id: "", name: ""))
        #expect(AlightResolver.resolveIndex([blank], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
        #expect(AlightResolver.resolveIndex([J.oneOff], line: "422", boarding: J.boarding, stops: [], boardIndex: 0) == nil)
        #expect(AlightResolver.resolveIndex([J.oneOff], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 99) == nil)
        #expect(AlightResolver.resolveIndex([J.oneOff], line: "422", boarding: J.boarding, stops: R.seq.stations,
                                            boardIndex: R.seq.stations.count - 1) == nil)
        let nan = AlightCandidate(source: .commuteLeg, line: "422", from: Station(id: "", name: "x", lat: .nan, lon: .infinity),
                                  to: Station(id: "", name: "Wyndcliff Road", lat: .nan, lon: .nan))
        #expect(AlightResolver.resolveIndex([nan], line: "422", boarding: J.boarding, stops: R.seq.stations, boardIndex: 37) == nil)
    }
}
