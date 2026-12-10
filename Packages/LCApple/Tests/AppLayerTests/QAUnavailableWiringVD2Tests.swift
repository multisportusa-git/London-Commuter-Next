@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// V-D2: `-qaUnavailable` reaches every screen that shows the notices: the app layer's provider (board, Near Me, Commute,
// trip) through its transport, and the legacy board through BrokerClient's header read (app target: a source check).

@Suite("V-D2: -qaUnavailable is wired where the notices are read")
@MainActor
struct QAUnavailableWiringVD2Tests {
    @Test func theProvidersTransportAddsTheNoticesOnlyWhenAsked() throws {
        let qa = try #require(AppServices.transport(DebugLaunch(arguments: ["app", "-qaUnavailable", "modes=dlr;at=HUBWEH"])) as? QAUnavailableTransport)
        #expect(qa.qa.modes == ["dlr"] && qa.qa.stations == ["HUBWEH"])
        #expect(AppServices.transport(DebugLaunch(arguments: ["app"])) is URLSession, "no argument: the plain session")
        #expect(AppServices.transport(DebugLaunch(arguments: ["app", "-qaUnavailable", "colour=red"])) is URLSession, "nothing usable: no fault")
    }

    /// The legacy board reads the three headers through the QA overlay under DEBUG (and only under DEBUG).
    @Test func theLegacyBoardReadsTheOverlay() throws {
        let code = try SourceTree.read("BrokerClient.swift")
        let overlay = try #require(code.range(of: "QAUnavailable(launch: .current)"), "BrokerClient never reads -qaUnavailable")
        // R-INT (10 Dec): v4 defaulted the transport in BrokerClient; LC Next takes it (no default) and the composition root
        // passes the same AppTransport (-replay / -qaOffline).
        #expect(code.contains("public init(session: any HTTPTransport)"), "the transport is handed in")
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("BrokerClient(session: AppTransport.shared)"), "KG: the legacy client goes through -replay / -qaOffline")
        let debug = try #require(code[..<overlay.lowerBound].range(of: "#if DEBUG", options: .backwards))
        #expect(!code[debug.upperBound..<overlay.lowerBound].contains("#endif"), "the overlay is inside #if DEBUG")
        for header in ["UnavailableModes.header", "BoardUnavailable.header"] {
            #expect(code.contains("arrivalsHeader(\(header)"), "\(header) is read through the overlay")
        }
    }
}
