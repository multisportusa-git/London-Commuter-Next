import Application
import SwiftUI

/// The colours of a segmented control. The selected segment is a fill with its words, the pair derived by contrast
/// (`SelectedControl.pair`, K81): the system's own segmented control draws the selected segment itself, without the rule,
/// so the app has none.
public struct SegmentedColours: Equatable {
    public var selectedFill, selectedText, text, track, edge: Color

    public init(selectedFill: Color, selectedText: Color, text: Color, track: Color, edge: Color) {
        self.selectedFill = selectedFill; self.selectedText = selectedText; self.text = text; self.track = track; self.edge = edge
    }

    /// A theme's tokens: the accent fill under `textOnAccent` (the pair `ThemeTokens.applying` derived), the other segments
    /// in the primary text on the surface; the same colours as the Near Me Map | List toggle.
    public init(_ tokens: ThemeTokens) {
        let c = tokens.colors
        self.init(selectedFill: c.accent, selectedText: c.textOnAccent, text: c.textPrimary, track: c.surface, edge: c.separator)
    }

    /// No theme (the Chassis board): the primary ink as the fill under the ground's colour, 21:1 in either scheme; under
    /// Increase Contrast, the two solid colours.
    public static func system(solid: SolidContrast?, scheme: ColorScheme) -> SegmentedColours {
        if let solid {
            return SegmentedColours(selectedFill: solid.foreground, selectedText: solid.background, text: solid.foreground,
                                    track: solid.background, edge: solid.foreground)
        }
        return SegmentedColours(selectedFill: .primary, selectedText: scheme == .dark ? .black : .white, text: .primary,
                                track: Color.primary.opacity(0.08), edge: Color.primary.opacity(0.3))
    }
}

/// A segmented control that draws its own selected segment from the derived pair. Equal segments, one tap each, 44 pt high;
/// a label wraps rather than being cut.
public struct ChassisSegmented<Tag: Hashable>: View {
    public struct Option {
        public let tag: Tag
        public let label: String
        public let spoken: String?
        public init(tag: Tag, label: String, spoken: String? = nil) { self.tag = tag; self.label = label; self.spoken = spoken }
    }

    let options: [Option]
    @Binding var selection: Tag
    let colours: SegmentedColours
    let font: Font
    let cornerRadius: CGFloat
    let a11yLabel: String

    public init(_ options: [Option], selection: Binding<Tag>, colours: SegmentedColours, font: Font = .subheadline,
                cornerRadius: CGFloat = 9, accessibilityLabel: String) {
        self.options = options
        _selection = selection
        self.colours = colours
        self.font = font
        self.cornerRadius = cornerRadius
        a11yLabel = accessibilityLabel
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i], on = option.tag == selection
                Button { selection = option.tag } label: {
                    Text(option.label)
                        .font(font.weight(on ? .bold : .regular))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(on ? colours.selectedText : colours.text)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? colours.selectedFill : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.spoken ?? option.label)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .background(colours.track)
        .clipShape(shape)
        .overlay(shape.stroke(colours.edge, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(a11yLabel)
    }
}
