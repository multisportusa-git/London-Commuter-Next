import Foundation
import Testing
import TestSupport
@testable import Domain
@testable import Application
@testable import Device

/// Change 228 (JB 17 Oct ~11:4x): "THE FARE DISPLAY WILL HAVE A SETTING TO TOGGLE ON OR OFF; IT WILL BE SET BY DEFAULT TO
/// OFF." One per-device setting, Settings › "Show fares", stored through CommuterData (`display.showFares.v1`).
/// R376 off by default; R377 a stored value that isn't a Bool (corrupt, or a later build's) reads as off and is left
/// where it is; R378 on shows the fare, off hides it (nil, so no text and no gap).
@Suite("Show fares setting (Change 228, R376-R378)")
struct FareDisplayChange228Tests {
    private func fresh() -> UserDefaults {
        let name = "FareDisplayChange228Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private let fare = JourneyFare(totalPence: 460, display: "£4.60", chargeLevel: "Peak", zones: "1-3")

    @Test func theKeyIsNewAndVersioned() {
        #expect(FareDisplay.key == "display.showFares.v1")
    }

    @Test func faresAreOffWhenNothingIsStored() {
        #expect(FareDisplay.read(fresh()) == false)
    }

    @Test func aSavedOnAndOffReadBack() {
        let d = fresh()
        FareDisplay.write(true, to: d)
        #expect(FareDisplay.read(d) == true)
        FareDisplay.write(false, to: d)
        #expect(FareDisplay.read(d) == false)
    }

    /// `UserDefaults.bool(forKey:)` would read the string "YES" or the number 1 as on; only a stored Bool counts.
    @Test(arguments: [0, 1, 2, 3, 4, 5])
    func aCorruptValueReadsAsOffAndIsLeftAlone(_ which: Int) {
        let d = fresh()
        let values: [Any] = ["true", "YES", 1, 2.5, Data([1]), ["on": true]]
        d.set(values[which], forKey: FareDisplay.key)
        #expect(FareDisplay.read(d) == false, "corrupt value \(which) must read as off")
        #expect(d.object(forKey: FareDisplay.key) != nil, "reading never removes or rewrites what is stored")
    }

    @Test func offHidesTheFareAndOnShowsIt() {
        #expect(FareDisplay.shown(fare, showFares: false) == nil)
        #expect(FareDisplay.shown(fare, showFares: true) == fare)
        #expect(FareDisplay.shown(nil, showFares: true) == nil, "no fare from the broker stays no fare")
    }
}

/// The legacy screens live in the app target, which `swift test` does not compile: these read the sources (#filePath)
/// so that every place a fare is drawn goes through `FareDisplay.shown`, the hub has the one row, and AppSettings keeps
/// the value through CommuterData (R379).
@Suite("Every fare display honours Show fares (Change 228, R379)")
struct FareDisplayAppSourceChange228Tests {
    /// Every Swift file of v4's target `folder`, as (file name, source). LC Next: v4's app target (`LondonCommuter`) is the
    /// app-target layers (`SourceTree.appTargetLayers`); the Watch and complication targets were not carried (no files).
    private static func swiftFiles(_ folder: String) throws -> [(String, String)] {
        guard folder == "LondonCommuter" else { return [] }
        return try SourceTree.appTargetSwiftFiles().sorted { $0.path < $1.path }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// The code on each line, without a `//` comment (a comment never satisfies or trips a check), numbered from 1.
    static func codeLines(_ source: String) -> [(Int, Substring)] {
        source.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { n, line in
            (n + 1, line.range(of: "//").map { line[..<$0.lowerBound] } ?? line)
        }
    }

    /// Every line of the app, Watch and complication targets that reads a route's fare reads it through the rule.
    @Test(arguments: ["LondonCommuter", "LondonCommuterWatch", "LondonCommuterComplications"])
    func everyFareReadGoesThroughTheSetting(_ folder: String) throws {
        let files = try Self.swiftFiles(folder)
        #expect(!files.isEmpty || folder != "LondonCommuter", "the app sources must be found")
        for (name, source) in files {
            for (n, code) in Self.codeLines(source) where code.range(of: #"\.fare\b"#, options: .regularExpression) != nil {
                #expect(code.contains("FareDisplay.shown("), "\(folder)/\(name):\(n) reads a fare without Show fares")
            }
        }
    }

    /// A fare reached some other way (a `/v1/fare` result handed straight to a view) would slip past `.fare`: the price
    /// text is drawn only in FareLine and the route setup card, and FareLine is built only from a shown fare.
    @Test func thePriceIsDrawnOnlyWhereTheSettingIsAsked() throws {
        var priceLines: [String: Int] = [:]
        var fareLines: [String] = []
        for folder in ["LondonCommuter", "LondonCommuterWatch", "LondonCommuterComplications"] {
            for (name, source) in try Self.swiftFiles(folder) {
                for (n, code) in Self.codeLines(source) {
                    if code.range(of: #"\.(shortText|detailText)\b"#, options: .regularExpression) != nil {
                        priceLines["\(folder)/\(name)", default: 0] += 1
                    }
                    if code.contains("FareLine(") { fareLines.append("\(folder)/\(name):\(n) \(code)") }
                }
            }
        }
        #expect(priceLines == ["LondonCommuter/CommuteRoutes.swift": 4, "LondonCommuter/RouteSetupView.swift": 3],
                "a new place draws a fare's price: gate it with FareDisplay.shown and update this list")
        #expect(fareLines.count == 2, "FareLine is built in the two route cards only")
        for line in fareLines { #expect(line.contains("FareDisplay.shown("), "\(line)") }
    }

    @Test func theRouteCardsDrawOnlyAShownFare() throws {
        let files = Dictionary(uniqueKeysWithValues: try Self.swiftFiles("LondonCommuter"))
        let routes = try #require(files["CommuteRoutes.swift"])
        let commute = try #require(files["CommuteView.swift"])
        let setup = try #require(files["RouteSetupView.swift"])
        #expect(routes.contains("if let fare = FareDisplay.shown(route.fare, showFares: showFares) { FareLine("))
        #expect(routes.contains("JourneyOptionCard(route: route, style: style, showFares: settings.showFares)"))
        #expect(commute.contains("if let fare = FareDisplay.shown(route.fare, showFares: settings.showFares) { FareLine("))
        #expect(setup.contains("if let fare = FareDisplay.shown(route.fare, showFares: settings.showFares) {"))
    }

    @Test func appSettingsKeepsShowFaresThroughCommuterData() throws {
        let files = Dictionary(uniqueKeysWithValues: try Self.swiftFiles("LondonCommuter"))
        let settings = try #require(files["AppSettings.swift"])
        #expect(settings.contains("@Published var showFares: Bool"))
        #expect(settings.contains("didSet { FareDisplay.write(showFares, to: defaults) }"))
        #expect(settings.contains("showFares = FareDisplay.read(defaults)"))
        #expect(!settings.contains("\"display.showFares"), "the key is CommuterData's alone")
    }

    @Test func theHubHasOneShowFaresRow() throws {
        let files = Dictionary(uniqueKeysWithValues: try Self.swiftFiles("LondonCommuter"))
        let hub = try #require(files["SettingsHubView.swift"])
        #expect(hub.components(separatedBy: "Toggle(isOn: $settings.showFares)").count == 2, "exactly one row")
        #expect(hub.contains("title: \"Show fares\""))
    }
}
