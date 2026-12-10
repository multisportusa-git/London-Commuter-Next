import Application
import Domain
import SwiftUI
import WatchDevice
import WatchPresentation

// LC Next Watch shell (PREP rehearsal, 10 Dec): the Watch app's one composition root. It builds the Device adapters
// (WCSession, App Group store, wall clock), injects them into the Application model, and hands the model to the view.
@main
struct LondonCommuterWatchApp: App {
    @State private var model: WatchHomeModel
    private let session: WatchSessionAdapter
    private let qa: WatchQA?

    init() {
        let session = WatchSessionAdapter()
        let model = WatchHomeModel(ports: WatchPorts(
            link: session.link,
            loadCache: { AppGroupStore.loadCache() },
            saveCache: { AppGroupStore.saveCache($0) },
            publishComplication: { AppGroupStore.publish($0) },
            now: { WatchWallClock.now() }))
        session.onContext = { [weak model] in model?.applyContext($0) }
        session.activate()
        self.session = session
        _model = State(initialValue: model)
        #if DEBUG
        qa = WatchQA(arguments: ProcessInfo.processInfo.arguments)
        #else
        qa = nil
        #endif
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView(model: model, qa: qa)
        }
    }
}
