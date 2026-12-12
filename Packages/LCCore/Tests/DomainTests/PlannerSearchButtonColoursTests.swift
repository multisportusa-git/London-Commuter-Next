import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

/// M0-P2-planner-1 (a disabled Search button's label was invisible) and M0-P1-planner-3 (the FROM label wrapped at XL).
struct PlannerSearchButtonColoursTests {
    private let grounds = ["#FFFFFF", "#F4F1EA", "#0B1220", "#000000"]
    private let accents = ["#E8E8E8", "#FFD84D", "#C8102E", "#0B3D91", "#767676", "#FFFFFF", "#000000"]

    @Test func labelReadsOnThePlateEnabledOrNot() {
        for ground in grounds {
            for accent in accents {
                for enabled in [true, false] {
                    let c = PlannerSearchButtonColours.resolve(accentHex: accent, groundHex: ground, enabled: enabled)
                    #expect(ColorContrast.ratio(c.labelHex, c.plateHex) >= 4.5, "accent \(accent) ground \(ground) enabled \(enabled)")
                }
            }
        }
    }

    @Test func disabledPlateIsDimmerThanEnabledButStillOffTheGround() {
        for ground in grounds {
            let on = PlannerSearchButtonColours.resolve(accentHex: "#C8102E", groundHex: ground, enabled: true)
            let off = PlannerSearchButtonColours.resolve(accentHex: "#C8102E", groundHex: ground, enabled: false)
            #expect(on.plateHex == "#C8102E")
            #expect(off.plateHex != on.plateHex)
            // Closer to the ground than the enabled plate is.
            #expect(ColorContrast.ratio(off.plateHex, ground) <= ColorContrast.ratio(on.plateHex, ground) + 0.0001)
        }
    }

    @Test func unreadableColoursStillGiveAReadableButton() {
        let c = PlannerSearchButtonColours.resolve(accentHex: "nonsense", groundHex: "", enabled: false)
        #expect(ColorContrast.ratio(c.labelHex, c.plateHex) >= 4.5)
    }

    /// The FROM/TO label sits in a fixed 48 pt column in the legacy Planner, which wraps "FRO/M" at XL text.
    @Test func plannerFieldLabelIsNotAFixedWidthColumn() throws {
        let file = try SourceTree.url("CommuteRoutes.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let row = try #require(source.range(of: "private func fieldRow"))
        let body = String(source[row.lowerBound...].prefix(900))
        #expect(!body.contains("frame(width: 48"))
        #expect(body.contains("fixedSize(horizontal: true"))
        #expect(body.contains("lineLimit(1)"))
    }
}
