import Foundation

/// A map region as plain numbers (centre and spans in degrees), so the framing maths runs on the Mac under
/// `swift test` with no MapKit. The app converts it to `MKCoordinateRegion`.
public struct GeoRegion: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var latitudeDelta: Double
    public var longitudeDelta: Double

    public init(latitude: Double, longitude: Double, latitudeDelta: Double, longitudeDelta: Double) {
        self.latitude = latitude; self.longitude = longitude
        self.latitudeDelta = latitudeDelta; self.longitudeDelta = longitudeDelta
    }

    /// Metres per degree at this latitude (spherical approximation: framing needs the ratio, not survey accuracy).
    private var metresPerDegreeLatitude: Double { 111_132 }
    private var metresPerDegreeLongitude: Double { 111_320 * cos(latitude * .pi / 180) }

    public var widthMetres: Double { longitudeDelta * metresPerDegreeLongitude }
    public var heightMetres: Double { latitudeDelta * metresPerDegreeLatitude }

    /// The smallest region around the same centre that contains this one and has the shape of a view
    /// `viewWidth` by `viewHeight` points. Showing it needs no fitting by the map, so the same points and the
    /// same view size always give the same picture, whatever order the layout and the data arrived in.
    public func fitted(toViewWidth viewWidth: Double, height viewHeight: Double) -> GeoRegion {
        guard viewWidth > 0, viewHeight > 0, widthMetres > 0, heightMetres > 0 else { return self }
        let viewAspect = viewWidth / viewHeight
        var out = self
        if widthMetres / heightMetres > viewAspect {
            // Wider than the view: keep the width, add height.
            out.latitudeDelta = (widthMetres / viewAspect) / metresPerDegreeLatitude
        } else {
            // Taller than the view: keep the height, add width.
            out.longitudeDelta = (heightMetres * viewAspect) / metresPerDegreeLongitude
        }
        return out
    }
}
