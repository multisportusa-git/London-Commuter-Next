@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
@testable import TemplateCommuter
import Testing
import TestSupport

// K81 follow-up (JB, after PR #475: "known contrast issues were left open"). #475 derived the words on a selected fill from the
// fill. What it left open, each with its test here:
//
//  F6  a system segmented control (the Find a Station sheet's List | Map, the Chassis board's Departures | Arrivals | Platforms)
//      draws its own selected segment, without the rule                        -> noSystemSegmentedControlRemains
//  F7  the I'm on / Take it buttons (any primary action) draw GREY under the Monochrome palette: a mid grey with 4.5:1 words
//      passes the ratio but reads as a disabled button                          -> primaryFillsReadAsActive, tripButtonsReadAsActive
//  F8  the doc comment on `applying` still described the pre-#475 rule         -> applyingDocDescribesTheDerivation
//  F9  a palette's selected fill drifts from the swatch (hue, saturation) or loses 4.5:1 / 3:1 in some scheme
//                                                                              -> paletteFillStillReadsAsThePalette
//  F10 legacy (pre-Look) screens fill a button with the accent and hard-code white words (white on the pale Monochrome grey,
//      or on a light dark-scheme accent)                                       -> legacyFillsUseTheDerivedPair
@Suite("K81 follow-up: every selected, primary and segmented control reads")
@MainActor
struct ContrastFollowupK81Tests {
    // MARK: source helpers

    /// Every non-test Swift file of LC Next (every package layer, the app target layers and the shell; v4: everything
    /// under ios/ but tests).
    static func sourceFiles() -> [URL] {
        ((try? SourceTree.swiftFiles()) ?? []).sorted { $0.path < $1.path }
    }

    /// v4's app target (`ios/LondonCommuter/`) files, as LC Next files.
    static func appTargetFiles() -> [URL] {
        ((try? SourceTree.appTargetSwiftFiles()) ?? []).sorted { $0.path < $1.path }
    }

    static func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    /// The text of `file` (found by name in LC Next) without `//` comments.
    static func code(_ file: String) -> String {
        ((try? SourceTree.read(file)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line)
        }.joined(separator: "\n")
    }

    // MARK: colour helpers

    struct RGB { let r, g, b: Double }
    static func rgb(_ c: Color) -> RGB {
        let x = c.resolve(in: EnvironmentValues())
        return RGB(r: Double(x.red), g: Double(x.green), b: Double(x.blue))
    }
    static func chroma(_ c: Color) -> Double { let x = rgb(c); return max(x.r, x.g, x.b) - min(x.r, x.g, x.b) }
    static func saturation(_ c: Color) -> Double { let x = rgb(c); let mx = max(x.r, x.g, x.b); return mx == 0 ? 0 : chroma(c) / mx }
    static func hue(_ c: Color) -> Double {
        let x = rgb(c), mx = max(x.r, x.g, x.b), d = chroma(c)
        guard d > 0 else { return 0 }
        var h: Double
        if mx == x.r { h = ((x.g - x.b) / d).truncatingRemainder(dividingBy: 6) } else if mx == x.g { h = (x.b - x.r) / d + 2 } else { h = (x.r - x.g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }
    static func hueGap(_ a: Color, _ b: Color) -> Double { let d = abs(hue(a) - hue(b)); return min(d, 360 - d) }
    static func ratio(_ a: Color, _ b: Color) -> Double { CommuterContrast.ratio(a, b) }
    static func hex(_ c: Color) -> String { let x = rgb(c); return String(format: "#%02X%02X%02X", Int((x.r * 255).rounded()), Int((x.g * 255).rounded()), Int((x.b * 255).rounded())) }
    static func fmt(_ v: Double) -> String { String(format: "%.2f", v) }

    /// A fill that is not coloured (a grey) must be strong against the ground (7:1) or it reads as a disabled button; a coloured
    /// fill already reads as live.
    static let coloured = 0.12
    static func readsAsActive(_ fill: Color, on grounds: [Color]) -> Bool {
        chroma(fill) >= coloured || grounds.allSatisfy { ratio(fill, $0) >= 7 }
    }

    // MARK: F6

    @Test("F6: no system segmented control is left: every one is the shared ChassisSegmented (derived fill and words)")
    func noSystemSegmentedControlRemains() {
        var system: [String] = [], shared: [String] = []
        for url in Self.sourceFiles() {
            let body = Self.text(url).split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            let name = SourceTree.relative(url)
            if body.contains(".pickerStyle(.segmented)") || body.contains("UISegmentedControl") { system.append(name) }
            if body.contains("ChassisSegmented(") { shared.append(name) }
        }
        #expect(system.isEmpty, "system segmented controls draw the selected segment without the rule: \(system)")
        for site in ["StationSearchView.swift", "BoardChassisView.swift"].map({ (try? SourceTree.url($0)).map(SourceTree.relative) ?? $0 }) {
            #expect(shared.contains(site), "\(site) draws its segmented control through ChassisSegmented")
        }
    }

    // MARK: F7

    @Test("F7: a primary fill (accent under textOnAccent) is coloured or strong: never a mid grey that reads disabled")
    func primaryFillsReadAsActive() {
        // High Contrast draws the solid pair (21:1, F4 of SelectedControlContrastK81Tests) on its own ground, not the theme's.
        for c in SelectedControlContrastK81Tests.cases() where !c.highContrast {
            let colors = c.tokens.colors
            #expect(Self.readsAsActive(colors.accent, on: [colors.background, colors.surface]),
                    "\(c.tag): accent \(Self.fmt(Self.ratio(colors.accent, colors.background))):1 on the ground, chroma \(Self.fmt(Self.chroma(colors.accent)))")
        }
    }

    @Test("F7: the I'm on / Take it button (actionFill under actionText) reads 4.5:1 and as active in every look")
    func tripButtonsReadAsActive() {
        for c in SelectedControlContrastK81Tests.cases() where !c.highContrast {
            let k = SlotContext(tokens: c.tokens, send: { _ in })
            let floor = SelectedControlContrastK81Tests.isSignalOrangeNative(c) ? 2.8 : 4.5
            let words = Self.ratio(k.actionText, k.actionFill)
            #expect(words >= floor, "\(c.tag): actionText on actionFill \(Self.fmt(words)):1")
            let grounds = [c.tokens.colors.background, c.tokens.colors.surface]
            #expect(Self.readsAsActive(k.actionFill, on: grounds), "\(c.tag): the button fill is a mid grey (reads disabled)")
        }
    }

    // MARK: F8

    @Test("F8: the doc comment on ThemeTokens.applying describes the derived pair, not the pre-K81 black-or-white")
    func applyingDocDescribesTheDerivation() {
        let src = ((try? SourceTree.read("ChassisAppearance.swift")) ?? "")
        guard let a = src.range(of: "/// These tokens with the rider's Palette and Font applied"), let b = src.range(of: "public func applying") else {
            Issue.record("applying and its doc comment not found")
            return
        }
        let doc = String(src[a.lowerBound..<b.lowerBound])
        #expect(!doc.contains("whichever reads better"), "the stale sentence is still there")
        #expect(doc.contains("selectedPair") || doc.contains("SelectedControl"), "the doc names the derivation")
        #expect(doc.lowercased().contains("white"), "the doc says the words are white on a darkened fill")
    }

    // MARK: F9

    static let swatches: [(name: String, hex: String)] = [("Heritage", "#E2667A"), ("Thames", "#C9A227"), ("Verdigris", "#39B36E"), ("Monochrome", "#C9C9C1")]

    @Test("F9: for every palette x theme x scheme the selected fill keeps the swatch's hue and colour, reads 4.5:1 with its words and 3:1 on the ground")
    func paletteFillStillReadsAsThePalette() {
        var table: [String] = []
        for entry in ThemeRegistry.entries {
            for scheme in [ColorScheme.light, .dark] {
                for sw in Self.swatches {
                    let choice = AppearanceChoice(accentHex: sw.hex)
                    guard entry.theme.effective(choice).accentHex != nil else { continue }
                    let t = entry.theme.drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: choice)
                    let colors = t.colors, swatch = Color(hex: sw.hex), tag = "\(entry.theme.id.rawValue)/\(scheme)/\(sw.name)"
                    let words = Self.ratio(colors.textOnAccent, colors.accent)
                    let ground = min(Self.ratio(colors.accent, colors.background), Self.ratio(colors.accent, colors.surface))
                    table.append("K81T|\(tag)|fill \(Self.hex(colors.accent))|words \(Self.fmt(words))|ground \(Self.fmt(ground))|hue \(Self.fmt(Self.hueGap(colors.accent, swatch)))|sat \(Self.fmt(Self.saturation(colors.accent)))/\(Self.fmt(Self.saturation(swatch)))")
                    #expect(words >= 4.5, "\(tag): words \(Self.fmt(words)):1")
                    #expect(ground >= 3, "\(tag): fill on ground \(Self.fmt(ground)):1")
                    if Self.chroma(swatch) >= Self.coloured {
                        #expect(Self.hueGap(colors.accent, swatch) <= 12, "\(tag): hue moved \(Self.fmt(Self.hueGap(colors.accent, swatch))) degrees")
                        #expect(Self.saturation(colors.accent) >= Self.saturation(swatch) * 0.8, "\(tag): colour washed out to \(Self.fmt(Self.saturation(colors.accent)))")
                    }
                }
            }
        }
        // The palette table, once per distinct row, for the PR body.
        for line in Set(table).sorted() { print(line) }
    }

    // MARK: F10

    @Test("F10: no legacy screen fills a shape with the bare accent under hard-coded words: the fill and its words come from the pair")
    func legacyFillsUseTheDerivedPair() {
        var bad: [String] = []
        for url in Self.appTargetFiles() {
            let lines = Self.text(url).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for (i, line) in lines.enumerated() {
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.hasPrefix("//") { continue }
                let fills = l.contains(".background(") || l.contains(".fill(")
                guard fills, l.contains("tokens.accent") else { continue }
                // A dot, a ring, a stroke or a faint tint carries no words.
                if l.contains("Circle()") || l.contains(".stroke(") || l.contains(".opacity(0.") && !l.contains("? tokens.accent :") && !l.contains("? style.tokens.accent :") { continue }
                bad.append("\(url.lastPathComponent):\(i + 1)")
            }
        }
        #expect(bad.isEmpty, "bare accent fills under words: \(bad)")
    }

    // MARK: the shared pieces

    @Test("F6: ChassisSegmented's colours read 4.5:1 (selected words on the selected fill) in every theme x scheme x High Contrast x palette")
    func segmentedColoursRead() {
        for c in SelectedControlContrastK81Tests.cases() {
            let colours = SegmentedColours(c.tokens)
            let floor = SelectedControlContrastK81Tests.isSignalOrangeNative(c) ? 2.8 : 4.5
            #expect(Self.ratio(colours.selectedText, colours.selectedFill) >= floor, "\(c.tag)")
            #expect(Self.ratio(colours.text, colours.track) >= 4.5, "\(c.tag): unselected words on the track")
        }
        for scheme in [ColorScheme.light, .dark] {
            for solid in [nil, AppearanceChoice.highContrastPair] {
                let colours = SegmentedColours.system(solid: solid, scheme: scheme)
                // The system's selected fill is the primary ink: black on white or white on black, 21:1 against the words.
                let fill: Color = solid?.foreground ?? (scheme == .dark ? .white : .black)
                #expect(Self.ratio(colours.selectedText, fill) >= 21 - 0.01, "\(scheme) \(solid == nil ? "std" : "HC")")
            }
        }
    }

    @Test("F7: the derived pair for every palette on the legacy Day, Night and High Contrast grounds reads 4.5:1 and as active (white never on a pale or grey fill)")
    func legacyGroundsGetAReadingPair() {
        let grounds: [(String, [Color])] = [("Day", [Color(hex: "#EDF1F4"), Color(hex: "#FFFFFF")]),
                                            ("Night", [Color(hex: "#1C1C1E"), Color(hex: "#242426")]),
                                            ("HC", [.black, .black])]
        for (name, g) in grounds {
            for hex in ["#FF6A00", "#E2667A", "#C9A227", "#39B36E", "#C9C9C1", "#FFFFFF"] {
                let pair = SelectedControl.pair(Color(hex: hex), on: g)
                #expect(Self.ratio(pair.text, pair.fill) >= 4.5, "\(name) \(hex): words \(Self.fmt(Self.ratio(pair.text, pair.fill))):1")
                #expect(SelectedControl.readsAsActive(pair.fill, on: g), "\(name) \(hex): a grey fill that reads disabled")
                #expect(g.allSatisfy { Self.ratio(pair.fill, $0) >= 3 }, "\(name) \(hex): the fill is a shape")
            }
        }
    }

    @Test("F7: a grey swatch is darkened to 7:1 on a light ground, a coloured one is not held to it; hue is kept")
    func greyIsStrongColourIsKept() {
        let day = [Color(hex: "#EDF1F4"), Color(hex: "#FFFFFF")]
        let grey = SelectedControl.pair(Color(hex: "#C9C9C1"), on: day)
        #expect(day.allSatisfy { Self.ratio(grey.fill, $0) >= 7 }, "Monochrome on Day reads strong, not a mid grey")
        #expect(Self.ratio(grey.text, .white) < 1.02, "white words on it")
        let gold = SelectedControl.pair(Color(hex: "#C9A227"), on: day)
        #expect(Self.hueGap(gold.fill, Color(hex: "#C9A227")) <= 2, "gold stays gold")
        #expect(Self.chroma(gold.fill) >= Self.coloured)
    }
}
