import SwiftUI
import WatchDevice
import WatchPresentation
import WidgetKit

// LC Next complication shell (PREP rehearsal, 10 Dec): the extension's one composition root. One widget, four watch-face
// families (v4 ComplicationsBundle + NextDepartureWidget's configuration). The provider is WatchDevice's (App Group read,
// wall clock); the view is WatchPresentation's. The extension has no WatchConnectivity session of its own: it reads what
// the Watch app last stored (v4 relay architecture: the Watch never holds the broker key).
@main
struct LondonCommuterComplicationsBundle: WidgetBundle {
    var body: some Widget {
        NextDepartureWidget()
    }
}

struct NextDepartureWidget: Widget {
    let kind = "NextDepartureWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ComplicationProvider()) { entry in
            NextDepartureEntryView(entry: entry)
        }
        .configurationDisplayName("Next Departure")
        .description("Your next departure from the last-checked station.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}
