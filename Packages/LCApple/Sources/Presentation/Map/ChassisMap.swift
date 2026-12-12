import Application
import Domain
import SwiftUI

// ADR-033 PR 2: the map a template places (`TripSlotViews.map`). The Chassis decides how it is drawn, a template only where
// it goes: a real MKMapView (`ChassisMapHost`, UIKit) on a live clock, the fixed-clock SwiftUI drawing (`MapSceneDrawing`)
// under a fixed one (Theme Lab, goldens) and wherever MapKit is not. Under both, the position-source line is visible text
// that VoiceOver reads, and the Re-centre button shows while following is paused.

/// B-3 tile 1: the map's three places on the trip screen. `tile` is the map itself with its two glyphs (and, for a feed, the
/// one that places and refreshes it); `below` is the passed-stop prompt and the I'm on button, directly under the tile;
/// `captions` is the position-source lines, at the foot of the page. A template places the three where its layout wants them.
public enum ChassisMapPart: Sendable {
    case tile, below, captions
}

/// Whether the rider has expanded the tile (480 pt in place, Traveler's ground 680): the host of the tile owns the state and
/// hands it down; nil (Theme Lab, goldens, tests) means there is no Expand glyph.
private struct ChassisMapExpandedKey: EnvironmentKey {
    static var defaultValue: Binding<Bool>? { nil }
}

extension EnvironmentValues {
    public var chassisMapExpanded: Binding<Bool>? {
        get { self[ChassisMapExpandedKey.self] }
        set { self[ChassisMapExpandedKey.self] = newValue }
    }
}

public struct ChassisMap: View {
    /// D154: the side of a glyph button's face (Re-centre, Expand/Collapse), pt. The face, the row's clearance and the tests read this one.
    nonisolated public static let glyphFaceSize: CGFloat = 44
    /// D154: the top of the tile the glyph row covers (Space.s above and the faces): the map's fitted area starts below it.
    nonisolated public static let glyphRowClearance: CGFloat = Space.s + glyphFaceSize

    private enum Source {
        case feed(any ChassisMapFeed)
        case model(TripMapModel?)
    }

    private let source: Source
    private let tokens: ThemeTokens
    private let part: ChassisMapPart
    @Environment(\.chassisClock) private var clock
    @Environment(\.scenePhase) private var scenePhase
    @State private var token: MapPlacingToken?
    @State private var wasInBackground = false

    /// The live map: placed through the feed while on screen, worked out again every Chassis tick.
    /// Only the `tile` part places and refreshes; `below` and `captions` read the feed's model as it is.
    public init(feed: any ChassisMapFeed, tokens: ThemeTokens, part: ChassisMapPart = .tile) {
        source = .feed(feed)
        self.tokens = tokens
        self.part = part
    }

    /// A map of a given model (Theme Lab, goldens, tests): nothing is placed or refreshed.
    public init(model: TripMapModel?, tokens: ThemeTokens, part: ChassisMapPart = .tile) {
        source = .model(model)
        self.tokens = tokens
        self.part = part
    }

    public var body: some View {
        switch source {
        case .model(let model):
            // A fixed model has no ticks of its own; its ages are as of the Chassis clock.
            ChassisTick { now in MapContent(model: model, tokens: tokens, now: now, part: part) }
        case .feed(let feed) where part != .tile:
            ChassisTick { now in
                MapContent(model: feed.map, tokens: tokens, now: now, onChoice: { feed.choosePassedStop($0) }, onImOn: { feed.imOnThis() }, part: part)
            }
        case .feed(let feed):
            // The modifiers sit on a view that is always there: with no map yet `MapContent` is empty, SwiftUI may never fire
            // `onAppear` for empty content, and then nothing would ever take the token and the map would never be worked out.
            ZStack {
                Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                ChassisTick { now in
                    ZStack {
                        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
                            .onChange(of: now, initial: true) { _, new in if clock.fixed == nil { feed.refreshMap(at: new) } }
                        MapContent(model: feed.map, tokens: tokens, now: now, onChoice: { feed.choosePassedStop($0) }, onImOn: { feed.imOnThis() })
                    }
                }
            }
            .onAppear { if token == nil { token = feed.beginPlacing() } }
            .onDisappear { token?.release(); token = nil }
            // Only a return from the background restarts the trust in an old fix (not Control Center, a system alert).
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { wasInBackground = true }
                if phase == .active, wasInBackground { wasInBackground = false; feed.noteForeground() }
            }
            // The feed changed while the map is on screen: the old one stops placing, the new one starts.
            .onChange(of: ObjectIdentifier(feed)) { _, _ in
                token?.release()
                token = feed.beginPlacing()
            }
        }
    }
}

/// One tick's map, one part of it (`ChassisMapPart`): the tile (map area, Re-centre and Expand glyphs), the prompt and I'm on
/// button under it, or the visible lines for the foot of the page.
struct MapContent: View {
    let model: TripMapModel?
    let tokens: ThemeTokens
    let now: Date
    /// Defect V: the rider's answer to the past-your-stop pop-up (nil for a fixed model: Theme Lab, goldens).
    var onChoice: ((ComingVehicleChoice) -> Void)? = nil
    /// Defect V (Q4-B): "I'm on this" from the map that watches the vehicle come (nil for a fixed model).
    var onImOn: (() -> Void)? = nil
    var part: ChassisMapPart = .tile
    @Environment(\.chassisMapExpanded) private var expanded
    @Environment(\.chassisClock) private var clock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisLineColour) private var lineColour
    /// Change 262: the rider's glyph colour setting. Standard: the official colours; Theme: the theme's own, on the map as on every glyph.
    @Environment(\.chassisGlyphColours) private var glyphColours
    /// The stop open in the list (Change 231); the host zooms to it.
    @Environment(\.stopExpansion) private var stopExpansion
    @State private var paused = false
    @State private var recentreCount = 0

    /// The official colour of the model's line under the rider's setting (nil: the theme's accent).
    @MainActor static func officialLine(env: ChassisLineColour?, glyphs: GlyphColourMode, model: TripMapModel) -> Color? {
        guard glyphs == .standard else { return nil }
        return ChassisOfficial.source(env: env)?(model.line, model.mode)
    }

    var body: some View {
        if let model {
            // R336: the host's source if one is set, else the app's process-wide one (nothing in the app sets the environment's);
            // under the Theme setting neither (Change 262, K27 review B1). The one style goes to both the SwiftUI drawing and the host.
            let style = MapStyle(tokens: tokens, officialLine: Self.officialLine(env: lineColour, glyphs: glyphColours, model: model))
            let scene = MapScene.make(model, style: style, now: now)
            switch part {
            case .tile:
                // B-3 tile 1: the two glyphs, always visible, top-right and right-justified: Re-centre, then Expand at the far right.
                ZStack(alignment: .topTrailing) {
                    area(model: model, scene: scene, style: style)
                    HStack(spacing: Space.xs) {
                        Button { recentreCount += 1; paused = false } label: { MapGlyphFace(symbol: "location", style: style) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: "Re-centre map"))
                        .a11yID(A11yID.tripMapRecentre)
                        if let expanded {
                            let isExpanded = expanded.wrappedValue
                            Button { expanded.wrappedValue.toggle() } label: {
                                MapGlyphFace(symbol: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", style: style)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: isExpanded ? "Collapse map" : "Expand map"))
                            .a11yID(A11yID.tripMapExpand)
                        }
                    }
                    .padding(EdgeInsets(top: Space.s, leading: Space.s, bottom: Space.s,
                                        trailing: MapDeadZone.reCentreButtonInset))
                }
            case .below:
                // Directly under the tile: the passed-stop prompt (unchanged) and the black full-width I'm on button.
                VStack(alignment: .leading, spacing: 0) {
                    if let prompt = scene.passedPrompt, let onChoice {
                        PassedStopPrompt(prompt: prompt, style: style, tokens: tokens, onChoice: onChoice)
                            .padding(.top, Space.s)
                    }
                    if let phrase = scene.imOnThis, let onImOn {
                        Button(action: onImOn) {
                            Text(phrase.text(.full)).font(tokens.type.caption.font).foregroundStyle(style.buttonInk)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(style.buttonFill, in: RoundedRectangle(cornerRadius: style.buttonRadius))
                        }
                        .accessibilityLabel(Text(phrase.text(.spoken)))
                        .a11yID(A11yID.tripMapPrimaryAction)
                        .padding(.top, Space.s)
                    }
                }
            case .captions:
                // The foot of the page, under the live line: the position-source lines, same words and order.
                if !scene.lines.isEmpty {
                    Caption(scene: scene, style: style, tokens: tokens)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .padding(.top, Space.s)
                        .a11yID(A11yID.tripFooterProviderNotice)
                }
            }
        } else if part == .tile {
            // A leaf while there is no model (P7 review 1 MUST 1): the feed's model is nil until a placing token is held,
            // and the token is taken in `ChassisMap`'s onAppear, which need not fire for a subtree with nothing in it. An
            // empty frame keeps the map in the hierarchy, so placing starts and the model can come.
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func area(model: TripMapModel, scene: MapScene, style: MapStyle) -> some View {
        #if canImport(UIKit)
        if clock.fixed == nil {
            ChassisMapHost(model: model, style: style, now: now, snap: reduceMotion || tokens.motion.vehicleMotion == .step,
                           paused: $paused, recentreCount: recentreCount, focus: model.focus(openKey: stopExpansion?.openKey), topInset: ChassisMap.glyphRowClearance)
                .accessibilityLabel(Text(CopyKey.mapLabel.text(.spoken)))
        } else {
            MapSceneDrawing(scene: scene, topInset: ChassisMap.glyphRowClearance)
        }
        #else
        MapSceneDrawing(scene: scene, topInset: ChassisMap.glyphRowClearance)
        #endif
    }
}

/// The visible lines under the map: the position source first. VoiceOver reads them as one element.
struct Caption: View {
    let scene: MapScene
    let style: MapStyle
    let tokens: ThemeTokens

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(Array(scene.lines.enumerated()), id: \.offset) { index, line in
                if index == 0, scene.staleNoticeFirst {
                    // Defect V (JB 26 Oct): the stale-data notice is on amber, in the ink that reads on it.
                    Text(line.text(.full)).font(tokens.type.caption.font).foregroundStyle(style.noticeInk)
                        .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                        .background(style.noticeFill, in: RoundedRectangle(cornerRadius: 6))
                } else {
                    Text(line.text(.full)).font(tokens.type.caption.font).foregroundStyle(style.caption)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .background(style.captionGround)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(scene.text(.spoken)))
    }
}

/// A glyph button's face on the tile (Re-centre, Expand/Collapse): a symbol in the map style's own pair
/// (`MapStyle.buttonInk` on `buttonFill`), 44 pt square. The button carries the VoiceOver label.
struct MapGlyphFace: View {
    let symbol: String
    let style: MapStyle

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(style.buttonInk)
            .frame(width: ChassisMap.glyphFaceSize, height: ChassisMap.glyphFaceSize)
            .background(style.buttonFill, in: RoundedRectangle(cornerRadius: style.buttonRadius))
            .accessibilityHidden(true)
    }
}

/// The old Re-centre button's face (words on the button fill). No longer drawn on the tile (B-3 tile 1 replaced it with
/// `MapGlyphFace`); kept so `P2M1RecentrePillContrastTests` still compiles and pins the pair's contrast.
struct RecentrePill: View {
    let style: MapStyle
    let tokens: ThemeTokens

    var body: some View {
        Text(CopyKey.mapRecentre.text(.full))
            .font(tokens.type.caption.font)
            .foregroundStyle(style.buttonInk)
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            .background(style.buttonFill, in: RoundedRectangle(cornerRadius: style.buttonRadius))
    }
}


/// Defect V (JB 26 Oct): "the bus shows past your stop": continue to track / show the next approaching one / stop showing it.
struct PassedStopPrompt: View {
    let prompt: MapScene.PassedPrompt
    let style: MapStyle
    let tokens: ThemeTokens
    let onChoice: (ComingVehicleChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(prompt.title.text(.full)).font(tokens.type.caption.font).foregroundStyle(style.caption)
            ForEach([(prompt.continueTracking, ComingVehicleChoice.continueTracking), (prompt.showNext, .showNext),
                     (prompt.stopShowing, .stopShowing)], id: \.1) { phrase, choice in
                Button { onChoice(choice) } label: {
                    Text(phrase.text(.full)).font(tokens.type.caption.font).foregroundStyle(style.buttonInk)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(style.buttonFill, in: RoundedRectangle(cornerRadius: style.buttonRadius))
                }
                .accessibilityLabel(Text(phrase.text(.spoken)))
            }
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .background(style.captionGround)
    }
}
