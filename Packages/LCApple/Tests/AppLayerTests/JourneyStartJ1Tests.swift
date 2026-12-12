import Foundation
import Testing
import TestSupport

// J1 (D-28, 27 Oct 2026): "Use for this trip" must navigate to preview, not pin directly.
// J13: JourneyView must have a commit action parameter.

@Suite("J1: Use for this trip navigates to preview; no auto-commit")
struct JourneyStartJ1Tests {
    private func app(_ file: String) throws -> String {
        try SourceTree.read(file)
    }

    @Test func useForThisTripSetsPendingJourneyNotPin() throws {
        let s = try app("CommuteRoutes.swift")
        // "Use for this trip" must set pendingJourney, not call commute.pin directly
        guard let idx = s.range(of: "Button(\"Use for this trip\")") else {
            Issue.record("Button not found"); return
        }
        let after = String(s[idx.upperBound...].prefix(300))
        #expect(after.contains("pendingJourney"), "must set pendingJourney")
        #expect(!after.contains("commute.pin"), "must not pin directly in button body")
    }

    @Test func journeyViewHasCommitAction() throws {
        let s = try app("JourneyView.swift")
        #expect(s.contains("onCommit"), "JourneyView needs onCommit parameter for J13 / J1")
    }
}
