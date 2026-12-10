import Presentation
import Application
import Domain
import Application
import CommuterThemes
import SwiftUI

/// Settings › How it looks › Look (Change 217): a preview card, the Template picker and the Theme picker, every option
/// from `LookPickerModel` (the registries). Template, theme and glyph colours apply at once (Change 295: every pick
/// reloads `LiveLook.shared`); going into or out of Classic waits for the next launch, and the footer says so. While the app is locked (the legacy lock passed
/// in, or the trip lock in `\.appLock`) the options are inert and a pick is a no-op (the lock rule: only scrolling and
/// the lock respond); the list still scrolls. Change 222: the Template picker ends with Classic (the original screens);
/// while it is chosen the preview and the Theme picker are hidden, and the footer says which screens use the look.
public struct LookSettingsPage: View {
    @StateObject private var model: LookPickerModel
    @Environment(\.appLock) private var appLock
    private let legacyLocked: Bool
    private let flags: LabsFlags
    /// The sample board and the instant it is drawn at (fixed, so its countdowns don't tick inside Settings).
    private let sampleNow = Date()
    private let sample: BoardModel?

    public init(isLocked: Bool, flags: LabsFlags, model: @autoclosure @escaping () -> LookPickerModel) {
        _model = StateObject(wrappedValue: model())
        self.legacyLocked = isLocked
        self.flags = flags
        self.sample = LookPreviewSample.model(now: sampleNow)
    }

    private var isLocked: Bool { legacyLocked || appLock.isLocked }

    public var body: some View {
        Form {
            if let sample, !model.isClassic {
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
                    Button { model.choose(template: option.id, locked: isLocked) } label: {
                        LookOptionRow(name: Text(option.name), detail: option.detail, isSelected: option.isSelected, swatch: nil)
                    }
                    .accessibilityLabel(option.spoken)
                    .accessibilityAddTraits(option.isSelected ? [.isButton, .isSelected] : .isButton)
                    .a11yID(A11yID.lookTemplate(option.id.rawValue.lowercased()))
                }
                .lookInert(isLocked)
            } header: {
                Text(CopyKey.lookTemplateHeader.text())
            }

            if !model.isClassic {
                Section {
                    ForEach(model.themeOptions) { option in
                        Button { model.choose(theme: option.id, locked: isLocked) } label: {
                            LookOptionRow(name: Text(option.name).font(option.theme.tokens.type.title.font),
                                          detail: option.appearance, isSelected: option.isSelected, swatch: option.theme.tokens)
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
            }

            if !model.isClassic {
                // Change 262 (K15): Standard (the default; red bus, et al) or Theme.
                Section {
                    ForEach(model.glyphOptions) { option in
                        Button { model.choose(glyphColours: option.id, locked: isLocked) } label: {
                            LookOptionRow(name: Text(option.name), detail: option.detail, isSelected: option.isSelected, swatch: nil)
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
            }

            Section {
                EmptyView()
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let line = model.appliesLine(flags: flags) { Text(line) }
                    Text(model.screensLine(flags: flags))
                    if model.safeMode { Text(CopyKey.lookSafeMode.text()) }
                }
            }
        }
        .navigationTitle(CopyKey.lookTitle.text())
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
private struct LookOptionRow: View {
    let name: Text
    let detail: String?
    let isSelected: Bool
    let swatch: ThemeTokens?

    var body: some View {
        HStack(spacing: 12) {
            if let swatch { LookSwatch(tokens: swatch) }
            VStack(alignment: .leading, spacing: 2) {
                name.foregroundStyle(.primary)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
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
