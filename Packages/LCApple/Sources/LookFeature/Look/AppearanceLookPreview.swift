import Presentation
import Application
import Domain
import CommuterThemes
import SwiftUI

/// Settings › Appearance's Preview on the new layer (P1-AP-1, P1-AP-2; JB D1-D3, 21 Oct): the running look (template and theme)
/// drawing the sample board through `.look(_:)`, so it shows every Appearance choice as the app screens do: Day / Night, High
/// Contrast, Text size, Palette accent and Font. Same card as the Look page's (static, "Sample, not live", never a live answer).
/// A sample that does not decode draws nothing; it never traps.
public struct AppearanceLookPreview: View {
    private let look: Look
    /// The caption's colour: the Settings page's own secondary text role (the page paints its own ground, which is not the
    /// system's); nil keeps the system's secondary.
    private let captionColor: Color?
    private let sampleNow = Date()
    private let sample: BoardModel?

    public init(look: Look, captionColor: Color? = nil) {
        self.look = look
        self.captionColor = captionColor
        self.sample = LookPreviewSample.model(now: sampleNow)
    }

    public var body: some View {
        if let sample {
            VStack(alignment: .leading, spacing: 8) {
                LookPreviewCard(model: sample, now: sampleNow, look: look,
                                spoken: CopyKey.lookPreviewSpoken.text(.spoken, ["look": LookPickerModel.summary(template: look.template.id, theme: look.theme.id, .spoken)]))
                Text(CopyKey.lookPreviewSample.text())
                    .font(.footnote)
                    .foregroundStyle(captionColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(HierarchicalShapeStyle.secondary))
            }
        }
    }
}
