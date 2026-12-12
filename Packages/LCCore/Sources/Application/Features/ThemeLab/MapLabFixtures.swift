import Domain
import Foundation

// R-INT (10 Dec): DEBUG only, as TripFixtures (which it reads): the Release build failed here (`TripFixtures` not in scope).
// Its only reader is the DEBUG `-qaTripMap` harness in Composition/TripRootWiring.swift (Theme Lab, its other v4 reader, is not carried).
#if DEBUG

/// ADR-033 PR 2: the Theme Lab "map" fixtures. A made-up bus route drawn as a `TripMapModel` (no session, no network), so
/// the Chassis map can be drawn in every theme and variant. Same fixed instant as the trip fixtures.
public enum MapFixture: String, CaseIterable, Sendable {
    /// The rider's GPS places the glyph and their halo is on it; the list has passed one stop.
    case onBoard
    /// No rider: TfL's times place the glyph.
    case estimated
    /// No route geometry: the line is drawn between the stops and says so.
    case chords
    /// Location off for the app: no dot, one line why.
    case noLocation
    /// Waiting at the stop: the whole leg ahead, no glyph.
    case beforeBoarding
    /// Offline: the last answer, with its age.
    case stale
}

public enum MapFixtures {
    public static let referenceNow = TripFixtures.referenceNow

    /// A gentle curve of twelve points through Greenwich, stops at points 0, 3, 6, 9 and 11.
    static let route: [GeoPoint] = (0..<12).compactMap { i in
        GeoPoint(latitude: 51.4780 + 0.0011 * Double(i), longitude: 0.0020 + 0.0030 * Double(i) - 0.00012 * Double(i * i))
    }
    private static let stopPoints = [0, 3, 6, 9, 11]
    private static let names = ["Anchor and Hope Lane", "Woolwich Road", "Westcombe Park Station", "Blackheath Hill", "Greenwich Church Street"]

    /// `phase`: the leg phase to draw the map in (nil: the fixture's own). The sprint harness (`-qaTripMap`) passes the fixture
    /// trip's phase, so a before-boarding trip's tile carries "I'm on" as on a live trip.
    public static func make(_ fixture: MapFixture, now: Date = referenceNow, phase: LegPhase? = nil) -> TripMapModel? {
        let statuses: [StopStatus] = switch fixture {
        case .beforeBoarding: [.upcoming, .upcoming, .upcoming, .upcoming, .upcoming]
        default: [.passed, .passed, .next, .upcoming, .upcoming]
        }
        let stops = stopPoints.enumerated().map { i, k in
            TripMapModel.Stop(position: i, stopID: "F\(i)", name: names[i],
                              point: Sourced(route[k], source: .estimated, asOf: now), chainage: Double(k) * 190,
                              isBoarding: i == 0, isAlighting: i == stopPoints.count - 1, status: statuses[i])
        }
        let at = route[4]
        let gps = fixture == .onBoard
        let vehicle = fixture == .beforeBoarding ? nil : TripMapModel.Vehicle(
            point: at, heading: 62, chainage: 4 * 190, target: MotionTarget(chainage: 4 * 190, speed: 0, upper: 6 * 190),
            basis: gps ? .riderGPS : .interpolated, source: gps ? .fromYourGPS : .estimated,
            asOf: fixture == .stale ? now.addingTimeInterval(-300) : now.addingTimeInterval(gps ? -3 : 0), fixAge: gps ? 3 : nil, heldAtList: false)
        let rider: TripMapModel.Rider? = switch fixture {
        case .onBoard: TripMapModel.Rider(point: at, accuracy: 9, asOf: now.addingTimeInterval(-3), style: .halo)
        case .estimated, .chords, .stale, .noLocation, .beforeBoarding: nil
        }
        let absence: RiderAbsence? = switch fixture {
        case .noLocation: .denied
        case .estimated, .chords, .stale: .notAsked
        case .onBoard, .beforeBoarding: nil
        }
        let freshness = fixture == .stale
            ? TripFreshness(kind: .stale, asOf: now.addingTimeInterval(-300)) : TripFreshness(kind: .live, asOf: now)
        return TripMapModel(tripID: "lab", legIndex: 0, legID: "lab-leg", phase: phase ?? (fixture == .beforeBoarding ? .atStop : .onBoard),
                            line: LineRef(id: "486", name: "486"), mode: .bus,
                            route: Sourced(route, source: .estimated, asOf: now), geometry: fixture == .chords ? .chords : .smoothed,
                            stops: stops, vehicle: vehicle, rider: rider, riderAbsence: absence,
                            framing: GeoRegion.enclosing(route), followPoints: [at], asOf: now, freshness: freshness, isLive: gps || fixture == .estimated)
    }
}
#endif
