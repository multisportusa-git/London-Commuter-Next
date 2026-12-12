import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// P1-C-11 (K42): `-qaLocation <denied|restricted|off>` reaches the "Location is off" states of Find and Near me on the
// phone without changing its settings. The rule is here; the app target (LocationManager, ContentView) is checked at the
// source because `swift test` does not compile it.

private func appSource(_ name: String) throws -> String {
    return try SourceTree.read(name)  // finds a v4 file the port split, too
}

/// Stands in for CLAuthorizationStatus.
private enum Permission { case allowed, denied, restricted }

@Suite("P1-C-11 -qaLocation: a forced location permission for QA")
struct QALocationKGTests {
    private func status(_ real: Permission, _ args: [String]) -> Permission {
        QALocation.status(real, launch: DebugLaunch(arguments: args), denied: .denied, restricted: .restricted)
    }

    @Test func theLaunchValueIsReadWithoutCaseAndAnythingElseIsIgnored() {
        #expect(DebugLaunch(arguments: ["-qaLocation", "denied"]).qaLocation == .denied)
        #expect(DebugLaunch(arguments: ["-qaLocation", " Restricted "]).qaLocation == .restricted)
        #expect(DebugLaunch(arguments: ["-qaLocation", "OFF"]).qaLocation == .off)
        #expect(DebugLaunch(arguments: ["-qaLocation", "maybe"]).qaLocation == nil, "an unknown value is ignored, never a crash")
        #expect(DebugLaunch(arguments: ["-qaLocation"]).qaLocation == nil)
        #expect(DebugLaunch(arguments: []).qaLocation == nil)
        #expect(DebugLaunch(arguments: ["-qaLocation", "denied"]).isQASession, "a QA run: its writes go to the scratch copy")
    }

    @Test func theForcedPermissionWinsOverThePhonesAndOffReadsAsDenied() {
        #expect(status(.allowed, ["-qaLocation", "denied"]) == .denied)
        #expect(status(.allowed, ["-qaLocation", "off"]) == .denied, "iOS reports Location Services off to an app as denied")
        #expect(status(.allowed, ["-qaLocation", "restricted"]) == .restricted)
        #expect(status(.denied, ["-qaLocation", "restricted"]) == .restricted)
        #expect(status(.allowed, []) == .allowed, "without the option the phone's own permission")
        #expect(status(.restricted, ["-qaLocation", "nonsense"]) == .restricted)
    }

    /// The phone's location manager acts on the forced permission from launch and keeps it when iOS reports its own, in a
    /// DEBUG build only.
    @Test func theLocationManagerActsOnTheForcedPermissionInDebugOnly() throws {
        let src = try appSource("LocationManager.swift")
        #expect(src.contains("QALocation.status("))
        // R-INT (10 Dec): the launch arguments are handed in (no DebugLaunch.current in the device adapter).
        #expect(src.components(separatedBy: "Self.permission(manager.authorizationStatus, launch: launch)").count - 1 >= 2,
                "at launch and on every authorization change")
        #expect(!src.contains("status = manager.authorizationStatus"), "never the phone's permission unfiltered")
        var rest = src.startIndex..<src.endIndex
        while let use = src.range(of: "QALocation.status(", range: rest) {
            let before = src[..<use.lowerBound]
            #expect(before.components(separatedBy: "#if DEBUG").count > before.components(separatedBy: "#endif").count,
                    "every use sits inside #if DEBUG")
            rest = use.upperBound..<src.endIndex
        }
    }

    /// Find's "Nearby" says "Location is off" when the permission is denied or restricted (it said nothing: the store was
    /// never told).
    @Test func findIsToldWhenLocationIsOff() throws {
        let src = try appSource("ContentView.swift")
        let make = try #require(src.components(separatedBy: "private func makeFindStore()").dropFirst().first)
        let body = make.components(separatedBy: "\n    }\n")[0]
        #expect(body.contains("store.updateLocation(.denied)"))
        #expect(body.contains(".denied, .restricted"))
    }
}
