import Application
import Domain
import SwiftUI

/// "Stops ▾" (R89): the small control beside a departure row that shows or hides its calling points, inline, and never
/// starts a trip (a tap on the row itself follows the vehicle). It is its own button and its own accessibility
/// element, labelled by the row's state ("Show calling points" / "Hide calling points"). It draws only for a row that
/// has calling points. Every skin uses this one control, in its own font and colour.
public struct StopsControl: View {
    let row: BoardRowModel
    let expanded: Bool
    let font: Font
    let color: Color
    let send: (Intent) -> Void

    public init(row: BoardRowModel, expanded: Bool, font: Font, color: Color, send: @escaping (Intent) -> Void) {
        self.row = row
        self.expanded = expanded
        self.font = font
        self.color = color
        self.send = send
    }

    /// The least tap target, in points.
    public static let minimumTapSize: CGFloat = 44

    /// Whether the control is drawn for this row.
    public static func isShown(for row: BoardRowModel) -> Bool { !row.callingPoints.isEmpty }

    /// The intent a tap sends: only ever the row's expansion, never an open.
    public static func intent(for row: BoardRowModel) -> Intent { .selectRow(id: row.id) }

    /// The VoiceOver label for the row's state.
    public static func spokenLabel(expanded: Bool) -> String {
        Phrase(expanded ? .boardStopsHide : .boardStopsShow).text(.spoken)
    }

    public var body: some View {
        if Self.isShown(for: row) {
            Button { send(Self.intent(for: row)) } label: {
                HStack(spacing: 2) {
                    Text(Phrase(.boardStops).text(.short))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(font)
                .foregroundStyle(color)
                .padding(.vertical, 6).padding(.horizontal, 10)
                // The picture stays small; the tap target is at least 44 x 44 pt (HIG).
                .frame(minWidth: Self.minimumTapSize, minHeight: Self.minimumTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spokenLabel(expanded: expanded))
            .accessibilityAddTraits(.isButton)
            .a11yID(A11yID.boardStops(row.id))
        }
    }
}
