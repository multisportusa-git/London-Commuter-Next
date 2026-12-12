@testable import AppFeature
import Application
import Domain
import Foundation
import MapKit
import Presentation
import SwiftUI
import Testing
import UIKit

/// A screen in a window of its own: laid out, on screen, and drawn into a picture.
@MainActor
final class Stage {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    init(_ screen: Screen, _ rider: Rider) {
        let root = screen.view(rider)
            .environment(rider.settings).environment(rider.commute).environment(rider.location).environment(rider.landing).environment(rider.prefs)
            .tripRoot(rider.trip).environment(\.scenePhase, .active).environment(\.colorScheme, rider.scheme)
        window.overrideUserInterfaceStyle = rider.scheme == .dark ? .dark : .light
        window.backgroundColor = .magenta   // no screen's colour: what a screen leaves undrawn shows
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
    }
    func picture() -> Data {
        window.setNeedsLayout(); window.layoutIfNeeded()
        CATransaction.flush()
        let size = window.bounds.size, width = Int(size.width), height = Int(size.height)
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let c = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
            window.layer.render(in: c)
        }
        return pixels
    }
    /// Every view of one kind under the window.
    func all<V: UIView>(_ kind: V.Type) -> [V] {
        func under(_ v: UIView) -> [V] { (v as? V).map { [$0] } ?? v.subviews.flatMap(under) }
        return under(window)
    }
    /// The main run loop's next turn: what is due there (an answer taken by a store, SwiftUI's update) has run.
    private func turn() async { await withCheckedContinuation { go in RunLoop.main.perform { go.resume() } } }
    /// Returns once the picture is no longer `old`. No clock: each turn of the run loop is looked at; the suite's time limit fails it.
    func changed(from old: Data) async throws {
        while picture() == old { try Task.checkCancellation(); await turn() }
    }
    func close() { window.isHidden = true; window.rootViewController = nil }
}

struct Case: Sendable, CustomTestStringConvertible {
    let id: String, answers: World.Answers, dark: Bool
    var testDescription: String { "\(id), \(answers.rawValue), \(dark ? "dark" : "light")" }
    static let all = Screen.all.flatMap { s in World.Answers.allCases.flatMap { a in [false, true].map { Case(id: s.id, answers: a, dark: $0) } } }
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct ScreensDrawTests {
    /// Every screen, over the one fixture ambient, in light and dark, with data and with none: it is built and drawn, it asks
    /// the ports it must, and their answer reaches the picture.
    @Test(arguments: Case.all) func everyScreenDraws(_ c: Case) async throws {
        _ = FixtureAmbient.installed
        let screen = try #require(Screen.all.first { $0.id == c.id }), world = World.shared
        world.start(c.answers); defer { world.release() }
        let rider = Rider(c.answers, c.dark ? .dark : .light, tab: screen.tab)
        let stage = Stage(screen, rider); defer { stage.close() }
        let waiting = stage.picture()
        let drew = waiting.withUnsafeBytes { $0.bindMemory(to: UInt32.self).contains { $0 != 0xFFFF_00FF } }   // magenta, the bare window
        #expect(drew, "nothing was drawn")
        let asks = screen.asks(rider)
        for (n, ask) in asks.enumerated() {
            await world.asked(ask)
            #expect(world.asked.contains { $0.hasPrefix(ask) }, "asked only \(world.asked)")
            if n == 0 { world.release() }   // the next questions may come from this one's answer
        }
        if !asks.isEmpty { try await stage.changed(from: waiting) }
    }

    /// The maps draw through MapKit, not into the picture: what they were given is on the map.
    @Test(arguments: World.Answers.allCases) func theMapsHoldWhatTheyAreGiven(_ answers: World.Answers) throws {
        _ = FixtureAmbient.installed
        for (id, count) in [("StationMapView", World.recorded("stations-nearby", as: [Station].self).count), ("JourneyTrackerMap", 1)] {
            let stage = Stage(try #require(Screen.all.first { $0.id == id }), Rider(answers, .light)); defer { stage.close() }
            _ = stage.picture()
            let map = try #require(stage.all(MKMapView.self).first, "\(id) made no map")
            #expect(map.annotations.filter { !($0 is MKUserLocation) }.count >= (answers == .data ? count : 0), "\(id)")
            if answers == .empty { #expect(map.annotations.filter { !($0 is MKUserLocation) }.isEmpty, "\(id)") }
        }
    }
}

/// A view of AppFeature that no case draws fails here: the fixture list follows the source.
@Suite struct ScreenCoverageTests {
    static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/AppFeature").standardizedFileURL
    /// The types declared as something drawn: SwiftUI views and shapes, and UIKit views. A modifier or a style is drawn with them.
    static func drawn(in source: String) -> [String] {
        let code = source.replacing(#/\/\*[\s\S]*?\*\//#, with: "").replacing(#/\/\/[^\n]*/#, with: "")
        return code.matches(of: #/\b(?:struct|class|enum|extension)\s+(\w+)(?:<[^{]*?>)?\s*:\s*([^{]+)\{/#).filter { m in
            m.2.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).contains {
                $0 == "View" || $0 == "Shape" || $0 == "InsettableShape" || $0.hasSuffix("Representable") || ($0.hasPrefix("UI") || $0.hasPrefix("MK")) && ($0.hasSuffix("View") || $0.hasSuffix("ViewController"))
            }
        }.map { String($0.1) }
    }

    @Test func everyViewOfAppFeatureHasACase() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".swift") }
        let views = try files.flatMap { Self.drawn(in: try String(contentsOf: Self.sources.appendingPathComponent($0), encoding: .utf8)) }
        #expect(views.count > 60, "the scan read too little: \(views.count)")
        #expect(Set(views).subtracting(Screen.all.map(\.type)).sorted() == [], "a view with no case in Screens.swift")
        #expect(Set(Screen.all.map(\.type)).subtracting(views).sorted() == [], "a case for a view that is gone")
        #expect(Set(Screen.all.map(\.id)).count == Screen.all.count, "two cases share a name")
    }

    @Test func aPlantedViewIsSeen() {
        #expect(Self.drawn(in: "private struct A: View {}\nstruct B<T: P>: Equatable, SwiftUI.View {\n}\nfinal class C: MKAnnotationView {}\nextension D: View {}\nstruct E: Shape {}\nstruct F: UIViewControllerRepresentable {}")
                == ["A", "B", "C", "D", "E", "F"])
        #expect(Self.drawn(in: "// struct A: View {}\nstruct ViewState: Equatable {}\nextension View { }\nfunc f<V: View>(_ v: V) {}") == [])
    }
}
