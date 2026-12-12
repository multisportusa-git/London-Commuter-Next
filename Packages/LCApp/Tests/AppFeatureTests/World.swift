import AppFeature
import Application
import Domain
import Foundation
import LookFeature
import Testing

/// What the outside answers while a test runs: every port of the fixture ambient asks here. Each question is one recorded
/// line and an event a test can wait on; `hold` keeps the answers back, so a test sees a screen before and after them.
final class World: @unchecked Sendable {
    enum Answers: String, CaseIterable, Sendable { case data, empty }
    static let shared = World()
    /// The moment of the recorded broker answers (`LCCore/Tests/DomainTests/Fixtures/broker`).
    static let now = ISO8601DateFormatter().date(from: "2026-10-12T07:00:00Z")!

    private let lock = NSLock()
    private var answers = Answers.data, held = false
    private var asks: [String] = []
    private var gates: [CheckedContinuation<Void, Never>] = []
    private var waiters: [(id: UUID, prefix: String, go: CheckedContinuation<Void, Never>)] = []

    func start(_ a: Answers) { release(); lock.withLock { answers = a; held = true; asks = [] } }
    func release() {
        let open = lock.withLock { held = false; defer { gates = [] }; return gates }
        open.forEach { $0.resume() }
    }
    var asked: [String] { lock.withLock { asks } }
    /// Returns once a question starting with `prefix` was asked (at once if it already was), or when the test is stopped
    /// (its time limit): the next test still runs.
    func asked(_ prefix: String) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { go in
                let now = lock.withLock {
                    if Task.isCancelled || asks.contains(where: { $0.hasPrefix(prefix) }) { return true }
                    waiters.append((id, prefix, go)); return false
                }
                if now { go.resume() }
            }
        } onCancel: {
            let stopped = lock.withLock { defer { waiters.removeAll { $0.id == id } }; return waiters.filter { $0.id == id } }
            stopped.forEach { $0.go.resume() }
        }
    }
    /// Records the question, waits for the gate, and says which answers to give.
    func ask(_ line: String) async -> Answers {
        let ready = lock.withLock {
            asks.append(line)
            let due = waiters.filter { line.hasPrefix($0.prefix) }
            waiters.removeAll { line.hasPrefix($0.prefix) }
            return due
        }
        ready.forEach { $0.go.resume() }
        await withCheckedContinuation { go in
            if lock.withLock({ if held { gates.append(go) }; return !held }) { go.resume() }
        }
        return lock.withLock { answers }
    }

    /// A recorded answer of the broker, the same files LCCore's contract tests read.
    static func recorded<T: Decodable>(_ name: String, as: T.Type = T.self) -> T {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../LCCore/Tests/DomainTests/Fixtures/broker/\(name).json").standardizedFileURL
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: file)) } catch { fatalError("fixture \(name): \(error)") }
    }
}

// MARK: the ports

struct FakeBroker: BrokerAPI {
    func fetchArrivalsReport(for id: String, modes: String?) async throws -> (departures: [Departure], unavailableNotice: String?) {
        await World.shared.ask("broker arrivals \(id)") == .data ? (World.recorded("arrivals-tfl"), "DLR times unavailable") : ([], nil)
    }
    func fetchFare(from: String, to: String, lines: [String], rides: String?, time: String?, date: String?) async -> JourneyFare? {
        await World.shared.ask("broker fare \(from) \(to)") == .data ? World.recorded("fare") : nil
    }
    func fetchJourneyRoutes(from: String, to: String, modes: String?, priority: String?, time: String?, date: String?) async throws -> [JourneyRoute] {
        await World.shared.ask("broker journey \(from) \(to)") == .data ? World.recorded("journey") : []
    }
    func fetchLineSequence(lineId: String, stationId: String, towards: String?) async throws -> LineSequence {
        guard await World.shared.ask("broker sequence \(lineId)") == .data else { throw BrokerError.httpError(404) }
        return World.recorded("line-sequence")
    }
    func searchStations(query: String) async throws -> [Station] {
        await World.shared.ask("broker search \(query)") == .data ? World.recorded("stations-search") : []
    }
    func fetchNearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws -> [Station] {
        await World.shared.ask("broker nearby \(lat)") == .data ? World.recorded("stations-nearby") : []
    }
}

struct FakeProvider: TransitProvider {
    func capabilities() async -> BrokerStatus { World.recorded("status") }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> {
        guard await World.shared.ask("provider board \(request.stationID)") == .data else { throw .notFound }
        return Sourced(World.recorded("board-tfl"), source: .liveTfL, asOf: World.now)
    }
    func invalidate(_ request: BoardRequest) async {}
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] {
        await World.shared.ask("provider search \(query)") == .data ? World.recorded("stations-search") : []
    }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
        await World.shared.ask("provider nearby \(lat)") == .data ? World.recorded("stations-nearby") : []
    }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> {
        let rows: [Departure] = await World.shared.ask("provider arrivals \(stationID)") == .data ? World.recorded("arrivals-tfl") : []
        return .fresh(rows, asOf: World.now)
    }
    func journey(_ request: JourneyRequest) async -> FetchResult<[JourneyRoute]> {
        let routes: [JourneyRoute] = await World.shared.ask("provider journey \(request.from)") == .data ? World.recorded("journey") : []
        return .fresh(routes, asOf: World.now)
    }
}

struct FakeWeather: WeatherSource {
    static let report: WeatherReport = {
        let hours = (0..<24).map { WeatherReport.Hour(date: World.now.addingTimeInterval(Double($0) * 3600), symbol: "cloud.rain", celsius: Double($0), chance: 0.6, condition: "Rain") }
        let days = (0..<7).map { WeatherReport.Day(date: World.now.addingTimeInterval(Double($0) * 86_400), symbol: "sun.max", lowCelsius: 6, highCelsius: 15, chance: 0.1) }
        return WeatherReport(symbol: "cloud.rain", celsius: 11, apparentCelsius: 8, condition: "Rain", hours: hours, days: days)
    }()
    private struct Down: Error {}
    /// Empty: the service answers with no hours and no days (a screen must not count on them).
    func report(at place: Coordinate) async throws -> WeatherReport {
        if await World.shared.ask("weather report \(place.latitude)") == .data { return Self.report }
        return WeatherReport(symbol: "cloud", celsius: 0, apparentCelsius: 0, condition: "", hours: [], days: [])
    }
    func credit() async -> WeatherCredit? {
        await World.shared.ask("weather credit") == .data
            ? WeatherCredit(markLight: URL(string: "https://w.test/l")!, markDark: URL(string: "https://w.test/d")!, legalPage: URL(string: "https://w.test/p")!) : nil
    }
    func lastSaved() -> SavedWeather? { nil }
    func save(_ saved: SavedWeather) {}
}

struct FakeShop: Purchases {
    func prices(of products: [String]) async -> [String: String] { Dictionary(uniqueKeysWithValues: products.map { ($0, "£1.99") }) }
    func buy(_ product: String) async -> PurchaseOutcome { .cancelled }
    func owned() async -> Set<String> { [] }
    func restore() async -> Bool { false }
    func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
}
/// No deadline falls: the clock of these tests stands still.
struct StillDeadlines: DeadlineScheduler {
    func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle { DeadlineHandle(cancel: {}) }
}
final class NoRides: RideFileSink {
    func open(name: String) -> String? { nil }
    func append(_ line: Data) {}
    func close() {}
    func prune(protecting open: String?) {}
    var build: String { "test" }
}

// MARK: the one ambient

/// The values the composition root hands the screens, over the fakes above. A new member of `AppAmbient` does not compile
/// here until it is given one.
@MainActor
struct FixtureAmbient: @preconcurrency AppAmbient {
    let launch = DebugLaunch(arguments: ["tests"])
    let wallClock = Clock(fixed: World.now)
    let stores: ScreenStores
    let recorder: RideRecorder
    let tripRecording: TripRideRecording
    let watch: WatchRelay?
    let labsLook: LabsLook
    let glyphStore: GlyphColourStore
    let liveLook: LiveLook
    let shop: ShopStore
    let buildLabel = "1.0 (1)"
    let buildLongLabel = "1.0 (1) test"
    let settingsURLString = "app-settings:"
    let openURL: @MainActor (URL) -> Void = { _ in }
    let openTransitDirections: @MainActor ((Coordinate, String), (Coordinate, String)) -> Void = { _, _ in }
    let counter = RequestCounter(started: World.now)
    let setActive: @MainActor (Bool) -> Void = { _ in }

    /// Installed once for the process, as the root does.
    static let installed: FixtureAmbient = { let a = FixtureAmbient(); installAmbient(a); AppRootView.configure(); return a }()

    private init() {
        let store = MemoryKeyValueStore(), provider = FakeProvider(), clock = wallClock
        recorder = RideRecorder(sink: NoRides(), store: store, now: { World.now })
        tripRecording = TripRideRecording(recorder: recorder)
        stores = ScreenStores(launch: launch, standard: store, broker: FakeBroker(), provider: provider, hub: BoardFeedHub(provider: provider, now: { World.now }),
                              weather: FakeWeather(), deadlines: StillDeadlines(), boardMilestones: NoBoardMilestones(), search: nil, gazetteer: nil,
                              network: nil, recents: RecentStations(defaults: store), nearbyCache: NearbyCacheStore(defaults: store), planMemory: nil,
                              recorder: recorder, clock: clock, wallClock: clock)
        watch = WatchRelay(currentStation: Station(id: "940GZZLUEUS", name: "Euston"), fetch: { _, _ in [] },
                           link: WatchRelay.Link(canSend: { false }, send: { _ in }), now: { World.now })
        labsLook = LabsLook(defaults: store); glyphStore = GlyphColourStore(defaults: store)
        shop = ShopStore(access: .lcNext, purchases: FakeShop())
        liveLook = LiveLook(args: launch, store: labsLook, glyphStore: glyphStore, shop: shop)
    }
}
