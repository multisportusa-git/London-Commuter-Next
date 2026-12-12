@testable import TestSupport
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
import Testing

// P1-qaleft: QASessionBadge renders a visible red pill when active and nothing when inactive.

@MainActor
@Suite("P1-qaleft: QASessionBadge renders")
struct QASessionBadgeP1Tests {
    @Test func activeBadgeRendersNonBlank() throws {
        let png = try #require(GoldenRender.png(QASessionBadge(active: true)), "badge renders a non-empty image")
        let p = try #require(GoldenRender.pixels(png), "pixels decode")
        #expect(p.w > 0 && p.h > 0, "active badge has non-zero size (\(p.w)x\(p.h))")
    }

    @Test func inactiveBadgeRendersZeroSize() {
        #expect(GoldenRender.png(QASessionBadge(active: false)) == nil, "inactive badge produces no image")
    }
}
