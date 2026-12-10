import Domain
import Foundation
import Testing

// P1-qaleft: QA launches must never leave JB's app in QA mode. This suite verifies that isQASession
// is true for every catalogue argument and false for a plain launch, so QASessionBadge and the
// scratch-prefs gate are armed exactly when a QA run is in progress.

@Suite("P1-qaleft: QASessionBadge launch detection")
struct QASessionBadgeLaunchP1Tests {
    private func launch(_ args: String...) -> DebugLaunch {
        DebugLaunch(arguments: ["app"] + args)
    }

    @Test func plainLaunchIsNotAQASession() {
        #expect(!DebugLaunch(arguments: ["app"]).isQASession)
    }

    @Test(arguments: DebugLaunch.Name.allCases)
    func everyCatalogueArgIsAQASession(_ name: DebugLaunch.Name) {
        #expect(launch("-\(name.rawValue)", "value").isQASession, "\(name.rawValue) should be a QA session")
    }

    @Test func storeOverrideCommuteHomeIsAQASession() {
        #expect(launch("-qa.commute.home", "x").isQASession)
    }
}
