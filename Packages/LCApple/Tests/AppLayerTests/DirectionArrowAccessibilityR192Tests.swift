import Foundation
import Testing
import TestSupport

// Change 192 (R192, standing rule: "the arrow is not read"). A WDA page source of JB's phone (16 Oct) listed the compass
// needle's built-in description ("Orient To Phone") among the trip header's elements, next to the header's other
// children ("Nadine Street", "486", "NWB") that VoiceOver never reaches: the page source lists non-accessible elements
// too. Every needle is `HeadingArrow` (hidden), drawn inside a view that is one element with one spoken label. These
// source guards keep it so. (A runtime check of the accessibility tree is not possible here: a SwiftUI view hosted on
// the Mac without an assistive client builds no tree, so the phone is where the tree itself is checked.)

/// Every Swift file of the packages and the app target layers (v4: the kit's Sources and the app target), with its text.
private func swiftFiles() throws -> [(url: URL, text: String)] {
    try SourceTree.swiftFiles().map { ($0, try String(contentsOf: $0, encoding: .utf8)) }
}

@Suite("R192: the direction label's arrow is not read")
struct DirectionArrowAccessibilityR192Tests {
    @Test func theSourcesAreFound() throws {
        // The guards below mean nothing if they read no files.
        let files = try swiftFiles()
        #expect(files.count > 100)
        #expect(files.contains { $0.url.lastPathComponent == "TripText.swift" })
        #expect(files.contains { $0.url.lastPathComponent == "TransitGlyph.swift" })
    }

    @Test func noNeedleImageIsDrawnOutsideHeadingArrow() throws {
        // The needle symbol is drawn by HeadingArrow (hidden) and pre-rendered by SentenceArrow (a decorative CGImage,
        // never labelled). A bare `Image(systemName:)` of it anywhere else would be read aloud as "Orient To Phone".
        var offenders: [String] = []
        for (url, text) in try swiftFiles() {
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let needle = line.contains("Image(systemName: HeadingArrow.symbolName)")
                    || line.contains("Image(systemName: SentenceArrow.symbolName)")
                    || (line.contains("Image(systemName:") && line.contains("location.north"))
                guard needle else { continue }
                if !(url.lastPathComponent == "TripText.swift" && line.contains("Self.symbolName")) {
                    offenders.append("\(url.lastPathComponent):\(n + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "needle images drawn outside HeadingArrow: \(offenders)")
    }

    @Test func headingArrowHidesItself() throws {
        let text = try SourceTree.read("TripText.swift")
        let start = try #require(text.range(of: "public struct HeadingArrow"))
        let body = String(text[start.lowerBound...].prefix(900))
        #expect(body.contains(".accessibilityHidden(true)"))
        // SentenceArrow's needle is a decorative image (no label for VoiceOver to read).
        let sentence = try SourceTree.read("SentenceArrow.swift")
        #expect(sentence.contains("Image(decorative:"))
    }

    @Test func everyViewThatDrawsTheNeedleIsOneElementWithItsOwnLabel() throws {
        // Each file that places `HeadingArrow(...)` makes the surrounding view one element (children ignored) with an
        // explicit label, so the italic abbreviation and the needle are never read on their own.
        var offenders: [String] = []
        var drawers = 0
        for (url, text) in try swiftFiles() where text.contains("HeadingArrow(") {
            drawers += 1
            if !(text.contains(".accessibilityElement(children: .ignore)") && text.contains(".accessibilityLabel(")) {
                offenders.append(url.lastPathComponent)
            }
        }
        #expect(drawers >= 4, "TripText, Wayfinder, Convoy, Wireframe draw it")
        #expect(offenders.isEmpty, "a needle is drawn in a view that isn't one labelled element: \(offenders)")
    }
}
