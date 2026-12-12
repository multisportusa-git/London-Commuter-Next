@testable import Application
@testable import Domain
@testable import WatchPresentation
import Foundation
import SwiftUI
import TestSupport
import Testing

// Review m7: the complication's views, drawn on macOS. macOS has no accessory widget families, so each is drawn by name; the
// corner (a watchOS-only label) is not drawn here. This shows that what each draws follows its entry, not how a watch face
// looks: no golden picture is kept.

@MainActor
@Suite("Complication views: each family follows its entry")
struct ComplicationViewTests {
    private let t0 = Date(timeIntervalSince1970: 1_791_788_400)  // 2026-10-12T07:00:00Z

    private func entry(_ destination: String, minutesLater: Double = 0) -> ComplicationEntry {
        let item = ComplicationSnapshot.Item(line: "Southeastern", destination: destination, platform: "1",
                                             expectedAt: Clock.iso8601().string(from: t0.addingTimeInterval(40 * 60)))
        return ComplicationEntry(date: t0.addingTimeInterval(minutesLater * 60),
                                 snapshot: ComplicationSnapshot(stationName: "Charlton", upcoming: [item], dataAsOf: t0, savedAt: t0))
    }

    enum Family: String, CaseIterable { case circular, rectangular, inline }

    @ViewBuilder private func drawn(_ entry: ComplicationEntry, _ family: Family) -> some View {
        let view = NextDepartureEntryView(entry: entry)
        switch family {
        case .circular: view.circular
        case .rectangular: view.rectangular
        case .inline: view.inline
        }
    }

    private func pixels(_ entry: ComplicationEntry, _ family: Family) throws -> [UInt8] {
        let view = drawn(entry, family)
            .environment(\.colorScheme, .dark).frame(width: 180, height: 76).background(.black)
        let image = try #require(ImageRenderer(content: view).cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    @Test(arguments: Family.allCases)
    func theFamilyDrawsATrainItsAgeAndTheUnopenedState(_ family: Family) throws {
        let fresh = try pixels(entry("Luton"), family)
        #expect(Set(fresh).count > 8, "something is drawn")
        #expect(try pixels(entry("Luton"), family) == fresh, "the same entry draws the same")
        #expect(try pixels(entry("Luton", minutesLater: 30), family) != fresh, "stale data looks stale")
        #expect(try pixels(entry("Luton", minutesLater: 50), family) != fresh, "a train that left is not shown")
        #expect(try pixels(ComplicationEntry(date: t0, snapshot: nil), family) != fresh, "never opened")
        // The round one has room for the time only.
        #expect((try pixels(entry("Stanmore"), family) == fresh) == (family == .circular))
    }
}
