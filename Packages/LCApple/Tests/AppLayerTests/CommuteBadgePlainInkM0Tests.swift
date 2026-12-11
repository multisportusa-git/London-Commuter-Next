@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TestSupport

// M0-P1-badge-1 (P1): the Commute screen's operator pill ("Southeastern") and bus badge ("380") drew black words on Wayfinder's
// near-black Night Plate. With no official colour the words are the theme's word role that reads better on the plate (4.5:1), in
// every theme x appearance. (Official-coloured badges are a white plate with black words: always readable.)

@Suite("M0-P1-badge-1: Commute badge words")
@MainActor
struct CommuteBadgePlainInkM0Tests {
    @Test("plain badge words read on the raised plate", arguments: ["wayfinder", "convoy", "grid", "wireframe"], [ColorScheme.light, .dark])
    func plainBadgeWordsRead(_ id: String, _ scheme: ColorScheme) {
        let c = TestThemes.theme(id).drawnTokens(scheme, solid: nil, reduceMotion: false).colors
        #expect(WCAGContrast.ratio(CommuteParts.plainBadgeInk(c), c.surfaceRaised) >= 4.5, "\(id) \(scheme)")
    }

    @Test("F3: black words on a white plate read at 4.5:1 or more")
    func framedBadgeReads() {
        #expect(WCAGContrast.ratio(.black, .white) >= 4.5)
    }
}
