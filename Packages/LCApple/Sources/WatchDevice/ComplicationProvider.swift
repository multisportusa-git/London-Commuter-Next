import Application
import Foundation
import WidgetKit

// LC Next (PREP watch rehearsal, 10 Dec): v4 `DepartureProvider` as a Device adapter: WidgetKit asks, this reads the App
// Group and the wall clock, and `ComplicationTimeline` (Application) decides the entries.
extension ComplicationEntry: @retroactive TimelineEntry {}

public struct ComplicationProvider: TimelineProvider {
    public init() {}

    public func placeholder(in context: Context) -> ComplicationEntry {
        ComplicationTimeline.placeholder(now: WatchWallClock.now())
    }

    public func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        completion(ComplicationEntry(date: WatchWallClock.now(), snapshot: AppGroupStore.loadComplication()))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        let now = WatchWallClock.now()
        let entries = ComplicationTimeline.entries(snapshot: AppGroupStore.loadComplication(), now: now)
        completion(Timeline(entries: entries, policy: .after(ComplicationTimeline.nextCheck(now: now))))
    }
}
