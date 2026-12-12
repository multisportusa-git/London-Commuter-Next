import Application
import Presentation
import SwiftUI

/// One slot view the sheet host places, keyed by its slot so its identity (VoiceOver focus, any state a skin keeps)
/// follows the slot, not its position, when another slot comes or goes.
struct TravelerPiece: Identifiable {
    let id: SlotID
    let view: AnyView
}

/// The sheet host (ADR-024 point 4; ADR-033: "ADR-024's sheet host lands with P7, in TemplateTraveler"). Top to bottom:
/// the slots that must be read first (`top`), the map (ADR-033's `map` view: the Chassis host, with its Re-centre button
/// and its position-source line, which nothing here covers), and the sheet: the rest of the slots on the theme's ground,
/// top corners rounded, with a grabber. With no map to show there is no band and no sheet chrome: the slots one after
/// another, never a blank map.
///
/// While the screen can have a map, the map view stays in the same place in the hierarchy, shown or not: it is what asks
/// the trip session to work the map out (its placing token), so while the model is nil (before the line loads, a
/// National Rail leg) it is kept at no height, and it grows when the model comes. VoiceOver reads the map after the
/// sheet (Group A 6.8): the trip's words first.
///
/// It keeps no state and adds no gesture, timer or scroll reader: the "sheet" moves with the Chassis scroll, the one pan
/// the lock lets through, and the map holds itself still under the lock gate. The grabber is decoration (accessibility
/// hidden). The sheet's edge is along its top (the rounded corners and the straight edge between them) only: the theme's own
/// `shape.outline` when it declares one (Convoy), the solid foreground under High Contrast / Reduce Transparency
/// (`material == .solid`), else a soft shadow; an outline replaces the shadow.
struct TravelerSheetHost: View {
    let ctx: SlotContext
    /// The Chassis's map view; nil when the app supplies no map feed or the screen has no map at all.
    let map: AnyView?
    /// Whether the map has something to show now.
    let showsMap: Bool
    /// Above the map: what the rider must read first.
    let top: [TravelerPiece]
    let sheet: [TravelerPiece]

    /// The map's height (with its source line): the map is the screen's ground, so it takes most of a phone's first
    /// screen while the sheet's first slot stays in view under it. (A `map.*` token in the Group A follow-up.)
    static let mapHeight: CGFloat = 340
    /// B-3 tile 1: Expand doubles the ground in place.
    static let expandedMapHeight: CGFloat = 680

    /// K83C (M0-P9-T-1): what the sheet's end keeps clear below its last control: the home indicator's inset (34 pt) and a little,
    /// where a tap does not arrive, so scrolled to the end the last button is whole and tappable.
    static let bottomClearance: CGFloat = 44

    var body: some View {
        let drawsMap = showsMap && map != nil
        // B-3 tile 1: the caption lines go directly after the footer piece ("Live / Updated"), in whichever group holds it;
        // with no footer piece they stay at the sheet's foot.
        let captions: AnyView? = drawsMap ? AnyView(TripMapCaptions(tokens: ctx.tokens)) : nil
        let footerInTop = top.contains { $0.id == .tripFooter }
        let footerInSheet = sheet.contains { $0.id == .tripFooter }
        VStack(alignment: .leading, spacing: 0) {
            if !top.isEmpty {
                VStack(alignment: .leading, spacing: Space.m) {
                    ForEach(top) { piece in
                        piece.view
                        if footerInTop, piece.id == .tripFooter, let captions { captions }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .accessibilitySortPriority(2)
            }
            if let map {
                TripMapExpandHost(map: map, shows: drawsMap, height: Self.mapHeight, expandedHeight: Self.expandedMapHeight)
                    .clipped()
                    .accessibilityHidden(!drawsMap)
                    .accessibilitySortPriority(0)
                // The map is the ground, so I'm on (and the passed-stop prompt) hang right under it, as before they did in its frame.
                // Side margins Space.l; 12 pt above and below, the sheet's card spacing (TripMapBelow's own Space.s top + Space.m - Space.s, Space.m below).
                if drawsMap {
                    TripMapBelow(tokens: ctx.tokens)
                        .padding(.horizontal, Space.l)
                        .padding(.top, Space.m - Space.s)
                        .padding(.bottom, Space.m)
                        .accessibilitySortPriority(0)
                }
            }
            TravelerSheet(ctx: ctx, chrome: drawsMap, content: sheet,
                          trailing: footerInTop ? nil : captions,
                          trailingAfter: footerInSheet ? .tripFooter : nil)
                .accessibilitySortPriority(1)
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sheet: the slots on the theme's ground. With `chrome` (under a map) its top corners are rounded to the theme's
/// large radius, with a grabber and an edge: the theme's sticker outline when it declares one (Convoy: 2.5 pt ink, no
/// shadow, Group A traveler-convoy.md), an outline in the solid foreground when solid, else a soft shadow; without
/// `chrome`, the slots are simply laid out.
struct TravelerSheet: View {
    let ctx: SlotContext
    let chrome: Bool
    let content: [TravelerPiece]
    /// B-3 tile 1: the map's caption lines (nil: none): directly after the piece `trailingAfter` names, else at the foot of
    /// the sheet under the last slot.
    var trailing: AnyView? = nil
    var trailingAfter: SlotID? = nil

    var body: some View {
        let tokens = ctx.tokens
        let solid = tokens.material == .solid
        // The edge: the theme's own outline, else the solid foreground when solid; either replaces the shadow.
        let edge: ShapeOutline? = tokens.shape.outline ?? (solid ? ShapeOutline(width: max(1, tokens.shape.stroke), color: tokens.colors.textPrimary) : nil)
        let shape = UnevenRoundedRectangle(topLeadingRadius: tokens.shape.radiusL, topTrailingRadius: tokens.shape.radiusL)
        VStack(alignment: .leading, spacing: Space.m) {
            if chrome {
                Capsule().fill(tokens.colors.separator)
                    .frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            ForEach(content) { piece in
                piece.view
                if let trailing, let after = trailingAfter, piece.id == after { trailing }
            }
            if let trailing, trailingAfter == nil { trailing }
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
        .padding(.bottom, chrome ? Space.l + TravelerSheetHost.bottomClearance : Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if chrome {
                shape.fill(tokens.colors.background)
                    .shadow(color: edge == nil ? tokens.colors.textPrimary.opacity(0.18) : .clear, radius: 10, y: -2)
                    .overlay(alignment: .top) {
                        // The top edge only (Group A: "along the top edge"): the stroke is cut below the corner arcs. Inset by
                        // half its width, so the whole width is inside the sheet (a centred stroke lost its outer half to the cut).
                        if let edge {
                            shape.inset(by: edge.width / 2).stroke(edge.color, lineWidth: edge.width)
                                .mask(alignment: .top) { Rectangle().frame(height: tokens.shape.radiusL + edge.width) }
                        }
                    }
            }
        }
    }
}
