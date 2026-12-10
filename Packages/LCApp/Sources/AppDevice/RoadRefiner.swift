import Device
import Domain
import CoreLocation
import Foundation
import MapKit

// Road-accurate route line for the bus tracker (Change 50).
//
// TfL's line string has 3-9 points between stops, so even smoothed it can
// sit off the road on bends (JB, 2026-10-11 17:42: "follow the underlying
// road more precisely with less straight lines connected by dots"). Here
// each stop-to-stop stretch is asked of Apple's directions (driving), and
// Apple's road line is kept for a stretch only when it stays close to
// TfL's line and is no longer than a sensible detour - buses use bus lanes
// and one-way pairs a car route can miss, and then TfL's (smoothed) line
// is kept for that stretch. The result is cached on the phone per route
// and direction, so a line is only asked for once.
//
// Free: MKDirections needs no key or account. Apple limits how often an
// app may ask, so stretches are asked one at a time with a short gap.
public enum RoadRefiner {
    /// Within this of TfL's line everywhere, Apple's road is accepted.
    static let maxDeviation = 35.0
    /// And no longer than this share of TfL's stretch (+ 60 m), or it is a
    /// detour a bus doesn't take.
    static let maxLengthRatio = 1.4
    static let gap: UInt64 = 1_500_000_000          // 1.5 s between asks
    static let version = 2

    /// The refined line for a bus route, or nil if nothing could be asked
    /// (no network). Each stretch's answer is cached as it arrives, keyed by
    /// its two stops, so leaving the screen keeps the progress and a later
    /// visit only asks for what is missing.
    public static func refine(sequence: LineSequence, base: RouteGeometry) async -> [Coordinate]? {
        var cache = load(cacheKey(sequence))
        var out: [Coordinate] = []
        var asked = 0, accepted = 0, failed = 0, cached = 0
        var previous: (index: Int, chainage: Double)?
        for (i, c) in base.chainage.enumerated() {
            guard let c else { continue }
            defer { previous = (i, c) }
            guard let prev = previous, c > prev.chainage else { continue }
            let tfl = base.path.slice(from: prev.chainage, to: c)
            let stretchKey = "\(sequence.stations[prev.index].id)>\(sequence.stations[i].id)"
            if let known = cache[stretchKey] {
                cached += 1
                append(known.isEmpty ? tfl : known, to: &out)               // [] = keep TfL's line
                continue
            }
            guard tfl.count > 1, let from = base.snapped[prev.index], let to = base.snapped[i] else { append(tfl, to: &out); continue }
            if Task.isCancelled { return nil }
            if asked > 0 { try? await Task.sleep(nanoseconds: gap) }
            asked += 1
            var answer = await directions(from: from, to: to)
            if case .throttled = answer {
                // Apple's per-app limit: wait it out once, then carry on.
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { return nil }
                answer = await directions(from: from, to: to)
            }
            switch answer {
            case .road(let road) where accept(road, against: tfl):
                accepted += 1
                cache[stretchKey] = road
                append(road, to: &out)
            case .road, .noRoute:
                cache[stretchKey] = []                                    // answered, but not the bus's road
                append(tfl, to: &out)
            case .failed, .throttled:
                failed += 1                                               // ask again next time
                append(tfl, to: &out)
            }
            save(cache, cacheKey(sequence))
        }
        #if DEBUG
        print("[LC-VERIFY] road refine line=\(sequence.lineId) asked=\(asked) apple=\(accepted) cached=\(cached) failed=\(failed) points=\(out.count)")
        #endif
        return out.count > 1 ? out : nil
    }

    private enum Answer { case road([Coordinate]), noRoute, failed, throttled }

    private static func directions(from: Coordinate, to: Coordinate) async -> Answer {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.cl))
        request.transportType = .automobile
        request.requestsAlternateRoutes = false
        do {
            let response = try await MKDirections(request: request).calculate()
            guard let route = response.routes.first else { return .noRoute }
            let polyline = route.polyline
            var coords = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
            polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
            return .road(coords.map(Coordinate.init))
        } catch let error as MKError where error.code == .loadingThrottled {
            return .throttled
        } catch {
            return .failed
        }
    }

    static func accept(_ road: [Coordinate], against tfl: [Coordinate]) -> Bool {
        guard road.count > 1 else { return false }
        let roadLength = RoutePath(road).length, tflLength = RoutePath(tfl).length
        guard roadLength <= tflLength * maxLengthRatio + 60 else { return false }
        return RouteSmoothing.maxDeviation(road, from: tfl) <= maxDeviation
    }

    private static func append(_ piece: [Coordinate], to out: inout [Coordinate]) {
        for p in piece {
            if let last = out.last, RoutePath.metres(last, p) < 0.5 { continue }
            out.append(p)
        }
    }

    // MARK: Cache (Caches/RouteRoads, one small JSON per route and direction)

    private static func cacheKey(_ s: LineSequence) -> String {
        let first = s.stations.first?.id ?? "x", last = s.stations.last?.id ?? "x"
        let raw = "v\(version)-\(s.lineId)-\(first)-\(last)-\(s.stations.count)-\(s.path?.count ?? 0)"
        return raw.replacingOccurrences(of: "/", with: "_")
    }

    private static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("RouteRoads", isDirectory: true)
    }

    /// Stretch key ("stopA>stopB") to Apple's road; [] means "keep TfL's".
    private static func load(_ key: String) -> [String: [Coordinate]] {
        let url = directory.appendingPathComponent(key + ".json")
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [[Double]]].self, from: data) else { return [:] }
        return raw.mapValues { $0.compactMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil } }
    }

    private static func save(_ cache: [String: [Coordinate]], _ key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let raw = cache.mapValues { $0.map { [($0.latitude * 1e6).rounded() / 1e6, ($0.longitude * 1e6).rounded() / 1e6] } }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: directory.appendingPathComponent(key + ".json"), options: .atomic)
        }
    }
}
