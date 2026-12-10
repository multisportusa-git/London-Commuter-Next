import Application
import SwiftUI

/// B-3 tile 1: the one owner of the map tile's Expand state. A column template (via `TripMapBand`) or the map-first sheet
/// host (Traveler) hands the Chassis's map view here and says how tall the tile is and how tall it grows; the state, the
/// binding the map's Expand control writes, and the height it gives live here and nowhere else, so no template keeps a copy.
/// Held here so a live update or a scroll never collapses the tile. With `shows` false the tile takes no height (no model yet:
/// the map view stays in place so it keeps asking the session to work one out).
public struct TripMapExpandHost: View {
    let map: AnyView
    let shows: Bool
    let height: CGFloat
    let expandedHeight: CGFloat
    @State private var expanded = false

    public init(map: AnyView, shows: Bool, height: CGFloat, expandedHeight: CGFloat) {
        self.map = map
        self.shows = shows
        self.height = height
        self.expandedHeight = expandedHeight
    }

    public var body: some View {
        map
            .environment(\.chassisMapExpanded, $expanded)
            .accessibilityElement(children: .contain)
            .a11yID(A11yID.tripMapTile)
            .frame(maxWidth: .infinity)
            .frame(height: shows ? (expanded ? expandedHeight : height) : 0)
    }
}
