import Application
import Domain
import SwiftUI

// The landing page's bottom bar (M0-K81-theme-3): a floating pill in the look's surface like the main tab bar, the open tab's
// button marked (plate, accent icon, semibold word), the others in the ink (readable on the surface), never all in the accent.

/// The frames a `FloatingTabBar` drew, by name ("bar", "cell.<item>", "label.<item>"), in global coordinates.
struct FloatingTabBarFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

public struct FloatingTabBar: View {
    public struct Colours {
        public var accent: Color, ink: Color, surface: Color, edge: Color
        public init(accent: Color, ink: Color, surface: Color, edge: Color) {
            self.accent = accent; self.ink = ink; self.surface = surface; self.edge = edge
        }
    }

    let items: [TabBarItem]
    let selected: TabBarItem?
    let colours: Colours
    let labelFont: Font
    let a11yID: (TabBarItem) -> String
    let action: (TabBarItem) -> Void

    public init(items: [TabBarItem], selected: TabBarItem?, colours: Colours, labelFont: Font = .caption2, a11yID: @escaping (TabBarItem) -> String,
                action: @escaping (TabBarItem) -> Void) {
        self.items = items; self.selected = selected; self.colours = colours; self.labelFont = labelFont; self.a11yID = a11yID; self.action = action
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let on = item == selected
                Button { action(item) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 20, weight: on ? .semibold : .regular))
                            .foregroundColor(on ? colours.accent : colours.ink).accessibilityHidden(true)
                        Text(item.title).font(labelFont).fontWeight(on ? .semibold : .regular)
                            .foregroundColor(colours.ink).lineLimit(1).minimumScaleFactor(0.75)
                            .background(report("label.\(item.rawValue)"))
                    }
                    .frame(maxWidth: .infinity, minHeight: 49)
                    .background { if on { Capsule().fill(colours.accent.opacity(0.18)) } }
                    .contentShape(Capsule())
                    .background(report("cell.\(item.rawValue)"))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .a11yID(a11yID(item))
            }
        }
        .padding(6)
        .background(report("bar"))
        // A floating pill in the look's own surface, as the main tab bar is (not a flat full-width strip).
        .background { Capsule().fill(.regularMaterial); Capsule().fill(colours.surface.opacity(0.72)) }
        .overlay(Capsule().stroke(colours.edge, lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        // The system tab bar stops growing with the text size; five buttons and their words must not crowd at the largest.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func report(_ name: String) -> some View {
        GeometryReader { Color.clear.preference(key: FloatingTabBarFrames.self, value: [name: $0.frame(in: .global)]) }
    }
}
