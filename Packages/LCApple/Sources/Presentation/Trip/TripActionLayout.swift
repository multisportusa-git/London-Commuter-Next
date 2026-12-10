import Application
import SwiftUI

/// Where the trip's action buttons sit (K9, R404, Change 249). "End trip" directly under "I'm on" put a mis-tap one
/// thumb-width from ending the trip, so the ending action keeps a gap from whatever precedes it. One rule for every
/// template; each draws its own buttons and applies `gap` as extra space above one.
public enum TripActionLayout {
    /// Air above "End trip" (on top of the stack's own spacing).
    public static let endGap: CGFloat = Space.xl

    /// The extra space above `action` when `previous` is the button drawn just above it (nil: it is first).
    public static func gap(before action: TripAction, after previous: TripAction?) -> CGFloat {
        previous != nil && action == .end ? endGap : 0
    }

    /// A trip control's label (KD-1, JB 21 Oct: "the text in the large pills is relatively small compared to the pill
    /// itself"): the theme's body face, semibold, at title3, so the words fill the 44 pt pill; it still scales with the text size.
    public static func label(_ body: TypeRole) -> TypeRole {
        var r = body
        r.style = .title3
        r.weight = .semibold
        return r
    }

    /// The same, for the action at `index` of the slot's list.
    public static func gap(at index: Int, in actions: [TripAction]) -> CGFloat {
        actions.indices.contains(index) ? gap(before: actions[index], after: index > 0 ? actions[index - 1] : nil) : 0
    }
}
