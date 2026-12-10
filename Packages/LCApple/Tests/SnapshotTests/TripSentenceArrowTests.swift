@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreGraphics
import CoreText
import Foundation
import SwiftUI
import Testing
@testable import ThemeWireframe

// Change 132 (JB, 14 Oct, 22:5x: "Same needle, pre-rendered"). A trip sentence with a worked-out heading draws the
// same compass needle as the direction label (`location.north.fill`, turned to the heading) right after the italic
// bound abbreviation: one needle per computed heading, none after a sign word, none for `.unknown` or a bad bearing,
// and the spoken words unchanged (the needle is not read). Each of these failed before the change.

@Suite("Trip sentences: the compass needle after a worked-out heading (Change 132)")
struct TripSentenceArrowTests {
    let now = TripFixtures.referenceNow

    func changeTo(_ direction: DirectionLabel?) -> TripLine {
        TripLine(.changeTo, TripLineArgs(time: now, minutes: 6, point: "3", pointKind: .platform, line: "DLR", direction: direction))
    }

    func arrows(_ pieces: [TripTextPiece]) -> [CompassPoint8] {
        pieces.compactMap { if case .arrow(let p) = $0 { p } else { nil } }
    }

    // Failure mode: the sentence's runs lose which point the heading was worked out as, so no needle can be drawn.
    @Test func aComputedHeadingRunCarriesItsPoint() throws {
        for point in CompassPoint8.allCases where point != .unknown {
            let line = changeTo(DirectionLabel(heading: point, basis: .routeGeometry))
            let computed = line.runs().filter { $0.style == .computed }
            #expect(computed.count == 1, "\(point)")
            #expect(computed.first?.point == point, "\(point)")
            #expect(line.runs().filter { $0.style != .computed }.allSatisfy { $0.point == nil })
        }
    }

    // Failure mode: the sentence shows the italic NB with no needle (the label has one, the sentence did not).
    @Test func oneNeedleRightAfterTheItalicHeading() throws {
        let runs = changeTo(DirectionLabel(heading: .e, basis: .routeGeometry)).runs()
        let pieces = TripText.pieces(runs)
        #expect(arrows(pieces) == [.e])
        let arrow = try #require(pieces.firstIndex { if case .arrow = $0 { true } else { false } })
        guard arrow > 0, case .words(let before) = pieces[arrow - 1] else {
            Issue.record("the needle has no words before it")
            return
        }
        #expect(before.last?.style == .computed && before.last?.text == "EB", "the needle follows the italic EB")
        // The words, in order, are the sentence's runs exactly: the needle adds no word.
        let words: [TripTextRun] = pieces.flatMap { piece -> [TripTextRun] in
            if case .words(let w) = piece { return w }
            return []
        }
        #expect(words == runs)
    }

    // Failure mode: a signed direction ("Eastbound") also gets a needle (JB: signage alone, never both).
    @Test func aSignWordGetsNoNeedle() {
        let signed = changeTo(DirectionLabel(sign: "Eastbound", heading: .n, basis: .routeGeometry))
        #expect(arrows(TripText.pieces(signed.runs())).isEmpty)
        #expect(arrows(TripText.pieces([TripTextRun("Eastbound", .sign, point: .e)])).isEmpty, "a sign run never draws one")
        #expect(arrows(TripText.pieces([TripTextRun("Platform 3", .plain, point: .e)])).isEmpty)
    }

    // Failure mode: an unknown point or a bad bearing draws a needle pointing somewhere (a wrong answer shown as right).
    @Test func unknownOrBadBearingGetsNoNeedle() {
        #expect(arrows(TripText.pieces(changeTo(DirectionLabel(heading: .unknown, basis: .routeGeometry)).runs())).isEmpty)
        #expect(arrows(TripText.pieces([TripTextRun("NB", .computed, point: .unknown)])).isEmpty)
        #expect(arrows(TripText.pieces([TripTextRun("NB", .computed)])).isEmpty, "a computed run with no point")
        for bearing in [Double.nan, .infinity, -.infinity] {
            let line = changeTo(DirectionLabel(heading: CompassPoint8.from(bearing: bearing), basis: .stopBearing, bearing: bearing))
            #expect(arrows(TripText.pieces(line.runs())).isEmpty, "\(bearing)")
        }
    }

    // Failure mode: a sentence draws two needles (or one per run) for one heading.
    @Test func everySentenceKindHasAtMostOneNeedlePerHeading() {
        for kind in TripLineKind.allCases {
            let args = TripLineArgs(time: now, was: now, next: now, arrive: now, minutes: 3, count: 2, stop: "Charlton",
                                    point: "M", pointKind: .stopLetter, wasPoint: "2", line: "486", plannedLine: "380",
                                    towards: "North Greenwich", mode: .bus,
                                    direction: DirectionLabel(heading: .nw, basis: .stopBearing))
            let line = TripLine(kind, args)
            for variant in CopyVariant.allCases {
                let runs = line.runs(variant)
                let headings = runs.filter { $0.style == .computed }.count
                #expect(arrows(TripText.pieces(runs)).count == headings, "\(kind.rawValue) \(variant.rawValue)")
                #expect(headings <= 1, "\(kind.rawValue) \(variant.rawValue)")
            }
        }
    }

    // Failure mode: carrying the point changes the words or what VoiceOver says.
    @Test func theWordsAndTheSpokenFormAreUnchanged() {
        let line = changeTo(DirectionLabel(heading: .n, basis: .routeGeometry))
        for variant in CopyVariant.allCases {
            #expect(line.runs(variant).map(\.text).joined() == line.text(variant))
        }
        #expect(line.text(.spoken).contains("heading north, worked out by the app"))
        #expect(!line.text(.spoken).contains("location"), "the needle is not read")
        #expect(DirectionLabel(heading: .n, basis: .routeGeometry).headingArgument?.text(.full) == "NB")
    }

    static let eight = CompassPoint8.allCases.filter { $0 != .unknown }

    // Failure mode: the needle image is missing, or a bad size or scale crashes or draws garbage.
    @Test @MainActor func theNeedleIsTheLabelsSymbolAndBadSizesDrawNothing() throws {
        #expect(SentenceArrow.symbolName == HeadingArrow.symbolName, "the same needle as the direction label")
        for point in Self.eight {
            let image = try #require(SentenceArrow.cgImage(point, pointSize: 17, displayScale: 2), "\(point)")
            #expect(image.width > 0 && image.width == image.height, "\(point)")
        }
        #expect(SentenceArrow.cgImage(.unknown, pointSize: 17, displayScale: 2) == nil)
        for bad in [CGFloat.nan, .infinity, 0, -4] {
            #expect(SentenceArrow.cgImage(.n, pointSize: bad, displayScale: 2) == nil, "size \(bad)")
            #expect(SentenceArrow.cgImage(.n, pointSize: 17, displayScale: bad) == nil, "scale \(bad)")
        }
        // Cached per point, size, scale and weight: the same image comes back.
        let a = try #require(SentenceArrow.cgImage(.ne, pointSize: 22, displayScale: 3))
        let b = try #require(SentenceArrow.cgImage(.ne, pointSize: 22, displayScale: 3))
        #expect(a === b)
    }

    // Failure mode (review 1): a canvas only as wide as the symbol cuts the needle's corners when it is turned 45°.
    @Test @MainActor func theNeedleIsNeverClippedAtAnyPoint() throws {
        for size: CGFloat in [11, 17, 22, 40, 64] {
            for scale: CGFloat in [2, 3] {
                for point in Self.eight {
                    let image = try #require(SentenceArrow.cgImage(point, pointSize: size, displayScale: scale))
                    let ink = try #require(Ink(image))
                    #expect(ink.total > 0, "\(point) \(size) pt @\(scale)x: drawn")
                    #expect(ink.edgePixels == 0, "\(point) \(size) pt @\(scale)x: \(ink.edgePixels) edge pixels inked (clipped)")
                }
            }
        }
    }

    // Failure mode: a needle turned the wrong way (anticlockwise, or not at all) at any of the eight points.
    @Test @MainActor func theNeedleTurnsClockwiseToEveryPoint() throws {
        func ink(_ p: CompassPoint8) throws -> Ink {
            let image = try #require(SentenceArrow.cgImage(p, pointSize: 40, displayScale: 2), "\(p)")
            return try #require(Ink(image), "\(p)")
        }
        // The needle is symmetric left to right, so its ink's centre lies on its axis, off the canvas centre.
        let north = try ink(.n)
        #expect(north.lean > 0.01 * north.side, "north's ink leans along its axis")
        for point in Self.eight {
            let degrees = try #require(point.arrowDegrees)
            let turned = try ink(point)
            // Clockwise on screen: the lean's angle (y up) goes down by the point's degrees.
            var diff = (north.leanAngle - degrees) - turned.leanAngle
            diff = (diff + 540).truncatingRemainder(dividingBy: 360) - 180
            #expect(abs(diff) < 6, "\(point): turned \(diff)° off")
            #expect(abs(turned.lean - north.lean) < 0.05 * north.side, "\(point): same needle, same shape")
        }
    }

    // Failure mode (review 3): a breakable thin space lets the needle wrap onto the next line, away from its NB.
    @Test func theNeedleCannotWrapAwayFromItsAbbreviation() {
        #expect(TripText.needleSeparator.unicodeScalars.map(\.value) == [0x202F], "narrow no-break space")
        // "Go NB<sep>X" in a width that fits "Go NB" but not the needle: the break must come before NB, not after it.
        func breakAt(_ separator: String) -> Int {
            let font = CTFontCreateWithName("Helvetica" as CFString, 17, nil)
            let attributes = [kCTFontAttributeName as String: font] as CFDictionary
            func attributed(_ s: String) -> CFAttributedString { CFAttributedStringCreate(nil, s as CFString, attributes) }
            let fits = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attributed("Go NB")), nil, nil, nil)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed("Go NB\(separator)X"))
            return CTTypesetterSuggestLineBreak(typesetter, 0, fits + 0.5)
        }
        #expect(breakAt("\u{2009}") > 3, "control: after a thin space the needle wraps alone")
        #expect(breakAt(TripText.needleSeparator) == 3, "NB and its needle wrap together")
    }

    // Failure mode (review): a regular-weight needle beside bold text, or one that ignores Bold Text.
    @Test @MainActor func theNeedleFollowsTheTextWeightAndBoldText() throws {
        func total(_ weight: Font.Weight, boldText: Bool = false) throws -> Double {
            let image = try #require(SentenceArrow.cgImage(.n, pointSize: 40, displayScale: 2, weight: weight, boldText: boldText))
            return try #require(Ink(image)).total
        }
        #expect(try total(.bold) > total(.regular), "a bold needle beside bold text")
        #expect(try total(.regular, boldText: true) > total(.regular), "Bold Text makes the needle heavier")
        #expect(SentenceArrow.weightStep(.regular, boldText: true) == SentenceArrow.weightStep(.semibold, boldText: false))
        #expect(SentenceArrow.weightStep(.black, boldText: true) == SentenceArrow.weightStep(.black, boldText: false), "capped")
        let regular = try #require(SentenceArrow.cgImage(.e, pointSize: 22, displayScale: 3))
        let bold = try #require(SentenceArrow.cgImage(.e, pointSize: 22, displayScale: 3, weight: .bold))
        #expect(regular !== bold, "cached apart by weight")
    }

    // Failure mode (review): the padded square sits on the baseline, so the needle rides high beside the capitals.
    @Test @MainActor func thePaddedNeedleIsLoweredByHalfItsPadding() throws {
        for point in Self.eight {
            let n = try #require(SentenceArrow.needle(point, pointSize: 17, displayScale: 3))
            let w = n.symbolSize.width, h = n.symbolSize.height
            let padding = n.side - h
            #expect(n.side >= (w * w + h * h).squareRoot() - 0.01, "\(point): room to turn")
            #expect(padding > 0)
            // Its centre lands where the label's unturned symbol's centre is: half the padding down, plus the symbol's
            // own descent below the baseline.
            #expect(abs(n.baselineOffset - (-padding / 2 - n.symbolBaseline)) < 0.001, "\(point)")
            #expect(n.baselineOffset < 0)
        }
    }

    // Failure mode: the Wireframe direction field draws two needles (its own `arrow` and one inline).
    @Test func theWireframeDirectionFieldKeepsOneNeedle() throws {
        let bus = TripFields.vehicle(try #require(TripScreenModel.make(TripFixtures.make(.atStop)).vehicle))
        let heading = try #require(bus.first { $0.name == .heading })
        #expect(heading.arrow != nil)
        #expect(arrows(TripText.pieces(heading.runs)).isEmpty, "its needle is the field's own, not an inline one")
    }

    @Test func theSentenceSizeFollowsItsTextStyle() {
        #expect(SentenceArrow.basePointSize(.body) == 17)
        #expect(SentenceArrow.basePointSize(.title2) == 22)
        #expect(SentenceArrow.basePointSize(.subheadline) == 15)
        #expect(SentenceArrow.basePointSize(.largeTitle) > SentenceArrow.basePointSize(.caption2))
    }
}

/// Where an image's ink is: its total alpha, how many edge pixels are inked, and how far (and which way) its centre of
/// ink sits from the canvas centre, in pixels with y pointing up.
private struct Ink {
    var total = 0.0, edgePixels = 0, side = 0.0, dx = 0.0, dy = 0.0

    var lean: Double { (dx * dx + dy * dy).squareRoot() }
    var leanAngle: Double { atan2(dy, dx) * 180 / .pi }

    init?(_ image: CGImage) {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        side = Double(w)
        var sx = 0.0, sy = 0.0
        // Rows in memory run top to bottom.
        for row in 0..<h {
            for x in 0..<w {
                let a = Double(px[(row * w + x) * 4 + 3])
                guard a > 0 else { continue }
                total += a
                if row == 0 || row == h - 1 || x == 0 || x == w - 1 { edgePixels += 1 }
                sx += a * (Double(x) + 0.5 - Double(w) / 2)
                sy += a * (Double(h) / 2 - Double(row) - 0.5)
            }
        }
        if total > 0 { dx = sx / total; dy = sy / total }
    }
}
