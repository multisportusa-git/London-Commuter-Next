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
import UniformTypeIdentifiers

// Pictures for JB to look at before anything is installed (14 Oct, the board's stop words and direction label). Off
// by default: it runs only when `BOARD_RENDERS_DIR` names a folder, or a `board-renders` folder exists in the
// package's `.build`; create one, run `swift test`, look at the PNGs. Each board
// and trip screen in Wayfinder (JB's daily theme) and Wireframe, light and dark, 390 pt wide at @3x, plus an
// accessibility text size. Nothing here is asserted beyond "a picture was written".

/// Where the renders go, or nil (the suite is skipped).
private let renderFolder: URL? = {
    if let dir = ProcessInfo.processInfo.environment["BOARD_RENDERS_DIR"], !dir.isEmpty { return URL(fileURLWithPath: dir) }
    // The package's .build (ignored by version control), from the shared locator (rk).
    let build = SourceTree.package("LCApple").appendingPathComponent(".build/board-renders")
    // Not the shared temporary directory: every sandboxed session shares it, so a leftover folder there would run this
    // suite (and write PNGs) in every test run (review, Change 124).
    return FileManager.default.fileExists(atPath: build.path) ? build : nil
}()

@Suite("Board renders for review (off unless asked for)",
       .enabled(if: renderFolder != nil, "set BOARD_RENDERS_DIR, or create board-renders in the package's .build"))
@MainActor
struct BoardRenderTests {
    /// Nadine Street stop M: the 486 to North Greenwich and the 380 to Lewisham, as the broker serves them.
    static let busStop = [
        nadine486,
        #"""
        {"line":"380","mode":"bus","platform":"M","destination":"Lewisham","expectedAt":"2026-10-12T07:06:00Z",
         "scheduledAt":"2026-10-12T07:06:00Z","secondsToArrive":360,"vehicleId":"LX11AAA","stopLetter":"M","towards":"Charlton",
         "directionLabel":{"sign":null,"heading":"SW","headingBasis":"destination","bearingDeg":237}}
        """#,
        nadine486.replacingOccurrences(of: "07:03:00Z", with: "07:14:00Z").replacingOccurrences(of: "YX61DPF", with: "YX61DPG"),
    ].joined(separator: ",")

    /// North Greenwich, Jubilee: platform sign words, with and without a worked-out heading that differs.
    static let tube = #"""
    {"line":"Jubilee","mode":"tube","platform":"2","direction":"Eastbound","destination":"Stratford Underground Station",
     "expectedAt":"2026-10-12T07:02:00Z","scheduledAt":"2026-10-12T07:02:00Z","secondsToArrive":120,"vehicleId":"361",
     "directionLabel":{"sign":"Eastbound","heading":"N","headingBasis":"destination","bearingDeg":353}},
    {"line":"Jubilee","mode":"tube","platform":"1","direction":"Westbound","destination":"Stanmore Underground Station",
     "expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"362",
     "directionLabel":{"sign":"Westbound","heading":"NW","headingBasis":"destination","bearingDeg":301}},
    {"line":"Jubilee","mode":"tube","platform":"3","destination":"Stratford Underground Station",
     "expectedAt":"2026-10-12T07:05:00Z","scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300,"vehicleId":"363",
     "directionLabel":{"sign":null,"heading":"N","headingBasis":"destination","bearingDeg":353}}
    """#

    /// A hub (West Ham): District, DLR, c2c and a bus stop.
    static let hub = #"""
    {"line":"District","mode":"tube","platform":"2","direction":"Eastbound","destination":"Upminster Underground Station",
     "expectedAt":"2026-10-12T07:02:00Z","scheduledAt":"2026-10-12T07:02:00Z","secondsToArrive":120,"vehicleId":"041",
     "directionLabel":{"sign":"Eastbound","heading":"E","headingBasis":"destination","bearingDeg":76}},
    {"line":"DLR","mode":"dlr","platform":"3","destination":"Woolwich Arsenal DLR Station","expectedAt":"2026-10-12T07:03:00Z",
     "scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,
     "directionLabel":{"sign":null,"heading":"SE","headingBasis":"destination","bearingDeg":133}},
    {"line":"c2c","mode":"national-rail","operator":"c2c","platform":"1","destination":"Shoeburyness","expectedAt":"2026-10-12T07:04:00Z",
     "scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"status":"On time","serviceId":"C2C1",
     "directionLabel":{"sign":null,"heading":"E","headingBasis":"destination","bearingDeg":89}},
    {"line":"276","mode":"bus","platform":"K","destination":"Stoke Newington","expectedAt":"2026-10-12T07:05:00Z",
     "scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300,"vehicleId":"LJ15AAA","stopLetter":"K","towards":"Stratford",
     "directionLabel":{"sign":null,"heading":"NW","headingBasis":"destination","bearingDeg":318}}
    """#

    /// The fixture's 07:MM times moved to MM minutes from now, so countdowns read as on a live board.
    static let now = Date()
    static func live(_ rows: String) -> String {
        let iso = ISO8601DateFormatter()
        var out = rows
        for mm in 0..<60 {
            let stamp = String(format: "2026-10-12T07:%02d:00Z", mm)
            out = out.replacingOccurrences(of: stamp, with: iso.string(from: now.addingTimeInterval(Double(mm) * 60 + 20)))
        }
        return out
    }

    static func board(_ rows: String, name: String, tab: BoardTab = .departures) throws -> BoardModel {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[\#(live(rows))]}"#
        let wire = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let d = BoardData(board: wire, source: .liveTfL, fetchedAt: now.addingTimeInterval(-10), platformChanges: [:])
        return BoardModel.make(stationName: name, isNationalRail: false, state: .loaded(d),
                               capabilities: .baseline, tab: tab, filter: .all, expandedRowID: nil)
    }

    @Test func render() throws {
        let fm = FileManager.default
        let folder = try #require(renderFolder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let boards: [(String, String, String)] = [
            ("1-busstop-nadine-street-M", Self.busStop, "Nadine Street"),
            ("2-tube-north-greenwich-jubilee", Self.tube, "North Greenwich"),
            ("3-hub-west-ham", Self.hub, "West Ham"),
        ]
        var written = 0
        for theme in ThemeRegistry.all {
            for scheme in [ColorScheme.light, .dark] {
                let suffix = "\(theme.id.rawValue)-\(scheme == .light ? "light" : "dark")"
                for (file, rows, station) in boards {
                    for tab in [BoardTab.departures, .platforms] {
                        let m = try Self.board(rows, name: station, tab: tab)
                        let name = "after-\(file)-\(tab == .departures ? "departures" : "platforms-tab")-\(suffix).png"
                        if try write(AnyView(BoardScreen(model: m, send: { _ in }, refresh: {})), theme: theme, scheme: scheme,
                                     size: .large, to: folder.appendingPathComponent(name)) { written += 1 }
                    }
                    let platforms = try Self.board(rows, name: station, tab: .platforms)
                    if let first = platforms.platformGroups.first, let p = platforms.platformView(first.platform.value) {
                        let name = "after-\(file)-platform-view-\(suffix).png"
                        if try write(AnyView(PlatformScreen(model: p, board: platforms, send: { _ in }, refresh: {})), theme: theme,
                                     scheme: scheme, size: .large, to: folder.appendingPathComponent(name)) { written += 1 }
                    }
                }
                for fixture in [TripFixture.atStop, .interchange] {
                    let model = TripScreenModel.make(TripFixtures.make(fixture, now: Self.now))
                    let name = "after-4-trip-\(fixture.rawValue)-\(suffix).png"
                    if try write(AnyView(TripScreen(model: model, send: { _ in })), theme: theme, scheme: scheme, size: .large,
                                 to: folder.appendingPathComponent(name)) { written += 1 }
                }
                // An accessibility text size: above every theme's limit, so the Chassis accessible layout draws it.
                let m = try Self.board(Self.busStop, name: "Nadine Street")
                if try write(AnyView(BoardScreen(model: m, send: { _ in }, refresh: {})), theme: theme, scheme: scheme,
                             size: .accessibility3, to: folder.appendingPathComponent("after-5-busstop-accessibility3-\(suffix).png")) {
                    written += 1
                }
                let theirMax = theme.maxDynamicType
                if try write(AnyView(BoardScreen(model: m, send: { _ in }, refresh: {})), theme: theme, scheme: scheme,
                             size: theirMax, to: folder.appendingPathComponent("after-5-busstop-themeMaxText-\(suffix).png")) {
                    written += 1
                }
            }
        }
        #expect(written > 0)
    }

    /// One PNG at 390 pt, @3x (@1x when the picture would pass the renderer's 10,000 px cap).
    func write(_ view: AnyView, theme: Theme, scheme: ColorScheme, size: DynamicTypeSize, to url: URL) throws -> Bool {
        let content = view
            .frame(width: 390)
            .background(scheme == .dark ? Color.black : Color.white)
            .environment(\.theme, theme)
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme)
            .environment(\.chassisStaticLayout, true)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 390, height: nil)
        renderer.scale = 3
        var image = renderer.cgImage
        if image == nil { renderer.scale = 1; image = renderer.cgImage }
        guard let image, let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
