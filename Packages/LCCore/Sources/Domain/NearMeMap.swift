import Foundation

/// Change 252b (lane N): the Stations map maths as plain numbers, ported from the legacy screen (LeaveByBoardView `MapFit`,
/// JourneyView `MapFollow` and `BubbleDeclutter.visible` with labels below) so it runs under `swift test` with no MapKit.

public struct NearMeCoordinate: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude }
    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }
}

public enum NearMeFit {
    /// Central London, the region shown when there is nothing to frame.
    public static let londonFallback = GeoRegion(latitude: 51.5074, longitude: -0.1278, latitudeDelta: 0.12, longitudeDelta: 0.12)

    /// The box around `points` (invalid ones ignored), padded, never narrower than `minSpan` degrees.
    public static func region(for points: [NearMeCoordinate], padding: Double = 1.45, minSpan: Double = 0.01) -> GeoRegion {
        let valid = points.filter(\.isValid)
        guard let first = valid.first else { return londonFallback }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in valid {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        return GeoRegion(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2,
                         latitudeDelta: max(minSpan, (maxLat - minLat) * padding),
                         longitudeDelta: max(minSpan, (maxLon - minLon) * padding))
    }
}

public enum NearMeFollow {
    /// Straight-line metres between two places (equirectangular: good to a few metres over a city, which is all the
    /// "Search this area" threshold needs). Infinite for an invalid place, so a bad coordinate never offers a search.
    public static func metres(_ a: NearMeCoordinate, _ b: NearMeCoordinate) -> Double {
        guard a.isValid, b.isValid else { return .infinity }
        let dLat = (b.latitude - a.latitude) * 111_132
        let dLon = (b.longitude - a.longitude) * 111_320 * cos((a.latitude + b.latitude) / 2 * .pi / 180)
        return (dLat * dLat + dLon * dLon).squareRoot()
    }

    /// True once `point` is more than `margin` (a fraction of the span) from the centre of `region`.
    public static func needsPan(_ point: NearMeCoordinate, in region: GeoRegion, margin: Double = 0.22) -> Bool {
        guard point.isValid else { return false }
        let dLat = abs(point.latitude - region.latitude) / max(region.latitudeDelta, 1e-9)
        let dLon = abs(point.longitude - region.longitude) / max(region.longitudeDelta, 1e-9)
        return dLat > margin || dLon > margin
    }
}


/// Where a coordinate lands in a view showing `region` (Web Mercator, as the map draws it): points from the top left.
public enum NearMeProjection {
    public static func mercatorY(_ lat: Double) -> Double {
        let r = max(-85, min(85, lat)) * .pi / 180
        return log(tan(.pi / 4 + r / 2))
    }

    /// nil for a degenerate region or an invalid coordinate: callers draw nothing rather than a wrong place.
    public static func point(for c: NearMeCoordinate, in region: GeoRegion, width: Double, height: Double) -> (x: Double, y: Double)? {
        guard c.isValid, width > 0, height > 0, region.longitudeDelta > 0 else { return nil }
        let top = mercatorY(region.latitude + region.latitudeDelta / 2)
        let bottom = mercatorY(region.latitude - region.latitudeDelta / 2)
        guard top.isFinite, bottom.isFinite, top != bottom else { return nil }
        let west = region.longitude - region.longitudeDelta / 2
        return ((c.longitude - west) / region.longitudeDelta * width, (top - mercatorY(c.latitude)) / (top - bottom) * height)
    }

    /// Metres on the ground for one point of the view (the accuracy circle's scale).
    public static func metresPerPoint(region: GeoRegion, height: Double) -> Double? {
        guard height > 0, region.heightMetres > 0 else { return nil }
        return region.heightMetres / height
    }
}

/// Which station names are drawn at this zoom: the selected one and the nearest first; a name that would overlap one already
/// placed waits until the map is zoomed in far enough (as Apple Maps does with its own labels).
public enum NearMeDeclutter {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let coordinate: NearMeCoordinate
        public let text: String
        /// 0 = always shown; higher = dropped first (list order breaks ties, so pass nearest first).
        public let priority: Int
        public init(id: String, coordinate: NearMeCoordinate, text: String, priority: Int) {
            self.id = id; self.coordinate = coordinate; self.text = text; self.priority = priority
        }
    }

    private struct Rect {
        var x: Double, y: Double, w: Double, h: Double
        func intersects(_ o: Rect) -> Bool { x < o.x + o.w && o.x < x + w && y < o.y + o.h && o.y < y + h }
    }

    /// `obstacles` are the selected stations: their callout (170 x 84 pt above the point) is kept clear.
    public static func visible(_ items: [Item], region: GeoRegion?, width: Double, height: Double,
                               avoiding obstacles: [NearMeCoordinate] = []) -> Set<String> {
        guard let region, width > 0, height > 0 else { return Set(items.filter { $0.priority == 0 }.map(\.id)) }
        guard NearMeProjection.point(for: NearMeCoordinate(latitude: region.latitude, longitude: region.longitude), in: region,
                                     width: width, height: height) != nil else { return [] }

        func project(_ c: NearMeCoordinate) -> (x: Double, y: Double) {
            NearMeProjection.point(for: c, in: region, width: width, height: height) ?? (-1000, -1000)
        }
        var placed: [Rect] = obstacles.filter(\.isValid).map { c in
            let p = project(c)
            return Rect(x: p.x - 85, y: p.y - 80, w: 170, h: 84)
        }
        var shown = Set<String>()
        let ordered = items.enumerated().sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        for (_, item) in ordered where item.coordinate.isValid {
            let p = project(item.coordinate)
            guard p.x > -40, p.x < width + 40, p.y > -10, p.y < height + 40 else { continue }
            // A glyph plate above the point with the name underneath, up to two lines of about 96 pt.
            let chars = Double(item.text.count)
            let w = max(min(chars * 6.2, 96), 30)
            let rect = Rect(x: p.x - w / 2, y: p.y - 30, w: w, h: 30 + (item.text.count > 15 ? 30 : 16))
            if item.priority > 0, placed.contains(where: { $0.intersects(rect) }) { continue }
            placed.append(rect)
            shown.insert(item.id)
        }
        return shown
    }
}
