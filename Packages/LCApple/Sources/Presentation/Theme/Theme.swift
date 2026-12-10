import Application
import Domain
import SwiftUI

/// What a skin receives besides its model: the theme's tokens, already
/// resolved for High Contrast, and how to send an intent (ADR-005, ADR-006).
public struct SlotContext {
    public let tokens: ThemeTokens
    public let send: (Intent) -> Void

    public init(tokens: ThemeTokens, send: @escaping (Intent) -> Void) {
        self.tokens = tokens
        self.send = send
    }
}


/// One skin per slot, erased to `AnyView` at the slot edge only (ADR-005).
public struct BoardSkins {
    public typealias Skin<M> = @MainActor (M, SlotContext) -> AnyView

    public var boardHeader: Skin<BoardModel>
    public var boardTabs: Skin<BoardModel>
    public var boardFilters: Skin<BoardModel>?
    public var board: Skin<BoardModel>
    public var callingPoints: Skin<BoardModel>?
    /// P2-B-3: the `board` skin opens an expanded row's calling points itself, directly under that row, so the host adds no
    /// `callingPoints` slot below the board (it would repeat them away from their row). The `callingPoints` skin stays, for the
    /// platform-free views that draw the card alone (Theme Lab).
    public var callingPointsInline = false
    public var boardMessages: Skin<BoardModel>?
    public var boardFooter: Skin<BoardModel>
    public var states: Skin<BoardModel>
    public var platformHero: Skin<PlatformViewModel>
    public var screenTitle: Skin<FindBoardModel>
    public var search: Skin<FindBoardModel>
    public var stationList: Skin<FindBoardModel>

    public init(
        boardHeader: @escaping Skin<BoardModel>, boardTabs: @escaping Skin<BoardModel>, boardFilters: Skin<BoardModel>?,
        board: @escaping Skin<BoardModel>, callingPoints: Skin<BoardModel>?, boardMessages: Skin<BoardModel>?,
        boardFooter: @escaping Skin<BoardModel>, states: @escaping Skin<BoardModel>,
        platformHero: @escaping Skin<PlatformViewModel>, screenTitle: @escaping Skin<FindBoardModel>,
        search: @escaping Skin<FindBoardModel>, stationList: @escaping Skin<FindBoardModel>
    ) {
        self.boardHeader = boardHeader; self.boardTabs = boardTabs; self.boardFilters = boardFilters
        self.board = board; self.callingPoints = callingPoints; self.boardMessages = boardMessages
        self.boardFooter = boardFooter; self.states = states; self.platformHero = platformHero
        self.screenTitle = screenTitle; self.search = search; self.stationList = stationList
    }

    /// Which slots this theme draws (Theme Lab completeness, F4).
    public var drawn: Set<SlotID> {
        var s: Set<SlotID> = [.boardHeader, .boardTabs, .board, .boardFooter, .states, .platformHero, .screenTitle, .search, .stationList]
        if boardFilters != nil { s.insert(.boardFilters) }
        if callingPoints != nil { s.insert(.callingPoints) }
        if boardMessages != nil { s.insert(.boardMessages) }
        return s
    }
}

/// The trip screen's skins (cycle 1 trip contract; PR-B supplies Wireframe's, then Wayfinder's). Every slot is
/// required: a theme that draws trips draws all seven; the Chassis shows a slot only when the model has it
/// (`TripScreenModel.slots`). Skins read the model only: no logic, no words of their own.
public struct TripSkins {
    public typealias Skin<M> = @MainActor (M, SlotContext) -> AnyView

    public var tripHeader: Skin<TripScreenModel>
    public var tripNow: Skin<TripScreenModel>
    public var tripVehicle: Skin<TripScreenModel>
    public var tripProgress: Skin<TripScreenModel>
    public var tripNextStop: Skin<TripScreenModel>
    public var tripETA: Skin<TripScreenModel>
    public var tripFooter: Skin<TripScreenModel>

    public init(
        tripHeader: @escaping Skin<TripScreenModel>, tripNow: @escaping Skin<TripScreenModel>,
        tripVehicle: @escaping Skin<TripScreenModel>, tripProgress: @escaping Skin<TripScreenModel>,
        tripNextStop: @escaping Skin<TripScreenModel>, tripETA: @escaping Skin<TripScreenModel>,
        tripFooter: @escaping Skin<TripScreenModel>
    ) {
        self.tripHeader = tripHeader; self.tripNow = tripNow; self.tripVehicle = tripVehicle
        self.tripProgress = tripProgress; self.tripNextStop = tripNextStop; self.tripETA = tripETA; self.tripFooter = tripFooter
    }

    public var drawn: Set<SlotID> { [.tripHeader, .tripNow, .tripVehicle, .tripProgress, .tripNextStop, .tripETA, .tripFooter] }
}

/// Immutable; its skins are main-actor closures, only ever called from
/// views, so sharing a `Theme` across isolation domains is safe.
public struct Theme: Identifiable, @unchecked Sendable {
    public let id: ThemeID
    /// The appearances the theme has its own tokens for (spec 1.3, ADR-026). A theme with one appearance is drawn in
    /// it in both light and dark mode.
    public let supports: Appearances
    /// The form the theme is shown in where no colour scheme is asked for: its Look swatch, Theme Lab's and the goldens'
    /// normal renders, `tokens` (KD, 21 Oct). A one-form theme's only form; a Day and Night theme says which is its own
    /// (Grid is a night theme with a Day form, so it stays dark in previews).
    public let primary: Appearance
    private let light: ThemeTokens
    private let dark: ThemeTokens
    public let skins: BoardSkins
    /// The trip screen's skins; nil until the theme supplies them (the Chassis default layout draws the trip).
    public let trip: TripSkins?
    /// Above this text size the Chassis accessible layout is used, in this
    /// theme's tokens (AR3).
    public let maxDynamicType: DynamicTypeSize
    /// The font files the theme ships in its target's resources (ADR-026). The Chassis registers them once, when a
    /// `Look` with this theme is made; a missing or bad file falls back to the system font of the same role.
    public let fonts: [ThemeFont]
    /// A cap on the text size at which a TEMPLATE's own renderers may draw this theme (P1b, ADR-032 addendum). A template
    /// can declare a limit above `maxDynamicType` (Line: every size); a theme whose fonts or tokens are not good that large
    /// sets this, and the effective limit is the lower of the two. nil: no cap (Wayfinder, Wireframe).
    public let maxDynamicTypeInTemplates: DynamicTypeSize?
    /// The theme's colours are its design (KY, Change 297; JB 22 Oct: "leave as designed"): buttons, the selected tab and marks
    /// are fixed theme colours the Palette's accent never reached, so Palette would only half-recolour it. The theme draws
    /// exactly as designed whatever Palette is stored, and Settings › Appearance greys the Palette out with `paletteNote`.
    /// The stored Palette is kept (switching to a theme that takes a Palette uses it again).
    public let keepsOwnColours: Bool

    /// Every slot this theme draws, across journeys (Theme Lab completeness, F4).
    public var drawn: Set<SlotID> { skins.drawn.union(trip?.drawn ?? []) }

    /// The theme's tokens in its primary form. Hosts draw with `tokens(for:)`, which follows the colour scheme.
    public var tokens: ThemeTokens { primary == .light ? light : dark }

    /// The colour scheme of the primary form.
    public var primaryScheme: ColorScheme { primary == .light ? .light : .dark }

    /// The tokens for `appearance`: the theme's own when it supports it, else its one appearance.
    public func tokens(for appearance: Appearance) -> ThemeTokens {
        supports.contains(appearance) ? (appearance == .light ? light : dark) : tokens
    }

    /// A theme with one appearance (Wayfinder and Wireframe are light themes), used in both light and dark mode.
    public init(id: ThemeID, tokens: ThemeTokens, skins: BoardSkins, maxDynamicType: DynamicTypeSize, trip: TripSkins? = nil,
                appearance: Appearance = .light, fonts: [ThemeFont] = [], maxDynamicTypeInTemplates: DynamicTypeSize? = nil,
                keepsOwnColours: Bool = false) {
        self.id = id
        self.keepsOwnColours = keepsOwnColours
        self.supports = Appearances(appearance)
        self.primary = appearance
        self.light = tokens
        self.dark = tokens
        self.skins = skins
        self.trip = trip
        self.maxDynamicType = maxDynamicType
        self.fonts = fonts
        self.maxDynamicTypeInTemplates = maxDynamicTypeInTemplates
    }

    /// A theme with a Day and a Night form (spec 10.2: Nightline, Prism): the colour scheme picks between them. `primary`
    /// is the form shown where no scheme is asked for (light unless the theme is a night theme first, like Grid).
    public init(id: ThemeID, light: ThemeTokens, dark: ThemeTokens, skins: BoardSkins, maxDynamicType: DynamicTypeSize,
                trip: TripSkins? = nil, fonts: [ThemeFont] = [], maxDynamicTypeInTemplates: DynamicTypeSize? = nil,
                primary: Appearance = .light, keepsOwnColours: Bool = false) {
        self.id = id
        self.keepsOwnColours = keepsOwnColours
        self.supports = .both
        self.primary = primary
        self.light = light
        self.dark = dark
        self.skins = skins
        self.trip = trip
        self.maxDynamicType = maxDynamicType
        self.fonts = fonts
        self.maxDynamicTypeInTemplates = maxDynamicTypeInTemplates
    }

    /// The tokens a Chassis host hands its skins: the appearance for `scheme`, resolved for High Contrast / Reduce
    /// Transparency (`solid`) and Reduce Motion.
    /// `appearance`: the rider's Palette and Font (`ThemeTokens.applying(_:)`), applied to the theme's own tokens before the
    /// large-text faces and High Contrast resolve (so High Contrast still wins over a palette accent).
    /// `typeSize` (Change 248): above the largest size a template draws this theme at (`maxDynamicTypeInTemplates`, else
    /// `maxDynamicType`), each type role takes its `largeTextFamily`. Colours, shapes and every other token stay the theme's.
    /// The rider's choice as this theme takes it: a theme that keeps its own colours takes no Palette accent (Mode, Text size and
    /// Font apply as ever); every other theme takes the choice unchanged.
    public func effective(_ choice: AppearanceChoice) -> AppearanceChoice {
        guard keepsOwnColours, choice.accentHex != nil else { return choice }
        var c = choice
        c.accentHex = nil
        return c
    }

    /// The one line Settings › Appearance shows under a greyed-out Palette, in the theme's secondary text role; nil when the
    /// theme takes a Palette.
    public var paletteNote: String? { keepsOwnColours ? "\(id.rawValue.capitalized) keeps its own colours" : nil }

    public func drawnTokens(_ scheme: ColorScheme, solid: SolidContrast?, reduceMotion: Bool, typeSize: DynamicTypeSize? = nil,
                             appearance: AppearanceChoice = .system) -> ThemeTokens {
        let base = tokens(for: Appearance(scheme)).applying(effective(appearance))
        let large = typeSize.map { $0 > largeTextFrom } ?? false
        return (large ? base.forLargeText() : base).resolved(solid, reduceMotion: reduceMotion)
    }

    /// The largest size the theme's own faces are drawn at; above it, the roles' `largeTextFamily`.
    public var largeTextFrom: DynamicTypeSize { maxDynamicTypeInTemplates ?? maxDynamicType }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme? = nil
}

extension EnvironmentValues {
    /// The active theme (nil: the Chassis accessible layout only).
    public var theme: Theme? {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Field names a theme may print (Wireframe labels every field, F4): a
/// theme never writes its own words, so even labels come from here.
public enum SlotField: String, CaseIterable, Sendable {
    case station, source, tabs, filters, state, scheduled, expected, countdown, destination, via, origin, direction
    case platform, status, reason, uncertainty, coaches, terminus, replacementBus, line, lineShort, position, callingPoints
    case messages, updated, hint
    case platformNumber, nextTrains, title, subtitle, query, prompt, favourites, nearby, results, walk, lines
    case stop  // find a board: a bus stop's letter ("Stop L"), Change 143
    // trip screen (cycle 1 trip contract)
    case instruction, nextStep, frontDisplay, place, sideOfRoad, sign, heading, whichOne, eitherWorks, progress
    case nextStop, eta, stopsLeft, actions
    case from, to, towards, mode, legs, proposal, departs, honesty, time, boarding, alighting, callingPoint
}
