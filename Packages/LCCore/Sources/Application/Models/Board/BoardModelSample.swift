import Foundation

extension BoardModel {
    /// This board as a sample (Change 217, Settings › Look preview): the same rows with no freshness, so no theme can
    /// print a "Live · …" source line, an "Updated …" age or a stale/offline state line over made-up departures. Only
    /// a preview uses it; a real board always carries the freshness its feed gave.
    public func asSample() -> BoardModel {
        BoardModel(
            station: station, tabs: tabs, selectedTab: selectedTab, filters: filters, selectedFilter: selectedFilter,
            content: content, platformGroups: platformGroups, messages: messages, freshness: .none,
            provider: provider, hint: hint, expandedRowID: expandedRowID,
            points: points, servesOnlyBuses: servesOnlyBuses, headerGlyph: headerGlyph, pointKinds: pointKinds)
    }
}
