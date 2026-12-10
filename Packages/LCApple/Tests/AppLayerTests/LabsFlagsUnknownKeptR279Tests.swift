@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// R279 (L0 phase 3, lane D). `LabsFlags.set` rebuilt both stored lists from the flags this build knows, so a flag a newer
// build saved (or one this build no longer has) was dropped by any toggle. Only the toggled flag's entry changes now.

@MainActor
@Suite("A Labs toggle keeps the flags this build does not know (R279)")
struct LabsFlagsUnknownKeptR279Tests {
    private func fresh() -> UserDefaults {
        let name = "LabsFlagsR279.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func flags(_ d: UserDefaults) -> LabsFlags { LabsFlags(defaults: d, launch: DebugLaunch(arguments: [])) }

    @Test func aToggleKeepsUnknownStoredFlagsInBothLists() {
        let d = fresh()
        d.set(["newBoard", "futureFlag"], forKey: LabsFlags.key)
        d.set(["newTrip", "otherFutureFlag"], forKey: LabsFlags.offKey)
        flags(d).set(.newNearMe, on: true)
        let on = d.stringArray(forKey: LabsFlags.key) ?? []
        let off = d.stringArray(forKey: LabsFlags.offKey) ?? []
        #expect(on.contains("futureFlag"), "on list: \(on)")
        #expect(off.contains("otherFutureFlag"), "off list: \(off)")
        #expect(on.contains("newBoard") && on.contains("newNearMe"))
        #expect(off.contains("newTrip"))
    }

    @Test func turningAFlagOffMovesOnlyThatFlag() {
        let d = fresh()
        d.set(["newBoard", "futureFlag"], forKey: LabsFlags.key)
        flags(d).set(.newBoard, on: false)
        #expect(Set(d.stringArray(forKey: LabsFlags.key) ?? []) == ["futureFlag"])
        #expect(Set(d.stringArray(forKey: LabsFlags.offKey) ?? []) == ["newBoard"])
    }

    @Test func aFlagIsNeverListedTwice() {
        let d = fresh()
        d.set(["newBoard", "newBoard"], forKey: LabsFlags.key)
        flags(d).set(.newBoard, on: true)
        #expect(d.stringArray(forKey: LabsFlags.key) == ["newBoard"])
    }

    @Test func aCorruptListIsReplacedAsBefore() {
        let d = fresh()
        d.set("not an array", forKey: LabsFlags.key)
        flags(d).set(.newTrip, on: true)
        #expect(d.stringArray(forKey: LabsFlags.key) == ["newTrip"])
    }
}
