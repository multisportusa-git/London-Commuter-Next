import AppKit
@testable import Presentation
@testable import LookFeature
@testable import TestSupport
import CommuterThemes
import SwiftUI
import Testing

// The walk, 11 Dec: on Settings › Look the locked rows' "Tap to buy" read 1.88:1 (Day) and 2.25:1 (Night), the lock 1.88:1. Cause: a
// row is a Button's label, where the hierarchical `.secondary` is the button's TINT at half strength (the system blue on white), not
// the system's grey. Drawn as the phone draws it: a borderless button in the system's tint, on a Form row's ground.
@Suite("Look: every word and mark of an option row reads")
@MainActor
struct LookOptionRowContrastTests {
    @Test("words 4.5:1, the lock 3:1, Day and Night", arguments: [false, true])
    func lockedRowReads(_ dark: Bool) throws {
        let ground = dark ? Color(hex: "#1C1C1E") : .white, blue = dark ? Color(hex: "#0091FF") : Color(hex: "#0088FF")
        let row = Button {} label: {
            LookOptionRow(name: Text("Wayfinder"), detail: "Light and dark", isSelected: false, swatch: nil, isLocked: true)
        }
        .buttonStyle(.borderless).tint(blue).padding(24).frame(maxHeight: .infinity, alignment: .top).background(ground)
        let img = try C149.hosted(row, appearance: dark ? .darkAqua : .aqua, name: "look-option-\(dark ? "night" : "day")")
        let pieces = R94.leaves(img).filter { min($0.w, $0.h) >= 5 }
        let words = pieces.filter { $0.x1 < img.w / 2 }, lock = pieces.filter { $0.x0 > img.w * 3 / 4 }
        #expect(words.count >= 3 && !lock.isEmpty, "the name, the detail, Tap to buy and the lock: \(pieces)")
        #expect(words.allSatisfy { $0.contrast >= 4.5 }, "\(words)")
        #expect(lock.allSatisfy { $0.contrast >= 3 }, "\(lock)")
    }
}
