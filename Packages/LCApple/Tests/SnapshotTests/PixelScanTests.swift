import Foundation
import SwiftUI
import Testing
@testable import Domain
@testable import TestSupport

// Change 235 (B3): the one-pass pixel scans give exactly the answers the old per-pixel-array forms gave, and the image-level
// probes built on them still say "blank" for a blank render and "not blank" for one with a mark.

/// The forms the tests used before Change 235, kept here as the reference.
private enum Old {
    static func differingFromFirst(_ rgba: [UInt8]) -> Int {
        let first = Array(rgba[0..<4])
        return stride(from: 0, to: rgba.count, by: 4).filter { Array(rgba[$0..<$0 + 4]) != first }.count
    }
    static func differingRGB(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: min(a.count, b.count), by: 4).filter { a[$0..<$0 + 3] != b[$0..<$0 + 3] }.count
    }
    static func red(_ p: [UInt8]) -> Int {
        stride(from: 0, to: p.count, by: 4).filter { p[$0] > 240 && p[$0 + 1] < 15 && p[$0 + 2] < 15 }.count
    }
}

private struct Lcg {                      // a fixed pseudo-random sequence: the test is the same on every run
    var s: UInt64 = 0x9E3779B97F4A7C15
    mutating func next() -> UInt8 { s = s &* 6364136223846793005 &+ 1442695040888963407; return UInt8(truncatingIfNeeded: s >> 33) }
}

@Suite("Change 235: the one-pass pixel scans")
@MainActor
struct PixelScanTests {
    static func buffer(pixels: Int, few: Bool, seed: UInt64) -> [UInt8] {
        var g = Lcg(s: seed)
        var out = [UInt8](repeating: 0, count: pixels * 4)
        let base: [UInt8] = [g.next(), g.next(), g.next(), 255]
        for p in 0..<pixels {
            // `few`: mostly the ground colour with an occasional different pixel; otherwise noise
            let change = few ? (g.next() < 9) : true
            for c in 0..<4 { out[p * 4 + c] = change ? g.next() : base[c] }
        }
        return out
    }

    @Test(arguments: [1, 2, 7, 1000, 25_000])
    func differingFromFirstMatchesTheOldForm(_ pixels: Int) {
        for few in [true, false] {
            let b = Self.buffer(pixels: pixels, few: few, seed: UInt64(pixels) &* 31 &+ (few ? 1 : 2))
            #expect(PixelScan.differingFromFirst(b) == Old.differingFromFirst(b), "\(pixels) pixels, few: \(few)")
        }
    }

    @Test(arguments: [1, 5, 1000, 25_000])
    func differingRGBIgnoresAlphaAndMatchesTheOldForm(_ pixels: Int) {
        let a = Self.buffer(pixels: pixels, few: false, seed: 11)
        var b = a
        for p in stride(from: 0, to: b.count, by: 8) { b[p + 1] &+= 1 }          // every other pixel differs in green
        for p in stride(from: 11, to: b.count, by: 16) { b[p] = 7 }              // alpha of an ODD pixel (its RGB equal): must not count
        #expect(PixelScan.differingRGB(a, b) == Old.differingRGB(a, b))
        #expect(PixelScan.differingRGB(a, a) == 0)
        #expect(PixelScan.differingRGB(a, Array(b.prefix(8))) == Old.differingRGB(a, Array(b.prefix(8))), "the shorter buffer decides")
    }

    @Test func differingFromFirstSeesASingleChannelOrAlphaDifference() {
        // pixel 0 is the reference; pixels 1-4 differ from it in exactly one channel each, pixel 5 not at all
        let px: [UInt8] = [10, 20, 30, 255,  11, 20, 30, 255,  10, 21, 30, 255,  10, 20, 31, 255,  10, 20, 30, 0,  10, 20, 30, 255]
        #expect(PixelScan.differingFromFirst(px) == 4)
        #expect(Old.differingFromFirst(px) == 4)
        // second buffer: red differs at pixel 1, blue at pixel 3; every alpha differs (pixels 0, 2, 4, 5 differ in alpha ONLY)
        let q: [UInt8] = [10, 20, 30, 0,  12, 20, 30, 0,  10, 21, 30, 1,  10, 20, 32, 2,  10, 20, 30, 3,  10, 20, 30, 4]
        #expect(PixelScan.differingRGB(px, q) == 2 && Old.differingRGB(px, q) == 2, "colour counts; alpha alone does not")
    }

    @Test func countMatchesTheOldRedForm() {
        let b = Self.buffer(pixels: 25_000, few: false, seed: 5)
        #expect(PixelScan.count(b) { r, g, bl, _ in r > 240 && g < 15 && bl < 15 } == Old.red(b))
    }

    @Test func emptyAndShortBuffersAreSafe() {
        #expect(PixelScan.differingFromFirst([]) == 0 && PixelScan.differingFromFirst([1, 2, 3]) == 0)
        #expect(PixelScan.count([]) { _, _, _, _ in true } == 0 && PixelScan.count([1, 2, 3]) { _, _, _, _ in true } == 0)
        #expect(PixelScan.differingRGB([], [1, 2, 3, 4]) == 0)
    }

    // MARK: the image-level probes

    private func png(markPoints: CGFloat) -> Data? {
        GoldenRender.png(ZStack {                                   // centred: the first pixel (the reference) stays white
            Color.white
            Rectangle().fill(Color.black).frame(width: markPoints, height: markPoints)
        }.frame(width: 390, height: 100))      // GoldenRender draws 390 pt wide: 780 x 200 px
    }

    @Test func isBlankSaysBlankForABlankRenderAndNotBlankForOneWithAMark() {
        // 780 x 200 px = 156 000 pixels; blank means fewer than 1/200 of them (780) differ from the first pixel.
        #expect(LineProbe.isBlank(png(markPoints: 0)), "a plain white render is blank")
        #expect(!LineProbe.isBlank(png(markPoints: 30)), "a 30 pt mark is 3 600 px (2.3%): not blank")
        #expect(LineProbe.isBlank(png(markPoints: 13)), "a 13 pt mark is 676 px: under the threshold, still blank")
        #expect(!LineProbe.isBlank(png(markPoints: 14)), "a 14 pt mark is 784 px: over the threshold")
        #expect(LineProbe.isBlank(nil), "no image is blank")
    }

    @Test func colouredPixelsCountsOnlyNonGreyPixels() throws {
        let grey = try #require(GoldenRender.png(Color(white: 0.5).frame(width: 40, height: 40)))
        let red = try #require(GoldenRender.png(Color.red.frame(width: 40, height: 40)))
        #expect(LineProbe.colouredPixels(grey) == 0)
        #expect(LineProbe.colouredPixels(red) > 0)
    }
}
