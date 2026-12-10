@testable import TestSupport
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder

// K22 (JB's phone, 19 Oct 21:30): "Southeast-/ern" broke inside the word on the Charlton rail board at XXXL, in the operator
// line of a departure row. Change 261 (K10) fixed destinations; the operator (service) name is the same case: it is drawn
// whole, and a coaches note that does not fit beside it moves to the line below (without its separator) instead of squeezing
// the name. (A Mac render does not scale text with Dynamic Type; the shrink itself is Change 261's, tested there. This proves
// the arrangement: where the note goes, and that the name never takes a second line when its own word fits.)

@Suite("K22: operator names are never split inside a word")
@MainActor
struct OperatorNameWholeWordK22Tests {
    /// rk: one file found by name by the shared locator (TestSupport); fails when none or several match.
    private static func source(_ name: String) throws -> String { try SourceTree.read(name) }

    /// The operator of a board row is never a bare `Text` of the row's line (any local name), in Line's board or the Chassis
    /// accessible layout: it is a `WholeWordText` (directly, or through `LineOperatorLine`).
    @Test func theOperatorLineOfABoardRowIsNeverBareText() throws {
        let bare = try NSRegularExpression(pattern: #"(^|[^A-Za-z])Text\((r|row|\$0)\.line\.value\)"#)
        for file in ["LineBoardScreen.swift", "BoardChassisView.swift", "LinePlatformAndFind.swift"] {
            let text = try Self.source(file)
            let offenders = text.components(separatedBy: "\n").enumerated().filter { _, line in
                !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    && bare.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            }.map { "\(file):\($0.offset + 1)" }
            #expect(offenders.isEmpty, "bare operator text (it breaks inside a word): \(offenders)")
        }
        #expect(try Self.source("BoardChassisView.swift").contains("WholeWordText(r.line.value"))
        #expect(try Self.source("LineBoardScreen.swift").contains("WholeWordText(operatorName"))
    }

    /// The height of the operator line (hosted at `width`).
    private func height(_ operatorName: String, coaches: String?, width: CGFloat) -> CGFloat {
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let view = LineOperatorLine(operatorName: operatorName, coaches: coaches, ctx: ctx)
            .frame(width: width, alignment: .leading)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return host.fittingSize.height
    }

    @Test func theNoteSharesTheLineWhenBothFitAndGoesBelowWhenTheyDoNot() {
        let one = height("Southeastern", coaches: nil, width: 1000)
        #expect(one > 5, "laid out")
        // The width of the whole single line, measured, so no constant depends on the font of the Mac running this.
        let whole = width("Southeastern", coaches: "8 coaches")
        #expect(whole > 40, "measured")
        // Both fit: one line.
        #expect(abs(height("Southeastern", coaches: "8 coaches", width: whole + 4) - one) < 2)
        // Not both, but the name alone fits (it is far narrower than the whole): the note is on the second line, the name is
        // not squeezed onto two.
        let narrow = height("Southeastern", coaches: "8 coaches", width: whole - 20)
        #expect(narrow > one * 1.5 && narrow < one * 2.6, "name on one line, note under it: \(narrow) vs one line \(one)")
        // The name alone is never given a second line while it fits.
        #expect(abs(height("Southeastern", coaches: nil, width: whole - 20) - one) < 2)
    }

    /// The width of the operator line on one line (hosted wide, read from the view's own ideal size).
    private func width(_ operatorName: String, coaches: String?) -> CGFloat {
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let host = NSHostingView(rootView: LineOperatorLine(operatorName: operatorName, coaches: coaches, ctx: ctx))
        return host.fittingSize.width
    }
}
