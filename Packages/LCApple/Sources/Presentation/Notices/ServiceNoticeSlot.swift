import Application
import Domain
import Observation
import SwiftUI

// Change 227 (R366-R375): the service-notice slot, drawn by the Chassis on every Board and Trip screen in every template
// and theme (the hosts place it; themes colour it through their tokens), so no template or theme can drop a notice.
// Each notice is a hazard sign and its first line; ▸ when collapsed (tap to expand), ▾ and the full message when
// expanded (tap to collapse). The rule decides the first display (CommuterCore `NoticeRelevance`); the user's own
// choice is remembered per notice until its text changes. While the app is locked the rows don't respond.

private struct NoticeDisclosureKey: EnvironmentKey {
    static let defaultValue: NoticeDisclosureStore? = nil
}

extension EnvironmentValues {
    /// Where notice choices are kept; nil: the slot keeps them for as long as it is shown.
    public var noticeDisclosure: NoticeDisclosureStore? {
        get { self[NoticeDisclosureKey.self] }
        set { self[NoticeDisclosureKey.self] = newValue }
    }
}

/// What a notice row says and how it reads to VoiceOver (pure; tested).
public struct ServiceNoticeRowText: Equatable, Sendable {
    public let headline: String
    public let detail: String?
    /// D-8: the rest of the message beyond the headline, always present when there is more (not just when expanded);
    /// used by VoiceOver (so it reads the full text without tapping) and by the full-text sheet button.
    public let fullDetail: String?
    public let label: String
    public let value: String?
    public let hint: String?
    /// K21: the page to offer as its own action when the upstream message was only a link (the words above are then ours).
    public let link: URL?
    /// The words of that action, and as VoiceOver says them (the line it belongs to is named: several notices can each have one).
    public let linkAction: String?
    public let linkSpoken: String?
    /// K82B (M0-P8-B-1): the operator's name, drawn above the headline of a link-only notice (nil otherwise). Two operators
    /// each get the same words ("Disruption on this line. Details from National Rail."): the name tells them apart on screen.
    public let operatorName: String?

    public init(_ notice: ShownNotice, expanded: Bool) {
        let linkOnly = notice.kind == .line && notice.link != nil
        link = linkOnly ? notice.link : nil
        operatorName = linkOnly && !notice.lineName.isEmpty ? notice.lineName : nil
        linkAction = linkOnly ? CopyKey.serviceNoticeOpenLink.text() : nil
        linkSpoken = linkOnly ? [CopyKey.serviceNoticeOpenLink.text(.spoken), notice.lineName].filter { !$0.isEmpty }.joined(separator: ", ") : nil
        switch notice.kind {
        case .line where linkOnly:
            // The message was a bare URL: plain words say what it is, never the address (K21).
            let nationalRail = notice.link.map(ServiceNotices.isNationalRail) ?? false
            let words = nationalRail ? CopyKey.serviceNoticeLinkNationalRail : CopyKey.serviceNoticeLinkOnline
            headline = words.text()
            detail = nil
            fullDetail = nil
            label = CopyKey.serviceNoticeLabel.text(.spoken, ["headline": words.text(.spoken)])
        case .line:
            headline = notice.headline
            // The rest of the message after its first line; not the headline again (review 1 N2).
            let rest = notice.detail.map { Self.rest(of: $0, after: notice.headline) }
            detail = expanded ? rest : nil
            fullDetail = rest  // D-8: always available for VoiceOver and the full-text sheet.
            // D-8: VoiceOver reads the full text without tapping; the label carries the whole message.
            let spokenFull = [notice.headline, rest].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            label = CopyKey.serviceNoticeLabel.text(.spoken, ["headline": spokenFull])
        case .unchecked:
            headline = CopyKey.commuteLineStatusUnchecked.text()
            detail = nil
            fullDetail = nil
            label = CopyKey.serviceNoticeLabel.text(.spoken, ["headline": CopyKey.commuteLineStatusUnchecked.text(.spoken)])
        case .routeFallback:
            headline = notice.headline
            detail = nil
            fullDetail = nil
            label = CopyKey.serviceNoticeLabel.text(.spoken, ["headline": notice.headline])
        case .departureChanged:
            headline = CopyKey.boardDepartureChanged.text()
            detail = nil
            fullDetail = nil
            label = CopyKey.serviceNoticeLabel.text(.spoken, ["headline": CopyKey.boardDepartureChanged.text(.spoken)])
        }
        // Only a notice with more to say opens.
        let opens = notice.kind == .line && notice.detail != nil
        value = opens ? (expanded ? CopyKey.serviceNoticeExpanded : CopyKey.serviceNoticeCollapsed).text(.spoken) : nil
        hint = opens ? CopyKey.serviceNoticeHint.text(.spoken) : nil
    }

    /// `text` without its leading `headline`; the whole text when it doesn't start with it or nothing would be left.
    static func rest(of text: String, after headline: String) -> String {
        guard !headline.isEmpty, text.hasPrefix(headline) else {
            guard headline.hasSuffix("…") else { return text }
            // Truncated headline: strip the first line or sentence from text (mirrors ServiceNotices.headline).
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let br = trimmed.firstIndex(where: \.isNewline) {
                let after = String(trimmed[trimmed.index(after: br)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return after.isEmpty ? text : after
            }
            let chars = Array(trimmed)
            var i = 0
            while i < chars.count - 1 {
                if chars[i] == ".", chars[i + 1] == " " {
                    var k = i - 1
                    while k >= 0, chars[k].isLetter || chars[k].isNumber { k -= 1 }
                    let word = chars[(k + 1)..<i]
                    if word.count >= 4 || (!word.isEmpty && word.allSatisfy(\.isNumber)) {
                        let after = String(chars[(i + 2)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        return after.isEmpty ? text : after
                    }
                }
                i += 1
            }
            return text
        }
        let rest = text.dropFirst(headline.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }
}

/// The colours of a notice card (Change 261, K16). One place, so a test can read what the card draws. The card is the
/// theme's `surface`: the ground its text roles (textPrimary, textSecondary, warningText) are guaranteed to read on (4.5:1,
/// `ThemeTokenContrastR94Tests`). It was `surfaceRaised`, which is a plate with its own words (Wayfinder's Night Plate), so
/// the theme's Ink drew dark on near-black. `tokens` nil: the system's colours (the Chassis accessible layout).
struct ServiceNoticeColours {
    let fill, headline, detail, icon, chevron, stroke: Color

    init(_ tokens: ThemeTokens?, scheme: ColorScheme = .light) {
        fill = tokens?.colors.surface ?? Color(white: 0.5, opacity: 0.12)
        headline = tokens?.colors.textPrimary ?? Color.primary
        detail = tokens?.colors.textPrimary ?? Color.primary
        icon = tokens?.colors.warningText ?? ChassisSystemText.warning(scheme)
        chevron = tokens?.colors.textSecondary ?? ChassisSystemText.secondary
        stroke = tokens?.colors.warning ?? Color.orange
    }
}

/// The notices of a screen, in order. Empty: nothing is drawn.
public struct ServiceNoticeSlot: View {
    let notices: [ShownNotice]
    let tokens: ThemeTokens?
    @Environment(\.noticeDisclosure) private var store
    @Environment(\.appLock) private var lock
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var local = NoticeDisclosureMemory()
    /// D-8: the notice whose full text the sheet shows; nil when no sheet is open.
    @State private var sheetNotice: ShownNotice?
    /// D-8: ids of notices whose detail overflows the 3-line cap (detected by layout).
    @State private var overflowIDs: Set<String> = []
    @State private var headlineOverflowIDs: Set<String> = []

    /// `tokens` nil: the system's colours and fonts (the Chassis accessible layout).
    public init(_ notices: [ShownNotice], tokens: ThemeTokens? = nil) {
        self.notices = notices
        self.tokens = tokens
    }

    /// For testing: pre-populates `overflowIDs` so the "Read full notice" button appears without a layout pass.
    init(_ notices: [ShownNotice], tokens: ThemeTokens? = nil, overflowIDs: Set<String>, headlineOverflowIDs: Set<String> = []) {
        self.notices = notices
        self.tokens = tokens
        _overflowIDs = State(initialValue: overflowIDs)
        _headlineOverflowIDs = State(initialValue: headlineOverflowIDs)
    }

    public var body: some View {
        if !notices.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(notices) { row($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $sheetNotice) { n in
                NoticeFullSheet(notice: n, tokens: tokens, colours: colours)
            }
        }
    }

    private var colours: ServiceNoticeColours { ServiceNoticeColours(tokens, scheme: scheme) }

    /// P1-C-7: at accessibility sizes a notice the rider has not opened or closed themself draws collapsed (whatever the rule
    /// chose), so it cannot push the first departure behind the tab bar; their own choice always wins.
    private func isExpanded(_ n: ShownNotice) -> Bool {
        let choice = store.map { $0.choice(for: n) } ?? local.choice(for: n)
        if let choice { return choice }
        return typeSize.isAccessibilitySize ? false : (store?.isExpanded(n) ?? local.isExpanded(n))
    }

    /// The collapsed headline's lines at all sizes (VoiceOver still reads the whole notice).
    private func headlineLimit(_ show: Bool) -> Int? { show ? 3 : nil }

    /// The link's own action: never while the app is locked.
    private func open(_ url: URL) {
        guard !lock.isLocked else { return }
        openURL(url)
    }

    private func toggle(_ n: ShownNotice) {
        guard !lock.isLocked, n.kind == .line, n.detail != nil else { return }
        let now = isExpanded(n)
        if let store { store.set(n, expanded: !now) } else { local.set(n.id, expanded: !now) }
    }

    @ViewBuilder private func row(_ n: ShownNotice) -> some View {
        let expanded = isExpanded(n)
        let text = ServiceNoticeRowText(n, expanded: expanded)
        let opens = text.hint != nil
        VStack(alignment: .leading, spacing: Space.xs) {
            Group {
                if opens {
                    Button { toggle(n) } label: { hazardRow(text, opens: true, expanded: expanded) }
                        .buttonStyle(.plain)
                        .disabled(lock.isLocked)
                        .accessibilityAddTraits(.isButton)
                } else {
                    // Nothing more to open: plain text, not a dimmed button (review 1 N1).
                    NonOpenableHazardBanner(
                        text: text, colours: colours, tokens: tokens,
                        isOverflowing: Binding(
                            get: { headlineOverflowIDs.contains(n.id) },
                            set: { if $0 { headlineOverflowIDs.insert(n.id) } else { headlineOverflowIDs.remove(n.id) } }
                        )
                    )
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text.label)
            .accessibilityValue(text.value ?? "")
            .accessibilityHint(text.hint ?? "")
            .a11yID(A11yID.noticeRow("\(n.id)"))
            if !opens && headlineOverflowIDs.contains(n.id) {
                Button { if !lock.isLocked { sheetNotice = n } } label: {
                    Text(CopyKey.serviceNoticeReadMore.text())
                        .font(tokens?.type.caption.font ?? .footnote)
                        .fontWeight(.semibold)
                        .underline()
                        .foregroundStyle(tokens?.colors.accentText ?? Color.accentColor)
                        .frame(minHeight: 44, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(lock.isLocked)
                .accessibilityLabel(CopyKey.serviceNoticeReadMore.text(.spoken))
                .accessibilityAddTraits(.isButton)
                .a11yID(A11yID.noticeReadMore("\(n.id)"))
            }
            if let link = text.link, let action = text.linkAction {
                Button { open(link) } label: {
                    Text(action)
                        .font(tokens?.type.caption.font ?? .footnote)
                        .fontWeight(.semibold)
                        .underline()
                        .foregroundStyle(tokens?.colors.accentText ?? Color.accentColor)
                        .frame(minHeight: 44, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(lock.isLocked)
                .accessibilityLabel(text.linkSpoken ?? action)
                .accessibilityAddTraits(.isLink)
                .a11yID(A11yID.noticeLink("\(n.id)"))
            }
            if let detail = text.detail {
                // D-8: detail text caps at 3 lines; if it overflows a "Read full notice" button opens the sheet.
                NoticeDetailText(
                    text: detail,
                    font: tokens?.type.caption.font ?? .footnote,
                    colour: colours.detail,
                    isOverflowing: Binding(
                        get: { overflowIDs.contains(n.id) },
                        set: { overflow in
                            if overflow { overflowIDs.insert(n.id) } else { overflowIDs.remove(n.id) }
                        }
                    )
                )
                .accessibilityHidden(true) // the row's accessibilityLabel already reads the full text
                if overflowIDs.contains(n.id) {
                    Button { if !lock.isLocked { sheetNotice = n } } label: {
                        Text(CopyKey.serviceNoticeReadMore.text())
                            .font(tokens?.type.caption.font ?? .footnote)
                            .fontWeight(.semibold)
                            .underline()
                            .foregroundStyle(tokens?.colors.accentText ?? Color.accentColor)
                            .frame(minHeight: 44, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(lock.isLocked)
                    .accessibilityLabel(CopyKey.serviceNoticeReadMore.text(.spoken))
                    .accessibilityAddTraits(.isButton)
                    .a11yID(A11yID.noticeReadMore("\(n.id)"))
                }
            }
        }
        .padding(Space.m)
        .background(
            RoundedRectangle(cornerRadius: tokens?.shape.radiusM ?? 10)
                .fill(colours.fill))
        .overlay(
            RoundedRectangle(cornerRadius: tokens?.shape.radiusM ?? 10)
                .stroke(colours.stroke, lineWidth: 1.5))
    }

    /// The hazard sign, the first line and (when it opens) ▸ or ▾.
    private func hazardRow(_ text: ServiceNoticeRowText, opens: Bool, expanded: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(colours.icon)
            VStack(alignment: .leading, spacing: 0) {
                // K82B (M0-P8-B-1): which operator, when its notice is only a link (two operators say the same words).
                if let name = text.operatorName {
                    Text(name)
                        .font(tokens?.type.caption.font ?? .footnote)
                        .foregroundStyle(colours.detail)
                        .lineLimit(1)
                }
                Text(text.headline)
                    .font(tokens?.type.body.font ?? .subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(colours.headline)
                    .multilineTextAlignment(.leading)
                    .lineLimit(headlineLimit(!expanded))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: expanded ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                    .imageScale(.small)
                    .foregroundStyle(colours.chevron)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: D-8: 3-line detail cap helpers

/// Renders `text` capped at 3 lines and drives `isOverflowing` via height comparison.
/// Two separate preference-key types (CapH / FullH) independently report the capped and the full
/// unconstrained height within one instance; sinking each before the parent sees it also prevents
/// adjacent ForEach instances from accumulating each other's values.
private struct NoticeDetailText: View {
    let text: String
    let font: Font
    let colour: Color
    @Binding var isOverflowing: Bool

    @State private var cappedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(colour)
            .lineLimit(3)
            // Draw the natural height, capped to 3 lines: fixedSize keeps the text from collapsing when a parent
            // (e.g. the static ImageRenderer pass) proposes a short height, which would shrink the whole card.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: CapH.self, value: geo.size.height)
                }
            )
            .onPreferenceChange(CapH.self) { h in cappedHeight = h; check() }
            .background {
                // Hidden unconstrained copy to measure the text's natural height.
                Text(text)
                    .font(font)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: FullH.self, value: geo.size.height)
                        }
                    )
                    .onPreferenceChange(FullH.self) { h in fullHeight = h; check() }
            }
    }

    private func check() {
        guard cappedHeight > 0, fullHeight > 0 else { return }
        isOverflowing = fullHeight > cappedHeight + 1
    }

    private struct CapH: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }

    private struct FullH: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }
}

/// Non-openable hazard banner with a 3-line cap and overflow detection (BKA task 1).
private struct NonOpenableHazardBanner: View {
    let text: ServiceNoticeRowText
    let colours: ServiceNoticeColours
    let tokens: ThemeTokens?
    @Binding var isOverflowing: Bool
    @State private var cappedH: CGFloat = 0
    @State private var fullH: CGFloat = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(colours.icon)
            VStack(alignment: .leading, spacing: 0) {
                if let name = text.operatorName {
                    Text(name)
                        .font(tokens?.type.caption.font ?? .footnote)
                        .foregroundStyle(colours.detail)
                        .lineLimit(1)
                }
                Text(text.headline)
                    .font(tokens?.type.body.font ?? .subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(colours.headline)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { geo in Color.clear.preference(key: CapH.self, value: geo.size.height) })
                    .onPreferenceChange(CapH.self) { h in cappedH = h; check() }
                    .background {
                        Text(text.headline)
                            .font(tokens?.type.body.font ?? .subheadline)
                            .fontWeight(.semibold)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(GeometryReader { geo in Color.clear.preference(key: FullH.self, value: geo.size.height) })
                            .onPreferenceChange(FullH.self) { h in fullH = h; check() }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func check() {
        guard cappedH > 0, fullH > 0 else { return }
        isOverflowing = fullH > cappedH + 1
    }

    private struct CapH: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }
    private struct FullH: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
    }
}

/// Sheet that shows the full text of a service notice.
struct NoticeFullSheet: View {
    let notice: ShownNotice
    let tokens: ThemeTokens?
    let colours: ServiceNoticeColours
    @Environment(\.dismiss) private var dismiss

    /// The message the sheet shows: the rest after the first line, never the headline repeated (review 1 N2, D-8).
    var bodyText: String { ServiceNoticeRowText.rest(of: notice.detail ?? notice.headline, after: notice.headline) }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(bodyText)
                    .font(tokens?.type.body.font ?? .subheadline)
                    .foregroundStyle(colours.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle(notice.lineName.isEmpty ? notice.status : "\(notice.lineName): \(notice.status)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Text("Done").fontWeight(.semibold)
                    }
                }
            }
        }
    }
}
