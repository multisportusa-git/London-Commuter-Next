import Application
import Domain
import SwiftUI

/// The trip screen in a theme (S5 design section 1 + plan decision 4): the Chassis lays out the slots in the order
/// `TripScreenModel.slots` gives and each comes from the theme's `TripSkins`. Above the effective text-size limit
/// (`Template.textLimit`: the template's own for a screen it renders, else the theme's), with
/// no theme, or with a theme that has no `TripSkins`, the Chassis default layout draws the trip (AR3). High Contrast
/// resolves the tokens to the solid pair before any skin sees them. The host never holds the session: the model comes
/// down, intents go up through `send`. nil is no trip at all. While the app is locked its controls are disabled and
/// pull-to-refresh does nothing (scrolling still works). A template's trip renderer (ADR-032) arranges the slot views the
/// Chassis built when the theme has `TripSkins`; a renderer that draws every trip slot itself (Line, P1) is used even when
/// the theme has none. With neither, the Chassis default layout draws the trip.
public struct TripScreen: View {
    let model: TripScreenModel?
    let send: (Intent) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.solidContrast) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisAppearanceChoice) private var appearance
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.appLock) private var lock
    @Environment(\.template) private var template
    @Environment(\.chassisMapFeed) private var mapFeed
    /// Which stop is open (Change 231): one per trip screen, read by every template's rows and by the map.
    @State private var stops = StopExpansionController()

    public init(model: TripScreenModel?, send: @escaping (Intent) -> Void) {
        self.model = model
        self.send = send
    }

    public var body: some View {
        let m = model ?? TripScreenModel.make(nil)
        content(m)
            .environment(\.stopExpansion, stops)
            // A new leg, a reroute or the end of the trip: an open stop the list no longer has closes.
            .onChange(of: m.stopKeys) { _, keys in stops.reconcile(keys: keys) }
    }

    @ViewBuilder private func content(_ m: TripScreenModel) -> some View {
        // A theme draws the trip when it has TripSkins, or (P1) when the template has a trip renderer of its own: Line
        // draws every trip slot itself, so a theme with no TripSkins (Wayfinder) still gets Line's trip. Commuter has
        // no renderer, so for it nothing changes: no TripSkins still means the Chassis layout.
        // Change 248: the theme's tokens and TripSkins at every size; above the limit only the template's renderer (and
        // its ground) gives way to the skins in the model's order. With neither skins nor a renderer that may draw, the
        // Chassis default layout.
        let arranged = theme.map { typeSize <= template.textLimit(template.trip, theme: $0) } ?? false
        if let theme, theme.trip != nil || (arranged && template.trip.screen != nil) {
            // The trip's actions are already disabled while locked (TripActionButton); the context's send is gated too,
            // as on every Chassis screen (ADR-032), so a template renderer's controls can't act either.
            let ctx = ChassisLockGate.context(tokens: theme.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, typeSize: typeSize, appearance: appearance), send: send, lock: lock)
            ChassisScroll(isStatic: staticLayout, bringIntoView: TripScrollTarget.slot(for: m)) {
                VStack(spacing: 0) {
                    // Change 227: the service notices, above whatever the template arranges (every template and theme).
                    // Nothing at all is added when there are none, so the screen is laid out exactly as before.
                    if !m.notices.isEmpty {
                        ServiceNoticeSlot(m.notices, tokens: ctx.tokens)
                            .padding(.horizontal, Space.l)
                            .padding(.top, Space.s)
                            .chassisLockGated(lock)
                    }
                    if arranged, let screen = template.trip.screen {
                        // The theme's slot views, or none when it has no TripSkins (the renderer draws the slots itself).
                        // Inside the lock gate like board, platform and find (the actions already gate themselves; this also
                        // disables anything else a renderer draws as a control, and adds the inert hint).
                        screen(m, ctx, (theme.trip.map { Self.slotViews(m, skins: $0, ctx: ctx) } ?? TripSlotViews(ordered: [])).placing(map: map(ctx)))
                            .chassisLockGated(lock)
                    } else if let skins = theme.trip {
                        // R338: a template that places the map (Commuter, Traveler above its text limit) gets it as a band
                        // on a live trip only; no feed, no band, nothing moves. B-3 tile 1: the tile sits directly under the
                        // route header (I'm on under it) and the caption lines close the page, under the live line.
                        let band = template.placesMap && m.isActive ? map(ctx) : nil
                        let drawn = m.slots.filter { skins.skin(for: $0) != nil }
                        let anchor = band == nil ? nil : TripMapBand.topAnchor(in: drawn)
                        let last = band == nil ? nil : drawn.last
                        VStack(alignment: .leading, spacing: Space.m) {
                            ForEach(m.slots, id: \.self) { slot in
                                if let skin = skins.skin(for: slot) {
                                    if let band, slot == anchor || slot == last {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Self.placed(skin(m, ctx), slot)
                                            if slot == anchor {
                                                TripMapBand(map: band, tokens: ctx.tokens)
                                                TripMapBelow(tokens: ctx.tokens)
                                            }
                                            if slot == last { TripMapCaptions(tokens: ctx.tokens) }
                                        }
                                        .id(slot)
                                    } else {
                                        Self.placed(skin(m, ctx), slot).id(slot)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.vertical, Space.s)
                    }
                }
            }
            .background(ChassisGround(ground: arranged ? template.trip.ground : nil, ctx: ctx, solid: solid).ignoresSafeArea())
            .refreshable { if TripActionGate.isEnabled(lock) { send(.trip(.refresh)) } }
            .chassisA11yOverride()
            .chassisAnimation(.default, value: m.phase)
        } else {
            TripChassisView(model: m, send: send)
        }
    }

    /// The map a template may place: the feed's, in this theme's tokens. nil with no feed (and no model, the map is empty).
    @MainActor private func map(_ ctx: SlotContext) -> AnyView? {
        mapFeed.map { AnyView(ChassisMap(feed: $0, tokens: ctx.tokens)) }
    }

    /// The trip's slot views in the theme's skins, in the model's order (only the slots it asks for), each reporting
    /// its `SlotID`.
    @MainActor public static func slotViews(_ m: TripScreenModel, skins: TripSkins, ctx: SlotContext) -> TripSlotViews {
        TripSlotViews(ordered: m.slots.compactMap { slot in
            skins.skin(for: slot).map { (slot: slot, view: AnyView(placed($0(m, ctx), slot).id(slot))) }
        })
    }

    /// Where the Chassis places a theme skin: it reports its slot and, for a slot with an ID of its own (`A11yID.slot`), a
    /// container carrying that ID (the skin's children keep theirs).
    @MainActor @ViewBuilder private static func placed<V: View>(_ view: V, _ slot: SlotID) -> some View {
        if let id = A11yID.slot(slot) {
            view.reportsSlot(slot).accessibilityElement(children: .contain).a11yID(id)
        } else {
            view.reportsSlot(slot)
        }
    }
}
