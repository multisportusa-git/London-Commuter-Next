import Application
import Presentation
import SwiftUI

// TemplateTraveler (presentation brief P7, ADR-023, ADR-024 point 4, ADR-033 PR 3): map first. The live map is the
// ground: what the rider must read first above it, a sheet with the rest of the screen under it. Where a screen has no map (a
// board before its station has a place, a trip with no map feed or no line yet, find), there is no band: the screen is
// its slots in order, never a blank map (Group A spec 6.7). The deck's platform track diagram is not drawn: platform
// positions have no source (Group A spec, Change 223).
//
// Traveler is STRUCTURE only (ADR-032): it arranges the slot views the Chassis built in the theme's own skins, so every
// word, state, direction and control is the theme's, and Traveler × Wayfinder / Convoy / Grid is each theme's tokens
// (plus any override the theme adds) over this one arrangement. A theme with no `TripSkins` gets the Commuter template's
// token-driven trip renderers (`CommuterRenderers.trip`), so the trip is never blank. The target declares
// CommuterChassis, CommuterCopy and TemplateCommuter and nothing else (F1: no template reaches CommuterData), writes no
// word, hex, system font or stored value (F2), and adds no gesture, timer, state or scroll reader: the sheet moves only
// with the Chassis scroll, so the lock (only ScrollView pans pass) holds it, and the map is the Chassis's own host.

public enum TemplateTraveler {
    @MainActor public static let template = Template(
        id: .traveler,
        board: ScreenTemplate(screen: { model, ctx, slots in
            AnyView(TravelerBoardView(model: model, ctx: ctx, slots: slots))
        }),
        platform: ScreenTemplate(screen: { models, ctx, slots in
            AnyView(TravelerPlatformView(models: models, ctx: ctx, slots: slots))
        }),
        find: ScreenTemplate(screen: { _, ctx, slots in
            AnyView(TravelerFindView(ctx: ctx, slots: slots))
        }),
        trip: ScreenTemplate(screen: { model, ctx, slots in
            AnyView(TravelerTripView(model: model, ctx: ctx, slots: slots))
        }),
        placesMap: true)
    // No `maxDynamicType`: above the theme's own limit the theme's skins draw in one column, as in Commuter (a map with a
    // sheet has no sensible layout at the accessibility sizes).
}
