import Application
import Domain
import Foundation
import SwiftUI

// Card 4 (JB 20 Oct 11:3x): on the trip map the vehicle always wears the legacy plate. When the rider's GPS and the glyph are tracked
// and synced per the ruleset nothing else is drawn. When they are not, the leg the vehicle is on is amber (#FFB400) and a verified GPS
// point is the dotted GPS dot:
//   H2: a verified GPS point (fresh, good, on the route) that the glyph is not synced with: amber from the GPS point to the next stop.
//   H1: no verified GPS point (estimated from TfL's times, held, carried on): amber from the last stop left to the next stop, behind and
//       ahead of the glyph.
// Past the amber leg the route keeps the line's colour. "Synced" is defined here, from the rules the map already has (`VehicleMapPosition`).

public enum AmberLeg {
    /// The legacy board's amber (AppSettings.swift:264).
    public static let colour = Color(.sRGB, red: 1, green: 0xB4 / 255, blue: 0)
    /// How old a fix may be when the map is drawn: the model's own freshness (`VehicleMapPosition.freshFix`) plus the time the map may
    /// take to be redrawn.
    public static let maxFixAge: TimeInterval = VehicleMapPosition.freshFix * 2
    /// A leg shorter than this is not drawn.
    public static let minLegMetres = 1.0
    /// A stop this far from the line is not a stop on it (the model puts stops ON the drawn line).
    public static let maxStopOffsetMetres = 100.0

    /// What the map knows about the rider and the glyph.
    public enum Mode: Equatable, Sendable {
        /// No vehicle (before boarding), or no usable line to draw on.
        case none
        /// Tracked and synced: the glyph is placed by the rider's fresh good fix and agrees with it (the rider is at the glyph
        /// along the route, or the model has no separate dot). Legacy plate only. A glyph held at the rider's last fix (a dwell, a red
        /// light) counts while the rider's own dot is still kept.
        case synced
        /// H2: a verified GPS point the glyph is not synced with.
        case gps
        /// H1: no verified GPS point.
        case estimated
    }

    public struct Evidence: Equatable, Sendable {
        public let mode: Mode
        /// The verified GPS point (`.gps` only).
        public let gpsPoint: GeoPoint?
    }

    /// The rider's own fix is good enough to say where the rider is: the model has a dot (no absence), it is not vague, it is on the
    /// route, and it is not older than `maxAge` or from a clock that moved. A verified GPS point (H2) must be young (`maxFixAge`); a dot
    /// that only has to agree with a glyph held at the same fix may be as old as the builder keeps it (`RiderMarker.maxAge`).
    static func riderFixIsGood(_ model: TripMapModel, path: RoutePath, now: Date, maxAge: TimeInterval = maxFixAge) -> Bool {
        guard model.riderAbsence == nil, let rider = model.rider else { return false }
        let isBus = model.mode == .bus || model.mode == .replacementBus
        let elapsed = now.timeIntervalSince(rider.asOf)
        guard now.isFiniteInstant, rider.asOf.isFiniteInstant, elapsed.isFinite, elapsed > -VehicleMapPosition.clockSkew, elapsed <= maxAge,
              rider.accuracy.isFinite, rider.accuracy > 0, rider.accuracy <= VehicleMapPosition.goodAccuracy(isBus: isBus),
              rider.point.coordinate.isUsablePlace, let on = path.project(rider.point.coordinate), on.offset.isFinite,
              on.offset <= VehicleMapPosition.offRouteLimit(isBus: isBus, accuracy: rider.accuracy) else { return false }
        return true
    }

    /// The glyph is placed by the rider's own fix: a fresh one (never carried on, held at the list's stop or worked out from TfL's times), or
    /// the last good one held where the rider is (a dwell at a stop, a red light: the tracker gets no new fix while the 5 m distance filter is
    /// not crossed), for as long as the builder still keeps the rider's dot (`RiderMarker.maxAge`); and the phone's clock agrees.
    static func glyphIsPlacedByFix(_ v: TripMapModel.Vehicle, now: Date) -> Bool {
        guard v.source == .fromYourGPS, !v.heldAtList, let age = v.fixAge, age.isFinite, age >= 0, now.isFiniteInstant, v.asOf.isFiniteInstant else { return false }
        let limit: TimeInterval
        switch v.basis {
        case .riderGPS: guard age < VehicleMapPosition.freshFix else { return false }; limit = maxFixAge
        case .riderHeld: limit = RiderMarker.maxAge
        case .tunnelCarry, .interpolated: return false
        }
        let elapsed = now.timeIntervalSince(v.asOf)
        return elapsed.isFinite && elapsed > -VehicleMapPosition.clockSkew && elapsed <= limit
    }

    /// The rider's dot and the glyph are at the same place ALONG THE ROUTE (within the model's merge distance), or the model already merged
    /// them into the halo. Judged along the line, not by the straight distance: a rail line is drawn 100-300 m off the track and a chord is
    /// 30-60 m off the road, so the dot of a rider the glyph sits right on is never within 30 m of it in a straight line.
    static func dotAgreesWithGlyph(_ rider: TripMapModel.Rider, _ v: TripMapModel.Vehicle, path: RoutePath) -> Bool {
        if rider.style == .halo { return true }
        guard let r = path.project(rider.point.coordinate), let g = path.project(v.point.coordinate), r.chainage.isFinite, g.chainage.isFinite else { return false }
        return abs(r.chainage - g.chainage) <= RiderMarker.mergeMetres
    }

    public static func evidence(_ model: TripMapModel, path: RoutePath?, now: Date) -> Evidence {
        guard let v = model.vehicle, let path, path.isUsable else { return Evidence(mode: .none, gpsPoint: nil) }
        if glyphIsPlacedByFix(v, now: now) {
            // Synced: the glyph is where the fix put it. A separate dot must be good and agree; with no dot the glyph's own placement is the
            // evidence, unless the model says why there is no dot (stale, approximate).
            if let rider = model.rider {
                let limit = v.basis == .riderHeld ? RiderMarker.maxAge : maxFixAge
                if riderFixIsGood(model, path: path, now: now, maxAge: limit), dotAgreesWithGlyph(rider, v, path: path) {
                    return Evidence(mode: .synced, gpsPoint: nil)
                }
            } else if model.riderAbsence == nil {
                return Evidence(mode: .synced, gpsPoint: nil)
            }
        }
        if let rider = model.rider, riderFixIsGood(model, path: path, now: now) { return Evidence(mode: .gps, gpsPoint: rider.point) }
        return Evidence(mode: .estimated, gpsPoint: nil)
    }

    // MARK: Stops on the path

    struct PlacedStop: Equatable {
        let chainage: Double
        let status: StopStatus?
        var skipped: Bool { status == .skipped }
    }

    /// Each stop's metres along `path`, in the list's order: a stop is looked for on the line AFTER the previous stop, so a stop on the
    /// way back over a road the line already covered once is not taken for the first pass (an out-and-back, a terminus loop).
    static func placedStops(_ stops: [TripMapModel.Stop], on path: RoutePath) -> [PlacedStop] {
        guard path.isUsable else { return [] }
        var floor = 0.0
        var out: [PlacedStop] = []
        for stop in stops {
            let sub: RoutePath
            if floor <= 0 {
                sub = path
            } else {
                let points = path.slice(from: floor, to: path.length)
                guard points.count >= 2 else { continue }
                sub = RoutePath(points)
            }
            guard sub.isUsable, let on = sub.project(stop.point.value.coordinate), on.chainage.isFinite, on.offset.isFinite,
                  on.offset <= maxStopOffsetMetres else { continue }
            let c = floor + on.chainage
            out.append(PlacedStop(chainage: c, status: stop.status))
            floor = c
        }
        return out
    }

    /// The nearest stop the vehicle still has to call at: not skipped, not passed by the list's own answer, ahead of `c`.
    static func nextStop(after c: Double, in placed: [PlacedStop]) -> Double? {
        placed.filter { !$0.skipped && $0.status != .passed && $0.chainage > c + minLegMetres }.map(\.chainage).min()
    }

    /// H2: where the amber leg starts (`c`, the verified GPS point on the path) and ends (the next stop). nil: no leg (no next stop, at a
    /// stop, a point that is not on the line, a leg under `minLegMetres`).
    public static func span(path: RoutePath, vehicleAt c: Double, stops: [TripMapModel.Stop]) -> (from: Double, to: Double)? {
        guard path.isUsable, c.isFinite, c >= 0, c < path.length else { return nil }
        let placed = placedStops(stops, on: path)
        // At a stop (within the tracker's "at" distance) the vehicle is at it, not between two.
        if placed.contains(where: { !$0.skipped && abs($0.chainage - c) <= RouteTrack.atStopMetres }) { return nil }
        guard let next = nextStop(after: c, in: placed) else { return nil }
        return (c, min(next, path.length))
    }

    /// H1: the last stop left to the next stop, round the glyph drawn at `c`. At a stop the glyph is at it: it has that stop as its last
    /// stop. nil: no stop behind it or none ahead.
    public static func estimatedSpan(path: RoutePath, glyphAt c: Double, stops: [TripMapModel.Stop]) -> (from: Double, to: Double)? {
        guard path.isUsable, c.isFinite, c >= 0, c <= path.length else { return nil }
        let placed = placedStops(stops, on: path)
        let calls = placed.filter { !$0.skipped }
        let here = calls.filter { abs($0.chainage - c) <= RouteTrack.atStopMetres }.min { abs($0.chainage - c) < abs($1.chainage - c) }
        let at = here?.chainage ?? c
        guard let last = calls.map(\.chainage).filter({ $0 <= at }).max(), let next = nextStop(after: at, in: placed) else { return nil }
        return (last, min(next, path.length))
    }
}

public enum GPSDotSpec {
    public static let discRadius: CGFloat = 2.7
    public static let haloRadius: CGFloat = 4
    public static let ringRadius: CGFloat = 4.7
    public static let dotDiameter: CGFloat = 0.57
    public static let dotCount = 44
    /// #4A4F57.
    public static let ringColour = Color(.sRGB, red: 0x4A / 255, green: 0x4F / 255, blue: 0x57 / 255)
}
