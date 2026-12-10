import Application
import Presentation
import SwiftUI
import TemplateCommuter

// The four Traveler arrangements. Each takes the slot views the Chassis built (each nil when the visibility rules hide
// it), places them on the sheet host and adds nothing but the ground: no word, no control, no state.

// MARK: Trip

/// The trip, map first. With a map: what the rider must read first above it, the rest of the trip on the sheet under it.
/// On a calm, live trip that is the next stop alone (the line a rider glances at while the map shows where they are).
/// Otherwise it is the trip's header and its instruction (an alert, a proposal, "End this trip?"), and, when the data is
/// not live, the footer's state words, so a stale, lost, offline or timetable trip never shows a clock time at the top
/// as if live (review 1 MUST 2). Without a map (no feed, no model yet, an ended trip) the trip is drawn in the model's
/// order with no band (ADR-033: "No map at runtime: trip screen drawn without it").
struct TravelerTripView: View {
    let model: TripScreenModel
    let ctx: SlotContext
    let slots: TripSlotViews
    @Environment(\.chassisMapFeed) private var feed

    var body: some View {
        let views = TravelerTrip.views(model, ctx: ctx, slots: slots)
        // The map view is kept only on a live trip: an ended one keeps no MKMapView, token or refresh running (F9).
        let map = model.isActive ? slots.map : nil
        let showsMap = map != nil && feed?.map != nil
        let layout = TravelerTrip.layout(views.slots, hasMap: showsMap, settled: TravelerTrip.isSettled(model))
        TravelerSheetHost(
            ctx: ctx,
            map: map,
            showsMap: showsMap,
            top: layout.top.compactMap { id in views[id].map { TravelerPiece(id: id, view: $0) } },
            sheet: layout.sheet.compactMap { id in views[id].map { TravelerPiece(id: id, view: $0) } })
    }
}

enum TravelerTrip {
    /// The theme's trip slot views; for a theme with no `TripSkins` (the host then passes none), the Commuter template's
    /// token-driven renderers in the theme's tokens, so a Traveler trip is never blank. (A theme WITH TripSkins whose skins
    /// draw none of the model's slots would also get these: no such theme exists, and it is still never blank.)
    @MainActor static func views(_ model: TripScreenModel, ctx: SlotContext, slots: TripSlotViews) -> TripSlotViews {
        slots.ordered.isEmpty ? TripScreen.slotViews(model, skins: CommuterRenderers.trip, ctx: ctx) : slots
    }

    /// Live data and nothing to act on: calm (not "board now", "get off next", or an alert), no proposal, no question.
    static func isSettled(_ model: TripScreenModel) -> Bool {
        model.freshness.kind == .live && model.now.emphasis == .calm && model.now.proposal == nil && model.now.question == nil
    }

    /// Which slots go above the map and which on the sheet, from the slots the model asks for (in its order). Every slot
    /// asked for is placed exactly once (F4), and each group keeps the model's order.
    static func layout(_ slots: [SlotID], hasMap: Bool, settled: Bool) -> (top: [SlotID], sheet: [SlotID]) {
        guard hasMap else { return ([], slots) }
        let top: Set<SlotID> = settled ? [.tripNextStop] : [.tripHeader, .tripNow, .tripFooter]
        return (slots.filter { top.contains($0) }, slots.filter { !top.contains($0) })
    }
}

// MARK: Station Board

/// The board: the station's plate (boardHeader), the station's map when the Chassis built one (ADR-033 decision 5: from
/// `BoardModel.stationCoordinate`, which has no source yet, so none today), then the board on the sheet (tabs, filters,
/// state, the departures, the open row's calling points, messages, footer: the Chassis's visibility rules decide which).
/// The deck's track diagram is not drawn: platform positions have no source (Group A spec, Change 223).
struct TravelerBoardView: View {
    let model: BoardModel
    let ctx: SlotContext
    let slots: BoardSlotViews

    var body: some View {
        TravelerSheetHost(
            ctx: ctx,
            map: slots.map,
            showsMap: slots.map != nil,
            top: [TravelerPiece(id: .boardHeader, view: slots.boardHeader)],
            sheet: ([(.boardTabs, slots.boardTabs), (.boardFilters, slots.boardFilters), (.states, slots.states), (.board, slots.board),
                     (.callingPoints, slots.callingPoints), (.boardMessages, slots.boardMessages), (.boardFooter, slots.boardFooter)]
                    as [(SlotID, AnyView?)]).compactMap { id, v in v.map { TravelerPiece(id: id, view: $0) } })
    }
}

// MARK: Platform Board

/// One platform: its state line and indicator. The platform board has no place of its own to map.
struct TravelerPlatformView: View {
    let models: PlatformScreenModels
    let ctx: SlotContext
    let slots: PlatformSlotViews

    var body: some View {
        TravelerSheetHost(
            ctx: ctx,
            map: nil,
            showsMap: false,
            top: [],
            sheet: ([(.states, slots.states), (.platformHero, slots.platformHero)] as [(SlotID, AnyView?)])
                .compactMap { id, v in v.map { TravelerPiece(id: id, view: $0) } })
    }
}

// MARK: Find a board

/// Find has no place to map (its model carries none): the title, the search field and the list, with no band.
struct TravelerFindView: View {
    let ctx: SlotContext
    let slots: FindSlotViews

    var body: some View {
        TravelerSheetHost(ctx: ctx, map: nil, showsMap: false, top: [],
                          sheet: [TravelerPiece(id: .screenTitle, view: slots.screenTitle), TravelerPiece(id: .search, view: slots.search),
                                  TravelerPiece(id: .stationList, view: slots.stationList)])
    }
}
