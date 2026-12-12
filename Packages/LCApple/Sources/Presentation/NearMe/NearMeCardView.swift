import Application
import Domain
import SwiftUI

/// The selected station's card: where it is, how far, what serves it, the next departures, and the ways on.
struct NearMeCardView: View {
    let card: NearMeCard
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void
    @Environment(\.chassisLineColour) private var lineColour
    @Environment(\.chassisGlyphColours) private var glyphColours
    @Environment(\.solidContrast) private var solid

    private var colors: ThemeColors { tokens.colors }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            head
            if !card.lineChips.isEmpty { chips }
            ForEach(card.rows) { departureRow($0) }
            ForEach(Array(card.notes.enumerated()), id: \.offset) { _, note in
                Text(note.text()).role(tokens.type.caption).foregroundStyle(secondary).accessibilityLabel(note.text(.spoken))
            }
            actions
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: tokens.shape.radiusM).fill(colors.surface))
        .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusM).stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                NearMeGlyphs(glyphs: card.glyphs, tubeLines: card.tubeLines, tokens: tokens)
                Text(card.name.value).role(tokens.type.title).foregroundStyle(colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            // The direction rule (CLAUDE.md): the sign alone in regular type, else the worked-out bound in italics with its needle.
            if card.stop != nil || card.direction != nil {
                HStack(spacing: Space.s) {
                    if let stop = card.stop { Text(stop.text()).accessibilityLabel(stop.text(.spoken)) }
                    if let d = card.direction { TripDirectionText(d) }
                }
                .role(tokens.type.caption).foregroundStyle(secondary)
            }
            if card.walk != nil || card.distance != nil {
                HStack(spacing: Space.s) {
                    if let w = card.walk { Text(w.text()).bold().accessibilityLabel(w.text(.spoken)) }
                    if let d = card.distance { Text(d.text()).accessibilityLabel(d.text(.spoken)) }
                }
                .role(tokens.type.caption).foregroundStyle(colors.textPrimary)
            }
            let extras = ([card.kind?.text()].compactMap { $0 } + card.operators).joined(separator: " · ")
            if !extras.isEmpty { Text(extras).role(tokens.type.caption).foregroundStyle(secondary) }
        }
        .accessibilityElement(children: .combine)
    }

    private var chips: some View {
        ChassisHorizontalScroll {
            HStack(spacing: Space.xs) { ForEach(card.lineChips) { badge($0.line, mode: $0.mode) } }
        }
        .accessibilityLabel(Phrase(.nearMeLines, text: ["lines": card.lineChips.map(\.line).joined(separator: ", ")]).text(.spoken))
    }

    /// A line badge: a white plate framed in the line's official colour with black words; the theme's ink and rule with
    /// no official colour, or under High Contrast.
    private func badge(_ text: String, mode: String, whole: Bool = false) -> some View {
        let official = solid == nil ? ChassisOfficial.colour(env: lineColour, glyphs: glyphColours, mode: WireMode(wire: mode), lineID: nil, lineName: text) : nil
        return Text(text).role(tokens.type.caption).bold().lineLimit(1).minimumScaleFactor(whole ? 1 : 0.7)
            .fixedSize(horizontal: whole, vertical: false)
            .foregroundStyle(official == nil ? colors.textPrimary : Color.black)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
            .background(RoundedRectangle(cornerRadius: tokens.shape.radiusS).fill(official == nil ? colors.surface : Color.white))
            .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(official ?? colors.separator, lineWidth: 2))
    }

    /// KS2 (J22, P7-A-1): at large text the plate, the destination and the countdown do not all fit on one line. The plate keeps
    /// its whole name (never shrunk and cut: "SOUTHEAS...") and, when it cannot sit beside the destination, takes its own line above
    /// it, the countdown staying at the right; the boarding point keeps its words whole ("Platform 1" never breaks inside
    /// "Platform") and moves under the direction when they do not fit together.
    private func departureRow(_ r: NearMeCard.Row) -> some View {
        let words = VStack(alignment: .leading, spacing: Space.xxs) {
            WholeWordText(r.destination.value) { $0.role(tokens.type.body).foregroundStyle(colors.textPrimary) }
            if r.direction != nil || r.point != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) { directionAndPoint(r) }
                    VStack(alignment: .leading, spacing: Space.xxs) { directionAndPoint(r) }
                }
                .role(tokens.type.caption).foregroundStyle(secondary)
            }
        }
        let countdown = Text(r.countdown.value).role(tokens.type.numerals).foregroundStyle(colors.textPrimary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                badge(r.line, mode: r.mode, whole: true)
                words
                Spacer(minLength: Space.s)
                countdown
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    badge(r.line, mode: r.mode, whole: true)
                    Spacer(minLength: Space.s)
                    countdown
                }
                words
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(r))
    }

    @ViewBuilder private func directionAndPoint(_ r: NearMeCard.Row) -> some View {
        if let d = r.direction { TripDirectionText(d) }
        if let p = r.point { Text(p.text()).accessibilityLabel(p.text(.spoken)).fixedSize(horizontal: true, vertical: false) }
    }

    private func spoken(_ r: NearMeCard.Row) -> String {
        [r.line, r.destination.value, r.direction?.text(.spoken), r.point?.text(.spoken), r.countdown.value].compactMap { $0 }.joined(separator: ", ")
    }

    private var actions: some View {
        HStack(spacing: Space.s) {
            Button { send(.openBoard(card.stationID)) } label: {
                Text(card.openBoard.text()).role(tokens.type.body).bold().foregroundStyle(colors.textOnAccent)
                    .padding(.horizontal, Space.m).frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: tokens.shape.radiusS).fill(colors.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(card.openBoard.text(.spoken))
            .a11yID(A11yID.nearMeOpenBoard)
            ForEach(card.detours, id: \.self) { d in
                let label = Phrase(d == .home ? .nearMeHome : .nearMeWork)
                Button { send(.detour(d)) } label: {
                    Text(label.text()).role(tokens.type.body).foregroundStyle(colors.textPrimary)
                        .padding(.horizontal, Space.m).frame(minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label.text(.spoken))
                .a11yID(A11yID.nearMeDetour(d == .home ? "home" : "work"))
            }
        }
    }
}

// MARK: - List and search results

/// Layout numbers the Near me screen shares with its tests.
public enum NearMeLayout {
    /// How far the end of a scrolling list stays clear of the floating tab bar (the host's TabView draws over the screen's
    /// bottom edge and does not inset a List nested in a stack): the bar's height plus a little, and more at the
    /// accessibility sizes, where the bar's labels grow.
    public static func listBottomClearance(_ size: DynamicTypeSize) -> CGFloat {
        ChassisScrollLayout.floatingBarClearance(size)
    }
}

/// A plain stack under Theme Lab and the goldens (a `List` is a table view, which the offscreen renderer cannot draw),
/// else a real `List` (swipe actions, lazy rows).
struct NearMeRows<Content: View>: View {
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.appLock) private var lock
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        if staticLayout {
            // No tab bar under Theme Lab or the renders: no clearance there.
            VStack(alignment: .leading, spacing: Space.s) { content.chassisLockGated(lock) }.padding(.horizontal, Space.l)
        } else {
            // The last row scrolls up clear of the floating tab bar (N8, K13 d); search results share this.
            List { content.chassisLockGated(lock) }.listStyle(.plain).scrollContentBackground(.hidden)
                .contentMargins(.bottom, NearMeLayout.listBottomClearance(typeSize), for: .scrollContent)
        }
    }
}

/// The list mode: Saved (swipe to remove), then the near-you / near-the-pin / last-found list.
struct NearMeList: View {
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: NearMeModel
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void

    private var colors: ThemeColors { tokens.colors }

    var body: some View {
        NearMeRows {
            if let status = model.status {
                Text(status.text.text()).role(tokens.type.caption).foregroundStyle(secondary)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel(status.text.text(.spoken))
            }
            ForEach(model.sections) { section in
                Text(section.title.text()).role(tokens.type.title).foregroundStyle(colors.textPrimary)
                    .listRowBackground(Color.clear).accessibilityAddTraits(.isHeader)
                ForEach(section.rows) { row in
                    Button { send(.openBoard(row.id)) } label: { rowView(row) }
                        .buttonStyle(.plain)
                        .listRowBackground(colors.surface)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibilityLabel)
                        .accessibilityAddTraits(.isButton)
                        .a11yID(A11yID.nearMeRow(row.id))
                        .modifier(SavedRowRemoval(isSaved: row.isSaved, swipe: !staticLayout, id: row.id, send: send))
                }
            }
            if model.sections.isEmpty, !model.modeFilter.isEmpty, model.filteredOutRows > 0 {
                NearMeFilterEmpty(selected: model.modeFilter, tokens: tokens, secondary: secondary, send: send)
                    .listRowBackground(Color.clear)
            } else if model.sections.isEmpty, let note = model.listNote ?? model.emptyCard {
                Text(note.text()).role(tokens.type.body).foregroundStyle(secondary)
                    .listRowBackground(Color.clear).accessibilityLabel(note.text(.spoken))
            }
        }
    }

    private func rowView(_ row: NearMeListRow) -> some View {
        // At the accessibility sizes the text column is narrow: the walk time goes under the words, not beside them, so no
        // word of the name or the flag is squeezed into a few points (N8 review 5).
        let walkBelow = typeSize.isAccessibilitySize
        return HStack(alignment: .top, spacing: Space.s) {
            NearMeGlyphs(glyphs: row.glyphs, tubeLines: row.tubeLines, tokens: tokens)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(row.name.value).role(tokens.type.body).foregroundStyle(colors.textPrimary)
                if let stop = row.stop { Text(stop.text()).role(tokens.type.caption).foregroundStyle(secondary) }
                if let d = row.direction { TripDirectionText(d).role(tokens.type.caption).foregroundStyle(secondary) }
                if let lines = row.lines?.value { Text(lines).role(tokens.type.caption).foregroundStyle(secondary) }
                if walkBelow, let w = row.walk { Text(w.text()).role(tokens.type.caption).foregroundStyle(secondary) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: Space.s)
            if !walkBelow, let w = row.walk {
                Text(w.text()).role(tokens.type.caption).foregroundStyle(secondary).fixedSize(horizontal: true, vertical: false)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(secondary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The existing find results (search by name), drawn with the theme's tokens.
struct NearMeSearchResults: View {
    let find: FindBoardModel
    /// KF: the Stations mode filter also applies to the typed search; empty = no filtering.
    var modeFilter: Set<StationModeFilter> = []
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void

    private var colors: ThemeColors { tokens.colors }

    /// The results under the mode filter (sections the filter empties are dropped; none selected leaves them all).
    private var shown: [(section: FindBoardSection, rows: [StationRowModel])] {
        guard !modeFilter.isEmpty else { return find.sections }
        return find.sections.compactMap { s in
            let rows = StationModeFilter.visible(s.rows, selected: modeFilter)
            return rows.isEmpty ? nil : (section: s.section, rows: rows)
        }
    }

    var body: some View {
        NearMeRows {
            if !modeFilter.isEmpty, !find.sections.isEmpty, shown.isEmpty {
                NearMeFilterEmpty(selected: modeFilter, inSearch: true, tokens: tokens, secondary: secondary, send: send)
                    .listRowBackground(Color.clear)
            }
            ForEach(shown, id: \.section) { s in
                if let t = s.section.title {
                    Text(t.text()).role(tokens.type.title).foregroundStyle(colors.textPrimary)
                        .listRowBackground(Color.clear).accessibilityAddTraits(.isHeader)
                }
                ForEach(s.rows) { r in
                    Button { send(.find(.openBoard(stationID: r.id, name: r.name.value))) } label: {
                        HStack(alignment: .top, spacing: Space.s) {
                            NearMeGlyphs(glyphs: [r.glyph], tubeLines: r.tubeLines, tokens: tokens)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(r.name.value).role(tokens.type.body).foregroundStyle(colors.textPrimary)
                                if let stop = r.stop { Text(stop.text()).role(tokens.type.caption).foregroundStyle(secondary) }
                                if let d = r.direction { TripDirectionText(d).role(tokens.type.caption).foregroundStyle(secondary) }
                                if let sub = r.walk?.text() ?? r.lines?.value { Text(sub).role(tokens.type.caption).foregroundStyle(secondary) }
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(colors.surface)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(r.accessibilityLabel)
                    .accessibilityAddTraits(.isButton)
                    .a11yID(A11yID.findResult(r.id))
                }
            }
        }
    }
}

/// A saved row can be removed: by a swipe in the real List (a swipe action means nothing outside one, and the offscreen
/// renderer draws it as a placeholder), and by a VoiceOver action everywhere.
private struct SavedRowRemoval: ViewModifier {
    let isSaved: Bool
    let swipe: Bool
    let id: String
    let send: (NearMeAction) -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if isSaved {
            let remove = Phrase(.nearMeRemoveSaved).text()
            if swipe {
                content
                    .accessibilityAction(named: Text(remove)) { send(.removeSaved(id)) }
                    .swipeActions(edge: .trailing) { Button(role: .destructive) { send(.removeSaved(id)) } label: { Text(remove) }.a11yID(A11yID.nearMeRemove(id)) }
            } else {
                content.accessibilityAction(named: Text(remove)) { send(.removeSaved(id)) }
            }
        } else {
            content
        }
    }
}
