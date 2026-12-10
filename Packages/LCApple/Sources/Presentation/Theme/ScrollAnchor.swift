import Application
import CoreGraphics
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Change 263 (K17): a refresh never moves what the rider is looking at.
//
// A scrolled board used to jump back near the top about a poll later: the service notices (a slot above the board) and the
// filter chips arrive after the first board, and rows come and go above the rider, and a ScrollView keeps its OFFSET, not
// what was on screen, so everything above grew and the rider's place slid away. Every row (a piece the rider can be
// looking at) reports where it sits in the scroll content; the keeper remembers the first row at the rider's top edge and
// how far below the edge it was, and after each layout puts the offset back so that row is exactly there again. If the row
// has left the board the next one takes its place, else the one before it: the nearest position. At the top of the page
// nothing is held (a notice that arrives there simply appears). The rule is pure (`ScrollAnchorKeeper`, tested); the bridge
// to the UIScrollView is the thin part below.
//
// K17b (G1, 19 Oct): PC4 still saw the page back at the top after a refresh. The rider's place is now dropped only by the
// rider's own scroll (`ScrollOffsetJudge`: the scroll view's own offset moves around a layout are not), survives layouts
// that report no rows or the row at the top, and every layout and every such move re-checks the page against the place.

/// One piece the rider can be looking at, and where it sits in the scroll content (0 = the top of the content).
struct ScrollAnchorRow: Equatable, Sendable {
    let id: String
    let minY: CGFloat
    let maxY: CGFloat
}

/// What is held fixed while the content changes around it.
struct ScrollAnchorHold: Equatable, Sendable {
    let id: String
    /// How far below the top edge of the viewport the piece's top sits (negative only for the last piece, when every
    /// piece has scrolled above the edge).
    let gap: CGFloat
    /// Every piece's id in order, as it was when held: the way to the nearest neighbour when the piece leaves.
    let order: [String]
}

/// The pure rule. Offsets are in content space: 0 is the top of the content, the rider's top edge is `offset`.
struct ScrollAnchorKeeper: Equatable, Sendable {
    /// Within this of the top of the page the rider is "at the top": nothing is held.
    static let topSlop: CGFloat = 1
    /// A correction smaller than this is not made.
    static let tolerance: CGFloat = 0.5

    private(set) var rows: [ScrollAnchorRow] = []
    private(set) var hold: ScrollAnchorHold?

    /// The rider scrolled (or the page was scrolled for them): hold what is at their top edge now. Only this drops a hold
    /// (at the top of the page nothing is held); a layout never does (K17b), and a scroll while no row is drawn keeps it.
    mutating func scrolled(to offset: CGFloat) {
        if offset <= Self.topSlop { hold = nil; return }
        if let captured = Self.capture(rows, offset: offset) { hold = captured }
    }

    /// The content was laid out again. Returns the offset to put the scroll view at (content space, not yet clamped to the
    /// page) when the held piece is no longer where it was, else nil. The hold stays the rider's place through every layout
    /// (K17b: a pass that reported the row at the top, or no rows at all, used to drop it, so the true layout had nothing to
    /// restore): it moves only to the piece that took the held one's place. Pieces that all left: the new ones are held.
    mutating func layout(_ new: [ScrollAnchorRow], offset: CGFloat) -> CGFloat? {
        let sorted = new.sorted { $0.minY < $1.minY }
        guard !sorted.isEmpty else { rows = []; return nil }
        var correction: CGFloat?
        var next: ScrollAnchorHold?
        if let hold, let found = Self.target(for: hold, in: sorted) {
            next = ScrollAnchorHold(id: found.row.id, gap: found.gap, order: sorted.map(\.id))
            let target = found.row.minY - found.gap
            if abs(target - offset) > Self.tolerance { correction = max(0, target) }
        }
        rows = sorted
        hold = next ?? Self.capture(sorted, offset: correction ?? offset)
        return correction
    }

    /// The first piece whose top is at or below the rider's top edge (a piece cut by the edge is skipped: any piece holds
    /// the page still, and this one has a gap that is not negative); the last piece when every piece is above it. Nil at
    /// the top of the page, or with nothing to hold.
    static func capture(_ rows: [ScrollAnchorRow], offset: CGFloat) -> ScrollAnchorHold? {
        guard offset > topSlop, let last = rows.last else { return nil }
        let pick = rows.first { $0.minY >= offset - tolerance } ?? last
        return ScrollAnchorHold(id: pick.id, gap: pick.minY - offset, order: rows.map(\.id))
    }

    /// The piece that holds the place now, and its gap: the held piece itself if it is still there, else the next piece that
    /// is (it took the place), else the one before it (its bottom is where the held top was). Nil when none of the old pieces
    /// is left. The offset that puts it right is `row.minY - gap`.
    static func target(for hold: ScrollAnchorHold, in rows: [ScrollAnchorRow]) -> (row: ScrollAnchorRow, gap: CGFloat)? {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let row = byID[hold.id] { return (row, hold.gap) }
        guard let at = hold.order.firstIndex(of: hold.id) else { return nil }
        for id in hold.order[(at + 1)...] { if let row = byID[id] { return (row, hold.gap) } }
        for id in hold.order[..<at].reversed() { if let row = byID[id] { return (row, hold.gap - (row.maxY - row.minY)) } }
        return nil
    }
}

/// Which offset changes are the rider's (K17b). The scroll view's offset also moves on its own around a layout (UIKit
/// clamping a page that shrank, SwiftUI rebuilding the content), and taking that for "the rider scrolled to the top"
/// dropped the hold, so the next layout had nothing to restore. A drag, a flick and its deceleration are the rider's; any
/// other change is the rider's (VoiceOver focus, a status-bar tap) only when no layout happened within `window` of it,
/// either side, so the verdict waits `window` for a layout that may follow. No flag survives a layout: the old "ignore
/// the next offset" could swallow a real scroll (review of #363, B1). Pure; the clock is passed in.
struct ScrollOffsetJudge: Equatable, Sendable {
    static let window: TimeInterval = 0.5
    enum Verdict: Equatable, Sendable { case rider, machine }

    private(set) var lastLayoutAt: TimeInterval = -.infinity
    private(set) var pendingAt: TimeInterval?
    var hasPending: Bool { pendingAt != nil }

    /// The content was laid out, or its size changed, or a correction was made.
    mutating func layoutHappened(at time: TimeInterval) { lastLayoutAt = time }

    /// The offset changed. A verdict now, or nil: wait `window` and call `settle`.
    mutating func offsetMoved(at time: TimeInterval, riderDriven: Bool) -> Verdict? {
        if riderDriven { pendingAt = nil; return .rider }
        if time - lastLayoutAt <= Self.window { pendingAt = nil; return .machine }
        pendingAt = time
        return nil
    }

    /// The verdict for a waiting move, once `window` has passed since the latest one; nil before that or when none waits.
    mutating func settle(at now: TimeInterval) -> Verdict? {
        guard let at = pendingAt, now - at >= Self.window else { return nil }
        pendingAt = nil
        return abs(lastLayoutAt - at) <= Self.window ? .machine : .rider
    }
}

// MARK: SwiftUI side

/// The coordinate space of the scroll content (not of the scroll view: a piece does not move in it when the rider scrolls).
enum ChassisScrollSpace {
    static let name = "chassis.scroll.content"
}

struct ChassisScrollAnchorKey: PreferenceKey {
    static let defaultValue: [ScrollAnchorRow] = []
    static func reduce(value: inout [ScrollAnchorRow], nextValue: () -> [ScrollAnchorRow]) { value += nextValue() }
}

extension View {
    /// This view is a place the rider can be looking at on a scrolling screen: when content around it changes (a notice
    /// arrives above, a row leaves), the screen scrolls so it stays where it was. `id` is the row's `anchorID`, stable across polls.
    /// nil: no place to hold (nothing is reported).
    public func chassisScrollAnchor(_ id: String?) -> some View {
        background {
            if let id {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .named(ChassisScrollSpace.name))
                    Color.clear.preference(key: ChassisScrollAnchorKey.self,
                                           value: [ScrollAnchorRow(id: id, minY: frame.minY, maxY: frame.maxY)])
                }
            }
        }
    }
}

/// Holds the keeper for one scroll view and applies its corrections to the UIScrollView behind it.
@MainActor
final class ScrollAnchorHolder {
    private(set) var keeper = ScrollAnchorKeeper()
    private var judge = ScrollOffsetJudge()
    private var now: TimeInterval { UIUptime.seconds }
    #if canImport(UIKit)
    private weak var scrollView: UIScrollView?
    private var observations: [NSKeyValueObservation] = []
    private var settleScheduled = false

    /// The rider's top edge in content space.
    private var offset: CGFloat {
        guard let sv = scrollView else { return 0 }
        return sv.contentOffset.y + sv.adjustedContentInset.top
    }

    func attach(_ view: UIScrollView?) {
        guard view !== scrollView else { return }
        observations = []
        judge = ScrollOffsetJudge()
        scrollView = view
        guard let view else { return }
        observations = [
            view.observe(\.contentOffset, options: []) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.offsetChanged() }
            },
            // Only a real change of size is a layout (KVO also fires when the same size is set again). A page that was short
            // (its offset clamped, the correction clamped with it) and grows back has no offset event and may have no
            // preference change, so the held place is put back here too.
            view.observe(\.contentSize, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.judge.layoutHappened(at: self.now)
                    if self.keeper.hold != nil { self.relayout(self.keeper.rows) }
                }
            },
        ]
        // A new scroll view starts at the top: put the held place back on it.
        if keeper.hold != nil { relayout(keeper.rows) }
    }

    /// K17b: only the rider's own scrolls change what is held. A change the scroll view made around a layout is put right by
    /// the held place instead (see `ScrollOffsetJudge`).
    private func offsetChanged() {
        guard let sv = scrollView else { return }
        let riderDriven = sv.isTracking || sv.isDragging || sv.isDecelerating
        guard let verdict = judge.offsetMoved(at: now, riderDriven: riderDriven) else {
            scheduleSettle(after: ScrollOffsetJudge.window + 0.02)
            return
        }
        decide(verdict)
    }

    /// One timer at a time: a later move pushes the verdict out, and the timer asks again until it is due.
    private func scheduleSettle(after delay: TimeInterval) {
        guard !settleScheduled else { return }
        settleScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            self?.settle()
        }
    }

    private func settle() {
        settleScheduled = false
        guard let verdict = judge.settle(at: now) else {
            if judge.hasPending { scheduleSettle(after: 0.1) }
            return
        }
        decide(verdict)
    }

    private func decide(_ verdict: ScrollOffsetJudge.Verdict) {
        guard scrollView != nil else { return }
        switch verdict {
        case .rider: keeper.scrolled(to: offset)
        case .machine: if keeper.hold != nil { relayout(keeper.rows) } // nothing held: nothing to put back
        }
    }

    private func apply(_ target: CGFloat) {
        guard let sv = scrollView else { return }
        let inset = sv.adjustedContentInset
        let lowest = -inset.top
        let highest = max(lowest, sv.contentSize.height + inset.bottom - sv.bounds.height)
        let y = min(max(target - inset.top, lowest), highest)
        guard abs(y - sv.contentOffset.y) > ScrollAnchorKeeper.tolerance else { return }
        judge.layoutHappened(at: now) // our own correction is not the rider's
        sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: y)
    }
    #else
    private var offset: CGFloat { 0 }
    private func apply(_ target: CGFloat) {}
    #endif

    /// The pieces were laid out again.
    func layout(_ rows: [ScrollAnchorRow]) {
        judge.layoutHappened(at: now)
        relayout(rows)
    }

    private func relayout(_ rows: [ScrollAnchorRow]) {
        guard let target = keeper.layout(rows, offset: offset) else { return }
        // After this layout pass, so the scroll view already has its new content size to clamp against.
        Task { @MainActor [weak self] in self?.apply(target) }
    }
}

#if canImport(UIKit)
/// A zero-size view inside the scroll content whose only job is to find the UIScrollView it sits in.
struct ScrollAnchorFinder: UIViewRepresentable {
    let holder: ScrollAnchorHolder

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        view.holder = holder
        return view
    }

    func updateUIView(_ uiView: FinderView, context: Context) {
        uiView.holder = holder
        uiView.find()
    }

    static func dismantleUIView(_ uiView: FinderView, coordinator: ()) {
        uiView.holder?.attach(nil)
    }

    final class FinderView: UIView {
        var holder: ScrollAnchorHolder?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            find()
        }

        func find() {
            var view: UIView? = superview
            while let v = view, !(v is UIScrollView) { view = v.superview }
            holder?.attach(view as? UIScrollView)
        }
    }
}
#endif
