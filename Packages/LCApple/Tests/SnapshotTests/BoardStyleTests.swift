import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
@testable import TokenSkins
import Testing
import TemplateLine

// Board styles (owner, 11 Dec): Split-flap, Minimal and Widget draw the departures list, in both templates and all three themes, in
// the theme's colours. Failure modes, each with a test: S1 a style drops a slot (the list, the open row's stops) or a template's
// own slot; S2 a row drops what it tells (time, place, platform, status, line, coaches, reason); S3 VoiceOver hears another
// label, or a row loses its "Stops"; S4 a style runs off a narrow phone, at a large size or in a chosen font; S5 words under
// 4.5:1, Day or Night; S6 a locked row acts; S7 the Widget board hides departures with no way to them; S8 a template draws its own
// list for a style (the choice does nothing); S9 the route's marks do not reach a style.

@MainActor
private enum Styled {
    static let now = GoldenRender.now
    static let themes = ["wayfinder", "convoy", "grid"]
    static let styles = BoardStyle.allCases.filter { $0 != .theme }
    static var templates: [Template] { TemplateRegistry.all }

    static func model(expanded: Bool = false) -> BoardModel { LabData.model(.f05, now: now, expanded: expanded) }

    static func screen(_ m: BoardModel, _ theme: String, _ template: Template, _ choice: AppearanceChoice, send: @escaping (Intent) -> Void = { _ in }) -> some View {
        BoardScreen(model: m, send: send, refresh: {}).look(Look(theme: TestThemes.theme(theme), template: template), appearance: choice)
    }

    static func draw(_ m: BoardModel, _ theme: String, _ template: Template, _ choice: AppearanceChoice) -> LineDrawn {
        let rec = SlotPresenceRecorder()
        let png = GoldenRender.png(screen(m, theme, template, choice).recordingSlotPresence(into: rec), scheme: GoldenRender.scheme(for: TestThemes.theme(theme)))
        return LineDrawn(png: png, slots: rec.slots, fields: Set(rec.reported.compactMap { if case .field(let f) = $0 { f } else { nil } }))
    }

    /// The size the departures list takes when offered `width` and as much height as it wants.
    static func listSize(_ m: BoardModel, _ theme: String, _ choice: AppearanceChoice, _ size: DynamicTypeSize, width: CGFloat) -> CGSize {
        let t = TestThemes.theme(theme)
        _ = Look(theme: t)
        let c = SlotContext(tokens: t.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: size, appearance: choice), send: { _ in })
        let r = ImageRenderer(content: SkinDepartures(m: m, c: c, variants: SkinVariants()).environment(\.chassisAppearanceChoice, choice)
            .environment(\.chassisClock, .fixed(now)).environment(\.chassisStaticLayout, true).environment(\.dynamicTypeSize, size))
        r.proposedSize = ProposedViewSize(width: width, height: nil)
        var out = CGSize.zero
        r.render { s, _ in out = s }
        return out
    }
}

private extension BoardModel {
    @MainActor func replacing(rows: [BoardRowModel]) -> BoardModel { LineProbe.board(self, expanding: expandedRowID, rows: rows) }
}

@Suite("Board styles: every row keeps what it is")
@MainActor
struct BoardStyleRowTests {
    @Test("S1, S2, S8: the same slots as the theme's board, everything a row tells, and a drawing of its own", arguments: BoardStyle.allCases.filter { $0 != .theme }, ["wayfinder", "convoy", "grid"])
    func slotsAndFields(_ style: BoardStyle, _ theme: String) {
        for template in Styled.templates {
            for expanded in [false, true] {
                let m = Styled.model(expanded: expanded), tag = "\(style) \(template.id.rawValue) x \(theme) open:\(expanded)"
                let own = Styled.draw(m, theme, template, .system), styled = Styled.draw(m, theme, template, AppearanceChoice(boardStyle: style))
                #expect(styled.slots == own.slots, "\(tag): \(styled.slots.symmetricDifference(own.slots))")
                #expect(styled.slots.contains(.board) && styled.slots.contains(.callingPoints) == expanded, "\(tag)")
                // The replacement bus that starts here is the seventh row: behind "All 7 departures" on the Widget board.
                let last: Set<SlotField> = style == .widget ? [] : [.replacementBus, .terminus]
                #expect(styled.fields.isSuperset(of: last.union([.scheduled, .destination, .platform, .status, .line, .coaches, .uncertainty, .reason])), "\(tag): \(styled.fields)")
                #expect(styled.png != nil && styled.png != own.png, "\(tag): the style changed nothing")
            }
        }
    }

    @Test("the Platforms tab is the template's in every style")
    func platformsTab() {
        let m = LabData.model(.f05, now: Styled.now, tab: .platforms)
        for template in Styled.templates {
            #expect(Styled.draw(m, "convoy", template, .system).png == Styled.draw(m, "convoy", template, AppearanceChoice(boardStyle: .widget)).png, "\(template.id.rawValue)")
        }
    }

    @Test("a board with no departures draws only its state line, in every style", arguments: [LabFixture.f07, .f08])
    func emptyBoard(_ f: LabFixture) {
        let m = LabData.model(f, now: Styled.now)
        for template in Styled.templates {
            for style in Styled.styles {
                let d = Styled.draw(m, "wayfinder", template, AppearanceChoice(boardStyle: style))
                #expect(d.slots.contains(.states) && d.slots.contains(.board), "\(style) \(template.id.rawValue): \(d.slots)")
            }
        }
    }

    /// The shell sends through the context (dropped while locked) and Show all is a plain Button (the host's gate disables it), so the
    /// lock holds a style as it holds the theme's board (`LockReviewTests`).
    @Test("S3, S6: rows are drawn in one shell: no style has a label, a tap, a gesture or a Stops control of its own")
    func oneShell() throws {
        let s = try SourceTree.read("BoardStyles.swift")
        for own in ["spokenLabel", "tapIntent", "StopsControl(", "accessibilityLabel", "esture(", "c.send(", "ForEach(m.rows)"] { #expect(!s.contains(own), "\(own)") }
        #expect(s.components(separatedBy: "SkinRowShell(r: r, m: m, c: c)").count - 1 == 2 && s.components(separatedBy: "Button {").count - 1 == 1, "Minimal's row, the Widget's card; its Show all")
        let board = try SourceTree.read("SkinBoard.swift")
        #expect(board.components(separatedBy: "r.spokenLabel(now: clock.now(), source: m.sourceLine").count - 1 == 1, "one spoken label, the shell's")
        // The shell's one tap: the button and the VoiceOver action both send the row's own intent (a button that sent nothing drew the same).
        #expect(board.contains("Button { c.send(r.tapIntent) } label: { content.contentShape(Rectangle()) }") && board.contains(".accessibilityAction { c.send(r.tapIntent) }"),
                "a row's tap sends its intent")
    }

    @Test("S9: a marked row is drawn differently, in both templates and every style", arguments: BoardStyle.allCases)
    func routeMarks(_ style: BoardStyle) {
        let choice = AppearanceChoice(boardStyle: style)
        func marked(_ mark: RouteMark) -> BoardModel {
            let m = Styled.model()
            var rows = m.rows
            for i in rows.indices where (rows[i].id == "F05-3") == (mark == .bold) { rows[i].routeMark = mark }
            return m.replacing(rows: rows)
        }
        for template in Styled.templates {
            for theme in ["wayfinder", "convoy"] {
                let plain = Styled.draw(Styled.model(), theme, template, choice).png
                let bold = Styled.draw(marked(.bold), theme, template, choice).png, gray = Styled.draw(marked(.gray), theme, template, choice).png
                #expect(bold != plain && gray != plain && bold != gray, "\(style) \(template.id.rawValue) x \(theme)")
            }
        }
    }
}

@Suite("Board styles: they fit and they read")
@MainActor
struct BoardStyleLegibilityTests {
    /// iPhone SE width less the templates' page margins.
    private static let narrow: CGFloat = 375 - 2 * Space.l

    @Test("S4: no row is wider than the phone, at the default, JB's and an accessibility size", arguments: BoardStyle.allCases.filter { $0 != .theme }, [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5])
    func fits(_ style: BoardStyle, _ size: DynamicTypeSize) {
        for theme in Styled.themes {
            let s = Styled.listSize(Styled.model(expanded: true), theme, AppearanceChoice(boardStyle: style), size, width: Self.narrow)
            #expect(s.height > 200 && s.width <= Self.narrow + 0.5, "\(style) \(theme) \(size): \(s)")
        }
    }

    /// The widest and a monospaced face of the twelve (Space Mono, Montserrat) and a serif; every theme, the theme's own board too.
    @Test("S4: nor with a chosen font", arguments: ["SpaceMono", "Montserrat", "EBGaramond"], [DynamicTypeSize.large, .accessibility2])
    func fitsInAFont(_ file: String, _ size: DynamicTypeSize) throws {
        let folder = SourceTree.package("LCApple").deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppResources/Fonts")
        let names = try ["Regular", file == "SpaceMono" ? "Bold" : "SemiBold"].map { weight in
            let url = folder.appendingPathComponent("\(file)-\(weight).ttf")
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            let d = try #require((CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first)
            return try #require(CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String)
        }
        let font = AppearanceFont(regular: names[0], emphasized: names[1])
        for theme in Styled.themes {
            for style in BoardStyle.allCases {
                let s = Styled.listSize(Styled.model(), theme, AppearanceChoice(font: font, boardStyle: style), size, width: Self.narrow)
                #expect(s.height > 200 && s.width <= Self.narrow + 0.5, "\(file) \(style) \(theme) \(size): \(s)")
            }
        }
    }

    @Test("S5: every word reads at 4.5:1 on what is drawn under it, Day and Night, a greyed board too", arguments: BoardStyle.allCases.filter { $0 != .theme }, ["wayfinder", "convoy", "grid"])
    func reads(_ style: BoardStyle, _ id: String) throws {
        let theme = TestThemes.theme(id)
        for dark in [false, true] {
            for gray in [false, true] {
                var rows = Styled.model().rows
                if gray { for i in rows.indices where i != 2 { rows[i].routeMark = .gray } }
                let tag = "style-\(style)-\(id)-\(dark ? "night" : "day")\(gray ? "-gray" : "")"
                let look = Look(theme: theme, template: TemplateLine.template)
                let view = BoardScreen(model: Styled.model().replacing(rows: rows), send: { _ in }, refresh: {}).look(look, appearance: AppearanceChoice(boardStyle: style))
                let img = try C149.hosted(view.buttonStyle(.borderless), appearance: dark ? .darkAqua : .aqua, name: tag)
                let v = R94.verdict(img, tokens: theme.tokens(for: dark ? .dark : .light))
                #expect(v.text.count >= 3, "\(tag): only \(v.text.count) pieces of text")
                #expect(v.failing.isEmpty, "\(tag): under 4.5:1: \(v.failing)")
            }
        }
    }

    /// The screen scan counts letters under 1.6:1 as faint marks, so the flaps (first drawn in the system's black on a dark sign) are
    /// judged by themselves: the letters are in the ink they are given, and it reads on the board's ground.
    @Test("S5: a flap's letters are drawn in the board's ink and read on it", arguments: ["wayfinder", "convoy", "grid"], [ColorScheme.light, .dark])
    func flapsRead(_ id: String, _ scheme: ColorScheme) throws {
        let c = SlotContext(tokens: TestThemes.theme(id).drawnTokens(scheme, solid: nil, reduceMotion: false), send: { _ in })
        let a = c.tokens.colors
        for (name, ctx, ink) in [("text", c, a.boardText), ("alert", c, a.boardAlert), ("accent", c, c.boardAccent), ("gray", c.boardMarked(.gray), c.boardMarked(.gray).tokens.colors.boardText)] {
            let drawn = try #require(GoldenRender.png(Button {} label: { SkinFlaps(text: "08:19", c: ctx, ink: ink) }.buttonStyle(.plain).padding(8).background(a.boardBackground), scheme: scheme))
            let on = ink.opacity(1).resolve(in: EnvironmentValues()), alpha = Double(on.opacity)
            let solid = a.boardBackground.blended(toward: Color(.sRGB, red: Double(on.red), green: Double(on.green), blue: Double(on.blue)), by: alpha)
            let want = R94.rgb(solid)
            #expect(LineProbe.pixels(near: (want.r, want.g, want.b), in: drawn, tolerance: 24) > 60, "\(id) \(scheme) \(name): the letters are not in their ink")
            #expect(WCAGContrast.ratio(solid, a.boardBackground) >= 4.5, "\(id) \(scheme) \(name)")
        }
    }

    @Test("High Contrast: two colours only, in every style")
    func highContrast() throws {
        for style in Styled.styles {
            let png = try #require(Styled.draw(Styled.model(), "wayfinder", TemplateLine.template, AppearanceChoice(mode: .highContrast, boardStyle: style)).png)
            #expect(LineProbe.colouredPixels(png) == 0, "\(style)")
        }
    }
}

// MARK: Two faults seen in the pictures of 11 Dec (Line x Convoy at West Ham)
//
// P1: on the Split-flap sign a row's second line and the DEST heading start left of the destination. The time column was
//     reserved at the scaled 52 pt of the plain clock in two places (the heading, the second line's inset), while the row's own
//     time is only AT LEAST that wide: five flaps are wider (about 65 pt), so the destination moved right and the other two did not.
// P2: the line's plate is lettered bigger than the destination. The plate was always the theme's numerals (20 pt in Wayfinder and
//     Convoy), whatever the row's destination is drawn in: 15 pt on the sign, 20 pt bold on Minimal and Widget.
// F05 is all National Rail (operators, no plate), so these draw a board of lines: a plate with words, a plate alone, an operator.

@MainActor
private enum Sign {
    static let width: CGFloat = 375 - 2 * Space.l
    static let navy: ChassisLineColour = { _, _ in Color(.sRGB, red: 0, green: 0.1, blue: 0.4, opacity: 1) }

    static func rows() -> [[String: Any]] {
        func t(_ m: Double) -> String { LabData.iso(Styled.now.addingTimeInterval(m * 60)) }
        return [
            ["mode": "tube", "line": "Jubilee", "platform": "5", "destination": "Stanmore", "scheduledAt": t(1), "expectedAt": t(1),
             "secondsToArrive": 60, "serviceId": "W-1", "currentLocation": "Between Stratford and West Ham"],
            ["mode": "dlr", "line": "DLR", "platform": "4", "destination": "Stratford International", "scheduledAt": t(2), "expectedAt": t(2),
             "secondsToArrive": 120, "serviceId": "W-2"],
            ["mode": "national-rail", "line": "c2c", "operator": "c2c", "platform": "8", "destination": "Shoeburyness", "scheduledAt": t(3),
             "expectedAt": t(3), "secondsToArrive": 180, "status": "On time", "serviceId": "W-3"],
        ]
    }

    static func model(_ rows: [[String: Any]] = rows()) -> BoardModel {
        let board = LabData.decode(["board": "departures", "generatedAt": LabData.iso(Styled.now), "rows": rows, "messages": []])
        return BoardModel.make(stationName: "West Ham", isNationalRail: false, state: .loaded(data(board, source: .liveTfL)),
                               capabilities: .baseline, tab: .departures, filter: .all, expandedRowID: nil)
    }

    /// The sign's context with every word black on white, and its lettering as `SkinDepartures` sets it for Split-flap, in an
    /// installed monospaced face at the iOS size of the style (the Mac renderer draws a system text style smaller than the phone
    /// does, where five flaps are barely wider than the column: as KB2, the test is never kinder than the phone).
    static func context(_ theme: String) -> SlotContext {
        var t = TestThemes.theme(theme).drawnTokens(.light, solid: nil, reduceMotion: false)
        t.shape = TestThemes.theme("wayfinder").drawnTokens(.light, solid: nil, reduceMotion: false).shape
        t.type.board = TypeRole(.custom("Menlo-Bold", fallback: .monospaced), .bold, .subheadline, uppercase: true)
        t.colors.boardText = .black
        t.colors.boardAlert = .black
        t.colors.boardBackground = .white
        t.colors.extra = [:]
        return SlotContext(tokens: t, send: { _ in })
    }

    struct Ink {
        let w: Int, h: Int, rgba: [UInt8], scale: Double

        func isInk(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return rgba[i + 3] > 200 && Int(rgba[i]) + Int(rgba[i + 1]) + Int(rgba[i + 2]) < 600
        }

        /// The runs of pixel rows that hold ink, top to bottom.
        var bands: [Range<Int>] {
            var out: [Range<Int>] = [], start: Int?
            for y in 0...h {
                let ink = y < h && (0..<w).contains { isInk($0, y) }
                if ink, start == nil { start = y }
                if !ink, let s = start { out.append(s..<y); start = nil }
            }
            return out
        }

        /// The widest run of ink on one pixel row of `rows`, in points: a rule runs the width of the sign.
        func widestRun(_ rows: Range<Int>) -> Double {
            Double(rows.map { y in (0..<w).filter { isInk($0, y) }.count }.max() ?? 0) / scale
        }

        /// The left edges, in points, of the groups of ink in `rows` that at least `gap` points of blank separate.
        func starts(_ rows: Range<Int>, gap: Double) -> [Double] {
            var out: [Double] = [], last: Int?
            for x in 0..<w where rows.contains(where: { isInk(x, $0) }) {
                if last.map({ Double(x - $0) / scale > gap }) ?? true { out.append(Double(x) / scale) }
                last = x
            }
            return out
        }
    }

    /// One row on the sign, drawn alone under the headings.
    static func draw(_ row: [String: Any], _ theme: String, flaps: Bool) -> Ink? {
        var v = SkinVariants()
        v.flaps = flaps
        v.ruled = true
        let view = SkinBoardPanel(m: model([row]), c: context(theme), variants: v)
            .frame(width: width, alignment: .leading).background(Color.white)
            .environment(\.chassisGlyphColours, .standard).chassisLineColour(navy)
        guard let png = GoldenRender.png(view), let p = GoldenRender.pixels(png) else { return nil }
        return Ink(w: p.w, h: p.h, rgba: p.rgba, scale: Double(p.w) / Double(GoldenRender.width))
    }
}

@Suite("Board styles: the sign's columns line up and the plate stays under the destination")
@MainActor
struct BoardStylePictureTests {
    /// The heading band, then the rules, then the row: its first band is the main line (time, a gap, the destination ...), and
    /// what is under it is the second line. These rows have no direction, so nothing else is drawn under the main line.
    @Test("P1: on the sign the DEST heading and a row's second line start where its destination starts", arguments: ["wayfinder", "convoy"], [true, false])
    func signColumns(_ theme: String, flaps: Bool) throws {
        for (i, row) in Sign.rows().enumerated() {
            let img = try #require(Sign.draw(row, theme, flaps: flaps), "nothing drawn")
            let bands = img.bands, tag = "\(theme) flaps:\(flaps) row \(i + 1)"
            let rules = bands.indices.filter { img.widestRun(bands[$0]) > Double(Sign.width) * 0.8 }
            let firstRule = try #require(rules.first, "\(tag): no rule under the headings"), lastRule = try #require(rules.last)
            try #require(firstRule == 1 && bands.count >= lastRule + 3, "\(tag): not a heading, rules, a main line and a second line: \(bands)")
            let heading = img.starts(bands[0], gap: 6), main = img.starts(bands[lastRule + 1], gap: 6)
            try #require(heading.count == 4 && main.count >= 3, "\(tag): the columns were not found: headings \(heading), row \(main)")
            let destination = main[1]
            let second = try #require(bands[(lastRule + 2)...].flatMap { img.starts($0, gap: 6).prefix(1) }.min())
            #expect(abs(heading[1] - destination) <= 1, "\(tag): DEST starts at \(heading[1]) pt, the destination at \(destination) pt")
            #expect(abs(second - destination) <= 1, "\(tag): the second line starts at \(second) pt, the destination at \(destination) pt")
        }
    }

    @Test("P2: the line's plate is lettered smaller than the destination above it", arguments: BoardStyle.allCases.filter { $0 != .theme }, ["wayfinder", "convoy", "grid"])
    func plateUnderDestination(_ style: BoardStyle, _ theme: String) throws {
        for template in Styled.templates {
            let roles = FieldRoleRecorder(), tag = "\(style) \(template.id.rawValue) x \(theme)"
            let drawn = GoldenRender.png(Styled.screen(Sign.model(), theme, template, AppearanceChoice(boardStyle: style)).chassisLineColour(Sign.navy)
                .recordingFieldRoles(into: roles), scheme: GoldenRender.scheme(for: TestThemes.theme(theme)))
            try #require(drawn != nil, "\(tag): nothing drawn")
            let plate = try #require(roles.roles[.line], "\(tag): no plate drawn"), destination = try #require(roles.roles[.destination], "\(tag): no destination")
            #expect(TypeRole.basePointSize(plate.style) < TypeRole.basePointSize(destination.style),
                    "\(tag): the plate is \(TypeRole.basePointSize(plate.style)) pt, the destination \(TypeRole.basePointSize(destination.style)) pt")
        }
    }
}
