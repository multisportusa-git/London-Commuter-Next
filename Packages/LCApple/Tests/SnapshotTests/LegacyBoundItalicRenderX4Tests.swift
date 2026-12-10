import AppKit
@testable import Domain
@testable import Presentation
@testable import Application
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
import ThemeConvoy

// X4: proof in pixels. Bars drawn through `boundItalic()` in a bundled custom face, with no theme in the environment (the legacy
// screens), lean right once the screen names the face; a signed descriptor (plain Text, no boundItalic) stays upright.

@Suite("X4: the legacy bound, drawn")
@MainActor
struct LegacyBoundItalicRenderX4Tests {
    @Test func theBoundOfALegacyScreenLeansRightAndTheSignedDescriptorStaysUpright() throws {
        let theme = ThemeConvoy.theme
        _ = FontRegistry.shared.register(theme.fonts)
        guard case let .custom(name, _) = theme.tokens.type.body.family else { Issue.record("Convoy body is custom"); return }
        let face = LegacyBoundFace(postScriptName: name, size: 15)
        let font = Font.custom(name, size: 15)
        let signed = try #require(BoundLean.of(Text("IIII").font(font)))
        let after = try #require(BoundLean.of(Text("IIII").boundItalic().font(font).environment(\.legacyBoundFace, face)))
        #expect(abs(signed) < 0.75, "a signed descriptor is regular: \(signed)")
        #expect(after - signed > 1.5, "X4-1: the card's bound leans \(after) vs upright \(signed)")
    }
}
