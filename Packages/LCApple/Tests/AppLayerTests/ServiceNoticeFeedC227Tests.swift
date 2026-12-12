@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
@testable import ThemeWayfinder
import Testing

// Change 227: the screens' service notices: the feed behind them, the Board store and trip screen wiring, and the
// words each notice row says and reads.

/// A provider whose line status the tests script; boards from `boards`.
private actor NoticeProvider: TransitProvider {
    var answer: LineStatusAnswer
    var boards: [BoardKind: BoardWire] = [:]
    /// Every ask, in order; a test can wait on it.
    nonisolated let asks = Watched<[[String]]>([])
    var asked: [[String]] { asks.value }
    init(_ answer: LineStatusAnswer, boards: [BoardKind: BoardWire] = [:]) {
        self.answer = answer
        self.boards = boards
    }
    func set(_ a: LineStatusAnswer) { answer = a }
    func capabilities() async -> BrokerStatus { BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.board, .lineStatus]) }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> {
        guard let b = boards[request.kind] else { throw .notFound }
        return Sourced(b, source: .liveTfL, asOf: Date())
    }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func lineStatus(_ lineIDs: [String]) async -> LineStatusAnswer {
        asks.update { $0.append(lineIDs) }
        await letTheQuestionBeSeen()
        return answer
    }
}

private final class Clock: @unchecked Sendable {
    var t = Date(timeIntervalSince1970: 1_791_000_000)
}

private let diversion = "WOODLAND TERRACE, SE7: Route 380 is on diversion in both directions. Buses miss Charlton Lane."
private let diverted = LineStatusAnswer.statuses([LineStatusWire(
    lineId: "380", lineName: "380", severity: 0, severityDescription: "Special Service", reason: diversion, isGoodService: false,
    notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: diversion, wholeRoute: true)])])

@Suite("C227: notices on the new screens", .endsAHang)
@MainActor
struct ServiceNoticeFeedC227Tests {
    // MARK: Feed

    @Test func nothingIsClaimedUntilAnAnswerArrives() async {
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, now: { Date() })
        let rides = [ServiceNotices.Ride(lineID: "380", ride: nil)]
        #expect(feed.notices(rides).isEmpty)
        #expect(await feed.load(["380"]))
        #expect(feed.notices(rides).map(\.display) == [.expanded])
    }

    @Test func anAnswerIsKeptTwoMinutesAndAFailureThirtySeconds() async {
        let clock = Clock()
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, now: { clock.t })
        #expect(await feed.load(["380", "486"]))
        #expect(await !feed.load(["486", "380", "380"]))   // the same lines, any order: kept
        #expect(await !feed.load(["486"]))                 // fewer lines: kept too (review 1 F3)
        clock.t += 119
        #expect(await !feed.load(["380", "486"]))
        clock.t += 2
        #expect(await feed.load(["380", "486"]))
        #expect(await p.asked.count == 2)

        await p.set(.couldNotCheck)
        #expect(await feed.load(["jubilee"]))
        clock.t += 31
        await p.set(diverted)
        #expect(await feed.load(["jubilee"]))
        // A clock set back is stale, not fresh for ever.
        clock.t -= 3600
        #expect(await feed.load(["jubilee"]))
        #expect(await !feed.load(["", "a/b"]))
    }

    @Test func aBoardWhoseLinesChangeKeepsItsNotices() async {
        // Review 1 F3: a busy stop's rows add and drop routes; a notice must not blink off while a new set is asked.
        let clock = Clock()
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, now: { clock.t })
        await feed.load(["380", "486"])
        let rides: [ServiceNotices.Ride] = [.init(lineID: "380", ride: nil)]
        #expect(feed.notices(rides).count == 1)
        #expect(feed.notices(rides + [.init(lineID: "53", ride: nil)]).count == 1) // 53 not asked yet: nothing claimed for it
        // Only the line not held is asked for.
        #expect(await feed.load(["380", "486", "53"]))
        #expect(await p.asked.last == ["53"])
    }

    @Test func anOldAnswerSaysItCouldNotBeChecked() async {
        // Review 1 F7: past ten minutes without a new answer the last one stays, with "couldn't check" beside it.
        let clock = Clock()
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, now: { clock.t })
        await feed.load(["380"])
        await p.set(.couldNotCheck)
        clock.t += 300
        await feed.load(["380"])
        let rides: [ServiceNotices.Ride] = [.init(lineID: "380", ride: nil)]
        #expect(feed.notices(rides).map(\.kind) == [.line])
        clock.t += 301
        await feed.load(["380"])
        #expect(feed.notices(rides).map(\.kind) == [.line, .unchecked])
        // A new answer clears it.
        await p.set(diverted)
        clock.t += 31
        await feed.load(["380"])
        #expect(feed.notices(rides).map(\.kind) == [.line])
    }

    @Test func anOlderBrokerClaimsNothing() async {
        let feed = ServiceNoticeFeed(provider: NoticeProvider(.notAvailable), now: { Date() })
        await feed.load(["380"])
        #expect(feed.notices([.init(lineID: "380", ride: nil)]).isEmpty)
    }

    @Test func aFailureIsSaidOnce() async {
        let feed = ServiceNoticeFeed(provider: NoticeProvider(.couldNotCheck), now: { Date() })
        await feed.load(["380"])
        let shown = feed.notices([.init(lineID: "380", ride: nil)])
        #expect(shown.map(\.kind) == [.unchecked])
    }

    // MARK: Board store

    @Test func theBoardShowsTheNoticeForItsLines() async throws {
        let json = """
        {"board":"departures","generatedAt":"2026-10-17T08:00:00Z","messages":[],"rows":[
          {"line":"380","mode":"bus","platform":"","destination":"Belmarsh","expectedAt":"2026-10-17T08:05:00Z",
           "scheduledAt":"2026-10-17T08:05:00Z","secondsToArrive":300}]}
        """
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let p = NoticeProvider(diverted, boards: [.departures: board])
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "490001345A", stationName: "Woolwich Dockyard", modes: nil, gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() })
        store.start()
        await waitUntil { !store.model.notices.isEmpty }
        #expect(store.model.notices.first?.lineID == "380")
        #expect(store.model.notices.first?.display == .expanded)
        #expect(await p.asked.first == ["380"])
        store.stop()
    }

    @Test func aBoardWithNoLinesAsksNothing() async throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-17T08:00:00Z","messages":[],"rows":[]}"#
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let p = NoticeProvider(diverted, boards: [.departures: board])
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "X", stationName: "X", modes: nil, gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() })
        store.start()
        await waitUntil { store.model.freshness != .none }
        await store.noticesLoad?.value   // none, or one this board (wrongly) began
        #expect(store.model.notices.isEmpty)
        #expect(await p.asked.isEmpty)
        store.stop()
    }

    // MARK: Trip screen

    /// 11 Dec 2026: the trip screen's minute cadence is the feed's (it was a loop in the view), on the app's deadline port
    /// (an Application store does not sleep): asked at once, then each minute while the screen follows; unfollow stops it.
    @Test func theFeedAsksAgainEveryMinuteWhileTheScreenFollows() async {
        let clock = Clock(), deadlines = HeldDeadlines()
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, deadlines: deadlines, now: { clock.t })
        feed.follow(["380"])
        await waitUntil { p.asks.value.count == 1 && deadlines.pending.count == 1 }
        #expect(deadlines.pending == [.seconds(60)], "the next ask a minute on")
        _ = await feed.asking?.value   // the answer is in: a line still being asked for is not asked again
        clock.t += 121; deadlines.fireNext()
        await waitUntil { p.asks.value.count == 2 && deadlines.pending.count == 1 }
        #expect(deadlines.pending == [.seconds(60)])
        feed.unfollow()
        #expect(deadlines.pending.isEmpty, "the screen went away: nothing more is asked")
        clock.t += 121; deadlines.fireNext()
        #expect(await p.asked.count == 2)
        #expect(ServiceNoticeFeed.askEvery == .seconds(60))
    }

    /// The board's own feed has no deadline port: following asks once and arms nothing.
    @Test func aFeedWithoutDeadlinesAsksOnce() async {
        let p = NoticeProvider(diverted)
        let feed = ServiceNoticeFeed(provider: p, now: { Date() })
        feed.follow(["380"])
        await waitUntil { p.asks.value.count == 1 }
        #expect(await p.asked.count == 1)
    }

    @Test func theTripScreenCarriesTheNoticesForItsRides() async {
        let feed = ServiceNoticeFeed(provider: NoticeProvider(diverted), now: { Date() })
        await feed.load(["380"])
        let screen = WiredTripScreen(model: TripScreenModel.make(nil), look: Look(theme: ThemeWayfinder.theme), send: { _ in }, close: {},
                                     rides: [.init(lineID: "380", ride: NoticeRide(boarding: "490001345A"))], notices: feed)
        #expect(screen.shown.notices.count == 1)
        // No feed: no notices, the model as it was.
        let bare = WiredTripScreen(model: TripScreenModel.make(nil), look: Look(theme: ThemeWayfinder.theme), send: { _ in }, close: {})
        #expect(bare.shown == TripScreenModel.make(nil))
    }

    // MARK: Row words

    private let notice = ShownNotice(id: "380:x", lineID: "380", lineName: "380", status: "Special Service",
                                     headline: "Route 380 is on diversion.", detail: "Route 380 is on diversion. Buses miss Charlton Lane.",
                                     display: .expanded)

    @Test func aRowReadsServiceNoticeAndItsFirstLine() {
        let open = ServiceNoticeRowText(notice, expanded: true)
        // D-8: VoiceOver reads the full text; the label carries headline + rest-of-message.
        #expect(open.label == "Service notice, Route 380 is on diversion. Buses miss Charlton Lane.")
        // The rest of the message under the headline, not the headline again (review 1 N2).
        #expect(open.detail == "Buses miss Charlton Lane.")
        #expect(open.value == "Expanded")
        #expect(open.hint != nil)
        let shut = ServiceNoticeRowText(notice, expanded: false)
        #expect(shut.detail == nil)
        #expect(shut.value == "Collapsed")
    }

    @Test func aRowWithNothingMoreDoesNotOpen() {
        let short = ShownNotice(id: "380:y", lineID: "380", lineName: "380", status: "Special Service", headline: "380: Special Service",
                                detail: nil, display: .collapsed)
        let t = ServiceNoticeRowText(short, expanded: true)
        #expect(t.detail == nil && t.value == nil && t.hint == nil)
        let unchecked = ShownNotice(kind: .unchecked, id: ServiceNotices.uncheckedID, lineID: "", lineName: "", status: "", headline: "",
                                    detail: nil, display: .collapsed)
        let u = ServiceNoticeRowText(unchecked, expanded: false)
        #expect(u.headline == CopyKey.commuteLineStatusUnchecked.text())
        #expect(u.label.hasPrefix("Service notice, "))
    }

    @Test func choicesAreKeptAndSaved() {
        var saved: Data?
        let store = NoticeDisclosureStore(saved: nil) { saved = $0 }
        #expect(store.isExpanded(notice))
        store.toggle(notice)
        #expect(!store.isExpanded(notice))
        let again = NoticeDisclosureStore(saved: saved)
        #expect(!again.isExpanded(notice))
        // Garbage saved data is no choices.
        #expect(NoticeDisclosureStore(saved: Data("x".utf8)).isExpanded(notice))
    }
}
