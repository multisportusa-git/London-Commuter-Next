import Application
import Domain
import SwiftUI

// Templates in code (ADR-032, presentation brief section 3; implements ADR-024 points 1-3). A TEMPLATE decides
// structure: for each screen an optional screen renderer (the arrangement of the slot views the Chassis built) and an
// optional ground renderer (decoration behind the safe area). A THEME decides look (tokens, slot skins). Both are
// presentation: neither reads anything but the screen models, Copy and tokens (ADR-023).
//
// The Chassis keeps behaviour: the scroll container and pull to refresh, the accessibility override, the accessible
// layout above the effective text-size limit (`Template.textLimit`), ticking (`ChassisTick`) and the lock gate. A renderer only arranges: it
// keeps no state, starts no timer and reads no scroll position. Commuter has no renderer at all, so with Commuter
// selected the hosts run exactly the code path they ran before templates existed (proved by the P0 goldens).

/// A template's stable id: open, so a template target declares its own (`extension TemplateID { static let x = … }`)
/// without editing the Chassis (ADR-025 style). Unknown ids fall back to Commuter in the registry.
public struct TemplateID: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    /// The default: today's Chassis arrangements (hero board, slots in order).
    public static let commuter = TemplateID("commuter")
    /// The journey as a line diagram in time (ADR-030; built in P1).
    public static let line = TemplateID("line")
    /// Map first (ADR-023; built in P7, needs the map model).
    public static let traveler = TemplateID("traveler")

    public var description: String { rawValue }
}

/// Decoration behind a screen's content (gradient, star field, grid). It is drawn over the theme's background colour
/// and under the content, accessibility-hidden, dropped in the Chassis accessible layout, and replaced by the solid
/// background under Reduce Transparency or High Contrast. It must not move under Reduce Motion (P1 obligation).
public typealias GroundRenderer = @MainActor (SlotContext) -> AnyView

/// One screen's part of a template.
public struct ScreenTemplate<Models, Slots> {
    /// Gets the screen's model(s), the slot context (lock-gated `send`, resolved tokens) and the slot views the Chassis
    /// built (each nil when the visibility rules hide it); returns the arrangement.
    public typealias Renderer = @MainActor (Models, SlotContext, Slots) -> AnyView

    public var screen: Renderer?
    public var ground: GroundRenderer?

    public init(screen: Renderer? = nil, ground: GroundRenderer? = nil) {
        self.screen = screen
        self.ground = ground
    }

    /// Neither renderer: the Chassis default arrangement and background.
    public var isDefault: Bool { screen == nil && ground == nil }
}

/// The Station Board's slot views as the Chassis built them, in the theme's skins.
public struct BoardSlotViews {
    public let boardHeader: AnyView
    public let boardTabs: AnyView?
    public let boardFilters: AnyView?
    public let states: AnyView?
    public let board: AnyView
    public let callingPoints: AnyView?
    public let boardMessages: AnyView?
    public let boardFooter: AnyView
    /// ADR-033: the map of the station, placed by a template that wants one. nil without a map model (the Chassis builds none
    /// until `BoardModel.stationCoordinate` lands with the Traveler board, P7). Not a slot: a `SlotID` is a skin a theme draws.
    public var map: AnyView?

    /// The slots built, in the default order (Theme Lab checks each is drawn).
    public var slots: [SlotID] {
        var s: [SlotID] = [.boardHeader]
        if boardTabs != nil { s.append(.boardTabs) }
        if boardFilters != nil { s.append(.boardFilters) }
        if states != nil { s.append(.states) }
        s.append(.board)
        if callingPoints != nil { s.append(.callingPoints) }
        if boardMessages != nil { s.append(.boardMessages) }
        s.append(.boardFooter)
        return s
    }
}

/// The Platform Board's models: the platform and the board it belongs to ("Other platform" reads `platformGroups`).
public struct PlatformScreenModels {
    public let platform: PlatformViewModel
    public let board: BoardModel
}

public struct PlatformSlotViews {
    public let states: AnyView?
    public let platformHero: AnyView

    public var slots: [SlotID] { (states == nil ? [] : [.states]) + [.platformHero] }
}

public struct FindSlotViews {
    public let screenTitle: AnyView
    public let search: AnyView
    public let stationList: AnyView

    public var slots: [SlotID] { [.screenTitle, .search, .stationList] }
}

/// The trip screen's slot views, in the order `TripScreenModel.slots` gives (only the slots the model asks for).
public struct TripSlotViews {
    public let ordered: [(slot: SlotID, view: AnyView)]
    /// ADR-033: the trip's map in the theme's tokens, nil when the app supplies no map feed or the trip has none. A
    /// template places it (or not); the Chassis keeps its behaviour (ticks, glide, follow, the lock). Not a slot.
    public let map: AnyView?

    public init(ordered: [(slot: SlotID, view: AnyView)], map: AnyView? = nil) {
        self.ordered = ordered
        self.map = map
    }

    /// The view for `slot`; nil when the model does not ask for it now.
    public subscript(_ slot: SlotID) -> AnyView? { ordered.first { $0.slot == slot }?.view }

    public var slots: [SlotID] { ordered.map(\.slot) }

    /// The same views with a map placed (the trip screen host adds it after the skins are built).
    public func placing(map: AnyView?) -> TripSlotViews { TripSlotViews(ordered: ordered, map: map) }
}

/// A template: per screen, optional screen and ground renderers. Immutable; its renderers are main-actor closures only
/// ever called from views, so sharing one across isolation domains is safe (as `Theme`).
public struct Template: Identifiable, @unchecked Sendable {
    public let id: TemplateID
    public let board: ScreenTemplate<BoardModel, BoardSlotViews>
    public let platform: ScreenTemplate<PlatformScreenModels, PlatformSlotViews>
    public let find: ScreenTemplate<FindBoardModel, FindSlotViews>
    public let trip: ScreenTemplate<TripScreenModel, TripSlotViews>
    /// Change 237: the Commute tab (Labs `newCommute`). No template has a renderer yet: the Chassis arranges the parts it
    /// builds in the theme's tokens, so every template x theme draws it with no per-theme code.
    public let commute: ScreenTemplate<CommuteScreenModel, CommuteSlotViews>
    /// The largest text size at which this template's screen renderers draw (P1b). nil: the theme's own
    /// `maxDynamicType` applies (Commuter, and any template that has not said otherwise). A template that lays itself out
    /// for every size (Line is one vertical list) declares the largest, so it keeps drawing itself where the Chassis
    /// accessible layout would otherwise take over. It applies only to a screen the template has a renderer for.
    public let maxDynamicType: DynamicTypeSize?
    /// Whether this template's renderers place the map (ADR-033; Traveler, P7; Commuter and Line, R338). The composition root supplies a map feed
    /// only then, so a template that never draws the map never asks the trip session to work one out (F9, battery).
    public let placesMap: Bool

    public init(
        id: TemplateID,
        board: ScreenTemplate<BoardModel, BoardSlotViews> = .init(),
        platform: ScreenTemplate<PlatformScreenModels, PlatformSlotViews> = .init(),
        find: ScreenTemplate<FindBoardModel, FindSlotViews> = .init(),
        trip: ScreenTemplate<TripScreenModel, TripSlotViews> = .init(),
        commute: ScreenTemplate<CommuteScreenModel, CommuteSlotViews> = .init(),
        maxDynamicType: DynamicTypeSize? = nil,
        placesMap: Bool = false
    ) {
        self.id = id
        self.board = board
        self.platform = platform
        self.find = find
        self.trip = trip
        self.commute = commute
        self.maxDynamicType = maxDynamicType
        self.placesMap = placesMap
    }

    /// The largest text size at which the template's renderer for `screen` draws; above it the Chassis accessible layout
    /// does (AR3). The template's own limit when it has a renderer for that screen and declares one, lowered to the theme's
    /// `maxDynamicTypeInTemplates` when the theme caps it; the theme's own limit otherwise, so a screen with no renderer
    /// (and every screen under Commuter) is decided exactly as before templates.
    public func textLimit<Models, Slots>(_ screen: ScreenTemplate<Models, Slots>, theme: Theme) -> DynamicTypeSize {
        guard screen.screen != nil, let own = maxDynamicType else { return theme.maxDynamicType }
        return min(own, theme.maxDynamicTypeInTemplates ?? own)
    }

    /// Commuter: no renderer anywhere, so every host takes its pre-template path.
    /// R338: Commuter places the map as a band in its trip (`TripMapBand`), so the composition root supplies the feed.
    public static let commuter = Template(id: .commuter, placesMap: true)

    /// True when no screen has a renderer (the hosts' old path everywhere).
    public var isDefault: Bool { board.isDefault && platform.isDefault && find.isDefault && trip.isDefault && commute.isDefault }
}

/// What the app shows: a theme AND a template, always set together (one injection point, brief item 4), so the
/// overlay window can never draw in a different template from the app (Change 120 lesson).
public struct Look: @unchecked Sendable {
    public let theme: Theme
    public let template: Template
    /// How glyphs and line badges are coloured (Change 262): the theme's own, or the official colours. Not part of the pair.
    public let glyphColours: GlyphColourMode

    /// Registers the theme's font files (once per file, ADR-026), so every injection site has them before drawing.
    public init(theme: Theme, template: Template = .commuter, glyphColours: GlyphColourMode = .standard) {
        self.theme = theme
        self.template = template
        self.glyphColours = glyphColours
        if !theme.fonts.isEmpty { FontRegistry.shared.register(theme.fonts) }
    }
}

private struct TemplateKey: EnvironmentKey {
    static let defaultValue = Template.commuter
}

extension EnvironmentValues {
    /// The active template (Commuter unless the composition root says otherwise). Set it with `.look(_:)`.
    public var template: Template {
        get { self[TemplateKey.self] }
        set { self[TemplateKey.self] = newValue }
    }
}

extension View {
    /// The one injection point: sets the theme and the template together, for everything below. A theme drawn in an
    /// appearance it does not support also pins the colour scheme below it to its own (review MUST 3, the R74 class):
    /// a light theme in system dark mode would otherwise get dark-mode system colours (default text, `.primary`,
    /// spinners, pickers) on its light ground, and the hosts' High Contrast pair would disagree with its ground.
    /// It also applies the rider's Settings › Appearance choice (`ChassisAppearance.shared`: High Contrast, Day / Night,
    /// Text size; P1-AP-1, P1-AP-2), live, so every new-layer screen follows it.
    public func look(_ look: Look) -> some View {
        modifier(LookModifier(look: look, fixed: nil))
    }

    /// The same, with a fixed Appearance choice instead of the rider's: Theme Lab and its exports draw `.system` (their
    /// renders and goldens never depend on the phone's settings); tests pass the choice they check.
    public func look(_ look: Look, appearance: AppearanceChoice) -> some View {
        modifier(LookModifier(look: look, fixed: appearance))
    }
}

struct LookModifier: ViewModifier {
    let look: Look
    let fixed: AppearanceChoice?

    func body(content: Content) -> some View {
        if let fixed {
            content.modifier(ResolvedLookModifier(look: look, choice: fixed))
        } else {
            content.modifier(SharedAppearanceLookModifier(look: look, appearance: ChassisAppearance.shared))
        }
    }
}

/// Redraws its content when the rider's Appearance choice changes.
struct SharedAppearanceLookModifier: ViewModifier {
    let look: Look
    @ObservedObject var appearance: ChassisAppearance

    func body(content: Content) -> some View {
        content.modifier(ResolvedLookModifier(look: look, choice: appearance.choice))
    }
}

struct ResolvedLookModifier: ViewModifier {
    let look: Look
    let choice: AppearanceChoice
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.forcedSolidContrast) private var forced
    @Environment(\.chassisAppearanceApplied) private var applied

    func body(content: Content) -> some View {
        let here = AppearanceInputs(scheme: scheme, typeSize: typeSize, forced: forced)
        // A look inside a look (a sheet in the board, a card in a page) starts again from what the outer look was given,
        // not from what it set, so the choice is applied once: the text size is not scaled twice and the High Contrast
        // pair is not taken for Theme Lab's. Anything set between the two since (a fixed preview size) counts as new, per field.
        let base = AppearanceInputs.base(here: here, applied: applied)
        let env = look.environment(choice: choice, scheme: base.scheme, typeSize: base.typeSize, forced: base.forced)
        let output = AppearanceInputs(scheme: env.scheme, typeSize: env.typeSize, forced: env.forcedSolid)
        content
            .environment(\.theme, look.theme).environment(\.template, look.template)
            .environment(\.chassisGlyphColours, look.glyphColours)
            .environment(\.colorScheme, env.scheme)
            .environment(\.forcedSolidContrast, env.forcedSolid)
            .environment(\.dynamicTypeSize, env.typeSize)
            .environment(\.chassisAppearanceChoice, choice)
            .environment(\.chassisAppearanceApplied, AppliedAppearance(base: base, output: output))
    }
}

/// The scheme, text size and forced pair a look reads from above it, or sets below it.
struct AppearanceInputs: Equatable, Sendable {
    let scheme: ColorScheme
    let typeSize: DynamicTypeSize
    let forced: SolidContrast?
}

extension AppearanceInputs {
    /// What a look starts from, field by field: the outer look's own input where the look above set the value and nothing
    /// since has changed it, else what is read here. Judged one field at a time, so a scheme pinned between the looks
    /// does not make the already-scaled size look like a new one (and a High Contrast pair is not taken for Theme Lab's).
    static func base(here: AppearanceInputs, applied: AppliedAppearance?) -> AppearanceInputs {
        guard let applied else { return here }
        return AppearanceInputs(
            scheme: applied.output.scheme == here.scheme ? applied.base.scheme : here.scheme,
            typeSize: applied.output.typeSize == here.typeSize ? applied.base.typeSize : here.typeSize,
            forced: applied.output.forced == here.forced ? applied.base.forced : here.forced)
    }
}

/// What the nearest look above was given (`base`) and what it set (`output`).
struct AppliedAppearance: Equatable, Sendable {
    let base: AppearanceInputs
    let output: AppearanceInputs
}

private struct AppearanceAppliedKey: EnvironmentKey {
    static let defaultValue: AppliedAppearance? = nil
}

extension EnvironmentValues {
    var chassisAppearanceApplied: AppliedAppearance? {
        get { self[AppearanceAppliedKey.self] }
        set { self[AppearanceAppliedKey.self] = newValue }
    }
}

extension Theme {
    /// The colour scheme to draw this theme in when the system asks for `scheme`: the system's when the theme supports
    /// it, else the theme's own appearance.
    public func scheme(for scheme: ColorScheme) -> ColorScheme {
        if supports.contains(Appearance(scheme)) { return scheme }
        return supports.contains(Appearance.light) ? .light : .dark
    }
}

/// The background a host draws behind its content: the theme's background colour, with the template's ground over it
/// (accessibility-hidden). Under High Contrast / Reduce Transparency (`solid`), the ground is dropped: the solid
/// background alone (ADR-024 point 2). With no ground, exactly the colour the hosts drew before templates.
struct ChassisGround: View {
    let ground: GroundRenderer?
    let ctx: SlotContext
    let solid: SolidContrast?

    var body: some View {
        if let ground, solid == nil {
            ZStack {
                ctx.tokens.colors.background
                ground(ctx).accessibilityHidden(true)
            }
        } else {
            ctx.tokens.colors.background
        }
    }
}
