import SwiftUI

// LC Next (PREP watch rehearsal, 10 Dec): moved here from AppFeature so the iPhone app, the Watch app and the
// complication share ONE mark (v4 compiled this file into three targets). SwiftUI only: builds for iOS and watchOS.

// The approved London Commuter mark, reproduced as vector shapes so it
// can be recolored per board style: a rounded-square badge split into
// top/bottom halves with a chevron traced over each (outbound/return).
// Geometry matches the SVG paths in the Design canvas's board mockups
// (BoardLiteral.dc.html, BoardMinimal.dc.html, BoardWidget.dc.html) and
// Logo.dc.html / LogoDayNight.dc.html — a 64x64 badge with corner
// radius 14, split at y=32, chevrons from (23,11)-(38,20)-(23,29) and
// (41,35)-(26,44)-(41,53), stroke width 5.2.
public struct CommuterMark: View {
    public var topFill: Color
    public var bottomFill: Color
    public var topChevron: Color
    public var bottomChevron: Color
    public var size: CGFloat = 18

    public init(topFill: Color, bottomFill: Color, topChevron: Color, bottomChevron: Color, size: CGFloat = 18) {
        self.topFill = topFill
        self.bottomFill = bottomFill
        self.topChevron = topChevron
        self.bottomChevron = bottomChevron
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(topFill)
            Rectangle()
                .fill(bottomFill)
                .frame(height: 32)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .mask(RoundedRectangle(cornerRadius: 14))
            Path { p in
                p.move(to: CGPoint(x: 23, y: 11))
                p.addLine(to: CGPoint(x: 38, y: 20))
                p.addLine(to: CGPoint(x: 23, y: 29))
            }
            .stroke(topChevron, style: StrokeStyle(lineWidth: 5.2, lineCap: .round, lineJoin: .round))
            Path { p in
                p.move(to: CGPoint(x: 41, y: 35))
                p.addLine(to: CGPoint(x: 26, y: 44))
                p.addLine(to: CGPoint(x: 41, y: 53))
            }
            .stroke(bottomChevron, style: StrokeStyle(lineWidth: 5.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 64, height: 64)
        .scaleEffect(size / 64)
        .frame(width: size, height: size)
    }
}

#Preview {
    HStack(spacing: 20) {
        CommuterMark(topFill: Color(.sRGB, red: 1, green: 0x6A / 255.0, blue: 0), bottomFill: Color(.sRGB, red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0),
                     topChevron: Color(.sRGB, red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0), bottomChevron: .white, size: 40)
        CommuterMark(topFill: Color(.sRGB, red: 1, green: 0xB4 / 255.0, blue: 0), bottomFill: Color(.sRGB, red: 0x8A / 255.0, green: 0x63 / 255.0, blue: 0),
                     topChevron: .black, bottomChevron: .black, size: 40)
    }
    .padding()
}
