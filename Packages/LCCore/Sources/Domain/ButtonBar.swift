import Foundation

/// The five standard buttons (Q5). The order is stored as comma-separated raw values under `tabbar.order`; anything that
/// is not each of the five exactly once reads as the default order.
public enum TabBarItem: String, CaseIterable, Hashable, Sendable {
    case nearMe, planner, commute, board, settings

    public static let defaultOrder: [TabBarItem] = [.nearMe, .planner, .commute, .board, .settings]
    public static let storageKey = "tabbar.order"

    public var title: String {
        switch self {
        case .nearMe: return "Near Me"
        case .planner: return "Planner"
        case .commute: return "Commute"
        case .board: return "Board"
        case .settings: return "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .nearMe: return "mappin.and.ellipse"
        case .planner: return "point.topleft.down.curvedto.point.bottomright.up"
        case .commute: return "arrow.left.arrow.right"
        case .board: return "tram.fill"
        case .settings: return "gearshape.fill"
        }
    }

    public static func parse(_ stored: String?) -> [TabBarItem] {
        guard let stored else { return defaultOrder }
        let parts = stored.split(separator: ",")
        let items = parts.compactMap { TabBarItem(rawValue: String($0)) }
        return items.count == allCases.count && Set(items).count == allCases.count && parts.count == allCases.count
            ? items : defaultOrder
    }

    /// The button that stands for the open tab: Commute for the Commute screen in either direction (and the QA-only
    /// `commute` / `weather` values); nil for none.
    public static func selected(by tab: AppTab) -> TabBarItem? {
        switch tab {
        case .nearby: return .nearMe
        case .planner: return .planner
        case .board: return .board
        case .settings: return .settings
        case .commute, .toWork, .toHome, .weather: return .commute
        }
    }

    public static func encode(_ order: [TabBarItem]) -> String { order.map(\.rawValue).joined(separator: ",") }
}

public enum ButtonBarOrder {
    /// The order with the button at `index` swapped with its neighbour `delta` places away; nil at an edge.
    public static func move(_ order: [TabBarItem], index: Int, by delta: Int) -> [TabBarItem]? {
        let target = index + delta
        guard order.indices.contains(index), order.indices.contains(target) else { return nil }
        var moved = order
        moved.swapAt(index, target)
        return moved
    }
}
