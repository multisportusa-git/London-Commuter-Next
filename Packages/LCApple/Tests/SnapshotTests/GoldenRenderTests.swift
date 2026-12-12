@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import ImageIO
import SwiftUI
import Testing
import ThemeWireframe
import UniformTypeIdentifiers

// P0 golden renders (presentation brief section 3 item 7, ADR-032). The board, platform, find and trip screens in
// Wayfinder and Wireframe, drawn with a fixed Chassis clock at a fixed size (390 pt wide, @2x, light, `.large` text,
// Theme Lab's static layout), compared BYTE FOR BYTE with the PNGs in `Goldens/`. They were generated before any
// template code existed, so a template change that moves a single pixel of the skins-only screens fails here.
// One allowance, for another Mac model or macOS update: GitHub's runner (macOS 27.0.1) draws the edge of an SF Symbol star 1 or 2
// levels of 255 apart from this Mac (27.2.1), in 136 of 613,080 pixels (12 Dec 2026). `sameDrawing` passes that and nothing a
// change of code makes: one level on any token's colour, or one moved pixel of ink, fails (planted below).
// They are drawn through Core Graphics (`ImageRenderer.render` into a bitmap of our own): `ImageRenderer.cgImage` left
// ±1 differences on Wayfinder's rounded corners from one run to the next (8 to 741 pixels), so byte-exact comparison
// flaked; through Core Graphics the bytes are identical run after run (checked 2026-10-14, P0).
//
// THE GOLDENS ARE TIED TO THE MAC'S macOS AND XCODE VERSION (font rasterising and SwiftUI layout change between
// releases). After an Xcode or macOS update they may all fail at once with no code change: regenerate them, with
// review, by deleting `Tests/SkinsOnlySnapshotTests/Goldens/*.png`, running `swift test` twice (the first run records
// and fails, the second passes), looking at every new PNG, and committing them in their own commit that says which
// Xcode/macOS they came from. Never regenerate them to make a code change pass.

/// How a golden is drawn: as is, High Contrast (F16: the solid pair, any ground dropped), or at the largest
/// accessibility text size (F17: above every theme's limit, so the Chassis accessible layout).
enum GoldenVariant: String, CaseIterable, Sendable {
    case normal = ""
    case highContrast = "F16"
    case largestText = "F17"
}

/// One golden: a screen in a theme, in a variant.
struct Golden: CustomTestStringConvertible, Sendable {
    let theme: String
    let screen: String
    var variant: GoldenVariant = .normal
    var name: String { variant == .normal ? "\(theme)-\(screen)" : "\(theme)-\(screen)-\(variant.rawValue)" }
    var testDescription: String { name }

    /// The four screens in Wayfinder and Wireframe, as drawn normally; Convoy's joined with Change 219 (P5, recorded
    /// after review of its renders, not before the template work: the P0 four stay the pre-template record).
    static let all: [Golden] = ["wayfinder", "wireframe", "convoy", "grid"].flatMap { t in
        ["board", "platform", "find", "trip"].map { Golden(theme: t, screen: $0) }
    }

    /// The same, High Contrast and at the largest text size (added after review; generated from the pre-template
    /// code at the "goldens" commit (the one before the template work), like the normal ones).
    static let variants: [Golden] = all.flatMap { g in
        [GoldenVariant.highContrast, .largestText].map { Golden(theme: g.theme, screen: g.screen, variant: $0) }
    }
}

@MainActor
enum GoldenRender {
    /// The fixed instant every golden is drawn at (the trip fixtures' reference clock).
    static let now = TripFixtures.referenceNow
    static let width: CGFloat = 390

    /// The source folder (recording writes here) and the copy SwiftPM bundles (reading comes from here).
    static let sourceFolder = SourceTree.package("LCApple").appendingPathComponent("Tests/SnapshotTests/Goldens")   // rk: shared locator
    static var bundledFolder: URL? { Bundle.module.url(forResource: "Goldens", withExtension: nil) }

    static func theme(_ id: String) -> Theme { TestThemes.theme(id) }

    /// The screen a golden draws, from the Theme Lab fixtures at the fixed instant.
    static func screen(_ g: Golden) -> AnyView {
        switch g.screen {
        case "board":
            return AnyView(BoardScreen(model: LabData.model(.f05, now: now), send: { _ in }, refresh: {}))
        case "platform":
            let board = LabData.model(.f05, now: now, tab: .platforms)
            guard let p = board.platformGroups.first.flatMap({ board.platformView($0.platform.value) }) else { return AnyView(EmptyView()) }
            return AnyView(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}))
        case "find":
            return AnyView(FindBoardScreen(model: LabData.find(now: now), send: { _ in }))
        default:
            return AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: now)), send: { _ in }))
        }
    }

    /// The fixed environment every golden is drawn in, around `view` (which already carries its theme).
    static func png(_ view: some View, variant: GoldenVariant = .normal, scheme: ColorScheme = .light) -> Data? {
        let content = view
            .environment(\.forcedSolidContrast, variant == .highContrast ? ThemeLabExport.solid : nil)
            .environment(\.dynamicTypeSize, variant == .largestText ? .accessibility5 : .large)
            .frame(width: width)
            .environment(\.chassisClock, .fixed(now))
            .environment(\.chassisStaticLayout, true)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.timeZone, Clock.london)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        // Drawn through Core Graphics into our own bitmap (not `cgImage`, whose rasteriser left ±1 differences on
        // rounded corners from one run to the next).
        var image: CGImage?
        renderer.render { size, draw in
            let w = Int((size.width * 2).rounded(.up)), h = Int((size.height * 2).rounded(.up))
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            ctx.scaleBy(x: 2, y: 2)
            draw(ctx)
            image = ctx.makeImage()
        }
        guard let image else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// The golden's screen in its theme, set the way the app set it before templates, in the theme's primary form (KD: a
    /// night-first theme with a Day form, like Grid, keeps its night goldens).
    static func render(_ g: Golden) -> Data? {
        // A one-form theme keeps the light scheme its goldens were recorded in (its tokens are the same in both).
        let t = theme(g.theme)
        return png(screen(g).environment(\.theme, t), variant: g.variant, scheme: scheme(for: t))
    }

    /// The scheme a theme's goldens are drawn in: its primary form when it has two (night-first Grid), else light.
    static func scheme(for t: Theme) -> ColorScheme { t.supports == .both ? t.primaryScheme : .light }

    /// RGBA pixels of a PNG (to say how far apart two renders are when the bytes differ).
    static func pixels(_ png: Data) -> (w: Int, h: Int, rgba: [UInt8])? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drew: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drew ? (w, h, px) : nil
    }

    /// Two pictures of the same drawing: the same size, and only edge rounding between them (at most 2 of 255 in a channel, in at most
    /// 5 pixels of 10,000).
    static func sameDrawing(_ a: (w: Int, h: Int, rgba: [UInt8]), _ b: (w: Int, h: Int, rgba: [UInt8])) -> Bool {
        guard a.w == b.w, a.h == b.h else { return false }
        var apart = 0
        for i in stride(from: 0, to: a.rgba.count, by: 4) where a.rgba[i..<i + 4] != b.rgba[i..<i + 4] {
            for c in i..<i + 4 where abs(Int(a.rgba[c]) - Int(b.rgba[c])) > 2 { return false }
            apart += 1
        }
        return apart * 10_000 <= a.w * a.h * 5
    }

    /// A copy of a freshly recorded file in the package's `.build/golden-failures` (git-ignored): the shared runner runs `git clean`
    /// before every job, so a manifest recorded into the source folder is gone by the next job; this copy stays for the lane to collect.
    static func keepRecorded(_ data: Data, as file: String) {
        let dir = sourceFolder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/golden-failures")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent(file))
    }

    /// Checks `data` against the stored golden; records it (and fails) when there is none yet.
    static func expectMatches(_ data: Data?, golden g: Golden, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let data else { Issue.record("\(g.name) \(what): nothing rendered", sourceLocation: sourceLocation); return }
        let file = "\(g.name).png"
        guard let stored = bundledFolder.flatMap({ try? Data(contentsOf: $0.appendingPathComponent(file)) }) else {
            let target = sourceFolder.appendingPathComponent(file)
            do {
                try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
                try data.write(to: target)
                keepRecorded(data, as: file)
                Issue.record("\(g.name): no golden yet; recorded \(target.path). Review it, then run swift test again.", sourceLocation: sourceLocation)
            } catch {
                Issue.record("\(g.name): no golden and recording failed: \(error)", sourceLocation: sourceLocation)
            }
            return
        }
        guard data != stored else { return }
        if let a = pixels(data), let b = pixels(stored), sameDrawing(a, b) { return }
        // The render that failed, to compare by eye (the package's .build, ignored by git).
        let failures = sourceFolder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/golden-failures")
        try? FileManager.default.createDirectory(at: failures, withIntermediateDirectories: true)
        try? data.write(to: failures.appendingPathComponent(file))
        var detail = "bytes differ"
        if let a = pixels(data), let b = pixels(stored) {
            if a.w != b.w || a.h != b.h {
                detail = "size \(a.w)x\(a.h), golden \(b.w)x\(b.h)"
            } else {
                let differing = stride(from: 0, to: a.rgba.count, by: 4).filter { a.rgba[$0..<$0 + 4] != b.rgba[$0..<$0 + 4] }.count
                detail = "\(differing) of \(a.w * a.h) pixels differ"
            }
        }
        Issue.record("\(g.name) \(what) no longer matches its golden: \(detail)", sourceLocation: sourceLocation)
    }
}

@Suite("Golden renders (P0: skins-only screens, fixed clock)")
@MainActor
struct GoldenRenderTests {
    @Test(arguments: Golden.all + Golden.variants)
    func screenMatchesItsGolden(_ g: Golden) {
        GoldenRender.expectMatches(GoldenRender.render(g), golden: g, "as the app draws it")
    }

    /// What the allowance for another Mac lets through, and what it does not.
    @Test func onlyEdgeRoundingIsTheSameDrawing() throws {
        let p = try #require(GoldenRender.render(Golden(theme: "wayfinder", screen: "find")).flatMap(GoldenRender.pixels))
        func changed(_ change: (inout [UInt8]) -> Void) -> Bool { var q = p; change(&q.rgba); return GoldenRender.sameDrawing(p, q) }
        func nudge(_ v: inout UInt8, _ by: UInt8) { v = v > 127 ? v - by : v + by }
        #expect(changed { for k in 0..<136 { nudge(&$0[k * 400], 2) } }, "rounding on 136 pixels")
        #expect(!changed { nudge(&$0[4000], 3) }, "one pixel 3 levels apart")
        let ground = Array(p.rgba[0..<4])
        #expect(!changed { for i in stride(from: 0, to: $0.count, by: 4) where Array($0[i..<i + 4]) == ground { nudge(&$0[i], 1) } }, "one level on the ground colour")
        #expect(!GoldenRender.sameDrawing(p, (p.w, p.h - 1, p.rgba)), "another size")
    }

    /// The fixed clock is what makes the goldens stable: two renders of a ticking screen are identical with it.
    @Test func aFixedClockMakesRendersRepeatable() throws {
        let g = Golden(theme: "wireframe", screen: "trip")
        let first = try #require(GoldenRender.render(g))
        let second = try #require(GoldenRender.render(g))
        #expect(first == second)
    }
}
