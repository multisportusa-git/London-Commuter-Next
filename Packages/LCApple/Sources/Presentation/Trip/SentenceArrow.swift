import Application
import Domain
import CoreGraphics
import SwiftUI
#if os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// Change 132 (JB, 14 Oct, 22:5x: "Same needle, pre-rendered"). Inside a trip sentence the worked-out heading ("*NB*")
// is followed by the same compass needle the direction label draws (`HeadingArrow`: `location.north.fill` turned to
// the heading). SwiftUI cannot turn an Image inside a Text, so the needle is drawn already turned, once per compass
// point, size and weight, as a template image: it takes the sentence's foreground colour and sits in the text's line,
// joined to its abbreviation by a no-break space so the two wrap together. It is decorative (VoiceOver reads the
// sentence's spoken form, which already says "heading north, worked out by the app"). Signed directions and
// `.unknown` get none.

/// A sentence split where a needle goes: the words (the sentence's own runs, in order) and, right after each
/// worked-out heading, the needle turned to its point.
public enum TripTextPiece: Equatable, Sendable {
    case words([TripTextRun])
    case arrow(CompassPoint8)
}

extension TripText {
    /// Between a heading and its needle: U+202F NARROW NO-BREAK SPACE, so the needle never wraps away from its "NB".
    public static let needleSeparator = "\u{202F}"

    /// The runs with one needle after each `.computed` run that carries a known point. A sign run, a plain run, a
    /// computed run with no point or `.unknown` gets none. The words, joined, are exactly the runs.
    public static func pieces(_ runs: [TripTextRun]) -> [TripTextPiece] {
        var out: [TripTextPiece] = []
        var words: [TripTextRun] = []
        for run in runs {
            words.append(run)
            if run.style == .computed, let point = run.point, point.arrowDegrees != nil {
                out.append(.words(words))
                words = []
                out.append(.arrow(point))
            }
        }
        if !words.isEmpty { out.append(.words(words)) }
        return out
    }

    /// The sentence as one Text: the styled words (`attributed`) with the needle, after a narrow no-break space,
    /// following each worked-out heading. A needle that cannot be drawn is left out; the words are always drawn.
    @MainActor public static func text(_ runs: [TripTextRun], arrowPointSize: CGFloat, displayScale: CGFloat,
                                       weight: Font.Weight = .regular, boldText: Bool = false,
                                       slanted: Font? = nil) -> Text {
        var out = Text(verbatim: "")
        for piece in pieces(runs) {
            switch piece {
            case .words(let words):
                out = Text("\(out)\(Text(attributed(words, slanted: slanted)))")
            case .arrow(let point):
                guard let needle = SentenceArrow.text(point, pointSize: arrowPointSize, displayScale: displayScale,
                                                      weight: weight, boldText: boldText) else { continue }
                out = Text("\(out)\(needleSeparator)\(needle)")
            }
        }
        return out
    }
}

/// A sentence's runs drawn with the needle after each worked-out heading. The needle is sized from `textStyle` and
/// grows with Dynamic Type (`@ScaledMetric` relative to that style), drawn at `weight` and heavier under Bold Text,
/// so pass the style and weight of the font the caller applies.
public struct TripRunsText: View {
    let runs: [TripTextRun]
    let weight: Font.Weight
    @ScaledMetric private var arrowPointSize: CGFloat
    @Environment(\.displayScale) private var displayScale
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.font) private var font
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(_ runs: [TripTextRun], textStyle: Font.TextStyle = .body, weight: Font.Weight = .regular) {
        self.runs = runs
        self.weight = weight
        _arrowPointSize = ScaledMetric(wrappedValue: SentenceArrow.basePointSize(textStyle), relativeTo: textStyle)
    }

    public var body: some View {
        TripText.text(runs, arrowPointSize: arrowPointSize, displayScale: displayScale, weight: weight,
                      boldText: legibilityWeight == .bold, slanted: TripText.slantedFont(font: font, theme: theme, typeSize: typeSize))
    }
}

/// The pre-rendered needle: `symbolName` at the text's point size and weight (small symbol scale, as the label's
/// `.imageScale(.small)`), turned clockwise to the compass point and centred on a square canvas as wide as the
/// symbol's diagonal, so no turn clips it. Cached per point, size (to half a point), screen scale and weight.
public enum SentenceArrow {
    /// The label's symbol (`HeadingArrow.symbolName`), readable off the main actor; a test keeps the two equal.
    public static let symbolName = "location.north.fill"
    /// Sizes and scales outside these are clamped (a guard against a runaway value, not a design limit).
    static let maxPointSize: CGFloat = 200
    static let maxDisplayScale: CGFloat = 4
    static let cacheLimit = 256

    /// A drawn needle and where it sits in a line of text.
    public struct Needle {
        public let image: CGImage
        /// Pixels per point.
        public let scale: CGFloat
        /// The square canvas's side, in points (the symbol's diagonal, rounded up).
        public let side: CGFloat
        /// The unturned symbol's own size, in points.
        public let symbolSize: CGSize
        /// How far the unturned symbol's own baseline sits above its bottom edge, in points (its alignment inset when
        /// it has no baseline).
        public let symbolBaseline: CGFloat
        /// Applied to the needle in the Text: lowers the padded square by half its vertical padding (and the symbol's
        /// own descent), so its centre is where the label's unturned needle's centre is beside the same text.
        public var baselineOffset: CGFloat { -(side - symbolSize.height) / 2 - symbolBaseline }
    }

    struct Key: Hashable {
        let point: CompassPoint8
        let halfPoints: Int
        let scaleTenths: Int
        /// 1 (ultra light) ... 4 (regular) ... 9 (black), as `UIImage.SymbolWeight`'s raw values.
        let weightStep: Int

        var pointSize: CGFloat { CGFloat(halfPoints) / 2 }
        var scale: CGFloat { CGFloat(scaleTenths) / 10 }
    }

    @MainActor private static var cache: [Key: Needle] = [:]

    /// The point size of a Dynamic Type style at the default (Large) setting: the base `@ScaledMetric` scales.
    public static func basePointSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
    }

    /// The weight scale, lightest first; a step is its index + 1.
    static let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]

    /// The needle's weight step: the text's weight, two steps heavier under Bold Text (regular → semibold, as the
    /// system bolds text), capped at black. An unrecognised weight reads as regular.
    public static func weightStep(_ weight: Font.Weight, boldText: Bool) -> Int {
        let base = (weights.firstIndex(of: weight) ?? 3) + 1
        return min(weights.count, base + (boldText ? 2 : 0))
    }

    /// nil for `.unknown`, a size or scale that is not a finite positive number.
    static func key(_ point: CompassPoint8, pointSize: CGFloat, displayScale: CGFloat, weight: Font.Weight,
                    boldText: Bool) -> Key? {
        guard point.arrowDegrees != nil, pointSize.isFinite, pointSize > 0, displayScale.isFinite, displayScale > 0 else { return nil }
        let size = min(pointSize, maxPointSize), scale = min(displayScale, maxDisplayScale)
        return Key(point: point, halfPoints: max(1, Int((size * 2).rounded())), scaleTenths: max(1, Int((scale * 10).rounded())),
                   weightStep: weightStep(weight, boldText: boldText))
    }

    /// The needle (cached); nil when there is nothing to draw.
    @MainActor public static func needle(_ point: CompassPoint8, pointSize: CGFloat, displayScale: CGFloat,
                                         weight: Font.Weight = .regular, boldText: Bool = false) -> Needle? {
        guard let key = key(point, pointSize: pointSize, displayScale: displayScale, weight: weight, boldText: boldText) else {
            return nil
        }
        if let hit = cache[key] { return hit }
        guard let degrees = key.point.arrowDegrees, let drawn = render(degrees: degrees, key: key) else { return nil }
        if cache.count >= cacheLimit { cache.removeAll() }
        cache[key] = drawn
        return drawn
    }

    /// The needle as a bitmap (cached); nil when there is nothing to draw.
    @MainActor public static func cgImage(_ point: CompassPoint8, pointSize: CGFloat, displayScale: CGFloat,
                                          weight: Font.Weight = .regular, boldText: Bool = false) -> CGImage? {
        needle(point, pointSize: pointSize, displayScale: displayScale, weight: weight, boldText: boldText)?.image
    }

    /// The needle for a sentence's Text: a decorative (VoiceOver skips it) template image in the text's foreground
    /// colour, lowered by `baselineOffset`.
    @MainActor public static func text(_ point: CompassPoint8, pointSize: CGFloat, displayScale: CGFloat,
                                       weight: Font.Weight = .regular, boldText: Bool = false) -> Text? {
        guard let n = needle(point, pointSize: pointSize, displayScale: displayScale, weight: weight, boldText: boldText) else {
            return nil
        }
        let image = Image(decorative: n.image, scale: n.scale, orientation: .up).renderingMode(.template)
        return Text(image).baselineOffset(n.baselineOffset)
    }

    /// Draws the symbol turned `degrees` clockwise, centred on a square canvas as wide as its diagonal.
    static func render(degrees: Double, key: Key) -> Needle? {
        let pointSize = key.pointSize, scale = key.scale
        #if os(iOS) || os(tvOS) || os(visionOS)
        let weight = UIImage.SymbolWeight(rawValue: key.weightStep) ?? .regular
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight, scale: .small)
        guard let symbol = UIImage(systemName: symbolName, withConfiguration: config) else { return nil }
        let baseline = symbol.baselineOffsetFromBottom ?? symbol.alignmentRectInsets.bottom
        #elseif os(macOS)
        let nsWeights: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        let weight = nsWeights[min(max(key.weightStep, 1), nsWeights.count) - 1]
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight, scale: .small)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        // A symbol's alignment rect starts at its baseline (AppKit has no baselineOffsetFromBottom).
        let baseline = symbol.alignmentRect.minY
        #else
        return nil
        #endif
        #if os(iOS) || os(tvOS) || os(visionOS) || os(macOS)
        let size = symbol.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              baseline.isFinite, baseline >= 0, baseline < size.height else { return nil }
        // As wide as the diagonal (to the next whole pixel), so a 45° turn keeps every corner inside.
        let pixels = Int(((size.width * size.width + size.height * size.height).squareRoot() * scale).rounded(.up))
        guard pixels > 0, pixels <= 4096,
              let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let side = CGFloat(pixels) / scale
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: side / 2, y: side / 2)
        // Core Graphics' y axis points up here, so a clockwise turn on screen is a negative angle.
        ctx.rotate(by: -CGFloat(degrees) * .pi / 180)
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        #if os(macOS)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        symbol.draw(in: rect)
        NSGraphicsContext.current = previous
        #else
        // UIKit draws with y pointing down: flip so the symbol is upright before the turn.
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        symbol.draw(in: rect)
        UIGraphicsPopContext()
        #endif
        guard let image = ctx.makeImage() else { return nil }
        return Needle(image: image, scale: scale, side: side, symbolSize: size, symbolBaseline: baseline)
        #endif
    }
}
