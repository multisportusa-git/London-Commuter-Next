@testable import TestSupport
@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import TemplateLine
@testable import TemplateTraveler

// Change 235 (B3): four Line suites each ran the same full Theme Lab export (every theme, skins-only + Line, at GoldenRender's
// fixed clock) into their own temporary folder, then only READ the reports and PNG names from it. That export is ~200 s in a
// debug build, on the main actor, so the four cost ~800 s of every snapshot run. They now share one export per process.
// Lane G (C8): the skins-only board + trip matrix was still rendered again for Theme Lab (ThemeLabTests, ThemeLabTripTests),
// for Traveler and for Convoy (themes: [convoy]) and twice by ThemeLabTemplateTests. The one shared export now also holds
// Traveler, and those suites read it (same clock: GoldenRender.now == TripFixtures.referenceNow == ConvoyProbe.now).
// Every assertion is kept. Where a test used to run its own export, it reads the same values from this one; ConvoyThemeLabTests
// reads Convoy's slice (SharedThemeLabExport.totals: drawn == required, the report's own definition of complete) and
// ThemeLabTemplateTests compares this export's skins-only report with a live skins-only + probe run. The folder is read-only for
// the tests, and removed when the test process exits.

@MainActor
enum SharedThemeLabExport {
    struct Export {
        let dir: URL
        let root: ThemeLabExport.Report
    }

    /// The first result, success or failure: a failed export fails every reader at once instead of being re-run (~200 s) by each.
    private static var cached: Result<Export, Error>?

    /// `ThemeLabExport.run(into:templates: [.skinsOnly, TemplateLine.template, TemplateTraveler.template], now: GoldenRender.now)`,
    /// run once. `root` is skins-only's report; `template-line/` and `template-traveler/` hold the other two.
    static func skinsLineAndTraveler() throws -> Export {
        if let c = cached { return try c.get() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeLabShared-\(UUID())")
        SharedFolder.set(dir.path)
        let result: Result<Export, Error>
        do {
            let root = try ThemeLabExport.run(into: dir, templates: [.skinsOnly, TemplateLine.template, TemplateTraveler.template],
                                              now: GoldenRender.now)
            result = .success(Export(dir: dir, root: root))
        } catch {
            result = .failure(error)
        }
        cached = result
        return try result.get()
    }

    /// A theme's own totals in a report, counted the way `ThemeLabExport` counts them: a slot or screen is required when
    /// it drew (`drawn…`) or failed (`missing`, `missing slot: …`); every other status ("not shown in this state",
    /// "omitted …", the theme-skin label) is neither. For a one-theme run `required`/`drawn` are the report's own totals.
    static func totals(_ rows: [String: [String: String]]?) -> (required: Int, drawn: Int) {
        let statuses = (rows ?? [:]).values.flatMap(\.values)
        let drawn = statuses.filter { $0.hasPrefix("drawn") }.count
        return (drawn + statuses.filter { $0.hasPrefix("missing") }.count, drawn)
    }
}

/// The paths to remove at exit (atexit takes a plain C function, so they live in a lock-guarded global). Every attempt's
/// folder is listed, so one left half-written by a failed first run is removed too.
private enum SharedFolder {
    nonisolated(unsafe) static var paths: [String] = []
    static let lock = NSLock()
    static func set(_ p: String) {
        lock.lock(); defer { lock.unlock() }
        if paths.isEmpty {
            atexit {
                SharedFolder.lock.lock()
                for p in SharedFolder.paths { try? FileManager.default.removeItem(atPath: p) }
                SharedFolder.lock.unlock()
            }
        }
        paths.append(p)
    }
}
