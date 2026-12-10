@testable import Presentation
@testable import Application
import CoreText
import Foundation
import SwiftUI
import Testing
import TestSupport

// Change 261 (K10; JB 19 Oct 14:3x chose option a): a destination shrinks as a whole, just enough that its longest word fits
// one line; never a break inside a word, never a hyphen. Phone 953e9068 drew "Cockfos-/ters", "Waltham-/stow Central",
// "Pic-/cadilly" at XXXL. The Mac renderer does not scale text with Dynamic Type (presentation-render-pitfalls), so fit is
// measured with CoreText at the iOS point size of each text size, and the screens are checked at source.

@Suite("Change 261 (K10): destinations shrink to fit their longest word")
struct WholeWordFitChange261Tests {
    static let names = ["Walthamstow Central", "Cockfosters", "Rickmansworth", "Heathrow Terminals 2 & 3", "Piccadilly"]

    /// iOS body point sizes by text size (Apple's table); the destinations are bold headline-or-larger, so this is the
    /// ratio between sizes that matters, and `scale` brings the base to the role's size.
    static let body: [DynamicTypeSize: CGFloat] = [
        .xSmall: 14, .small: 15, .medium: 16, .large: 17, .xLarge: 19, .xxLarge: 21, .xxxLarge: 23,
        .accessibility1: 28, .accessibility2: 33, .accessibility3: 40, .accessibility4: 47, .accessibility5: 53,
    ]

    /// The width of the widest word of `text`, bold, at `size` (a title-ish role: 1.1 x body).
    static func widest(_ text: String, at size: DynamicTypeSize) -> CGFloat {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, (body[size] ?? 17) * 1.1, nil)!
        return WholeWordFit.words(in: text).map { word in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: font]))
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }.max() ?? 0
    }

    @Test func wordsAreWhatALineCanBreakBetween() {
        #expect(WholeWordFit.words(in: "Walthamstow Central") == ["Walthamstow", "Central"])
        #expect(WholeWordFit.words(in: "Heathrow Terminals 2 & 3") == ["Heathrow", "Terminals", "2", "&", "3"])
        #expect(WholeWordFit.words(in: "Cockfosters") == ["Cockfosters"])
        #expect(WholeWordFit.words(in: "Stratford (Dist/Hammersmith) - City") == ["Stratford", "(Dist", "Hammersmith)", "City"])
        #expect(WholeWordFit.words(in: "  ").isEmpty)
        #expect(WholeWordFit.words(in: "").isEmpty)
    }

    @Test func candidatesStepDownFromTheRidersSizeToLarge() {
        #expect(WholeWordFit.candidates(from: .xxxLarge) == [.xxxLarge, .xxLarge, .xLarge, .large])
        #expect(WholeWordFit.candidates(from: .accessibility3)
                == [.accessibility3, .accessibility2, .accessibility1, .xxxLarge, .xxLarge, .xLarge, .large])
        #expect(WholeWordFit.candidates(from: .large) == [.large])
        #expect(WholeWordFit.candidates(from: .small) == [.small], "a rider's smaller size is never made larger")
    }

    @Test func theRidersSizeStaysWhenItsWordsFit() {
        for size in [DynamicTypeSize.xxxLarge, .accessibility3] {
            let chosen = WholeWordFit.chosen(from: size, available: 10_000) { Self.widest("Walthamstow Central", at: $0) }
            #expect(chosen == size)
        }
    }

    /// The core rule, at JB's size and AX3, for the four names of the brief and a range of line widths: the size drawn is
    /// the largest whose widest word fits; when none fits, the smallest candidate (the last resort).
    @Test func theLargestSizeWhoseLongestWordFitsIsChosen() {
        var shrunk = 0
        for size in [DynamicTypeSize.xxxLarge, .accessibility3] {
            for name in Self.names {
                for available in stride(from: CGFloat(90), through: 340, by: 10) {
                    let chosen = WholeWordFit.chosen(from: size, available: available) { Self.widest(name, at: $0) }
                    let fits = Self.widest(name, at: chosen) <= available
                    let smaller = WholeWordFit.candidates(from: size).filter { $0 > chosen }
                    if fits {
                        #expect(smaller.allSatisfy { Self.widest(name, at: $0) > available }, "\(name) \(size) \(available): not the largest that fits")
                    } else {
                        #expect(chosen == WholeWordFit.candidates(from: size).last, "\(name) \(size) \(available): nothing fits, so the smallest")
                    }
                    if chosen != size { shrunk += 1 }
                }
            }
        }
        #expect(shrunk > 20, "the cases really do shrink")
    }

    /// The phone case: a wrapped destination on a 390 pt screen has roughly 300 pt (beside the rail's time column ~190 pt).
    @Test func theBriefsNamesNeverBreakAtARealLineWidth() {
        for (size, available) in [(DynamicTypeSize.xxxLarge, CGFloat(190)), (.accessibility3, 300)] {
            for name in Self.names {
                let chosen = WholeWordFit.chosen(from: size, available: available) { Self.widest(name, at: $0) }
                #expect(Self.widest(name, at: chosen) <= available, "\(name) at \(size) in \(available) pt is still wider than the line (\(chosen))")
            }
        }
    }

    @Test func aWidthThatIsNothingToFitLeavesTheRidersSize() {
        for bad in [CGFloat.nan, .infinity, 0, -5] {
            #expect(WholeWordFit.chosen(from: .accessibility3, available: bad) { _ in 500 } == .accessibility3)
        }
        #expect(WholeWordFit.chosen(from: .xxxLarge, available: 100) { _ in CGFloat.nan } == .xxxLarge, "an unmeasurable word is not shrunk for")
    }

    // MARK: every template draws destinations through it

    /// v4: every file of the kit's Sources. LC Next: every package layer (`SourceTree.kitSwiftFiles`).
    private static func swiftFiles() -> [URL] {
        (try? SourceTree.kitSwiftFiles()) ?? []
    }

    /// A destination, a trip's `to`/`towards` or a vehicle's front display is never drawn as a bare `Text` in a board row, a
    /// platform row or a trip header (the lines that wrap): it goes through `WholeWordText`. Single-line column cells
    /// (`.lineLimit(1)`: the time/destination/platform columns) are the one allowed exception.
    @Test func noBoardOrTripScreenDrawsADestinationAsBareText() throws {
        let bare = try NSRegularExpression(pattern: #"(^|[^A-Za-z])Text\((r|row)\.destination(\.value)?\)(?!\.lineLimit\(1\))"#)
        let bareTrip = try NSRegularExpression(pattern: #"(^|[^A-Za-z])Text\((dest|front|f|l)\)\.(role|lineDisplay|font)"#)
        var offenders: [String] = []
        for file in Self.swiftFiles() where !file.path.contains("ThemeWireframe") {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            for (i, line) in text.components(separatedBy: "\n").enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let range = NSRange(line.startIndex..., in: line)
                if bare.firstMatch(in: line, range: range) != nil || bareTrip.firstMatch(in: line, range: range) != nil {
                    offenders.append("\(file.lastPathComponent):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(offenders.isEmpty, "bare destination text (it breaks inside a word): \(offenders)")
    }

    @Test func theScreensThatNameADestinationUseWholeWordText() throws {
        let expected: [(file: String, count: Int)] = [
            ("LineBoardScreen.swift", 1), ("LinePlatformAndFind.swift", 1), ("LineTripScreen.swift", 4),
            ("CommuterBoardSkins.swift", 1), ("CommuterTripSkins.swift", 3), ("BoardChassisView.swift", 1), ("ScreenHosts.swift", 1),
            ("TripChassisView.swift", 1), ("CommuteScreenView.swift", 1), ("NearMeCardView.swift", 1),
        ]
        let files = Self.swiftFiles()
        for (name, count) in expected {
            let url = try #require(files.first { $0.lastPathComponent == name }, "\(name) exists")
            let text = try String(contentsOf: url, encoding: .utf8)
            let uses = text.components(separatedBy: "WholeWordText(").count - 1 + text.components(separatedBy: "wrapName(").count - 1
            #expect(uses >= count, "\(name) draws its destinations through WholeWordText (\(uses) of \(count))")
        }
    }

    @Test func tripHeaderOnLineTextHasLineLimitGuard() throws {
        let url = try #require(Self.swiftFiles().first { $0.lastPathComponent == "CommuterTripSkins.swift" })
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("else { Text(from) }"),
                "CommuterTripSkins: one-line from must use Text(from).lineLimit(1) not bare Text(from) (D3)")
        #expect(!text.contains("else { Text(to) }"),
                "CommuterTripSkins: one-line to must use Text(to).lineLimit(1) not bare Text(to) (D3)")
    }
}
