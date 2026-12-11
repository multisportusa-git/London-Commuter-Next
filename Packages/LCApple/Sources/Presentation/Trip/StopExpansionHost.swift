import Application
import Domain
import Observation
import SwiftUI

// Change 231: tap a stop on the trip screen and it opens in place (one at a time), showing what the data has about it;
// tap it, or its chevron, again and it closes. The state is `StopExpansion` (CommuterCore, pure); this file is the
// SwiftUI side every template's stop row shares, so the expansion behaves the same in every template and theme:
//  - the chevron turns from right to down (and back);
//  - VoiceOver: the row says "expanded" or "collapsed", then the panel is read next, in order;
//  - Reduce Motion: no animation;
//  - while the app is locked the tap does nothing (CLAUDE.md "Lock": only scrolling and the lock respond);
//  - the map reads `StopExpansionController.focus` to zoom to the open stop.

/// What is open on the trip screen. One per `TripScreen`, put in the environment for the rows and the map host.
@MainActor @Observable
public final class StopExpansionController {
    public private(set) var expansion = StopExpansion()

    public init() {}

    public var openKey: String? { expansion.openKey }

    /// A tap. Returns what it did (a locked tap is `.ignoredLocked`).
    @discardableResult
    public func toggle(_ key: String, among keys: [String], locked: Bool) -> StopExpansion.Outcome {
        var next = expansion
        let outcome = next.toggle(key, among: keys, locked: locked)
        if next != expansion { expansion = next }
        return outcome
    }

    /// The list changed: an open stop that is gone closes.
    public func reconcile(keys: [String]) {
        var next = expansion
        next.reconcile(keys: keys)
        if next != expansion { expansion = next }
    }

    public func close() { reconcile(keys: []) }
}

private struct StopExpansionKey: EnvironmentKey {
    static let defaultValue: StopExpansionController? = nil
}

extension EnvironmentValues {
    /// The trip screen's open stop. nil outside a `TripScreen` (rows are then plain, not expandable).
    public var stopExpansion: StopExpansionController? {
        get { self[StopExpansionKey.self] }
        set { self[StopExpansionKey.self] = newValue }
    }
}

extension TripScreenModel {
    /// Every row's key, in order (`StopExpansion.key`): what a tap is checked against.
    public var stopKeys: [String] {
        progress.enumerated().map { StopExpansion.key(position: $0.offset, stopID: $0.element.id) }
    }
}

/// One stop row that opens. The template draws its own row (`content`, told whether it is open) in its own type and
/// colours; this adds the tap, the chevron, the panel and the accessibility. Outside a `TripScreen` it draws the row alone.
public struct ExpandableStopRow<Content: View, Panel: View>: View {
    let row: TripProgressRowModel
    let position: Int
    let keys: [String]
    let content: (Bool) -> Content
    let panel: (TripStopDetailModel) -> Panel
    let chevronColor: Color

    @Environment(\.stopExpansion) private var controller
    @Environment(\.appLock) private var lock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisClock) private var clock

    public init(row: TripProgressRowModel, position: Int, keys: [String], chevronColor: Color = ChassisSystemText.secondary,
                @ViewBuilder content: @escaping (Bool) -> Content, @ViewBuilder panel: @escaping (TripStopDetailModel) -> Panel) {
        self.row = row; self.position = position; self.keys = keys; self.chevronColor = chevronColor
        self.content = content; self.panel = panel
    }

    private var key: String { StopExpansion.key(position: position, stopID: row.id) }
    private var isOpen: Bool { controller?.openKey == key }

    /// The VoiceOver words for the row's state, and the hint for what a tap does.
    public static func stateWords(open: Bool) -> (value: String, hint: String) {
        (Phrase(open ? .tripStopDetailOpen : .tripStopDetailClosed).text(.spoken),
         Phrase(open ? .tripStopDetailHide : .tripStopDetailShow).text(.spoken))
    }

    public var body: some View {
        if let controller {
            let open = isOpen
            let words = Self.stateWords(open: open)
            VStack(alignment: .leading, spacing: Space.xs) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        _ = controller.toggle(key, among: keys, locked: lock.isLocked)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        content(open)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(chevronColor)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .accessibilityHidden(true)
                    }
                    // The picture stays small; the tap target is at least 44 pt tall (HIG).
                    .frame(minHeight: StopsControl.minimumTapSize, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken(now: clock.now()))
                .accessibilityValue(words.value)
                .accessibilityHint(lock.isLocked ? Phrase(.lockInertHint).text(.spoken) : words.hint)
                .accessibilityAddTraits(.isButton)
                .a11yID(A11yID.tripStops(key))
                if open {
                    panel(row.detail)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.detail.spoken())
                }
            }
        } else {
            content(false)
        }
    }
}

extension ExpandableStopRow where Panel == StopDetailPanel {
    /// The Chassis's own panel, in the given colours.
    public init(row: TripProgressRowModel, position: Int, keys: [String], primary: Color, secondary: Color,
                @ViewBuilder content: @escaping (Bool) -> Content) {
        self.init(row: row, position: position, keys: keys, chevronColor: secondary, content: content,
                  panel: { StopDetailPanel(detail: $0, primary: primary, secondary: secondary) })
    }
}

/// What the open stop says, in the Chassis's own type. A template draws its own (`ExpandableStopRow.panel`) and keeps to
/// `TripStopDetailModel.lines` and `direction` for the words.
public struct StopDetailPanel: View {
    let detail: TripStopDetailModel
    let honesty: Phrase?
    let primary: Color
    let secondary: Color

    public init(detail: TripStopDetailModel, honesty: Phrase? = nil, primary: Color, secondary: Color) {
        self.detail = detail; self.honesty = honesty; self.primary = primary; self.secondary = secondary
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            if detail.hasNothingMore {
                Text(Phrase(.tripStopDetailNothingMore).text()).foregroundStyle(secondary)
            } else {
                ForEach(Array(detail.lines.enumerated()), id: \.offset) { _, phrase in Text(phrase.text()) }
                if let direction = detail.direction, !direction.isEmpty { TripDirectionText(direction) }
            }
            if let honesty { Text(honesty.text()).foregroundStyle(secondary) }
        }
        .chassisFont(.footnote)
        .foregroundStyle(primary)
        .padding(.leading, Space.l)
        .padding(.bottom, Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// For a template whose stop row draws its own panel inside the row (Line's rail keeps its line unbroken): the tap, the
/// chevron and the VoiceOver state, without the Chassis's panel. The row reads `\.stopExpansion` for whether it is open
/// (`StopExpansionController.isOpen(position:stopID:)`) and draws `StopDetailPanel` (or its own) inside itself, and adds
/// `row.detail.spoken()` to its label when open so the panel is read in order.
private struct StopExpansionTap: ViewModifier {
    let row: TripProgressRowModel
    let position: Int
    let keys: [String]
    let chevronColor: Color

    @Environment(\.stopExpansion) private var controller
    @Environment(\.appLock) private var lock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let controller {
            let key = StopExpansion.key(position: position, stopID: row.id)
            let open = controller.openKey == key
            let words = ExpandableStopRow<EmptyView, EmptyView>.stateWords(open: open)
            let toggle = {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    _ = controller.toggle(key, among: keys, locked: lock.isLocked)
                }
            }
            content
                .padding(.trailing, Space.l)
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(chevronColor)
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
                .accessibilityValue(words.value)
                .accessibilityHint(lock.isLocked ? Phrase(.lockInertHint).text(.spoken) : words.hint)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, toggle)
                .accessibilityAction(named: Text(words.hint), toggle)
                .a11yID(A11yID.tripStops(key))
        } else {
            content
        }
    }
}

extension View {
    /// Makes a stop row open and close on a tap, with a chevron (see `ExpandableStopRow` for the shared row).
    public func expandsStop(_ row: TripProgressRowModel, position: Int, keys: [String], chevronColor: Color) -> some View {
        modifier(StopExpansionTap(row: row, position: position, keys: keys, chevronColor: chevronColor))
    }
}

extension StopExpansionController {
    /// Whether the stop at `position` with `stopID` is the open one.
    public func isOpen(position: Int, stopID: String) -> Bool { openKey == StopExpansion.key(position: position, stopID: stopID) }
}
