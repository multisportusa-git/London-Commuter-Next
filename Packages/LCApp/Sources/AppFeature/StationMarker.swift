import Presentation
import Application
import Domain
import SwiftUI

/// A station on the map: its mode glyphs in a white plate with the name
/// underneath (Apple Maps style); when selected, the name and walk time
/// ride above in a dark callout pointing at the plate.
struct StationMarker: View {
    let name: String
    let detail: String
    let badges: [ModeBadge]
    let selected: Bool
    var compact = false
    var dark = false

    var body: some View {
        VStack(spacing: 3) {
            if selected {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text(name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: "#9FC4FF"))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(Color(hex: "#14171C")))
                    CalloutPointer().fill(Color(hex: "#14171C")).frame(width: 14, height: 7)
                }
                .fixedSize()
                .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 2) {
                ForEach(badges.prefix(3), id: \.mode) { ModeGlyph(badge: $0, size: selected ? 26 : (compact ? 18 : 22)) }
            }
            .padding(2.5)
            .background(RoundedRectangle(cornerRadius: selected ? 9 : 8, style: .continuous).fill(.white))
            .shadow(color: .black.opacity(selected ? 0.35 : 0.22), radius: selected ? 4 : 2, y: 1)
            if !selected && !compact {
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dark ? Color.white : Color(hex: "#1D232B"))
                    .multilineTextAlignment(.center).lineLimit(2)
                    .frame(maxWidth: 96)
                    .shadow(color: dark ? .black : .white, radius: 0.8)
                    .shadow(color: dark ? .black : .white, radius: 0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The little downward triangle under a callout bubble.
struct CalloutPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
