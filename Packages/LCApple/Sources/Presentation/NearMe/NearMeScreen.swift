import Application
import Domain
import SwiftUI

// Change 252b (lane N): the Stations screen. It always draws from the active theme's tokens, at every text size, XXXL
// included (K9 amendment 1; lane H's P0): only the LAYOUT changes with the text size (the host opens on the list, the map
// stays behind the toggle). The words are Phrases, the data is Sourced, the colours and type roles are the theme's, mode
// glyphs and line chips keep their official colours (CLAUDE.md).

/// What the screen asks of its host. Search typing and result taps go through `find`.
public enum NearMeAction: Sendable, Equatable {
    case setMode(NearMeModel.Mode)
    case select(String)
    /// M0-FIX3: the empty map panel's "Nearest: ..." tap: select it and frame it with the rider.
    case showNearest(String)
    case openBoard(String)
    case openSettings
    case locate
    case searchHere(NearMeCoordinate)
    case dropPin(NearMeCoordinate)
    case backToYou
    case detour(NearMeCard.Detour)
    case removeSaved(String)
    case find(Intent)
    /// The lock control (KU): the host sends it to the app's one lock router.
    case toggleLock
    /// KF: a mode pill was tapped / the empty state's "Clear filters".
    case toggleFilter(StationModeFilter)
    case clearFilters
}

public struct NearMeScreen: View {
    let model: NearMeModel
    let find: FindBoardModel
    let appleTransit: Bool
    let walkPills: Bool
    let send: (NearMeAction) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.solidContrast) private var solid
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chassisAppearanceChoice) private var appearance
    @Environment(\.appLock) private var lock
    @Environment(\.self) private var env

    public init(model: NearMeModel, find: FindBoardModel, appleTransit: Bool = false, walkPills: Bool = false, send: @escaping (NearMeAction) -> Void) {
        self.model = model
        self.find = find
        self.appleTransit = appleTransit
        self.walkPills = walkPills
        self.send = send
    }

    public var body: some View {
        // The theme's tokens unconditionally (never a plain fallback above a text-size cap).
        let tokens = theme?.drawnTokens(scheme, solid: solid, reduceMotion: reduceMotion, appearance: appearance)
            ?? ChassisDefaults.tokens.resolved(solid, reduceMotion: reduceMotion)
        let secondary = tokens.readableSecondary(in: tokens.groundEnvironment(from: env))
        let sending = ChassisLockGate.nearMeSend(send, lock: lock)
        NearMeContent(model: model, find: find, appleTransit: appleTransit, walkPills: walkPills, tokens: tokens, secondary: secondary, send: sending, locked: !ChassisLockGate.isOpen(lock))
            .background(tokens.colors.background.ignoresSafeArea())
            .chassisGroundText(tokens)
            .chassisA11yOverride()
    }
}

extension ChassisLockGate {
    static func isOpen(_ lock: AppLockState) -> Bool { TripActionGate.isEnabled(lock) }
    /// Every Near me action, or (locked) none of them (G15).
    static func nearMeSend(_ send: @escaping (NearMeAction) -> Void, lock: AppLockState) -> (NearMeAction) -> Void {
        isOpen(lock) ? send : { _ in }
    }
}

// MARK: - Content

struct NearMeContent: View {
    let model: NearMeModel
    let find: FindBoardModel
    let appleTransit: Bool
    let walkPills: Bool
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void
    let locked: Bool

    @State private var mapState = StationMapState()
    @State private var userTookMap = false
    @State private var recentreCount = 0

    private var colors: ThemeColors { tokens.colors }
    /// Scrolling must keep working while locked, so the gate goes on the parts, inside every scroll container (not over the whole screen).
    private var lock: AppLockState { AppLockState(isLocked: locked) }
    private var searching: Bool { !find.query.value.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ChassisLockBar(.stations, tint: tokens.controlTint, send: { if $0 == .toggleLock { send(.toggleLock) } })
            header.chassisLockGated(lock)
            ChassisSearchField(model: find, send: { send(.find($0)) }, promptColor: secondary)
                .padding(Space.xs)
                .frame(minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
                .padding(.horizontal, Space.l)
                .chassisLockGated(lock)
            NearMeFilterRow(selected: model.modeFilter, hidden: model.modesOff, tokens: tokens, send: send).chassisLockGated(lock)
            if let s = find.searchState, searching {
                Text(s.text()).role(tokens.type.caption).foregroundStyle(secondary).padding(.horizontal, Space.l)
                    .accessibilityLabel(s.text(.spoken))
            }
            if searching {
                NearMeSearchResults(find: find, modeFilter: model.modeFilter, tokens: tokens, secondary: secondary, send: send)
            } else if model.mode == .map {
                if !model.modeFilter.isEmpty, model.markers.isEmpty, model.filteredOutMarkers > 0 {
                    NearMeFilterEmpty(selected: model.modeFilter, tokens: tokens, secondary: secondary, send: send)
                        .padding(.horizontal, Space.l).chassisLockGated(lock)
                }
                NearMeMapMode(model: model, tokens: tokens, secondary: secondary, send: send, locked: locked, appleTransit: appleTransit, walkPills: walkPills,
                              mapState: $mapState, userTookMap: $userTookMap, recentreCount: $recentreCount)
            } else {
                NearMeList(model: model, tokens: tokens, secondary: secondary, send: send)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(model.title.text()).role(tokens.type.display).foregroundStyle(colors.textPrimary)
                .accessibilityAddTraits(.isHeader).accessibilityLabel(model.title.text(.spoken))
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: Space.s)
            if !searching {
                HStack(spacing: 0) {
                    toggle(.map, Phrase(.nearMeToggleMap))
                    toggle(.list, Phrase(.nearMeToggleList))
                }
                .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
                .clipShape(RoundedRectangle(cornerRadius: tokens.shape.radiusS))
            }
        }
        .padding(.horizontal, Space.l).padding(.top, Space.s)
    }

    private func toggle(_ mode: NearMeModel.Mode, _ label: Phrase) -> some View {
        let on = model.mode == mode
        return Button { send(.setMode(mode)) } label: {
            Text(label.text()).role(tokens.type.body)
                .foregroundStyle(on ? colors.textOnAccent : colors.textPrimary)
                .padding(.horizontal, Space.m).frame(minWidth: 44, minHeight: 44)
                .background(on ? colors.accent : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.text(.spoken))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .a11yID(A11yID.nearMeMode(String(describing: mode).lowercased()))
    }
}
