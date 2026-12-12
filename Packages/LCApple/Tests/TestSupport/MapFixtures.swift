@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI

// ADR-033 PR 2: hand-made `TripMapModel`s for the Chassis map tests. A straight route running east along 51.5 N, five
// points 0.002 deg of longitude (about 138.7 m) apart: stops at points 0, 2 and 4, the vehicle between points 1 and 2.

enum MapFx {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// Metres between route points.
    static let step = 0.002 * 111_320 * cos(51.5 * .pi / 180)

    static func pt(_ i: Double) -> GeoPoint { GeoPoint(latitude: 51.5, longitude: -0.1 + 0.002 * i)! }
    static let route: [GeoPoint] = (0...4).map { pt(Double($0)) }

    /// `offset`: metres from the start of the whole line to the leg's first point (a leg boarded part-way along its line).
    static func stops(_ statuses: [StopStatus?] = [.passed, .next, .upcoming], offset: Double = 0) -> [TripMapModel.Stop] {
        let indexes = [0, 2, 4]
        return indexes.enumerated().map { i, k in
            TripMapModel.Stop(position: i, stopID: "S\(i)", name: "Stop \(i)", point: Sourced(pt(Double(k)), source: .estimated, asOf: t0),
                              chainage: offset + Double(k) * step, isBoarding: i == 0, isAlighting: i == 2, status: statuses[i])
        }
    }

    /// The vehicle between points 1 and 2, held no further than point 2 (the list's next stop).
    static func vehicle(at i: Double = 1.5, speed: Double = 0, upper: Double? = nil, basis: VehicleMapPosition.Basis = .interpolated,
                        source: Source = .estimated, asOf: Date = t0, fixAge: TimeInterval? = nil, heading: Double? = 90,
                        heldAtList: Bool = false, offset: Double = 0) -> TripMapModel.Vehicle {
        let c = offset + i * step
        return TripMapModel.Vehicle(point: pt(i), heading: heading, chainage: c,
                                    target: MotionTarget(chainage: c, speed: speed, upper: offset + (upper ?? 2 * step)),
                                    basis: basis, source: source, asOf: asOf, fixAge: fixAge, heldAtList: heldAtList)
    }

    static func model(legID: String = "leg-0", mode: WireMode = .bus, route: [GeoPoint]? = route, geometry: RouteGeometry.Source? = .smoothed,
                      stops: [TripMapModel.Stop]? = nil, vehicle: TripMapModel.Vehicle?? = .some(vehicle()),
                      rider: TripMapModel.Rider? = nil, absence: RiderAbsence? = nil, freshness: TripFreshness = TripFreshness(kind: .live, asOf: t0),
                      reversed: Bool = false, isLive: Bool = true, asOf: Date = t0, run: [GeoPoint]? = nil, runStops: [TripMapModel.Stop] = [], phase: LegPhase = .onBoard, pathOrigin: Double? = nil) -> TripMapModel {
        TripMapModel(tripID: "trip", legIndex: 0, legID: legID, phase: phase, line: LineRef(id: "486", name: "486"), mode: mode,
                     route: route.map { Sourced($0, source: .estimated, asOf: t0) }, geometry: route == nil ? nil : geometry,
                     stops: stops ?? self.stops(), vehicle: vehicle ?? nil, rider: rider, riderAbsence: absence,
                     framing: GeoRegion.enclosing(route ?? []), followPoints: [pt(1.5)], asOf: asOf, freshness: freshness,
                     reversed: reversed, isLive: isLive,
                     run: run.map { Sourced($0, source: .estimated, asOf: t0) }, runStops: runStops, pathOrigin: pathOrigin)
    }
}
