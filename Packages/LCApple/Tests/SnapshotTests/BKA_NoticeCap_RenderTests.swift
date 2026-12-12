@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import SwiftUI
import Testing

// BKA task 1: a non-openable notice with a headline longer than 3 lines must be capped.
// Without the fix headlineLimit returned nil at non-accessibility sizes → no cap → long headline.
// With the fix it returns 3 at all sizes → capped at 3 lines → short render height.

@Suite("BKA task 1: headline cap at all text sizes, rendered")
@MainActor
struct BKA_NoticeCap_RenderTests {
    private static let longHeadline = ShownNotice(
        kind: .routeFallback, id: "bka:cap:long", lineID: "", lineName: "380", status: "Diversion",
        headline: "There is currently a diversion on the 380 bus route between Lewisham and Charlton due to emergency road closures on Woolwich Road. Services are terminating at Greenwich and running a replacement route via Trafalgar Road and Creek Road. We apologise for any inconvenience caused.",
        detail: nil, display: .collapsed)

    private static let shortHeadline = ShownNotice(
        kind: .routeFallback, id: "bka:cap:short", lineID: "", lineName: "486", status: "Good Service",
        headline: "486: Good Service.", detail: nil, display: .collapsed)

    private static func height(_ notice: ShownNotice) -> Int? {
        let view = ServiceNoticeSlot([notice]).frame(width: 375).padding(8).background(Color.white)
        guard let png = GoldenRender.png(view), let img = GoldenRender.pixels(png) else { return nil }
        func isWhite(_ y: Int) -> Bool {
            (0..<img.w).allSatisfy { x in
                let i = (y * img.w + x) * 4
                return img.rgba[i] >= 248 && img.rgba[i+1] >= 248 && img.rgba[i+2] >= 248
            }
        }
        guard let first = (0..<img.h).first(where: { !isWhite($0) }),
              let last  = (0..<img.h).last(where:  { !isWhite($0) }) else { return nil }
        return last - first + 1
    }

    @Test func longHeadlineCappedAt3Lines() {
        guard let longH = Self.height(Self.longHeadline),
              let shortH = Self.height(Self.shortHeadline) else {
            Issue.record("nothing rendered"); return
        }
        // With the cap the long headline renders within ~2 extra lines of the short one.
        // Without the cap (old code) it would be 5–8x taller than the short notice.
        let excess = longH - shortH
        #expect(excess <= 150,
                "long headline (\(longH)px) is \(excess)px taller than short (\(shortH)px); 3-line cap not applied")
    }
}
