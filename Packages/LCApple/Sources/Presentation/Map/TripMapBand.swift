import Application
import SwiftUI

// R338 (JB, 20 Oct 21:2x): the map a column template places in its trip (Line; the Chassis's own column). Traveler makes the map the
// screen's ground; they keep the list as the screen and give the map one band, after what to do now and
// before the stops, on a live trip only. The band is the Chassis's own map (`ChassisMap`: the host, the glide, follow,
// Re-centre, the lock), framed in the theme's tokens: its medium radius and its plate outline (Convoy's sticker edge),
// else a hairline in the separator role (the solid foreground under High Contrast). With no model (no GPS fix, a National
// Rail leg, the leg's line not loaded) the band takes no room at all: the screen is drawn exactly as without a map, and the
// map view stays in place so it keeps asking the session to work one out (ADR-033 failure table).

public struct TripMapBand: View {
    /// The band's height with its source line: about a third of a phone's first screen, so what to do now stays above it
    /// and the first stops below it at the largest text sizes. (Traveler's ground is 340.)
    public static let height: CGFloat = 240
    /// B-3 tile 1: Expand grows the tile to this in place (header stays, the page still scrolls, I'm on stays under it).
    public static let expandedHeight: CGFloat = 480

    let map: AnyView
    let tokens: ThemeTokens
    /// The space above the band while it shows (the column's own spacing); none while it does not.
    let gap: CGFloat
    @Environment(\.chassisMapFeed) private var feed

    public init(map: AnyView, tokens: ThemeTokens, gap: CGFloat = Space.m) {
        self.map = map
        self.tokens = tokens
        self.gap = gap
    }

    /// Whether the band has something to draw: a feed with a model now.
    @MainActor public static func shows(_ feed: (any ChassisMapFeed)?) -> Bool { feed?.map != nil }

    /// The trip slot the band follows in a template that lays out the slots in the model's order (the Chassis's column): the vehicle
    /// when there is one, else what to do now. nil (no band) on a trip with neither: an ended or closed trip, no trip.
    public static func anchor(in slots: [SlotID]) -> SlotID? {
        [SlotID.tripVehicle, .tripNow].first { slots.contains($0) }
    }

    /// B-3 tile 1: where a column template that lays out the slots in the model's order puts the tile: directly under the
    /// route header (`slots` = the slots it draws), else at the top. nil with no slot at all.
    public static func topAnchor(in slots: [SlotID]) -> SlotID? {
        slots.contains(.tripHeader) ? .tripHeader : slots.first
    }

    public var body: some View {
        let shows = Self.shows(feed)
        let solid = tokens.material == .solid
        let edge = tokens.shape.outline ?? ShapeOutline(width: max(1, tokens.shape.stroke),
                                                        color: solid ? tokens.colors.textPrimary : tokens.colors.separator)
        let shape = RoundedRectangle(cornerRadius: tokens.shape.radiusM, style: .continuous)
        TripMapExpandHost(map: map, shows: shows, height: Self.height, expandedHeight: Self.expandedHeight)
            .clipShape(shape)
            .overlay { if shows { shape.strokeBorder(edge.color, lineWidth: edge.width) } }
            #if canImport(UIKit)
            .overlay(alignment: .leading) { if shows { MapScrollDeadZone().frame(width: MapDeadZone.edgeWidth) } }
            .overlay(alignment: .trailing) { if shows { MapScrollDeadZone().frame(width: MapDeadZone.edgeWidth) } }
            #endif
            .padding(.top, shows ? gap : 0)
            .accessibilityHidden(!shows)
    }
}

/// B-3 tile 1: the prompt and I'm on button, directly under the tile (the same feed as the tile's, which alone places the map).
/// Takes no room while there is nothing to show.
public struct TripMapBelow: View {
    let tokens: ThemeTokens
    @Environment(\.chassisMapFeed) private var feed

    public init(tokens: ThemeTokens) { self.tokens = tokens }

    public var body: some View {
        if let feed { ChassisMap(feed: feed, tokens: tokens, part: .below) }
    }
}

/// B-3 tile 1: the position-source lines for the foot of the page, directly below "Live / Updated". Takes no room while
/// there is no map.
public struct TripMapCaptions: View {
    let tokens: ThemeTokens
    @Environment(\.chassisMapFeed) private var feed

    public init(tokens: ThemeTokens) { self.tokens = tokens }

    public var body: some View {
        if let feed { ChassisMap(feed: feed, tokens: tokens, part: .captions) }
    }
}
