import Presentation
import Application
import Domain
import SwiftUI

// Optional Weather tab (build 10), switched on in Settings. Apple
// WeatherKit for wherever you are - or your home station when location
// is off - with the one thing a commuter needs up top: is it going to
// rain on the walk.

struct WeatherView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
    @Environment(RiderLocation.self) var location
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.weatherSource) private var source

    @State private var weather: WeatherReport?
    @State private var attribution: WeatherCredit?
    @State private var errorMessage: String?
    @State private var loadedAt: Date?
    @State private var loadedFor: Coordinate?
    /// The place the shown forecast is for (a saved one may be from earlier).
    @State private var loadedName: String?
    /// Failed calls in a row since the last good one (F6), and when the last call was made.
    @State private var failures = 0
    /// The last failure was Apple refusing the app (401), not the network.
    @State private var refused = false
    @State private var lastAttempt: Date?
    #if DEBUG
    @State private var qaFailuresLeft = AppAmbient.launch.int(.qaWeatherFail) ?? 0
    #endif

    private var place: (location: Coordinate, name: String) {
        if let here = location.location { return (here.coordinate, "Where you are") }
        if let home = commute.home, let c = home.coordinate {
            return (Coordinate(latitude: c.latitude, longitude: c.longitude), lcDisplayName(home.name))
        }
        return (Coordinate(latitude: 51.5074, longitude: -0.1278), "Central London")
    }

    private func temp(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private static let dayName: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEEE"; return f
    }()
    private static let dayDate: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM"; return f
    }()
    private static let shortDay: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE"; return f
    }()

    var body: some View {
        let style = LCStyle(settings: settings, scheme: scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let weather {
                    if failures > 0, let loadedAt { staleNote(loadedAt, style) }
                    current(weather, style)
                    advice(weather, style)
                    hourly(weather, style)
                    daily(weather, style)
                    attributionRow(style)
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Weather isn't available").font(style.f(22, .bold)).foregroundColor(style.tokens.ink)
                        Text(errorMessage).font(style.f(14)).foregroundColor(style.tokens.muted)
                        Button("Try again now") { Task { await load(force: true) } }
                            .font(style.f(15, .bold)).foregroundColor(style.tokens.accent)
                    }
                    .padding(.top, 40)
                } else {
                    ProgressView().tint(style.tokens.accent).frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 28)
        }
        .background(style.tokens.background.ignoresSafeArea())
        .refreshable { await load(force: true) }
        .task(id: "\(scenePhase == .active)|\(location.location?.timestamp.timeIntervalSince1970 ?? 0)") {
            guard scenePhase == .active else { return }
            location.requestIfNeeded()
            if weather == nil { restoreSaved() }
            await load(force: false)
            // F6: a failed call (no signal underground) is tried again by
            // itself while the tab is on screen: 15 s, 30 s, 60 s, then every
            // 2 minutes. Leaving the tab or the app cancels this task.
            while failures > 0, !Task.isCancelled {
                let wait = WeatherRefresh.retryDelay(afterFailures: failures, refused: refused) - AppAmbient.now().timeIntervalSince(lastAttempt ?? .distantPast)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                await load(force: true)
            }
        }
    }

    // MARK: Sections

    /// The forecast on screen is the last good one: say when it is from.
    private func staleNote(_ at: Date, _ style: LCStyle) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash").font(.system(size: 13, weight: .semibold))
            Text("Can't update right now. Showing the forecast from \(DepartureFormatting.clockTime(from: at)); trying again.")
                .font(style.f(13, .semibold))
            Spacer(minLength: 0)
        }
        .foregroundColor(style.tokens.muted)
        .accessibilityElement(children: .combine)
    }

    private func current(_ weather: WeatherReport, _ style: LCStyle) -> some View {
        let now = weather
        let today = weather.days.first
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.dayName.string(from: AppAmbient.now())).font(style.f(20, .bold)).foregroundColor(style.tokens.muted)
                Text(Self.dayDate.string(from: AppAmbient.now())).font(style.f(34, .bold)).foregroundColor(style.tokens.ink)
                Text(loadedName ?? place.name).font(style.f(13)).foregroundColor(style.tokens.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: now.symbol).font(.system(size: 30, weight: .semibold))
                    Text(temp(now.celsius)).font(style.f(40, .bold)).monospacedDigit()
                }
                .foregroundColor(style.tokens.ink)
                Text(now.condition).font(style.f(18, .semibold)).foregroundColor(style.tokens.ink)
                if let today {
                    Text("H \(temp(today.highCelsius)) · L \(temp(today.lowCelsius))")
                        .font(style.f(15, .semibold)).foregroundColor(style.tokens.muted)
                }
                Text("Feels like \(temp(now.apparentCelsius))").font(style.f(13)).foregroundColor(style.tokens.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The commuter's question: will I get wet in the next few hours?
    private func advice(_ weather: WeatherReport, _ style: LCStyle) -> some View {
        let next = weather.hours.filter { $0.date > AppAmbient.now().addingTimeInterval(-1800) }.prefix(10)
        let wet = next.first { $0.chance >= 0.4 }
        let text: String
        let symbol: String
        if let wet {
            let chance = Int((wet.chance * 100).rounded())
            text = "\(wet.condition) likely around \(DepartureFormatting.clockTime(from: wet.date)) (\(chance)%). Take a coat."
            symbol = "umbrella.fill"
        } else {
            text = "Dry for the next \(max(1, next.count)) hours."
            symbol = "checkmark.circle.fill"
        }
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundColor(style.heroTime)
            Text(text).font(style.f(16, .bold)).foregroundColor(style.heroInk)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(style.heroBackground)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.isDark ? Color.white.opacity(0.14) : .clear, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func hourly(_ weather: WeatherReport, _ style: LCStyle) -> some View {
        let hours = Array(weather.hours.filter { $0.date > AppAmbient.now().addingTimeInterval(-3600) }.prefix(12))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(hours, id: \.date) { hour in
                    VStack(spacing: 8) {
                        Text(DepartureFormatting.clockTime(from: hour.date)).font(style.f(13, .semibold)).foregroundColor(style.tokens.muted)
                        Image(systemName: hour.symbol).font(.system(size: 20)).foregroundColor(style.tokens.ink).frame(height: 24)
                        Text(temp(hour.celsius)).font(style.f(15, .bold)).foregroundColor(style.tokens.ink)
                        Text(hour.chance >= 0.1 ? "\(Int((hour.chance * 100).rounded()))%" : " ")
                            .font(style.f(12, .semibold)).foregroundColor(style.isDark ? Color(hex: "#7FB2FF") : Color(hex: "#0A55CC"))
                    }
                    .frame(width: 62)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 14)
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
    }

    private func daily(_ weather: WeatherReport, _ style: LCStyle) -> some View {
        let days = Array(weather.days.prefix(7))
        return VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                if index > 0 { Divider().overlay(style.tokens.divider) }
                HStack(spacing: 12) {
                    Text(index == 0 ? "Today" : Self.shortDay.string(from: day.date))
                        .font(style.f(16, .semibold)).foregroundColor(style.tokens.ink).frame(width: 60, alignment: .leading)
                    Image(systemName: day.symbol).font(.system(size: 18)).foregroundColor(style.tokens.ink).frame(width: 28)
                    Text(day.chance >= 0.1 ? "\(Int((day.chance * 100).rounded()))%" : "")
                        .font(style.f(13, .semibold)).foregroundColor(style.isDark ? Color(hex: "#7FB2FF") : Color(hex: "#0A55CC"))
                        .frame(width: 44, alignment: .leading)
                    Spacer()
                    Text(temp(day.lowCelsius)).font(style.f(16)).foregroundColor(style.tokens.muted).monospacedDigit()
                    Text(temp(day.highCelsius)).font(style.f(16, .bold)).foregroundColor(style.tokens.ink).monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
                .padding(.horizontal, 14).frame(height: 46)
                .accessibilityElement(children: .combine)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(style.tokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(style.tokens.surfaceBorder ?? style.tokens.divider, lineWidth: 1))
    }

    /// Apple requires the Weather mark and a link to its data sources.
    private func attributionRow(_ style: LCStyle) -> some View {
        HStack(spacing: 10) {
            if let attribution {
                AsyncImage(url: style.isDark ? attribution.markDark : attribution.markLight) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Text("\u{F8FF} Weather").font(style.f(12, .semibold)).foregroundColor(style.tokens.muted)
                }
                .frame(height: 14)
                Button("Data sources") { openURL(attribution.legalPage) }
                    .font(style.f(12, .semibold)).foregroundColor(style.tokens.accent)
            } else {
                Text("\u{F8FF} Weather").font(style.f(12, .semibold)).foregroundColor(style.tokens.muted)
            }
            Spacer()
            if let loadedAt {
                Text("Updated \(DepartureFormatting.clockTime(from: loadedAt))").font(style.f(12)).foregroundColor(style.tokens.muted)
            }
        }
        .frame(minHeight: 44)
    }

    // MARK: Data

    @MainActor
    private func load(force: Bool) async {
        let target = place.location
        // WeatherKit calls are metered: at most every 10 minutes unless
        // you have moved a kilometre or pulled to refresh.
        if !force, weather != nil, let loadedAt, let loadedFor,
           AppAmbient.now().timeIntervalSince(loadedAt) < 600, RoutePath.metres(loadedFor, target) < 1000 {
            return
        }
        // After a failure, a new location fix waits for the retry like everything else.
        if !force, failures > 0, let lastAttempt,
           AppAmbient.now().timeIntervalSince(lastAttempt) < WeatherRefresh.retryDelay(afterFailures: failures, refused: refused) {
            return
        }
        lastAttempt = AppAmbient.now()
        do {
            #if DEBUG
            if qaFailuresLeft > 0 {
                qaFailuresLeft -= 1
                throw URLError(.notConnectedToInternet)
            }
            #endif
            let fresh = try await source.report(at: target)
            weather = fresh
            loadedAt = AppAmbient.now()
            loadedFor = target
            loadedName = place.name
            failures = 0
            refused = false
            errorMessage = nil
            save(fresh, at: loadedAt!, for: target, name: place.name)
            if attribution == nil { attribution = await source.credit() }
            #if DEBUG
            print("[LC-VERIFY] weather OK")
            #endif
        } catch {
            failures += 1
            // WeatherKit refuses the app's token (401 invalidAuthorization,
            // or the older WDSJWTAuthenticator error) until the service is
            // switched on for the App ID: say exactly that (F6, seen on JB's
            // iPhone on 14 Oct at home, so not a signal problem).
            refused = WeatherRefresh.isRefusal("\(error)")
            if weather == nil {
                errorMessage = refused
                    ? "Apple hasn't authorised WeatherKit for this app yet. In the Apple Developer portal open Identifiers, com.coresf.londoncommuter.next, App Services, tick WeatherKit and save. It can take up to 30 minutes to start working."
                    : "Apple Weather didn't respond. Trying again by itself; pull down to try now."
            }
            #if DEBUG
            print("[LC-VERIFY] weather FAILED \(failures) \(error)")
            #endif
        }
    }

    // MARK: Last good forecast (F6): kept by Device

    private func save(_ weather: WeatherReport, at: Date, for target: Coordinate, name: String) {
        source.save(SavedWeather(savedAt: at, latitude: target.latitude, longitude: target.longitude, name: name, report: weather))
    }

    /// The last good forecast, shown at once while a fresh one loads, and
    /// kept on screen if that call fails.
    private func restoreSaved() {
        guard let saved = source.lastSaved(),
              WeatherRefresh.isUsable(savedAt: saved.savedAt, now: AppAmbient.now()) else { return }
        weather = saved.report
        loadedAt = saved.savedAt
        loadedFor = Coordinate(latitude: saved.latitude, longitude: saved.longitude)
        loadedName = saved.name
        #if DEBUG
        print("[LC-VERIFY] weather restored from \(saved.savedAt)")
        #endif
    }
}
