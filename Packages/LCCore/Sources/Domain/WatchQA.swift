import Foundation

/// KW: DEBUG-only Watch launch args for the L1 click-through, because the Watch simulator takes no touch.
///   `-qaWatchScroll end|<row id>`  scroll the list there (`end` = the footer, below Refresh)
///   `-qaWatchTap <control id>`     fire that control's action exactly as a tap would (`refresh`)
/// Row ids: `journey-0...`, `board-0...`, `footer`.
public struct WatchQA: Equatable, Sendable {
    public enum Control: String, Sendable { case refresh }

    public static let endID = "footer"
    public static func journeyID(_ i: Int) -> String { "journey-\(i)" }
    public static func boardID(_ i: Int) -> String { "board-\(i)" }

    public let scrollTarget: String?
    public let tapControl: Control?

    public init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            let v = arguments[i + 1]
            return v.hasPrefix("-") ? nil : v
        }
        scrollTarget = value("-qaWatchScroll").map { $0 == "end" ? Self.endID : $0 }
        tapControl = value("-qaWatchTap").flatMap(Control.init(rawValue:))
    }
}
