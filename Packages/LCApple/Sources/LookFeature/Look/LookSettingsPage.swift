import Presentation
import Application
import Domain
import Application
import CommuterThemes
import SwiftUI

/// Settings › How it looks › Look (Change 217): a preview card, the Template picker and the Theme picker, every option
/// from `LookPickerModel` (the registries). Template, theme and glyph colours apply at once (Change 295: every pick
/// reloads `LiveLook.shared`). While the app is locked (the legacy lock passed
/// in, or the trip lock in `\.appLock`) the options are inert and a pick is a no-op (the lock rule: only scrolling and
/// the lock respond); the list still scrolls.
public struct LookSettingsPage: View {
    @StateObject private var model: LookPickerModel
    @Environment(\.appLock) private var appLock
    private let legacyLocked: Bool
    /// The sample board and the instant it is drawn at (fixed, so its countdowns don't tick inside Settings).
    private let sampleNow = Date()
    private let sample: BoardModel?

    public init(isLocked: Bool, model: @autoclosure @escaping () -> LookPickerModel) {
        _model = StateObject(wrappedValue: model())
        self.legacyLocked = isLocked
        self.sample = LookPreviewSample.model(now: sampleNow)
    }

    private var isLocked: Bool { legacyLocked || appLock.isLocked }

    public var body: some View {
        Form {
            if let sample {
                Section {
                    LookPreviewCard(model: sample, now: sampleNow, look: model.look,
                                    spoken: CopyKey.lookPreviewSpoken.text(.spoken, ["look": model.spokenSummary]))
                } header: {
                    LookPreviewHeader()
                } footer: {
                    Text(CopyKey.lookPreviewSample.text())
                }
            }

            Section {
                ForEach(model.templateOptions) { option in
                    Button { pick(option.locked) { $0.choose(template: option.id) } } label: {
                        LookOptionRow(name: Text(option.name), detail: nil, isSelected: option.isSelected, swatch: nil, isLocked: option.locked != nil)
                    }
                    .accessibilityLabel(option.spoken)
                    .accessibilityAddTraits(option.isSelected ? [.isButton, .isSelected] : .isButton)
                    .a11yID(A11yID.lookTemplate(option.id.rawValue.lowercased()))
                }
                .lookInert(isLocked)
            } header: {
                Text(CopyKey.lookTemplateHeader.text())
            }

            Section {
                ForEach(model.themeOptions) { option in
                    Button { pick(option.locked) { $0.choose(theme: option.id) } } label: {
                        LookOptionRow(name: Text(option.name).font(option.theme.tokens.type.title.font),
                                      detail: option.appearance, isSelected: option.isSelected, swatch: option.theme.tokens, isLocked: option.locked != nil)
                    }
                    .accessibilityLabel(option.spoken)
                    .accessibilityAddTraits(option.isSelected ? [.isButton, .isSelected] : .isButton)
                    .a11yID(A11yID.lookTheme(option.id.rawValue.lowercased()))
                }
                .lookInert(isLocked)
            } header: {
                Text(CopyKey.lookThemeHeader.text())
            } footer: {
                if let line = model.fallbackLine { Text(line) }
            }

            if let shop = model.sellingShop { plusSection(shop) }

            // Change 262 (K15): Standard (the default; red bus, et al) or Theme.
            Section {
                ForEach(model.glyphOptions) { option in
                    Button { model.choose(glyphColours: option.id, locked: isLocked) } label: {
                        LookOptionRow(name: Text(option.name), detail: option.detail, isSelected: option.isSelected, swatch: nil, isLocked: false)
                    }
                    .accessibilityLabel(option.spoken)
                    .accessibilityAddTraits(option.isSelected ? [.isButton, .isSelected] : .isButton)
                    .a11yID(A11yID.lookGlyphs(option.id.rawValue.lowercased()))
                }
                .lookInert(isLocked)
            } header: {
                Text(CopyKey.lookGlyphHeader.text())
            } footer: {
                Text(CopyKey.lookGlyphFooter.text())
            }

            Section {
                EmptyView()
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let line = model.appliesLine { Text(line) }
                    if model.safeMode { Text(CopyKey.lookSafeMode.text()) }
                }
            }
        }
        .navigationTitle(CopyKey.lookTitle.text())
        // The answer to a buy or a restore, over the whole page: a buy starts from a Template or Theme row as often as from LC Plus.
        .alert(model.shopNotice ?? "", isPresented: Binding(get: { model.shopNotice != nil }, set: { if !$0 { model.shop?.dismissNotice() } })) {
            Button(CopyKey.shopNoticeOK.text()) { model.shop?.dismissNotice() }
        }
        .task { await model.shop?.pageOpened() }
        .onChange(of: model.shop?.owned) { model.reload() }
    }

    /// An open option is picked; a locked one is bought first, then picked.
    private func pick(_ product: String?, _ choose: @escaping @MainActor (LookPickerModel) -> Void) {
        guard !isLocked else { return }
        guard let product else { return choose(model) }
        Task { await model.buy(product, then: choose, locked: isLocked) }
    }

    /// LC Plus: what it opens, the price, and Restore (App Review 3.1.1 asks for it).
    private func plusSection(_ shop: ShopStore) -> some View {
        Section {
            if shop.owned?.contains(shop.access.plusProduct) == true {
                Text(CopyKey.shopOwned.text())
            } else {
                Button(model.plusButton) { pick(shop.access.plusProduct) { _ in } }.a11yID(A11yID.shopBuy)
            }
            Button(CopyKey.shopRestore.text()) { Task { await shop.restore() } }.a11yID(A11yID.shopRestore)
        } header: {
            Text(CopyKey.shopPlus.text())
        } footer: {
            if let line = model.plusLine { Text(line) }
        }
        .disabled(shop.isBusy)
        .lookInert(isLocked)
    }
}

private extension View {
    /// The lock gate for one picker: disabled with the inert hint while locked; the same modifiers either way, so a lock
    /// change never resets the list.
    func lookInert(_ locked: Bool) -> some View {
        disabled(locked).accessibilityHint(locked ? CopyKey.lockInertHint.text() : "")
    }
}

/// One option: an optional colour swatch, the name (a theme's in its own title face), an optional detail line
/// ("Light only") and a checkmark on the chosen one.
struct LookOptionRow: View {
    let name: Text
    let detail: String?
    let isSelected: Bool
    let swatch: ThemeTokens?
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let swatch { LookSwatch(tokens: swatch) }
            VStack(alignment: .leading, spacing: 2) {
                name.foregroundStyle(Color.primary)
                if let detail { Text(detail).font(.footnote).foregroundStyle(ChassisSystemText.secondary) }
                if isLocked { Text(CopyKey.shopLocked.text()).font(.footnote).foregroundStyle(ChassisSystemText.secondary) }
            }
            Spacer(minLength: 8)
            if isLocked { Image(systemName: "lock.fill").foregroundStyle(ChassisSystemText.secondary).accessibilityHidden(true) }
            if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
    }
}

/// A theme's background, text and accent colours, read from its tokens (every registered theme gets one for free).
/// Decoration only: hidden from VoiceOver, which reads the row's name and appearance.
private struct LookSwatch: View {
    let tokens: ThemeTokens

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(tokens.colors.background)
            .frame(width: 44, height: 32)
            .overlay(alignment: .leading) {
                HStack(spacing: 4) {
                    Circle().fill(tokens.colors.textPrimary).frame(width: 10, height: 10)
                    Circle().fill(tokens.colors.accent).frame(width: 10, height: 10)
                }
                .padding(.leading, 7)
            }
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4), lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

/// The preview section's header: the title and, at the trailing edge, the "Sample, not live" pill. It sits in the header
/// (not over the board) so it can never cover the board's chips, at any text size.
struct LookPreviewHeader: View {
    var body: some View {
        HStack {
            Text(CopyKey.lookPreviewHeader.text())
            Spacer(minLength: 8)
            Text(CopyKey.lookPreviewSample.text(.short))
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
        }
        .dynamicTypeSize(.large)
    }
}

/// The chosen pair drawing a sample board: static (fixed clock, static layout, not tappable), with no freshness (so no
/// "Live" line), badged "Sample, not live" in the section header and footed the same way: a sample is never shown as a
/// live answer. One VoiceOver element that says it is a sample. The board is drawn over a fixed 320 pt frame, so a board
/// taller than the frame (a Line board with its lock bar, or large text) overflows the overlay, never the form row.
struct LookPreviewCard: View {
    let model: BoardModel
    let now: Date
    let look: Look
    let spoken: String

    var body: some View {
        Color.clear
            .frame(height: 320)
            .overlay(alignment: .top) {
                BoardScreen(model: model, send: { _ in }, refresh: {})
                    .look(look)
                    .environment(\.chassisClock, .fixed(now))
                    .environment(\.chassisStaticLayout, true)
                    .environment(\.chassisShowsLockControl, false)
                    .dynamicTypeSize(LookPreviewSample.dynamicTypeSize)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .id("\(look.template.id.rawValue)|\(look.theme.id.rawValue)|\(look.glyphColours.rawValue)")
            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}
