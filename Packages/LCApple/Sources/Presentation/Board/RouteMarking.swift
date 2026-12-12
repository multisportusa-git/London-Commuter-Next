import Domain
import SwiftUI

extension SlotContext {
    /// The context a departure row is drawn in for its mark (Settings › Boards): "Bold your route" makes every type role heavier,
    /// "Gray everything else" gives the words the theme's secondary text colour. Warnings, cancellations and official line
    /// colours stay as they are. High Contrast has two colours and no grey, so there only the weight tells the rows apart.
    public func marked(_ mark: RouteMark?) -> SlotContext {
        guard let mark else { return self }
        var t = tokens
        switch mark {
        case .bold:
            t.type = t.type.mapRoles(\.bolder)
        case .gray:
            guard t.material != .solid else { return self }
            let quiet = t.colors.textSecondary
            t.colors.textPrimary = quiet; t.colors.accentText = quiet; t.colors.liveText = quiet
        }
        return SlotContext(tokens: t, send: send)
    }
}
