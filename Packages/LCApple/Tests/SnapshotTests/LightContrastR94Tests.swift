import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// Change 157 (R94, P2). Change 149 measured every text band of the Chassis screens in dark mode and found, in LIGHT
// mode, text under 4.5:1 (WCAG AA for body text): the Chassis trip layout's system secondary text (~3.95:1), passed
// stops (~4.1:1), Line's orange "Next" on cream, the trip screen's Back in system blue (~4.0:1) and the On board pill's
// orange offline line. These tests draw the screens exactly as `DarkGroundChange149Tests` does (an `NSHostingView` in a
// window of the system appearance, real scroll views, the ground the hosts really paint), in the LIGHT appearance.
//
// A row band (Change 149) cannot see everything in light mode: Line's rail runs through every row of the journey, so a
// faded passed stop shares its band with black text, and a filled button or card is measured as its fill. So the
// screen is cut into pieces of text (`R94.leaves`): rows of ink, then columns (a gap of 8 px or more), then rows again,
// until a piece will not split. A piece that is mostly one colour is a fill (button, card, chip, plate): its own
// contents are cut again on that colour as their ground. Each piece's contrast is the median, with its ground, of the
// strongest 10% of its ink (as in Changes 143 and 149). What is not text is named, never silently dropped:
// - under 1.6:1: a separator, a card's edge or a fill's rounded corner (text that faint is the dark-mode class, R87,
//   covered by `DarkGroundChange149Tests`); thinner than 5 px: a rule, a divider, a frame's edge or a "·" (whose
//   colour is its words', measured beside it);
// - a mark 3.5 times taller than it is wide: a run of the rail, a node's side, a divider (no word is that shape);
// - a squarish mark (at most 140 px, sides within 0.6-1.67) drawn in the theme's own accent or live FILL colour: the
//   rider's dot, a rail node, a status dot (graphics; non-text contrast is not this check);
// - a piece that touches the edge of the fill it is cut from: the fill's rounded corner;
// - a solid block (16 px square or more) of the accent or live fill inside a piece (a selected chip beside others, a
//   plate, the rider's dot on its rail): split off, its own contents cut on that colour, the rest on the ground;
// - Change 155 (Convoy): the halo of Line's here node (`LineNode(.here)`: a ring of the accent at a part opacity round a
//   dot in the accent; 1.83:1 in Convoy, 1.49:1 and so faint in Wayfinder), found by its shape (`halos`): a piece in
//   that blend inside a found halo is a graphic. A solid block's anti-aliased edge (up to 2 px of its colour part-blended
//   over the ground) is measured by no piece, and a card in the surface colour is a solid block like the accent's. The
//   guard `theHereNodesRingIsAGraphicAndWordsInItsColourStillFail` keeps words in the ring's colour failing;
// - (was: white (`textOnAccent`) on a Signal Orange (`accent`) fill, 2.9:1: fixed by Change 230 / R350, Wayfinder's
//   `textOnAccent` is Ink, 6.26:1; `theOnlyPendingPairIsWhiteOnTheAccentFill` now expects no pending pair anywhere.)
// Buttons with no style of their own are drawn `.borderless`, which is what `.automatic` is on the iPhone (on the Mac it
// is a grey bezel the phone never draws): so the Back and the rows' labels take the tint the phone gives them.
// The renders are written to /tmp/claude-503/c149-renders/r94-*.png.

@MainActor
enum R94 {
    typealias RGB = (r: Int, g: Int, b: Int)

    struct Leaf: CustomStringConvertible {
        let x0: Int, y0: Int, x1: Int, y1: Int
        let contrast: Double
        let ink: RGB, ground: RGB
        var w: Int { x1 - x0 }
        var h: Int { y1 - y0 }
        var description: String {
            "(\(x0),\(y0) \(w)x\(h)) \(String(format: "%.2f", contrast)):1 \(R94.hex(ink)) on \(R94.hex(ground))"
        }
    }

    nonisolated static func hex(_ c: RGB) -> String { String(format: "#%02X%02X%02X", c.r, c.g, c.b) }

    static func rgb(_ color: Color) -> RGB {
        let c = color.resolve(in: EnvironmentValues())
        func v(_ f: Float) -> Int { Int((Double(min(max(f, 0), 1)) * 255).rounded()) }
        return (v(c.red), v(c.green), v(c.blue))
    }

    static func near(_ a: RGB, _ b: RGB, _ tolerance: Int = 30) -> Bool {
        abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) <= tolerance
    }

    /// WCAG contrast of two sRGB pixels (the same formula as `C149.contrast`).
    nonisolated static func contrast(_ a: RGB, _ b: RGB) -> Double {
        func lin(_ v: Int) -> Double { let s = Double(v) / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGB) -> Double { 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) }
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// How much of `mark` over `ground` the pixel `p` is (t, 0...1) and how far it is from that blend (the sum of the
    /// channels): an anti-aliased edge of a mark, or the mark drawn at an opacity, is t in between with a small residual.
    nonisolated static func blend(_ p: RGB, of mark: RGB, over ground: RGB) -> (t: Double, residual: Int) {
        let d = (Double(mark.r - ground.r), Double(mark.g - ground.g), Double(mark.b - ground.b))
        let q = (Double(p.r - ground.r), Double(p.g - ground.g), Double(p.b - ground.b))
        let dd = d.0 * d.0 + d.1 * d.1 + d.2 * d.2
        guard dd > 0 else { return (0, 765) }
        let t = min(1, max(0, (q.0 * d.0 + q.1 * d.1 + q.2 * d.2) / dd))
        return (t, Int((abs(q.0 - t * d.0) + abs(q.1 - t * d.1) + abs(q.2 - t * d.2)).rounded()))
    }

    /// `p` is `mark` at a part opacity over `ground` (not the ground, not the mark itself).
    nonisolated static func isPartOf(_ p: RGB, _ mark: RGB, over ground: RGB, t range: ClosedRange<Double> = 0.15...0.85) -> Bool {
        let b = blend(p, of: mark, over: ground)
        return range.contains(b.t) && b.residual <= 24
    }

    /// A rectangle of pixels.
    struct Box: CustomStringConvertible {
        let x0: Int, y0: Int, x1: Int, y1: Int
        func contains(_ l: Leaf, slack: Int = 2) -> Bool {
            l.x0 >= x0 - slack && l.x1 <= x1 + slack && l.y0 >= y0 - slack && l.y1 <= y1 + slack
        }
        var description: String { "(\(x0),\(y0) \(x1 - x0)x\(y1 - y0))" }
    }

    /// Change 155: the halo of Line's here node (`LineNode(.here)`, TemplateLine/LineRail.swift): a dot filled in the
    /// accent with, round it, a ring of the accent at a part opacity over the ground. Found by its shape: a disc of the
    /// accent (12-100 px, round: sides within 3 px, 65-90% of its box filled) with the accent-over-ground blend on at
    /// least 24 of 36 rays out from its edge to 3 radii. A word in that blend is not round, and has no accent disc in it.
    static func halos(_ img: C149.Image, accent: RGB, groundX: Int? = nil) -> [Box] {
        let gx = groundX ?? img.w - 2, w0 = img.w, h0 = img.h
        // Integer arithmetic on the raw bytes (a debug build scans every full-screen image of the suite).
        return img.px.withUnsafeBufferPointer { px -> [Box] in
            func at(_ x: Int, _ y: Int) -> RGB { let i = (y * w0 + x) * 4; return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2])) }
            var mask = [Bool](repeating: false, count: w0 * h0)
            mask.withUnsafeMutableBufferPointer { m in
                var k = 0, i = 0
                while k < m.count {
                    m[k] = abs(Int(px[i]) &- accent.r) &+ abs(Int(px[i &+ 1]) &- accent.g) &+ abs(Int(px[i &+ 2]) &- accent.b) <= 30
                    k &+= 1; i &+= 4
                }
            }
            var seen = [Bool](repeating: false, count: w0 * h0), stack: [Int] = [], out: [Box] = []
            for start in 0..<(w0 * h0) where mask[start] && !seen[start] {
                // The accent's connected region from here.
                var n = 0, minX = start % w0, maxX = start % w0, minY = start / w0, maxY = start / w0
                seen[start] = true
                stack.append(start)
                while let k = stack.popLast() {
                    let x = k % w0, y = k / w0
                    n += 1; minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                    func visit(_ m: Int) { if mask[m] && !seen[m] { seen[m] = true; stack.append(m) } }
                    if x + 1 < w0 { visit(k + 1) }
                    if x > 0 { visit(k - 1) }
                    if y + 1 < h0 { visit(k + w0) }
                    if y > 0 { visit(k - w0) }
                }
                let w = maxX - minX + 1, h = maxY - minY + 1, filled = Double(n) / Double(w * h)
                guard (12...100).contains(w), abs(w - h) <= 3, (0.65...0.9).contains(filled) else { continue }
                // Rays from its edge (3 px out, past its own anti-aliasing) to 3 radii.
                let cx = Double(minX + maxX) / 2, cy = Double(minY + maxY) / 2, r = Double(max(w, h)) / 2
                let ground = at(gx, Int(cy))
                var hits = 0, reach = 0.0
                for ray in 0..<36 {
                    let a = Double(ray) * .pi / 18
                    var hit = false
                    for d in stride(from: r + 3, through: 3 * r, by: 1) {
                        let x = Int((cx + d * cos(a)).rounded()), y = Int((cy + d * sin(a)).rounded())
                        guard x >= 0, y >= 0, x < w0, y < h0 else { break }
                        if isPartOf(at(x, y), accent, over: ground) { hit = true; reach = max(reach, d) }
                    }
                    if hit { hits += 1 }
                }
                guard hits >= 24 else { continue }
                let R = Int(reach.rounded(.up)) + 2
                out.append(Box(x0: Int(cx) - R, y0: Int(cy) - R, x1: Int(cx) + R + 1, y1: Int(cy) + R + 1))
            }
            return out
        }
    }

    private enum Ground {
        case column(Int)
        case solid(RGB)
    }

    private struct Cutter {
        let px: UnsafeBufferPointer<UInt8>
        let w: Int
        /// The theme's mark colours (accent and live fills): a solid block of one is a plate, chip, node or dot.
        let marks: [RGB]
        var out: [Leaf] = []

        func isNear(_ x: Int, _ y: Int, _ c: RGB, _ tolerance: Int) -> Bool {
            let p = at(x, y)
            return abs(p.r - c.r) + abs(p.g - c.g) + abs(p.b - c.b) <= tolerance
        }

        /// The bounds of a solid block (16 x 16 px or more) of a mark colour in the piece, grown over that colour's
        /// rounded ends and anti-aliased edge; nil when there is none (glyph strokes are thinner than 16 px).
        func solidBlock(_ xs: Range<Int>, _ ys: Range<Int>) -> (xs: Range<Int>, ys: Range<Int>, colour: RGB)? {
            guard xs.count >= 16, ys.count >= 16 else { return nil }
            for colour in marks {
                var run = [Int](repeating: 0, count: xs.count), tall = [Int](repeating: 0, count: xs.count)
                var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
                for y in ys {
                    var h = 0
                    for x in xs {
                        let i = x - xs.lowerBound
                        h = isNear(x, y, colour, 30) ? h + 1 : 0
                        run[i] = h
                        tall[i] = h >= 16 ? tall[i] + 1 : 0
                        if tall[i] >= 16 { minX = min(minX, x - 15); maxX = max(maxX, x); minY = min(minY, y - 15); maxY = max(maxY, y) }
                    }
                }
                guard minX <= maxX else { continue }
                var bx = minX..<(maxX + 1), by = minY..<(maxY + 1)
                func column(_ x: Int) -> Bool { by.contains { isNear(x, $0, colour, 90) } }
                func row(_ y: Int) -> Bool { bx.contains { isNear($0, y, colour, 90) } }
                var grew = true
                while grew {
                    grew = false
                    if bx.lowerBound > xs.lowerBound, column(bx.lowerBound - 1) { bx = (bx.lowerBound - 1)..<bx.upperBound; grew = true }
                    if bx.upperBound < xs.upperBound, column(bx.upperBound) { bx = bx.lowerBound..<(bx.upperBound + 1); grew = true }
                    if by.lowerBound > ys.lowerBound, row(by.lowerBound - 1) { by = (by.lowerBound - 1)..<by.upperBound; grew = true }
                    if by.upperBound < ys.upperBound, row(by.upperBound) { by = by.lowerBound..<(by.upperBound + 1); grew = true }
                }
                return (bx, by, colour)
            }
            return nil
        }

        func at(_ x: Int, _ y: Int) -> RGB {
            let i = (y * w + x) * 4
            return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]))
        }

        /// `block` grown by up to 2 px a side over its anti-aliased edge: a row or column holding the block's colour
        /// part-blended over the ground (Change 155: a dark fill's half-covered last row, #87A6E7 under Convoy's I'm on,
        /// is too far from the fill's colour for `solidBlock`'s growth, and was measured as the words under it). The edge
        /// is measured by no piece; a word's strokes are far taller and wider than 2 px, so no word hides in it.
        func edge(_ block: (xs: Range<Int>, ys: Range<Int>, colour: RGB), within xs: Range<Int>, _ ys: Range<Int>, _ g: Ground)
            -> (xs: Range<Int>, ys: Range<Int>) {
            func soft(_ x: Int, _ y: Int) -> Bool { R94.isPartOf(at(x, y), block.colour, over: ground(g, y), t: 0.15...1) }
            var bx = block.xs, by = block.ys
            for _ in 0..<2 {
                if bx.lowerBound > xs.lowerBound, by.contains(where: { soft(bx.lowerBound - 1, $0) }) { bx = (bx.lowerBound - 1)..<bx.upperBound }
                if bx.upperBound < xs.upperBound, by.contains(where: { soft(bx.upperBound, $0) }) { bx = bx.lowerBound..<(bx.upperBound + 1) }
                if by.lowerBound > ys.lowerBound, bx.contains(where: { soft($0, by.lowerBound - 1) }) { by = (by.lowerBound - 1)..<by.upperBound }
                if by.upperBound < ys.upperBound, bx.contains(where: { soft($0, by.upperBound) }) { by = by.lowerBound..<(by.upperBound + 1) }
            }
            return (bx, by)
        }

        func ground(_ g: Ground, _ y: Int) -> RGB {
            switch g {
            case let .column(gx): at(gx, y)
            case let .solid(c): c
            }
        }

        func delta(_ x: Int, _ y: Int, _ g: RGB) -> Int {
            let i = (y * w + x) * 4
            return abs(Int(px[i]) - g.r) + abs(Int(px[i + 1]) - g.g) + abs(Int(px[i + 2]) - g.b)
        }

        /// Runs of true in `flags` (offset `base`), joining gaps shorter than `gap`.
        nonisolated static func runs(_ flags: [Bool], base: Int, gap: Int) -> [Range<Int>] {
            var out: [Range<Int>] = []
            var start: Int?, lastOn = -1
            for (i, on) in flags.enumerated() where on {
                if let s = start, i - lastOn - 1 >= gap { out.append((base + s)..<(base + lastOn + 1)); start = i }
                if start == nil { start = i }
                lastOn = i
            }
            if let s = start { out.append((base + s)..<(base + lastOn + 1)) }
            return out
        }

        mutating func cut(_ xs: Range<Int>, _ ys: Range<Int>, _ g: Ground, fill: (xs: Range<Int>, ys: Range<Int>)?, depth: Int) {
            guard !xs.isEmpty, !ys.isEmpty else { return }
            let rowFlags = ys.map { y in let gr = ground(g, y); return xs.contains { delta($0, y, gr) > 24 } }
            for rows in Self.runs(rowFlags, base: ys.lowerBound, gap: 1) {
                var colFlags = [Bool](repeating: false, count: xs.count)
                for y in rows {
                    let gr = ground(g, y)
                    for x in xs where !colFlags[x - xs.lowerBound] && delta(x, y, gr) > 24 { colFlags[x - xs.lowerBound] = true }
                }
                for cols in Self.runs(colFlags, base: xs.lowerBound, gap: 8) {
                    if cols == xs && rows == ys {
                        atomic(cols, rows, g, fill: fill, depth: depth)
                    } else {
                        cut(cols, rows, g, fill: fill, depth: depth + 1)
                    }
                }
            }
        }

        mutating func atomic(_ xs: Range<Int>, _ ys: Range<Int>, _ g: Ground, fill: (xs: Range<Int>, ys: Range<Int>)?, depth: Int) {
            // A fill: one colour (to 8 levels a channel) covers half the piece or more.
            var buckets: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
            var ink: [(delta: Int, x: Int, y: Int)] = []
            for y in ys {
                let gr = ground(g, y)
                for x in xs {
                    let d = delta(x, y, gr)
                    guard d > 24 else { continue }
                    ink.append((d, x, y))
                    let c = at(x, y), key = (c.r >> 3) << 10 | (c.g >> 3) << 5 | (c.b >> 3)
                    let e = buckets[key] ?? (0, 0, 0, 0)
                    buckets[key] = (e.n + 1, e.r + c.r, e.g + c.g, e.b + c.b)
                }
            }
            guard !ink.isEmpty else { return }
            if xs.count >= 24, ys.count >= 24, depth < 40, let top = buckets.values.max(by: { $0.n < $1.n }),
               Double(top.n) >= 0.5 * Double(xs.count * ys.count) {
                let colour: RGB = (top.r / top.n, top.g / top.n, top.b / top.n)
                let inner = (xs: (xs.lowerBound + 4)..<(xs.upperBound - 4), ys: (ys.lowerBound + 4)..<(ys.upperBound - 4))
                cut(inner.xs, inner.ys, .solid(colour), fill: inner, depth: depth + 1)
                return
            }
            // A solid block of a mark colour (a selected chip, a plate, the rider's dot) inside a piece: its contents are cut
            // on that colour, the rest of the piece around it on the piece's own ground.
            if depth < 40, let block = solidBlock(xs, ys) {
                let inner = (xs: (block.xs.lowerBound + 4)..<(block.xs.upperBound - 4), ys: (block.ys.lowerBound + 4)..<(block.ys.upperBound - 4))
                if !inner.xs.isEmpty && !inner.ys.isEmpty { cut(inner.xs, inner.ys, .solid(block.colour), fill: inner, depth: depth + 1) }
                let e = edge(block, within: xs, ys, g)
                cut(xs.lowerBound..<e.xs.lowerBound, ys, g, fill: fill, depth: depth + 1)
                cut(e.xs.upperBound..<xs.upperBound, ys, g, fill: fill, depth: depth + 1)
                cut(e.xs, ys.lowerBound..<e.ys.lowerBound, g, fill: fill, depth: depth + 1)
                cut(e.xs, e.ys.upperBound..<ys.upperBound, g, fill: fill, depth: depth + 1)
                return
            }
            // A piece touching the edge of the fill it was cut from is that fill's rounded corner.
            if let f = fill, xs.lowerBound <= f.xs.lowerBound + 1 || xs.upperBound >= f.xs.upperBound - 1
                || ys.lowerBound <= f.ys.lowerBound + 1 || ys.upperBound >= f.ys.upperBound - 1 { return }
            var histogram = [Int](repeating: 0, count: 766)
            for p in ink { histogram[p.delta] += 1 }
            let wanted = max(1, ink.count / 10)
            var threshold = 765, taken = 0
            while threshold > 0 && taken + histogram[threshold] < wanted { taken += histogram[threshold]; threshold -= 1 }
            let strongest = ink.filter { $0.delta >= threshold }
                .map { p in (c: R94.contrast(at(p.x, p.y), ground(g, p.y)), ink: at(p.x, p.y), ground: ground(g, p.y)) }
                .sorted { $0.c < $1.c }
            let m = strongest[strongest.count / 2]
            out.append(Leaf(x0: xs.lowerBound, y0: ys.lowerBound, x1: xs.upperBound, y1: ys.upperBound, contrast: m.c, ink: m.ink, ground: m.ground))
        }
    }

    /// The pieces of ink of `img` (see the header). The ground of a row is its pixel at `groundX` (1 pt in from the right
    /// edge by default), inside a fill the fill's colour; `xs` defaults to all but 20 pt each side (a frame's lines).
    static func leaves(_ img: C149.Image, xs: Range<Int>? = nil, ys: Range<Int>? = nil, groundX: Int? = nil, marks: [RGB] = []) -> [Leaf] {
        let xs = xs ?? 40..<(img.w - 40), ys = ys ?? 0..<img.h, gx = groundX ?? img.w - 2
        return img.px.withUnsafeBufferPointer { px in
            var c = Cutter(px: px, w: img.w, marks: marks)
            c.cut(xs, ys, .column(gx), fill: nil, depth: 0)
            return c.out
        }
    }

    /// The colours a theme fills marks with (the accent and live fills), and its cards (the surface; Change 155: a card
    /// beside the rail and a node is under half its piece, so it was measured as ink and its edges diluted the words'
    /// strongest ink), unless the surface is the ground itself (Wireframe).
    static func marks(_ tokens: ThemeTokens) -> [RGB] {
        let surface = rgb(tokens.colors.surface), ground = rgb(tokens.colors.background)
        return [rgb(tokens.colors.accent), rgb(tokens.colors.live)] + (near(surface, ground, 30) ? [] : [surface])
    }

    struct Verdict {
        var failing: [Leaf] = []
        var pending: [Leaf] = []
        var graphics: [Leaf] = []
        var faint: [Leaf] = []
        var text: [Leaf] = []
    }

    /// Sorts the pieces of a screen drawn in `tokens` into text that fails (under 4.5:1), the one pending pair, marks
    /// that are graphics, faint decorations, and text that reads. `halos`: where the here node's halo is (`halos(_:)`).
    static func judge(_ leaves: [Leaf], tokens: ThemeTokens, halos: [Box] = []) -> Verdict {
        let accent = rgb(tokens.colors.accent), live = rgb(tokens.colors.live), onAccent = rgb(tokens.colors.textOnAccent)
        // The passed-stop rail/node (non-solid themes): LineColumn applies `.opacity(passedOpacity)` to the whole
        // column.  The node dot is `quiet` (textSecondary); the rail segment is `rail` (textPrimary).  Both composite
        // over the ground at 0.55 to produce two distinct dimmed colours — either may dominate a detected leaf.
        func blend(_ src: Color) -> RGB? {
            let alpha = tokens.dim(0.55)
            guard alpha < 1 else { return nil }
            let q = rgb(src), bg = rgb(tokens.colors.background)
            return (Int((Double(q.r) * alpha + Double(bg.r) * (1 - alpha)).rounded()),
                    Int((Double(q.g) * alpha + Double(bg.g) * (1 - alpha)).rounded()),
                    Int((Double(q.b) * alpha + Double(bg.b) * (1 - alpha)).rounded()))
        }
        let passedDim    = blend(tokens.colors.textSecondary)  // node dot (quiet)
        let passedDimRail = blend(tokens.colors.textPrimary)   // rail segment (rail)
        var v = Verdict()
        for l in leaves {
            let squarish = max(l.w, l.h) <= 140 && Double(l.w) / Double(max(l.h, 1)) >= 0.6 && Double(l.w) / Double(max(l.h, 1)) <= 1.67
            if l.contrast < 1.6 || min(l.w, l.h) < 5 { v.faint.append(l) }
            // 3.0 (was 3.5): Convoy's tighter Baloo line height (M0-P5-board-1) shortens the passed-stops rail piece, a dimmed rail with its dots
            // and the here halo, from 3.5 to 3.07 times its width; it is a graphic, not text.
            else if Double(l.h) >= 3.0 * Double(l.w) { v.graphics.append(l) }
            else if squarish && (near(l.ink, accent) || near(l.ink, live)) { v.graphics.append(l) }
            // An arc of the here node's ring: the accent part-blended over the ground, inside a halo found by its shape.
            else if isPartOf(l.ink, accent, over: l.ground), halos.contains(where: { $0.contains(l) }) { v.graphics.append(l) }
            // The passed-stop rail/node dimmed to passedOpacity over the ground: a graphic, not text.
            // Check both colours: node dot (passedDim, textSecondary-derived) and rail segment (passedDimRail, textPrimary-derived).
            else if (passedDim.map { near(l.ink, $0, 20) } ?? false) || (passedDimRail.map { near(l.ink, $0, 20) } ?? false) { v.graphics.append(l) }
            else if l.contrast < 4.5 && near(l.ground, accent, 12) && near(l.ink, onAccent, 60) { v.pending.append(l) }
            else if l.contrast < 4.5 { v.failing.append(l) }
            else { v.text.append(l) }
        }
        return v
    }

    /// A whole screen drawn in `tokens`, cut into pieces and judged.
    static func verdict(_ img: C149.Image, tokens: ThemeTokens) -> Verdict {
        judge(leaves(img, marks: marks(tokens)), tokens: tokens, halos: halos(img, accent: rgb(tokens.colors.accent)))
    }

    /// Change 155: Line's here node as `LineNode(.here)` draws it (a ring in the accent at the dim opacity round a dot in
    /// the accent, on the rail), and words drawn in the ring's own colour where the harness must still see them: beside
    /// the node, 3 pt under an accent fill whose last row is half covered (an anti-aliased edge), in the same piece, and
    /// on a card (the surface, now split off as a mark).
    static func haloProbe(_ t: ThemeTokens) -> some View {
        let s: CGFloat = 18, stroke = max(2, t.shape.stroke * 3)
        let halo = t.colors.accent.opacity(t.dim(0.4))
        let words = Font.system(size: 22, weight: .bold)
        return HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .top) {
                Rectangle().fill(t.colors.textPrimary).frame(width: 4, height: 300)
                ZStack {
                    Circle().stroke(halo, lineWidth: stroke).frame(width: s * 1.45, height: s * 1.45)
                    Circle().fill(t.colors.accent).frame(width: s * 0.85, height: s * 0.85)
                }
                .frame(width: s * 1.45, height: s * 1.45)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Platform 4").font(words).foregroundStyle(halo)
                Text("Leave 08:13").font(words).foregroundStyle(t.colors.textPrimary)
                RoundedRectangle(cornerRadius: 16).fill(t.colors.accent).frame(width: 260, height: 45)
                    // Its last row half covered (1 px of the accent at 55%), as the trip's I'm on drew at the largest size.
                    .overlay(alignment: .bottom) { Rectangle().fill(t.colors.accent.opacity(0.55)).frame(height: 0.5).offset(y: 0.5) }
                Text("Across the road").font(words).foregroundStyle(halo).padding(.top, -9)
                Text("End trip").font(words).foregroundStyle(halo).padding(12).frame(width: 260)
                    .background(RoundedRectangle(cornerRadius: 16).fill(t.colors.surface))
            }
            // A bar down the words' left edge joins their rows into one piece (as Line's rail does).
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(t.colors.textPrimary).frame(width: 3) }
        }
        .padding(.leading, 40).padding(.top, 80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(t.colors.background)
    }
}

@Suite("Change 157 (R94): every piece of text on the Chassis screens reads at 4.5:1 in light mode")
@MainActor
struct LightContrastR94Tests {
    /// Every screen in every theme and template, normal and largest text, in the light system appearance: every piece of
    /// text reads (4.5:1) on the ground drawn under it.
    @Test(arguments: C149.Case.all)
    func everyChassisScreenReadsInLightMode(_ c: C149.Case) throws {
        let theme = ThemeRegistry.theme(c.theme)
        let look = Look(theme: theme, template: TemplateRegistry.template(c.template))
        let typeSize: DynamicTypeSize = c.largest ? .accessibility5 : .large
        let img = try C149.hosted(C149.screen(c.screen, look: look).buttonStyle(.borderless), appearance: .aqua, typeSize: typeSize, name: "r94-\(c.name)-light")
        let v = R94.verdict(img, tokens: theme.tokens)
        #expect(v.text.count >= 3, "\(c.name): only \(v.text.count) pieces of text read")
        #expect(v.failing.isEmpty, "\(c.name): under 4.5:1 in light mode: \(v.failing)")
    }

    /// D-108 regression (R94): convoy × Line trip screens pass in light mode while on-board and offline.
    /// The passed-stop rail/node blends textSecondary at passedOpacity over ground (#97A3B0, 2.28:1) — correctly
    /// a graphic, not text — but was ~2.5× taller than wide, just under the 3.0× rail threshold, reaching v.failing.
    /// Fixed by Change 351 (PR #597): R94.judge now recognises both passedDim and passedDimRail as graphics.
    @Test(arguments: [TripFixture.onBoard, TripFixture.offline])
    func convoyLineTripOnBoardPassesR94(_ fixture: TripFixture) throws {
        let theme = ThemeRegistry.theme("convoy")
        let look = Look(theme: theme, template: TemplateLine.template)
        let img = try C149.hosted(C149.overlayTrip(fixture, look: look).buttonStyle(.borderless), appearance: .aqua,
                                  name: "r94-convoy-line-\(fixture.rawValue)-light")
        let v = R94.verdict(img, tokens: theme.tokens)
        #expect(v.failing.isEmpty, "convoy-line-\(fixture.rawValue): under 4.5:1 in light mode: \(v.failing)")
    }

    /// No text is let through under 4.5:1 any more: the one pair that was (white on Wayfinder's accent fill) was fixed by Change 230.
    /// The test keeps its shape: if a theme's words-on-accent ever drop under 4.5:1 again, the exception must be seen.
    @Test(arguments: ["wayfinder", "wireframe"])
    func theOnlyPendingPairIsWhiteOnTheAccentFill(_ id: String) throws {
        let theme = ThemeRegistry.theme(id)
        let pairOK = R94.contrast(R94.rgb(theme.tokens.colors.textOnAccent), R94.rgb(theme.tokens.colors.accent)) >= 4.5
        let img = try C149.hosted(C149.overlayTrip(.onBoard, look: Look(theme: theme, template: TemplateLine.template)).buttonStyle(.borderless),
                                  appearance: .aqua, name: "r94-pending-\(id)")
        let v = R94.verdict(img, tokens: theme.tokens)
        // (Before Change 230 Wayfinder's End trip was white on Signal Orange: the exception was seen, so it hid nothing else.)
        if pairOK { #expect(v.pending.isEmpty, "\(id): \(v.pending)") } else { #expect(!v.pending.isEmpty, "\(id): End trip not seen") }
        #expect(v.pending.allSatisfy { $0.contrast >= 2.8 }, "\(id): \(v.pending)")
    }

    /// Change 155: Line's here node is a graphic. Its ring (the accent at 40% on the ground: 1.83:1 in Convoy; 1.49:1 in
    /// Wayfinder, under the faint floor, which is why Wayfinder never showed it) is named a graphic, not dropped, and
    /// words in the ring's own colour are still text that fails: beside the node, just under an accent fill whose
    /// anti-aliased last row the harness now treats as the fill's edge, and on a card (now split off as a mark).
    @Test func theHereNodesRingIsAGraphicAndWordsInItsColourStillFail() throws {
        let t = ThemeRegistry.theme("convoy").tokens
        let img = try C149.hosted(R94.haloProbe(t), appearance: .aqua, name: "r94-halo-probe-convoy")
        let v = R94.verdict(img, tokens: t)
        // The node's box (px): its frame at 40 pt, 26.1 pt across, the ring's stroke half outside it.
        let node = (x: 60..<150, y: 140..<240)
        func inNode(_ l: R94.Leaf) -> Bool {
            l.x0 >= node.x.lowerBound && l.x1 <= node.x.upperBound && l.y0 >= node.y.lowerBound && l.y1 <= node.y.upperBound
        }
        #expect(!v.failing.contains(where: inNode), "the here node's ring is not text: \(v.failing.filter(inNode))")
        #expect(v.graphics.contains { inNode($0) && $0.contrast >= 1.6 && $0.contrast < 4.5 }, "the ring is not named a graphic: \(v.graphics)")
        let words = v.failing.filter { $0.x0 >= 150 }
        #expect(words.contains { $0.y1 < 240 }, "'Platform 4' in the ring's colour, beside the node, must fail: \(v.failing)")
        #expect(words.contains { $0.y0 > 405 && $0.y1 < 470 }, "'Across the road' in the ring's colour, under the accent fill, must fail: \(v.failing)")
        #expect(words.contains { $0.y0 > 470 && $0.ground.r >= 250 }, "'End trip' in the ring's colour, on a card, must fail on the card: \(v.failing)")
        #expect(v.failing.allSatisfy { $0.x0 >= 150 && ($0.y1 < 240 || $0.y0 > 405) }, "only the two lines in the ring's colour fail: \(v.failing)")
    }

    /// Both passedDim colours (node dot = textSecondary, rail segment = textPrimary, each blended at passedOpacity)
    /// are not close (within 20 channels) to any actual text colour: the graphic-exclusion in `judge` won't silently
    /// swallow legitimate text in any non-solid theme (convoy, wayfinder, grid, obsidian, hallows).
    @Test func thePassedRailDimIsNotATextColour() {
        for themeId in ["convoy", "wayfinder", "grid", "obsidian", "hallows"] {
            let t = ThemeRegistry.theme(themeId).tokens
            let alpha = t.dim(0.55)
            guard alpha < 1 else { continue }
            let bg = R94.rgb(t.colors.background)
            func blended(_ src: Color) -> R94.RGB {
                let q = R94.rgb(src)
                return (Int((Double(q.r) * alpha + Double(bg.r) * (1 - alpha)).rounded()),
                        Int((Double(q.g) * alpha + Double(bg.g) * (1 - alpha)).rounded()),
                        Int((Double(q.b) * alpha + Double(bg.b) * (1 - alpha)).rounded()))
            }
            let pdNode = blended(t.colors.textSecondary)  // node dot
            let pdRail = blended(t.colors.textPrimary)    // rail segment
            for color in [t.colors.textPrimary, t.colors.textSecondary, t.colors.accentText,
                          t.colors.liveText, t.colors.warningText] {
                let c = R94.rgb(color)
                let distNode = abs(c.r - pdNode.r) + abs(c.g - pdNode.g) + abs(c.b - pdNode.b)
                let distRail = abs(c.r - pdRail.r) + abs(c.g - pdRail.g) + abs(c.b - pdRail.b)
                #expect(distNode > 20, "\(themeId): a text colour is within 20 channels of passedDim (node) — the graphic-exclusion may swallow it")
                #expect(distRail > 20, "\(themeId): a text colour is within 20 channels of passedDimRail — the graphic-exclusion may swallow it")
            }
        }
    }

    /// The On board pill (system chrome, it follows the system appearance) reads in light mode, its offline line too.
    @Test(arguments: [TripFixture.onBoard, .offline])
    func theOnBoardPillReadsInLightMode(_ fixture: TripFixture) throws {
        let session = ScriptedTripSession(TripFixtures.make(fixture, now: C149.now))
        let root = TripRoot(session: { session }, isEnabled: { true }, now: { Date() })
        let pill = try #require(OnBoardPillPresentation.make(session.current, at: C149.now))
        if fixture == .offline { #expect(pill.stateLine != nil, "the offline fixture has no state line to measure") }
        let view = OnBoardPillView(root: root, pill: pill).padding(12).frame(maxHeight: .infinity, alignment: .top)
        let img = try C149.hosted(view.buttonStyle(.borderless), appearance: .aqua, name: "r94-pill-\(fixture.rawValue)-light")
        // The capsule's rows: where the column right of the words (left of the close button) differs from the window.
        let gx = 640, outside = img.rgb(gx, img.h - 10)
        let rows = (0..<img.h).filter { y in let c = img.rgb(gx, y); return abs(c.0 - outside.0) + abs(c.1 - outside.1) + abs(c.2 - outside.2) > 6 }
        let top = try #require(rows.first), bottom = try #require(rows.last)
        try #require(bottom - top > 60, "no capsule found")
        let pieces = R94.leaves(img, xs: 60..<620, ys: (top + 8)..<(bottom - 8), groundX: gx).filter { $0.contrast >= 1.6 && min($0.w, $0.h) >= 5 }
        #expect(pieces.count >= (fixture == .offline ? 2 : 1), "pill \(fixture): \(pieces)")
        let weak = pieces.filter { $0.contrast < 4.5 }
        #expect(weak.isEmpty, "pill \(fixture): under 4.5:1 \(weak)")
    }
}
