@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// D-8: a service-notice banner with more detail than fits in 3 lines must cap at the same rendered height as
// a notice that exactly fills 3 lines (allowing only for the extra "Read full notice" button height).
// With old code the long notice rendered its full text, making it much taller; with the cap the two card
// heights converge. Measured as rendered pixels (Mac render, Wayfinder light, 375 pt wide, @2x).

@Suite("D8: banner 3-line cap, rendered")
@MainActor
struct BannerCapD8RenderTests {

    // Detail that should fit in roughly 2–3 lines at the default Mac render size (used as reference height).
    private static let shortNotice = ShownNotice(
        id: "d8:ref",
        lineID: "central",
        lineName: "Central line",
        status: "Minor Delays",
        headline: "Central line: Minor Delays.",
        detail: "Central line: Minor Delays. Brief delays due to an earlier signal fault. Good service on the rest of the line.",
        display: .expanded
    )

    // Detail deliberately many lines long (10+ at any reasonable font size).
    private static let longNotice = ShownNotice(
        id: "d8:long",
        lineID: "central",
        lineName: "Central line",
        status: "Severe Delays",
        headline: "Central line: Severe Delays.",
        detail: "Central line: Severe Delays. There are severe delays on the Central line between Liverpool Street and Stratford due to a signal failure at Stratford. GOOD SERVICE on the rest of the line. Tickets accepted on London Overground and Elizabeth line services. We apologise for any inconvenience. Buses will accept Travelcards in the affected area. Please check the TfL website for further updates and allow extra time for your journey today.",
        display: .expanded
    )

    /// Renders a `ServiceNoticeSlot` with `notices` at 375 pt wide (@2x) and returns its pixel height
    /// (the number of rows that are not entirely white), or nil when the render fails.
    private static func slotHeight(_ notices: [ShownNotice]) -> Int? {
        let tokens = ThemeRegistry.theme("wayfinder").tokens
        let view = ServiceNoticeSlot(notices, tokens: tokens)
            .frame(width: 375)
            .padding(8)
            .background(Color.white)
        guard let png = GoldenRender.png(view),
              let img = GoldenRender.pixels(png) else { return nil }
        // Find the lowest non-white row to measure card height.
        func isWhite(_ y: Int) -> Bool {
            for x in 0..<img.w {
                let i = (y * img.w + x) * 4
                if img.rgba[i] < 248 || img.rgba[i + 1] < 248 || img.rgba[i + 2] < 248 { return false }
            }
            return true
        }
        guard let first = (0..<img.h).first(where: { !isWhite($0) }),
              let last  = (0..<img.h).last(where:  { !isWhite($0) }) else { return nil }
        return last - first + 1
    }

    // The sheet shows the rest of the message, never the headline repeated at the top (review 1 N2, fix 3).
    // The sheet's own ScrollView fixes the rendered image height, so this reads the string the sheet draws
    // (NoticeFullSheet.bodyText) rather than pixels.
    @Test func fullSheetShowsRestNotFullDetail() {
        let notice = Self.longNotice
        let tokens = ThemeRegistry.theme("wayfinder").tokens
        let sheet = NoticeFullSheet(notice: notice, tokens: tokens, colours: ServiceNoticeColours(tokens))
        let body = sheet.bodyText
        let full = notice.detail ?? notice.headline
        #expect(!body.hasPrefix(notice.headline),
                "the sheet repeats the headline: \"\(body.prefix(50))…\"")
        #expect(full.hasSuffix(body) && body.count < full.count,
                "the sheet body (\(body.count) chars) is not the rest of the full detail (\(full.count) chars)")
    }

    // A short detail (one line) that never overflows the 3-line cap, so its row carries no "Read full notice" button.
    private static let noOverflowNotice = ShownNotice(
        id: "d8:short",
        lineID: "central",
        lineName: "Central line",
        status: "Minor Delays",
        headline: "Central line: Minor Delays.",
        detail: "Central line: Minor Delays. Good service.",
        display: .expanded
    )

    // Overflow path: the "Read full notice" control must be drawn when a notice overflows the 3-line cap.
    // The button is the only element drawn in the theme's accent colour (accentText #A34400) in the card's lower
    // half — the warning icon (warningText) sits in the top headline row and the detail text is near-black ink — and
    // it carries a wide underline. So a row of accent-orange pixels spanning well past the icon's width, below the
    // card's vertical midpoint, is the button and nothing else. The overflow notice uses the pre-set overflowIDs init
    // so the control is in the view tree regardless of how many layout passes the renderer settles; the short notice
    // cannot overflow, so it must show no such row. a11y id: A11yID.noticeReadMore ("notice.readmore.<noticeID>").
    @Test func overflowPathShowsReadMoreControl() {
        let tokens = ThemeRegistry.theme("wayfinder").tokens
        let withButton = ServiceNoticeSlot([Self.longNotice], tokens: tokens, overflowIDs: ["d8:long"])
            .frame(width: 375).padding(8).background(Color.white)
        let noButton = ServiceNoticeSlot([Self.noOverflowNotice], tokens: tokens)
            .frame(width: 375).padding(8).background(Color.white)
        guard let withPng    = GoldenRender.png(withButton),
              let noPng       = GoldenRender.png(noButton),
              let withImg     = GoldenRender.pixels(withPng),
              let noImg       = GoldenRender.pixels(noPng) else {
            Issue.record("BannerCapD8RenderTests: nothing rendered"); return
        }
        #expect(Self.hasAccentUnderlineRow(withImg),
                "overflow notice (\(withImg.w)x\(withImg.h)) draws no accent 'Read full notice' control in its lower half")
        #expect(!Self.hasAccentUnderlineRow(noImg),
                "non-overflow notice (\(noImg.w)x\(noImg.h)) draws a 'Read full notice' control it should not have")
    }

    /// True when the card holds a wide run of accent-orange pixels (R high, R−B large) in a single row below its
    /// vertical midpoint — the underlined "Read full notice" link. Excludes the border frame and the top-row warning
    /// icon by scanning only the card interior below the midpoint; the run must be far wider than the icon.
    private static func hasAccentUnderlineRow(_ img: (w: Int, h: Int, rgba: [UInt8])) -> Bool {
        func isWhite(_ y: Int) -> Bool {
            for x in 0..<img.w {
                let i = (y * img.w + x) * 4
                if img.rgba[i] < 248 || img.rgba[i + 1] < 248 || img.rgba[i + 2] < 248 { return false }
            }
            return true
        }
        func colWhite(_ x: Int) -> Bool {
            for y in 0..<img.h {
                let i = (y * img.w + x) * 4
                if img.rgba[i] < 248 || img.rgba[i + 1] < 248 || img.rgba[i + 2] < 248 { return false }
            }
            return true
        }
        guard let top    = (0..<img.h).first(where: { !isWhite($0) }),
              let bottom  = (0..<img.h).last(where:  { !isWhite($0) }) else { return false }
        guard let left  = (0..<img.w).first(where: { !colWhite($0) }),
              let right = (0..<img.w).last(where:  { !colWhite($0) }) else { return false }
        // Interior, clear of the ~3 px border, its antialiasing and the rounded corners (radius ~24 px @2x).
        let yLo = (top + bottom) / 2, yHi = bottom - 12
        let xLo = left + 12, xHi = right - 12
        guard yHi > yLo, xHi > xLo else { return false }
        for y in yLo...yHi {
            var orange = 0
            for x in xLo...xHi {
                let i = (y * img.w + x) * 4
                let r = Int(img.rgba[i]), g = Int(img.rgba[i + 1]), b = Int(img.rgba[i + 2])
                if r > 120 && r - b > 60 && r - g > 40 { orange += 1 }
            }
            // The icon is ~70 px wide and in the top row; the underline spans the link text, far wider.
            if orange > 120 { return true }
        }
        return false
    }

    @Test func longNoticeRendersNoTallerThanShortByMoreThanReadMoreButton() {
        guard let shortH = Self.slotHeight([Self.shortNotice]),
              let longH  = Self.slotHeight([Self.longNotice]) else {
            Issue.record("BannerCapD8RenderTests: nothing rendered")
            return
        }
        // With the 3-line cap, the long notice renders at most a small margin taller than the short one.
        // ImageRenderer renders in a single pass; @State updates from onPreferenceChange do not trigger
        // a second pass, so the "Read full notice" button does not appear here and does not add height.
        // Without the cap the long notice would be 200+ px taller.
        // Tolerance 120 px covers any button pixels that do appear when the preference cycle completes,
        // plus theme padding; the key assertion is that it stays well below the uncapped difference.
        let excess = longH - shortH
        #expect(excess <= 120,
                "long notice (\(longH) px) is \(excess) px taller than short (\(shortH) px); expected ≤ 120 after 3-line cap")
    }
}
