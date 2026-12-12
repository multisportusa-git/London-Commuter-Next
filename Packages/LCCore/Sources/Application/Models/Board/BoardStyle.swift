import Domain
import Foundation

/// How the board draws its departures (11 Dec; v4's board styles): Settings › Boards › Board style. It replaces the departures
/// list only; the header, tabs, filters, state line, messages and footer stay the template's. The drawings are in TokenSkins.
public enum BoardStyle: String, CaseIterable, Sendable {
    case theme, splitFlap, minimal, widget

    /// Not v4's `appearance.boardStyle`: that one had no effect on v4's new Board, so reading it would change an upgrading
    /// rider's board. It is left as it is, and never read.
    public static let key = "display.boardStyle.v1"

    /// The stored value; nothing stored, or a value this build does not know, is the theme's own list.
    public init(stored: String?) { self = stored.flatMap(BoardStyle.init(rawValue:)) ?? .theme }

    public var name: CopyKey {
        switch self {
        case .theme: .boardStyleTheme
        case .splitFlap: .boardStyleSplitFlap
        case .minimal: .boardStyleMinimal
        case .widget: .boardStyleWidget
        }
    }

    public var detail: CopyKey {
        switch self {
        case .theme: .boardStyleThemeDetail
        case .splitFlap: .boardStyleSplitFlapDetail
        case .minimal: .boardStyleMinimalDetail
        case .widget: .boardStyleWidgetDetail
        }
    }
}
