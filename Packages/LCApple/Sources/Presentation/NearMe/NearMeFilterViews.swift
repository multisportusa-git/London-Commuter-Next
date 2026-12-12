import Application
import Domain
import SwiftUI

// KF (JB 21 Oct 12:29): the mode filter row directly under the Stations search box, and the empty state when the selection hides
// everything. Drawn from the active theme's tokens only, so every template x theme pair shows the same pills in its own look.

/// One pill per mode, any combination selectable. Tapping a pill toggles it; nothing selected means everything shows. The row
/// scrolls sideways, so while pills lie beyond the right edge a chevron over an edge fade says there is more (JB KF1).
struct NearMeFilterRow: View {
    let selected: Set<StationModeFilter>
    /// M0-P1-settings-2: pills for modes Settings has switched off are not offered.
    var hidden: Set<StationModeFilter> = []
    let tokens: ThemeTokens
    let send: (NearMeAction) -> Void
    /// Tests only: force the scroll cue on or off (nil measures the row).
    var cueOverride: Bool?

    @State private var content: FilterRowContentFrame?
    @State private var viewportWidth: CGFloat?
    private static let space = "nearMeFilterRow"

    private var colors: ThemeColors { tokens.colors }

    /// Unmeasured (the single-pass render, the first frame) shows the cue; a measured row shows it only while more lies to the right.
    private var showsCue: Bool {
        if let cueOverride { return cueOverride }
        guard let content, let viewportWidth else { return true }
        return FilterRowScrollCue.showsTrailing(contentWidth: content.width, viewportWidth: viewportWidth, offset: -content.minX)
    }

    var body: some View {
        ChassisHorizontalScroll {
            HStack(spacing: Space.s) {
                ForEach(StationModeFilter.allCases.filter { !hidden.contains($0) }, id: \.self) { mode in pill(mode) }
            }
            .padding(.horizontal, Space.l)
            .background(GeometryReader { g in
                Color.clear.preference(key: FilterRowContentKey.self,
                                       value: FilterRowContentFrame(minX: g.frame(in: .named(Self.space)).minX, width: g.size.width))
            })
        }
        .coordinateSpace(name: Self.space)
        .background(GeometryReader { g in Color.clear.preference(key: FilterRowViewportKey.self, value: g.size.width) })
        .onPreferenceChange(FilterRowContentKey.self) { content = $0 }
        .onPreferenceChange(FilterRowViewportKey.self) { viewportWidth = $0 }
        .overlay(alignment: .trailing) { if showsCue { NearMeFilterScrollCue(tokens: tokens) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Phrase(.nearMeFilterGroup).text(.spoken))
    }

    private func pill(_ mode: StationModeFilter) -> some View {
        let on = selected.contains(mode)
        let shape = RoundedRectangle(cornerRadius: tokens.shape.radiusS)
        return Button { send(.toggleFilter(mode)) } label: {
            HStack(spacing: Space.xs) {
                NearMeGlyphs(glyphs: [mode.glyph], tokens: tokens)
                Text(mode.label.text()).role(tokens.type.body).foregroundStyle(on ? colors.textOnAccent : colors.textPrimary).lineLimit(1)
            }
            .padding(.horizontal, Space.m).frame(minWidth: 44, minHeight: 44)
            .background(on ? colors.accent : colors.surface)
            .clipShape(shape)
            .overlay(shape.stroke(on ? colors.accent : colors.separator, lineWidth: max(1, tokens.shape.stroke)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.label.text(.spoken))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .a11yID(A11yID.nearMeFilter(mode.rawValue))
    }
}

/// Nothing shows because of the filter: the words, and one tap to clear it.
struct NearMeFilterEmpty: View {
    let selected: Set<StationModeFilter>
    /// The search results' own words ("No Bus stops match this search") instead of the nearby ones.
    var inSearch = false
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void

    private var colors: ThemeColors { tokens.colors }

    var body: some View {
        let words = Phrase(inSearch ? .nearMeFilterEmptySearch : .nearMeFilterEmpty, text: ["modes": StationModeFilter.names(selected)])
        VStack(alignment: .leading, spacing: Space.s) {
            Text(words.text()).role(tokens.type.body).foregroundStyle(secondary).accessibilityLabel(words.text(.spoken))
            Button { send(.clearFilters) } label: {
                Text(Phrase(.nearMeFilterClear).text()).role(tokens.type.body).foregroundStyle(colors.textOnAccent)
                    .padding(.horizontal, Space.m).frame(minHeight: 44)
                    .background(colors.accent)
                    .clipShape(RoundedRectangle(cornerRadius: tokens.shape.radiusS))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Phrase(.nearMeFilterClear).text(.spoken))
            .accessibilityAddTraits(.isButton)
            .a11yID(A11yID.nearMeFilterClear)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FilterRowContentFrame: Equatable { var minX: CGFloat; var width: CGFloat }

private struct FilterRowContentKey: PreferenceKey {
    static let defaultValue: FilterRowContentFrame? = nil
    static func reduce(value: inout FilterRowContentFrame?, nextValue: () -> FilterRowContentFrame?) { value = nextValue() ?? value }
}

private struct FilterRowViewportKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// The "more to the right" cue at the pill row's trailing edge: an edge fade into the theme's ground and a forward chevron
/// (it points the reading direction's way, so it flips in right-to-left). Not read by VoiceOver (the row is already a scrolling
/// group of buttons), never takes a tap, no animation.
struct NearMeFilterScrollCue: View {
    let tokens: ThemeTokens
    @Environment(\.self) private var env

    var body: some View {
        let ground = tokens.colors.background
        ZStack(alignment: .trailing) {
            LinearGradient(colors: [ground.opacity(0), ground], startPoint: .leading, endPoint: .trailing).frame(width: 44)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                .foregroundStyle(tokens.readableSecondary(in: tokens.groundEnvironment(from: env)))
                .padding(.trailing, Space.s)
        }
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
