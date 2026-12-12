import Application
import SwiftUI

// Shape tokens drawn (spec 10.1 shape, ADR-026): a plate in the theme's corner style (rounded, chamfered or arched),
// with its sticker outline and offset shadow when the theme declares them (Convoy). A skin or template asks for a
// plate by size; it never builds the shape itself, so High Contrast (outline in the solid foreground, no shadow) and
// a theme switch apply everywhere at once.

/// Which corner radius of the theme a plate uses.
public enum PlateSize: Sendable { case s, m, l }

/// A plate's outline in the theme's corner style: chamfered when `cutCorner` > 0, arched on top when `arch` > 0,
/// else a rounded rectangle of `radius`.
public struct TokenPlateShape: InsettableShape {
    public var radius: CGFloat
    public var cutCorner: CGFloat
    public var arch: CGFloat
    var inset: CGFloat = 0

    public init(_ shape: ThemeShape, size: PlateSize = .m) {
        radius = switch size {
        case .s: shape.radiusS
        case .m: shape.radiusM
        case .l: shape.radiusL
        }
        cutCorner = shape.cutCorner
        arch = shape.arch
    }

    public func inset(by amount: CGFloat) -> TokenPlateShape {
        var s = self
        s.inset += amount
        return s
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        let limit = min(r.width, r.height) / 2
        if cutCorner > 0 {
            let c = min(max(cutCorner - inset, 0), limit)
            var p = Path()
            p.move(to: CGPoint(x: r.minX + c, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
            p.closeSubpath()
            return p
        }
        if arch > 0 {
            let a = min(max(arch - inset, 0), r.width / 2, r.height)
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + a))
            p.addQuadCurve(to: CGPoint(x: r.minX + a, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - a, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + a), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
            return p
        }
        return RoundedRectangle(cornerRadius: min(max(radius - inset, 0), limit), style: .continuous).path(in: r)
    }
}

extension View {
    /// The view on a plate of `fill` in the theme's corner style, with the theme's offset shadow under it and its
    /// outline over its edge when the theme has them (pass resolved tokens: `ctx.tokens`).
    public func tokenPlate(_ tokens: ThemeTokens, size: PlateSize = .m, fill: Color) -> some View {
        let shape = TokenPlateShape(tokens.shape, size: size)
        return self
            .background {
                ZStack {
                    if let s = tokens.shape.offsetShadow {
                        shape.fill(s.color).offset(x: s.x, y: s.y).blur(radius: s.radius)
                    }
                    shape.fill(fill)
                }
                .accessibilityHidden(true)
            }
            .overlay {
                if let o = tokens.shape.outline {
                    shape.strokeBorder(o.color, lineWidth: o.width).accessibilityHidden(true)
                }
            }
    }
}
