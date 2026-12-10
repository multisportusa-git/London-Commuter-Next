import Presentation
import Domain
import Application
import SwiftUI

// Drill-down screen reached by tapping a board row's platform: every
// upcoming arrival at that one platform, soonest first — mirrors the
// station board's own ordering, just narrowed to a single platform, the
// way a real platform-level indicator does. New feature, 2026-10-04.
struct PlatformBoardView: View {
    let station: Station
    /// The raw platform value from the tapped row — matched exactly
    /// against other departures' `platform` (both come from the same
    /// broker response, so the raw strings agree even before display
    /// cleanup).
    let platform: String
    let departures: [Departure]

    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var systemScheme

    private var tokens: ThemeTokens {
        ThemeManager.resolved(settings: settings, scheme: systemScheme).tokens
    }

    private var cleanedPlatform: String {
        let p = PlatformFormatting.cleanPlatform(platform)
        return p.isEmpty ? "—" : p
    }

    /// "Platform 3", or "Stop M" at a bus stop (by the rows' own mode; safety patch, JB 14 Oct).
    private var pointLabel: String {
        (platformDepartures.first?.wireMode.boardingPointKind ?? .platform).label(cleanedPlatform)
    }

    /// Already sorted soonest-first (the broker sorts the whole board by
    /// secondsToArrive before this screen ever filters it).
    private var platformDepartures: [Departure] {
        departures.filter { $0.platform == platform }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if platformDepartures.isEmpty {
                    Text("No upcoming arrivals at this platform")
                        .font(settings.font.font(size: 13))
                        .foregroundColor(tokens.muted)
                        .padding(.top, 20)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    VStack(spacing: 0) {
                        ForEach(platformDepartures) { departure in
                            row(departure)
                        }
                    }
                    .background(tokens.surface)
                    .cornerRadius(16)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(tokens.background.ignoresSafeArea())
        .navigationTitle(pointLabel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                LockButton(activeColor: tokens.accent, inactiveColor: tokens.muted)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(station.name)
                .font(settings.font.font(size: 20, weight: .bold))
                .foregroundColor(tokens.ink)
            Text("\(pointLabel) · next arrivals")
                .font(settings.font.font(size: 12))
                .foregroundColor(tokens.muted)
        }
    }

    private func row(_ departure: Departure) -> some View {
        HStack {
            Text(DepartureFormatting.clockTime(fromISO8601: departure.expectedAt))
                .font(settings.font.font(size: 16, weight: .bold))
                .foregroundColor(tokens.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 60, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                WordSafeText(text: departure.destinationWithDirection, font: settings.font, size: 13.5, weight: .semibold)
                    .foregroundColor(tokens.ink)
                HStack(spacing: 5) {
                    let style = LCStyle(settings: settings, scheme: systemScheme)
                    IdentityChip(line: departure.line, mode: departure.mode, style: style, compact: true)
                    if !departure.direction.isEmpty {
                        Text(departure.direction)
                            .font(settings.font.font(size: 11))
                            .foregroundColor(tokens.muted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(departure.countdownWord(now: AppAmbient.now(), listedAt: AppAmbient.now()))
                .font(settings.font.font(size: 12, weight: .bold))
                .foregroundColor(departure.liveSecondsToArrive(now: AppAmbient.now()) < 60 ? tokens.muted : tokens.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .overlay(Rectangle().frame(height: 1).foregroundColor(tokens.background), alignment: .bottom)
    }
}

#Preview {
    NavigationView {
        PlatformBoardView(
            station: Station(id: "1", name: "Euston"),
            platform: "5",
            departures: [
                Departure(line: "Victoria", mode: "tube", platform: "5", direction: "Southbound",
                          destination: "Brixton", expectedAt: "2026-10-04T22:13:48Z", scheduledAt: "2026-10-04T22:13:48Z",
                          secondsToArrive: 87, operatorName: nil, status: nil)
            ]
        )
        .environmentObject(AppSettings(defaults: MemoryKeyValueStore()))
    }
}
