import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// KW (L1 click-through). The Watch simulator takes no touch, so lower controls were unreachable. DEBUG-only launch args
// `-qaWatchScroll end|<row id>` and `-qaWatchTap <control id>` reach them; this is the parsing and the id vocabulary.

@Suite("Watch QA launch args (KW)")
struct WatchQALaunchArgsKWTests {
    @Test func parsesScrollAndTap() {
        let qa = WatchQA(arguments: ["app", "-qaWatchScroll", "end", "-qaWatchTap", "refresh"])
        #expect(qa.scrollTarget == WatchQA.endID)
        #expect(qa.tapControl == .refresh)
    }

    @Test func noArgsIsNothing() {
        let qa = WatchQA(arguments: ["app"])
        #expect(qa.scrollTarget == nil)
        #expect(qa.tapControl == nil)
    }

    @Test func rowIDScrollsToThatRow() {
        #expect(WatchQA(arguments: ["-qaWatchScroll", "board-2"]).scrollTarget == "board-2")
    }

    @Test func unknownTapAndMissingValueAreIgnored() {
        #expect(WatchQA(arguments: ["-qaWatchTap", "nope"]).tapControl == nil)
        #expect(WatchQA(arguments: ["-qaWatchScroll"]).scrollTarget == nil)
        #expect(WatchQA(arguments: ["-qaWatchScroll", "-qaWatchTap", "refresh"]).scrollTarget == nil)
    }

    @Test func idsAreStable() {
        #expect(WatchQA.journeyID(0) == "journey-0")
        #expect(WatchQA.boardID(3) == "board-3")
        #expect(WatchQA.endID == "footer")
    }

    /// The Watch target is not compiled by `swift test`: the wiring is checked in the source.
    @Test func theWatchViewIsWiredAndDebugOnly() throws {
        let watch = try SourceTree.url("WatchHomeView.swift")
        let source = try String(contentsOf: watch, encoding: .utf8)
        // R-INT (10 Dec): the Watch shell hands the parsed launch arguments to the view (WatchPresentation reads no process
        // state). 11 Dec: WatchDevice reads the process's arguments (`WatchQA.process()`); the DEBUG guard is checked there.
        let wiring = try SourceTree.read("LondonCommuterWatchApp.swift")
        #expect(wiring.contains("qa = WatchQA.process()") && wiring.contains("WatchHomeView(model: model, qa: qa)"))
        #expect(!wiring.contains("ProcessInfo"), "the shell reads no process state")
        let shell = try SourceTree.read("AppGroupStore.swift")
        #expect(shell.contains("WatchQA(arguments: ProcessInfo.processInfo.arguments)"))
        #expect(source.contains("ScrollViewReader"))
        #expect(source.contains("WatchQA.boardID("))
        #expect(source.contains("WatchQA.journeyID("))
        #expect(source.contains(".id(WatchQA.endID)"))
        #expect(source.contains("Button(action: refreshTapped)"))
        // every use of the parsed args sits inside #if DEBUG
        let uses = shell.components(separatedBy: "WatchQA(arguments:").count - 1
        let guarded = shell.components(separatedBy: "#if DEBUG").count - 1
        #expect(uses >= 1 && guarded >= uses)
    }
}
