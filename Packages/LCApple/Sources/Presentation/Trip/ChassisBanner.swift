import Application
import SwiftUI

// Q1 (JB, Future State PDF): the header banner shown with the lock on every screen that carries the lock bar, in every
// template and theme: "Monday 12 October · at home, Charlton" and the weather ("14°"). Day and date are worked out here
// (Europe/London); the place and the weather come from the app through the environment, so the Chassis never reads a
// data source. Without a place the banner shows the date alone; without weather it says so ("--°", "Weather not
// available"), never a made-up number.

/// What the app tells the banner: the place line ("at home, Charlton") and the weather, each nil when unknown.
public struct ChassisBannerInfo: Equatable, Sendable {
    public var place: String?
    public var temperature: String?
    public var weatherSymbol: String?

    public init(place: String? = nil, temperature: String? = nil, weatherSymbol: String? = nil) {
        self.place = place
        self.temperature = temperature
        self.weatherSymbol = weatherSymbol
    }
}

private struct ChassisBannerInfoKey: EnvironmentKey {
    static let defaultValue: ChassisBannerInfo? = nil
}

extension EnvironmentValues {
    /// The banner's place and weather; nil draws no banner (previews, Theme Lab, tests that do not set it).
    public var chassisBannerInfo: ChassisBannerInfo? {
        get { self[ChassisBannerInfoKey.self] }
        set { self[ChassisBannerInfoKey.self] = newValue }
    }
}

private struct ChassisBannerActionKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }
private struct ChassisBackActionKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }

extension EnvironmentValues {
    /// Q5: tapping the banner's weather opens the weather page; nil leaves the weather as plain text.
    public var chassisWeatherAction: (@MainActor () -> Void)? {
        get { self[ChassisBannerActionKey.self] }
        set { self[ChassisBannerActionKey.self] = newValue }
    }
    /// Q5: "back to the last screen": the arrow at the upper left of the lock bar; nil draws no arrow.
    public var chassisBackAction: (@MainActor () -> Void)? {
        get { self[ChassisBackActionKey.self] }
        set { self[ChassisBackActionKey.self] = newValue }
    }
}

struct ChassisBanner: View {
    let tint: Color?
    @Environment(\.chassisBannerInfo) private var info
    @Environment(\.chassisWeatherAction) private var weatherAction

    /// "Monday 12 October", London time.
    static func dayDate(_ now: Date) -> String {
        formatter.string(from: now)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = "EEEE d MMMM"
        return f
    }()

    /// The one line the banner reads: date, then the place when known.
    static func line(info: ChassisBannerInfo, now: Date) -> String {
        [dayDate(now), info.place].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        if let info {
            ChassisTick { now in
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Text(Self.line(info: info, now: now))
                        .chassisFont(.caption, .medium)
                        // Wraps to two lines, then shrinks; never pushes the lock out.
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    let weather = HStack(spacing: 2) {
                        if let symbol = info.weatherSymbol { Image(systemName: symbol).accessibilityHidden(true) }
                        Text(info.temperature ?? "--°").monospacedDigit()
                    }
                    .chassisFont(.caption, .medium)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(info.temperature.map { "Weather \($0)" } ?? "Weather not available")
                    if let weatherAction {
                        Button { weatherAction() } label: { weather.padding(6).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the weather")
                    } else {
                        weather
                    }
                }
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: weatherAction == nil ? .combine : .contain)
        }
    }
}
