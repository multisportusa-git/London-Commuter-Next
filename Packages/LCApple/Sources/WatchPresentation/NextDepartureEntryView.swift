import Application
import BrandMark
import Domain
import SwiftUI
import WidgetKit

// LC Next (PREP watch rehearsal, 10 Dec): the view half of v4 LondonCommuterComplications/NextDepartureWidget.swift.
// The entry's rules (which train is shown, staleness, the subtitle) are `ComplicationEntry` (Application); the
// TimelineProvider that reads the App Group is WatchDevice's; the Widget configuration is the complication shell's.
// WidgetKit is imported for the view modifiers only (widgetFamily, widgetAccentable, containerBackground, widgetLabel).
//
// Ported from the Design canvas's WatchComplications.dc.html. Real next-departure data only; no delay badges and no
// countdown ring (an absolute HH:mm clock time is what is actually true).

public struct NextDepartureEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ComplicationEntry

    public init(entry: ComplicationEntry) { self.entry = entry }

    public var body: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .accessoryInline:
            inline
        #if os(watchOS)
        case .accessoryCorner:
            corner
        #endif
        default:
            rectangular
        }
    }

    private var timeText: String { entry.timeText }
    private var subtitle: String { entry.subtitle }

    // Not private: macOS has no accessory families, so a test there draws each by name (ComplicationViewTests).

    // MARK: Circular — big clock time, nothing else fits legibly.
    var circular: some View {
        VStack(spacing: 0) {
            if entry.snapshot != nil {
                Text(timeText)
                    .font(.system(.title3, design: .monospaced, weight: .bold))
                    .widgetAccentable()
                    .minimumScaleFactor(0.7)
                    .opacity(entry.isStale ? 0.55 : 1)
            } else {
                Image(systemName: "tram.fill")
                    .font(.title3)
            }
        }
        .containerBackground(.black, for: .widget)
    }

    // MARK: Rectangular — route + destination + time, closest to the
    // mockup's layout minus the delay chip.
    var rectangular: some View {
        HStack(spacing: 8) {
            CommuterMark(
                topFill: Color(brandHex: "#FF6A00"),
                bottomFill: Color(brandHex: "#1C1C1E"),
                topChevron: Color(brandHex: "#1C1C1E"),
                bottomChevron: .white,
                size: 20
            )
            VStack(alignment: .leading, spacing: 1) {
                if let snapshot = entry.snapshot {
                    Text((entry.shown?.line ?? snapshot.stationName).uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(timeText)
                        .font(.system(.title3, design: .monospaced, weight: .bold))
                        .widgetAccentable()
                        .opacity(entry.isStale ? 0.55 : 1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("LONDON COMMUTER")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("Open app")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            Spacer(minLength: 0)
        }
        .containerBackground(.black, for: .widget)
    }

    // MARK: Inline — one line, under the digital time.
    var inline: some View {
        Group {
            if entry.snapshot != nil {
                Label("\(timeText) · \(subtitle)", systemImage: "tram.fill")
            } else {
                Label("Open London Commuter", systemImage: "tram.fill")
            }
        }
    }

    #if os(watchOS)
    // MARK: Corner — time hugging the bezel, line name curved along it.
    private var corner: some View {
        Text(timeText)
            .font(.system(.body, design: .monospaced, weight: .bold))
            .widgetAccentable()
            .widgetLabel {
                if let snapshot = entry.snapshot {
                    Text(entry.isStale ? entry.ageWords : (entry.shown?.line ?? snapshot.stationName))
                } else {
                    Text("London Commuter")
                }
            }
    }
    #endif
}
