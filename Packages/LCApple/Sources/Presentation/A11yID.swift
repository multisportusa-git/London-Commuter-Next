import Application
import Domain
import SwiftUI

// Stable accessibility identifiers for the click-through (step K, KD, 20 Oct). WDA / Appium reach a control by
// `accessibilityIdentifier`, never by copy: a label carries {placeholders} and changes with data. An id is lowercase,
// dot-separated, never shown and never spoken, so it changes no look and no VoiceOver label. One id per control, the
// same in every template and theme (the intent is the same; only the skin differs). A per-row id appends the row's own
// id. `A11yIDTests` reads this file and the Sources tree: every id is well formed, unique, and used by a control.

public enum A11yID {
    // App shell (inventory S01-S05)
    public static let tabStations = "tab.stations"
    public static let tabBoard = "tab.board"
    public static let tabSettings = "tab.settings"
    public static let tabPlanner = "tab.planner"
    public static let tabCommute = "tab.commute"
    public static let tabOrderReset = "settings.tab-order.reset"
    public static func tabOrderUp(_ name: String) -> String { "settings.tab-order.up." + name }
    public static func tabOrderDown(_ name: String) -> String { "settings.tab-order.down." + name }
    public static let plannerFrom = "planner.from"
    public static let plannerTo = "planner.to"
    public static let plannerSearch = "planner.search"

    // Landing page (Q4) and its Settings page
    public static let landingSkip = "landing.skip"
    public static let landingSearch = "landing.search"
    public static let landingStart = "landing.start"
    public static let landingGo = "landing.go"
    public static func landingBubble(_ id: String) -> String { "landing.bubble." + id }
    public static let landingGreetingField = "landing.greeting-field"
    public static func landingMoveUp(_ id: String) -> String { "landing.move-up." + id }
    public static func landingMoveDown(_ id: String) -> String { "landing.move-down." + id }
    public static let landingReset = "landing.reset"
    public static let landingBubbleName = "landing.bubble-name"
    public static let landingAddPlaceField = "landing.add-place-field"
    public static let landingAddPlace = "landing.add-place"

    // Commute tab (C01-C08)
    public static let commuteEditPlaces = "commute.edit-places"
    public static let commuteFlip = "commute.flip"
    public static let commuteEndTrip = "commute.end-trip"
    public static let commuteTrack = "commute.track"
    public static let commuteChooseJourney = "commute.choose-journey"
    public static let commuteGoElsewhere = "commute.go-elsewhere"
    public static func commuteDeparture(_ rowID: String) -> String { "commute.departure." + rowID }
    public static func noticeRow(_ id: String) -> String { "notice.row." + id }
    public static func noticeLink(_ id: String) -> String { "notice.link." + id }
    public static func noticeReadMore(_ id: String) -> String { "notice.readmore." + id }

    // Board (B01-B09)
    public static let boardSearch = "board.search"
    public static let boardTabs = "board.tabs"
    public static func boardTab(_ name: String) -> String { "board.tab." + name }
    public static func boardFilter(_ name: String) -> String { "board.filter." + name }
    public static func boardRow(_ rowID: String) -> String { "board.row." + rowID }
    public static func boardStops(_ rowID: String) -> String { "board.stops." + rowID }
    public static func boardPlatform(_ platform: String) -> String { "board.platform." + platform }
    /// The Widget board style's "All 14 departures" / "Show fewer".
    public static let boardShowAll = "board.show-all"
    public static let boardRefresh = "board.refresh"
    public static let boardRetry = "board.retry"
    public static let boardPlatformBack = "board.platform-back"

    // Find a board (F01-F02)
    public static let findField = "find.field"
    public static func findResult(_ stationID: String) -> String { "find.result." + stationID }

    // Near me (N01-N12)
    public static func nearMeMode(_ name: String) -> String { "nearme.mode." + name }
    public static func nearMeFilter(_ name: String) -> String { "nearme.filter." + name }
    public static let nearMeFilterClear = "nearme.filter.clear"
    public static let nearMeEmptyNearest = "nearme.empty-nearest"
    public static let nearMeSearchHere = "nearme.search-here"
    public static let nearMeLocate = "nearme.locate"
    public static let nearMeStatus = "nearme.status"
    public static let nearMeBackToYou = "nearme.back-to-you"
    public static func nearMeMarker(_ id: String) -> String { "nearme.marker." + id }
    public static let nearMeOpenBoard = "nearme.open-board"
    public static func nearMeDetour(_ name: String) -> String { "nearme.detour." + name }
    public static func nearMeRow(_ id: String) -> String { "nearme.row." + id }
    public static func nearMeRemove(_ id: String) -> String { "nearme.remove." + id }

    // Settings hub and Look (T02-T0G, T52-T53)
    public static func settingsRow(_ name: String) -> String { "settings." + name }
    public static func lookTemplate(_ name: String) -> String { "look.template." + name }
    public static func lookTheme(_ name: String) -> String { "look.theme." + name }

    public static let shopBuy = "shop.buy"
    public static let shopRestore = "shop.restore"
    public static func lookGlyphs(_ name: String) -> String { "look.glyphs." + name }

    // Trip (TP01-TP11)
    public static let tripBack = "trip.back"
    public static func tripAction(_ name: String) -> String { "trip.action." + name }
    public static func tripStops(_ key: String) -> String { "trip.stops." + key }
    public static let tripInProgress = "trip.in-progress"
    // B-3 tile 1 (20261105-SR-53): the map tile, its two glyphs (Re-centre replaces `trip.recentre`), I'm on, the footer lines
    public static let tripMapTile = "trip.map.tile"
    public static let tripMapRecentre = "trip.map.recentre"
    public static let tripMapExpand = "trip.map.expand"
    public static let tripMapPrimaryAction = "trip.map.primary-action"
    public static let tripFooterLive = "trip.footer.live"
    public static let tripFooterProviderNotice = "trip.footer.provider-notice"
    /// The ID the Chassis gives a theme-skinned slot where it places the slot (a part a template draws itself sets its own).
    public static func slot(_ slot: SlotID) -> String? {
        switch slot {
        case .tripFooter: return tripFooterLive
        default: return nil
        }
    }

    // Pill, replacement question, lock (P01-P05, L02)
    public static let pillOpen = "pill.open"
    public static let pillClose = "pill.close"
    public static let pillConfirmEnd = "pill.confirm-end"
    public static let pillKeep = "pill.keep"
    public static let replaceEnd = "replace.end"
    public static let replaceKeep = "replace.keep"
    public static let startFailedOK = "trip.start-failed.ok"
    public static let overlayTripBack = "overlay.trip-back"
    public static let lockUnlock = "lock.unlock"
    // The new layer's own lock control (G4): Board, Platform, trip screen
    public static let boardLock = "board.lock"
    public static let boardPlatformLock = "board.platform-lock"
    public static let tripLock = "trip.lock"
    public static let commuteLock = "commute.lock"
    // KU (JB 21 Oct 10:1x: "the lock works EVERYWHERE"): Stations (Near me) and Settings
    public static let stationsLock = "stations.lock"
    public static let settingsLock = "settings.lock"
}

extension View {
    /// Tags a control for UI automation. Not read aloud, not drawn.
    public func a11yID(_ id: String) -> some View { accessibilityIdentifier(id) }
}

extension BoardFilter {
    /// The id tail for a chip: "all", "platform-3", "operator-southeastern".
    public var a11yKey: String {
        func slug(_ s: String) -> String {
            let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
            return parts.isEmpty ? "x" : parts.joined(separator: "-")
        }
        switch self {
        case .all: return "all"
        case .platform(let p): return "platform-" + slug(p)
        case .operatorName(let o): return "operator-" + slug(o)
        }
    }
}
