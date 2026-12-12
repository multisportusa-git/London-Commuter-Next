@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
import CommuterThemes
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if DEBUG

/// Theme Lab export (S3.4, spec 10.3, F4): every board slot and screen ×
/// fixture × variant × template × theme rendered with `ImageRenderer` to PNG,
/// and `completeness.json` saying, per slot, whether it was drawn. Run on the
/// phone with `-themeLabExport` (DEBUG); pulled with `devicectl device copy
/// from … --source Documents/ThemeLab`. skins-only's export is at the root,
/// exactly as before templates (ADR-032); every other template's is in
/// `template-<id>/` with its own completeness.json. Each `screen-*` also
/// records the slots it drew (slot presence): a template arrangement that
/// loses a slot the Chassis built is "missing slot: …", not drawn.
@MainActor
public enum ThemeLabExport {
    public struct Report: Codable, Sendable {
        /// The template this report is for ("commuter" at the root).
        public var template: String
        /// Every exported template → its completeness.json, relative to the export folder (root report only; a
        /// template's own report lists itself).
        public var templates: [String: String]
        public var generatedAt: String
        public var build: String
        public var sha: String
        /// What "drawn" means here: the slot rendered to a PNG that is not
        /// blank and shows no "cannot render" placeholder. Whether every row
        /// field is present is checked by `swift test` (FieldPresenceTests:
        /// Wireframe draws every field a fixture row carries); the other
        /// slots' fields by reading the Wireframe PNGs, which name each one.
        public var measures: String
        /// theme → fixture+variant → slot or screen → status
        public var results: [String: [String: [String: String]]]
        /// The trip screen (cycle 1 PR-B): theme → "trip-<TripFixture>" (+ variant) or "trip-none" → slot or screen → status.
        /// Kept apart from `results`, whose keys are the board fixtures.
        public var tripResults: [String: [String: [String: String]]]
        /// The trip screen's own totals, counted like the board's below (`required`, `drawn`, `percent`, `complete`,
        /// which stay the board's).
        public var tripRequired: Int
        public var tripDrawn: Int
        public var tripPercent: Double
        public var tripComplete: Bool
        /// Slots that had to be drawn (required, or supplied by the theme).
        public var required: Int
        public var drawn: Int
        public var percent: Double
        /// drawn == required (percent is rounded).
        public var complete: Bool
        /// theme → fixture+variant (or trip row) → screen → the slots ("slot:<SlotID>") and fields ("field:<SlotField>")
        /// that screen reported drawing (not recorded for the Chassis accessible layout).
        public var slotsPresent: [String: [String: [String: [String]]]]
        /// Screen x state (Change 170, gate B->C item 5): theme → "<screen>-<state>" (board, platform, find, trip x loading,
        /// empty, stale, offline, refused, locked: the 24 pairs of `QACatalogue`) → "drawn", "missing" or "missing slot: …".
        /// Each pair is `<theme>/state-<screen>-<state>/screen.png`. Kept apart from `results` and `tripResults`, whose
        /// totals keep their meaning.
        public var stateResults: [String: [String: String]] = [:]
        /// The pairs' own totals: one entry per theme x pair; a pair counts as drawn when it rendered and (board and
        /// platform, not locked) reported the states slot.
        public var stateRequired = 0
        public var stateDrawn = 0
        public var statePercent = 0.0
        public var stateComplete = false
    }

    /// What a theme's own slot skin is recorded as under a template that draws that screen itself.
    static let themeSkinLabel = "theme skin (not used by this template)"

    static let width: CGFloat = 390
    public static let solid = SolidContrast(foreground: .black, background: .white)

    /// Renders everything into `folder` (replaced) and returns skins-only's report (the root completeness.json).
    /// `includeStates`: also the 24 screen x state pairs (Change 170). The phone's export asks for them (the Lab button,
    /// `-themeLabExport`); Mac tests leave them out unless they test them (`LC_RENDER_STATES=1`, QAStatesTests).
    @discardableResult
    public static func run(into folder: URL, themes: [Theme] = TestThemes.all, templates: [Template] = TemplateRegistry.all,
                           now: Date = Date(), build: BuildInfo = .main, includeStates: Bool = false) throws -> Report {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var index = [Template.skinsOnly.id.rawValue: "completeness.json"]
        for template in templates where template.id != Template.skinsOnly.id {
            let name = "template-\(template.id.rawValue)"
            let sub = folder.appendingPathComponent(name)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            var report = try runOne(into: sub, themes: themes, template: template, now: now, build: build, includeStates: includeStates)
            report.templates = [template.id.rawValue: "completeness.json"]
            try save(report, to: sub)
            index[template.id.rawValue] = name + "/completeness.json"
        }
        let commuter = templates.first { $0.id == Template.skinsOnly.id } ?? .skinsOnly
        var report = try runOne(into: folder, themes: themes, template: commuter, now: now, build: build, includeStates: includeStates)
        report.templates = index
        try save(report, to: folder)
        return report
    }

    static func save(_ report: Report, to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: folder.appendingPathComponent("completeness.json"))
    }

    /// One template's export into `folder` (which exists): every board fixture × variant × theme, then the trip rows.
    static func runOne(into folder: URL, themes: [Theme], template: Template, now: Date, build: BuildInfo, includeStates: Bool = false) throws -> Report {
        let fm = FileManager.default
        var results: [String: [String: [String: String]]] = [:]
        var presence: [String: [String: [String: [String]]]] = [:]
        var required = 0, drawn = 0

        for theme in themes {
            for fixture in LabFixture.allCases {
                for variant in LabVariant.allCases {
                    let key = variant == .normal ? fixture.rawValue : "\(fixture.rawValue)-\(variant.rawValue)"
                    let dir = folder.appendingPathComponent(theme.id.rawValue).appendingPathComponent(key)
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    var slots: [String: String] = [:]
                    let typeSize: DynamicTypeSize = switch variant {
                    case .normal, .highContrast, .dark: .large
                    case .themeMaxText: theme.maxDynamicType
                    case .largestText: .accessibility5
                    }

                    /// Every key gets a status. A slot the theme supplies is
                    /// checked like a required one: if it renders blank, it
                    /// counts against the total. A screen given `expected`
                    /// slots must report drawing each of them.
                    ///
                    /// `themeSkin`: this is the THEME's own skin for a slot of a screen the template draws itself
                    /// (Line's renderers never call it): recorded as such and neither rendered nor counted, so a
                    /// template's percent comes only from its own `screen-*` entries.
                    ///
                    /// `chassis`: the screen is drawn in the one-column layout at this size (above the limit of the template's
                    /// renderer for it, or the theme's). Change 248: that is still the theme's skins, so its slots must be there
                    /// too. Line's limit is the largest size, so Line's F17 is Line itself.
                    func record(_ name: String, required isRequired: Bool, applies: Bool, themeSkin: Bool = false, expected: [SlotID]? = nil,
                                chassis: Bool? = nil, _ view: () -> AnyView?) throws {
                        // The default (slot records, run only below F17) keeps the old rule: only F17 is the Chassis layout.
                        let chassisLayout = chassis ?? (variant == .largestText)
                        let drawnLabel = chassisLayout ? "drawn (one-column layout)" : "drawn"
                        guard applies else { slots[name] = "not shown in this state"; return }
                        if themeSkin { slots[name] = Self.themeSkinLabel; return }
                        guard let v = view() else {
                            if isRequired { required += 1; slots[name] = "missing" } else { slots[name] = "omitted (optional)" }
                            return
                        }
                        required += 1
                        let recorder = SlotPresenceRecorder()
                        if try write(v, theme: theme, template: template, variant: variant, typeSize: typeSize, now: now, recorder: recorder,
                                     to: dir.appendingPathComponent("\(name).png")) {
                            let lost = (expected ?? []).filter { !recorder.slots.contains($0) }
                            if lost.isEmpty {
                                slots[name] = drawnLabel
                                drawn += 1
                            } else {
                                slots[name] = "missing slot: " + lost.map(\.rawValue).joined(separator: ", ")
                            }
                            if expected != nil, !chassisLayout {
                                presence[theme.id.rawValue, default: [:]][key, default: [:]][name] = recorder.reported.map(\.name).sorted()
                            }
                        } else {
                            slots[name] = "missing"
                        }
                    }

                    let m = LabData.model(fixture, now: now)
                    let expanded = LabData.model(fixture, now: now, expanded: true)
                    let platforms = LabData.model(fixture, now: now, tab: .platforms)
                    let arrivals = LabData.model(fixture, now: now, tab: .arrivals)
                    let platform = platforms.platformGroups.first.flatMap { platforms.platformView($0.platform.value) }
                    let ctx = SlotContext(tokens: theme.tokens(for: Appearance(theme.scheme(for: variant.scheme(for: theme)))).resolved(variant == .highContrast ? solid : nil), send: { _ in })
                    let s = theme.skins
                    let isF05 = fixture == .f05
                    let boardSkin = template.board.screen != nil, platformSkin = template.platform.screen != nil, findSkin = template.find.screen != nil
                    // Which screens the Chassis accessible layout draws at this size: above the template's limit for a screen it
                    // has a renderer for, above the theme's otherwise (P1b).
                    let chassisBoard = typeSize > template.textLimit(template.board, theme: theme)
                    let chassisPlatform = typeSize > template.textLimit(template.platform, theme: theme)
                    let chassisFind = typeSize > template.textLimit(template.find, theme: theme)

                    // Slots one by one, in the theme's skins (not at F17,
                    // which is above every theme's limit: there the Chassis
                    // accessible layout draws the screens below).
                    if variant != .largestText {
                        try record("boardHeader", required: true, applies: true, themeSkin: boardSkin) { s.boardHeader(m, ctx) }
                        try record("boardTabs", required: true, applies: m.tabs.count > 1, themeSkin: boardSkin) { s.boardTabs(m, ctx) }
                        try record("boardFilters", required: false, applies: m.filters.count > 1, themeSkin: boardSkin) { s.boardFilters.map { $0(m, ctx) } }
                        try record("states", required: true, applies: m.stateLine(now: now) != nil, themeSkin: boardSkin) { s.states(m, ctx) }
                        try record("board", required: true, applies: true, themeSkin: boardSkin) { s.board(m, ctx) }
                        // With no platforms (failed, empty) the states slot carries the reason.
                        try record("board-platforms", required: true, applies: !platforms.platformGroups.isEmpty, themeSkin: boardSkin) { s.board(platforms, ctx) }
                        try record("callingPoints", required: false, applies: expanded.expandedRowID != nil, themeSkin: boardSkin) { s.callingPoints.map { $0(expanded, ctx) } }
                        try record("boardMessages", required: false, applies: !m.messages.isEmpty, themeSkin: boardSkin) { s.boardMessages.map { $0(m, ctx) } }
                        try record("boardFooter", required: true, applies: true, themeSkin: boardSkin) { s.boardFooter(m, ctx) }
                        try record("platformHero", required: true, applies: platform != nil, themeSkin: platformSkin) { platform.map { s.platformHero($0, ctx) } }
                        for kind in FindKind.allCases {
                            let find = LabData.find(now: now, kind)
                            let suffix = kind == .idle ? "" : "-\(kind.rawValue)"
                            if kind == .idle { try record("screenTitle", required: true, applies: isF05, themeSkin: findSkin) { s.screenTitle(find, ctx) } }
                            try record("search\(suffix)", required: true, applies: isF05, themeSkin: findSkin) { s.search(find, ctx) }
                            try record("stationList\(suffix)", required: true, applies: isF05 && !find.sections.isEmpty, themeSkin: findSkin) { s.stationList(find, ctx) }
                        }
                    }

                    // Whole screens, each with the slots the Chassis builds for it (slot presence).
                    func boardSlots(_ b: BoardModel) -> [SlotID] { BoardScreen.slotViews(b, skins: s, ctx: ctx, now: now).slots }
                    try record("screen-board", required: true, applies: true, expected: boardSlots(m), chassis: chassisBoard) {
                        AnyView(BoardScreen(model: m, send: { _ in }, refresh: {}))
                    }
                    try record("screen-arrivals", required: true, applies: arrivals.selectedTab == .arrivals, expected: boardSlots(arrivals), chassis: chassisBoard) {
                        AnyView(BoardScreen(model: arrivals, send: { _ in }, refresh: {}))
                    }
                    try record("screen-platforms", required: true, applies: true, expected: boardSlots(platforms), chassis: chassisBoard) {
                        AnyView(BoardScreen(model: platforms, send: { _ in }, refresh: {}))
                    }
                    try record("screen-platform", required: true, applies: platform != nil,
                               expected: platform.map { PlatformScreen.slotViews($0, board: platforms, skins: s, ctx: ctx, now: now).slots },
                               chassis: chassisPlatform) {
                        platform.map { AnyView(PlatformScreen(model: $0, board: platforms, send: { _ in }, refresh: {})) }
                    }
                    for kind in FindKind.allCases {
                        let suffix = kind == .idle ? "" : "-\(kind.rawValue)"
                        let find = LabData.find(now: now, kind)
                        try record("screen-find\(suffix)", required: true, applies: isF05, expected: FindBoardScreen.slotViews(find, skins: s, ctx: ctx).slots,
                                   chassis: chassisFind) {
                            AnyView(FindBoardScreen(model: find, send: { _ in }))
                        }
                    }
                    results[theme.id.rawValue, default: [:]][key] = slots
                }
            }
        }

        var tripRequired = 0, tripDrawn = 0
        let tripResults = try runTrips(into: folder, themes: themes, template: template, now: now, required: &tripRequired, drawn: &tripDrawn,
                                       presence: &presence)

        var stateRequired = 0, stateDrawn = 0
        let stateResults = includeStates
            ? try runStates(into: folder, themes: themes, template: template, now: now, required: &stateRequired, drawn: &stateDrawn,
                            presence: &presence)
            : [:]

        let iso = ISO8601DateFormatter()
        return Report(
            template: template.id.rawValue, templates: [:],
            generatedAt: iso.string(from: now), build: build.build, sha: build.sha,
            measures: "slots rendered (not blank, no can't-render placeholder); row field presence: swift test FieldPresenceTests (Wireframe); other fields: review of the Wireframe PNGs; trip rows: every TripFixture (and no trip) x variant, slot by slot and the whole screen",
            results: results, tripResults: tripResults,
            tripRequired: tripRequired, tripDrawn: tripDrawn,
            tripPercent: tripRequired == 0 ? 0 : (Double(tripDrawn) / Double(tripRequired) * 1000).rounded(.down) / 10,
            tripComplete: tripRequired > 0 && tripDrawn == tripRequired, required: required, drawn: drawn,
            percent: required == 0 ? 0 : (Double(drawn) / Double(required) * 1000).rounded(.down) / 10,
            complete: required > 0 && drawn == required,
            slotsPresent: presence,
            stateResults: stateResults, stateRequired: stateRequired, stateDrawn: stateDrawn,
            statePercent: stateRequired == 0 ? 0 : (Double(stateDrawn) / Double(stateRequired) * 1000).rounded(.down) / 10,
            stateComplete: stateRequired > 0 && stateDrawn == stateRequired)
    }

    /// Every screen x state of `QACatalogue` (the 24 pairs) x theme, drawn whole with the pair's lock: the board and
    /// platform pairs that are not locked must also report the states slot (the state line is what tells them apart).
    /// Written to `<theme>/state-<screen>-<state>/screen.png`.
    static func runStates(into folder: URL, themes: [Theme], template: Template, now: Date, required: inout Int, drawn: inout Int,
                          presence: inout [String: [String: [String: [String]]]]) throws -> [String: [String: String]] {
        let fm = FileManager.default
        var results: [String: [String: String]] = [:]
        for theme in themes {
            for pair in QACatalogue.allPairs {
                let key = "\(pair.screen.rawValue)-\(pair.state.rawValue)"
                let dir = folder.appendingPathComponent(theme.id.rawValue).appendingPathComponent("state-\(key)")
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let fixture = QACatalogue.fixture(pair, now: now)
                let expected: [SlotID] = (pair.screen == .board || pair.screen == .platform) && pair.state != .locked ? [.states] : []
                let recorder = SlotPresenceRecorder()
                required += 1
                if try write(AnyView(QAPairView(fixture: fixture)), theme: theme, template: template, variant: .normal, typeSize: .large, now: now,
                             recorder: recorder, to: dir.appendingPathComponent("screen.png")) {
                    let lost = expected.filter { !recorder.slots.contains($0) }
                    if lost.isEmpty {
                        results[theme.id.rawValue, default: [:]][key] = "drawn"
                        drawn += 1
                    } else {
                        results[theme.id.rawValue, default: [:]][key] = "missing slot: " + lost.map(\.rawValue).joined(separator: ", ")
                    }
                    presence[theme.id.rawValue, default: [:]]["state-\(key)", default: [:]]["screen"] = recorder.reported.map(\.name).sorted()
                } else {
                    results[theme.id.rawValue, default: [:]][key] = "missing"
                }
            }
        }
        return results
    }

    /// The trip screen, every `TripFixture` (and no trip at all) x variant x theme: each slot the model asks for in the
    /// theme's skin (a theme with no `TripSkins` is recorded as such: the Chassis layout draws its screen), and the
    /// whole screen. Same rules as the board rows above.
    static func runTrips(into folder: URL, themes: [Theme], template: Template = .skinsOnly, now: Date, required: inout Int, drawn: inout Int)
        throws -> [String: [String: [String: String]]] {
        var presence: [String: [String: [String: [String]]]] = [:]
        return try runTrips(into: folder, themes: themes, template: template, now: now, required: &required, drawn: &drawn, presence: &presence)
    }

    static func runTrips(into folder: URL, themes: [Theme], template: Template, now: Date, required: inout Int, drawn: inout Int,
                         presence: inout [String: [String: [String: [String]]]]) throws -> [String: [String: [String: String]]] {
        let fm = FileManager.default
        var results: [String: [String: [String: String]]] = [:]
        let cases: [TripFixture?] = [nil] + TripFixture.allCases.map { Optional($0) }
        for theme in themes {
            for fixture in cases {
                let model = TripScreenModel.make(fixture.map { TripFixtures.make($0, now: now) })
                let base = "trip-" + (fixture?.rawValue ?? "none")
                for variant in LabVariant.allCases {
                    let key = variant == .normal ? base : "\(base)-\(variant.rawValue)"
                    let dir = folder.appendingPathComponent(theme.id.rawValue).appendingPathComponent(key)
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    var slots: [String: String] = [:]
                    let typeSize: DynamicTypeSize = switch variant {
                    case .normal, .highContrast, .dark: .large
                    case .themeMaxText: theme.maxDynamicType
                    case .largestText: .accessibility5
                    }
                    let ctx = SlotContext(tokens: theme.tokens(for: Appearance(theme.scheme(for: variant.scheme(for: theme)))).resolved(variant == .highContrast ? solid : nil), send: { _ in })

                    // The Chassis layout draws the trip above the limit of the template's renderer (Line: the largest size), or
                    // the theme's when the template has none (P1b).
                    let chassisLayout = typeSize > template.textLimit(template.trip, theme: theme)

                    func record(_ name: String, applies: Bool, themeSkin: Bool = false, expected: [SlotID]? = nil, _ view: () -> AnyView?) throws {
                        guard applies else { slots[name] = "not shown in this state"; return }
                        if themeSkin { slots[name] = Self.themeSkinLabel; return }
                        guard let v = view() else { slots[name] = "omitted: theme has no TripSkins (Chassis layout draws the screen)"; return }
                        required += 1
                        let recorder = SlotPresenceRecorder()
                        if try write(v, theme: theme, template: template, variant: variant, typeSize: typeSize, now: now, recorder: recorder,
                                     to: dir.appendingPathComponent("\(name).png")) {
                            let lost = (expected ?? []).filter { !recorder.slots.contains($0) }
                            if lost.isEmpty {
                                slots[name] = chassisLayout ? "drawn (one-column layout)" : "drawn"
                                drawn += 1
                            } else {
                                slots[name] = "missing slot: " + lost.map(\.rawValue).joined(separator: ", ")
                            }
                            if expected != nil, !chassisLayout {
                                presence[theme.id.rawValue, default: [:]][key, default: [:]][name] = recorder.reported.map(\.name).sorted()
                            }
                        } else {
                            slots[name] = "missing"
                        }
                    }

                    if variant != .largestText {
                        for slot in SlotID.allCases where slot.isTrip {
                            try record(slot.rawValue, applies: model.slots.contains(slot), themeSkin: template.trip.screen != nil) { theme.trip?.skin(for: slot).map { $0(model, ctx) } }
                        }
                    }
                    // Slot presence only where the theme's skins draw the trip (the Chassis layout draws it as text).
                    // A template with its own trip renderer (Line) draws every slot the model asks for, whatever the theme.
                    let expected = template.trip.screen != nil
                        ? model.slots : theme.trip.map { TripScreen.slotViews(model, skins: $0, ctx: ctx).slots }
                    try record("screen-trip", applies: true, expected: expected) { AnyView(TripScreen(model: model, send: { _ in })) }
                    results[theme.id.rawValue, default: [:]][key] = slots
                }
            }
        }
        return results
    }

    /// ADR-033 PR 2: the Chassis map, every `MapFixture` x variant x theme, drawn by the fixed-clock SwiftUI drawing (no
    /// tiles), so a render is the same on every run. Recorded apart from `run` (the board, trip and state totals and their PNG
    /// counts keep their meaning); the Lab's export button calls it after `run`.
    static func runMaps(into folder: URL, themes: [Theme], now: Date, required: inout Int, drawn: inout Int)
        throws -> [String: [String: String]] {
        let fm = FileManager.default
        var results: [String: [String: String]] = [:]
        for theme in themes {
            for fixture in MapFixture.allCases {
                for variant in [LabVariant.normal, .highContrast, .dark] {
                    let key = variant == .normal ? "map-\(fixture.rawValue)" : "map-\(fixture.rawValue)-\(variant.rawValue)"
                    let dir = folder.appendingPathComponent(theme.id.rawValue).appendingPathComponent(key)
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    let tokens = theme.tokens(for: Appearance(theme.scheme(for: variant.scheme(for: theme)))).resolved(variant == .highContrast ? solid : nil)
                    let view = AnyView(ChassisMap(model: MapFixtures.make(fixture, now: now), tokens: tokens).frame(height: 360))
                    required += 1
                    if try write(view, theme: theme, variant: variant, typeSize: .large, now: now, to: dir.appendingPathComponent("map.png")) {
                        drawn += 1
                        results[theme.id.rawValue, default: [:]][key] = "drawn"
                    } else {
                        results[theme.id.rawValue, default: [:]][key] = "missing"
                    }
                }
            }
        }
        return results
    }

    /// One PNG; false when nothing was drawn. The look goes in through the one modifier (theme + template); the
    /// Chassis clock is fixed at the export's instant, so nothing ticks between the fixtures and the render.
    static func write(_ view: AnyView, theme: Theme, template: Template = .skinsOnly, variant: LabVariant, typeSize: DynamicTypeSize,
                      now: Date? = nil, recorder: SlotPresenceRecorder? = nil, to url: URL) throws -> Bool {
        let framed = view.frame(width: width)
        let probed: AnyView = recorder.map { AnyView(framed.recordingSlotPresence(into: $0)) } ?? AnyView(framed)
        let content = probed
            .look(Look(theme: theme, template: template, glyphColours: GlyphColourStore(defaults: UserDefaults.standard).read()), appearance: .system)
            .environment(\.chassisClock, now.map(ChassisClock.fixed) ?? .live)
            .environment(\.forcedSolidContrast, variant == .highContrast ? solid : nil)
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.colorScheme, variant.scheme(for: theme))
            .environment(\.chassisStaticLayout, true)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        // The largest text makes screens very tall; renders are capped at
        // 10,000 px, so those are drawn at 1x rather than squeezed.
        renderer.scale = typeSize.isAccessibilitySize ? 1 : 2
        // A blank image (one colour), or one showing SwiftUI's "cannot
        // render this control" placeholder, is not a drawn slot.
        guard let image = renderer.cgImage, image.width > 0, image.height > 0, !isBlank(image), !hasPlaceholder(image),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// SwiftUI draws a control it cannot render (UIKit-backed text fields,
    /// segmented pickers) as a yellow box with a red sign.
    static func hasPlaceholder(_ image: CGImage) -> Bool {
        let w = 128, h = max(1, 128 * image.height / max(1, image.width))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drew: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return false }
        var yellow = 0
        for i in stride(from: 0, to: pixels.count, by: 4)
        where pixels[i] > 240 && (190...215).contains(pixels[i + 1]) && pixels[i + 2] < 20 { yellow += 1 }
        return yellow > 40
    }

    /// True when (nearly) every pixel is the colour of the first one.
    static func isBlank(_ image: CGImage) -> Bool {
        let w = 64, h = max(1, 64 * image.height / max(1, image.width))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drew: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return true }
        let first = Array(pixels[0..<4])
        var differing = 0
        for i in stride(from: 0, to: pixels.count, by: 4) where Array(pixels[i..<i + 4]) != first { differing += 1 }
        return differing < (w * h) / 200
    }
}
#endif
