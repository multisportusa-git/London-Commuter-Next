@testable import Presentation
@testable import Application
@testable import Domain
import Testing

// D-8: service-notice banners cap at 3 lines with ellipsis; tap opens the full text; VoiceOver reads it all
// without tapping. Tests here cover the row-text logic (ServiceNoticeRowText); visual truncation is in
// BannerCapD8RenderTests (snapshot target).

@Suite("D8: banner 3-line cap – row text logic")
struct ServiceNoticeBannerCapD8Tests {

    /// A notice whose detail text is long enough to overflow 3 screen lines at any text size.
    private let longNotice = ShownNotice(
        id: "central:d8long",
        lineID: "central",
        lineName: "Central line",
        status: "Severe Delays",
        headline: "Central line: Severe Delays.",
        detail: "Central line: Severe Delays. There are severe delays on the Central line between Liverpool Street and Stratford due to a signal failure at Stratford. GOOD SERVICE on the rest of the line. Tickets accepted on London Overground and Elizabeth line services.",
        display: .expanded
    )

    /// A notice with no detail (headline only; no chevron, no expand).
    private let noDetailNotice = ShownNotice(
        id: "central:d8nil",
        lineID: "central",
        lineName: "Central line",
        status: "Good Service",
        headline: "Central line: Good Service.",
        detail: nil,
        display: .collapsed
    )

    // MARK: VoiceOver reads the full text without tapping (D-8)

    @Test func collapsedLabelContainsFullDetail() {
        // VoiceOver must announce the whole notice text without the user first expanding the banner.
        let t = ServiceNoticeRowText(longNotice, expanded: false)
        #expect(t.label.contains("signal failure at Stratford"),
                "collapsed banner label must include detail so VoiceOver reads it without tapping")
    }

    @Test func expandedLabelAlsoContainsFullDetail() {
        let t = ServiceNoticeRowText(longNotice, expanded: true)
        #expect(t.label.contains("signal failure at Stratford"),
                "expanded banner label must include detail")
    }

    @Test func labelWithNoDetailIsUnchanged() {
        // No detail → label unchanged (no regression for messages of 3 lines or fewer that have no detail).
        let t = ServiceNoticeRowText(noDetailNotice, expanded: false)
        #expect(t.label == "Service notice, Central line: Good Service.")
    }

    // MARK: fullDetail property – always available for the sheet button and VoiceOver

    @Test func fullDetailIsNonNilWhenDetailExists() {
        // fullDetail is present whenever notice.detail != nil, regardless of expanded state.
        let t = ServiceNoticeRowText(longNotice, expanded: false)
        #expect(t.fullDetail != nil)
        #expect(t.fullDetail?.contains("signal failure") == true)
    }

    @Test func fullDetailIsNilWhenNoDetail() {
        let t = ServiceNoticeRowText(noDetailNotice, expanded: false)
        #expect(t.fullDetail == nil)
    }

    @Test func fullDetailAvailableWhenCollapsed() {
        // When collapsed the display detail is nil, but fullDetail must still be available.
        let t = ServiceNoticeRowText(longNotice, expanded: false)
        #expect(t.detail == nil,    "display detail must be nil when collapsed (no regression)")
        #expect(t.fullDetail != nil, "fullDetail must exist even when collapsed")
    }

    @Test func fullDetailMatchesDisplayDetailWhenExpanded() {
        // When expanded both carry the same rest-of-message.
        let t = ServiceNoticeRowText(longNotice, expanded: true)
        #expect(t.fullDetail == t.detail)
    }

    @Test func truncatedHeadlineNotRepeatedInDetail() {
        // A message whose first sentence is > 140 chars forces a truncated headline ("…").
        // When expanded, the detail must not start with the headline text.
        let longText = "There are severe delays on the Central line between Liverpool Street and Stratford due to a signal failure at Stratford station affecting all services. Good service on the rest of the line. Tickets accepted."
        let headline = ServiceNotices.headline(longText)
        guard headline.hasSuffix("…") else {
            Issue.record("test pre-condition: headline must be truncated (got: \(headline))")
            return
        }
        let n = ShownNotice(id: "bka:task2", lineID: "central", lineName: "Central line",
                            status: "Severe Delays", headline: headline, detail: longText, display: .expanded)
        let t = ServiceNoticeRowText(n, expanded: true)
        let detail = t.detail ?? t.fullDetail ?? ""
        let prefix = String(headline.dropLast())
        #expect(!detail.hasPrefix(prefix),
                "expanded detail starts with headline text: \"\(detail.prefix(60))\"")
    }
}
