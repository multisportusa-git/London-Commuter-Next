#if DEBUG
import Domain
import Application
import SwiftUI

/// Diagnostics (DEBUG, Settings › Developer): build and SHA,
/// broker requests per endpoint (requests, cache hits, coalesced, failures,
/// last error), GPS accuracy, the theme.
public struct DiagnosticsView: View {
    let buildLabel: String
    let counter: RequestCounter
    let gpsAccuracy: Double?
    let themeID: String
    @State private var snapshot: RequestCounter.Snapshot?

    public init(counter: RequestCounter, buildLabel: String, gpsAccuracy: Double?, themeID: String) {
        self.counter = counter; self.buildLabel = buildLabel
        self.gpsAccuracy = gpsAccuracy
        self.themeID = themeID
    }

    public var body: some View {
        List {
            Section("Build") {
                LabeledContent("Version", value: buildLabel)
                LabeledContent("Theme", value: themeID)
            }
            Section("Location") {
                LabeledContent("GPS accuracy", value: gpsAccuracy.flatMap { $0 >= 0 ? String(format: "±%.0f m", $0) : nil } ?? "no fix")
            }
            Section {
                if let s = snapshot {
                    LabeledContent("Since", value: s.since.formatted(date: .omitted, time: .standard))
                    LabeledContent("Requests (all)", value: String(s.totalRequests))
                    ForEach(s.byEndpoint.keys.sorted(), id: \.self) { k in
                        let c = s.byEndpoint[k]!
                        VStack(alignment: .leading, spacing: 2) {
                            Text(k).font(.headline)
                            Text("requests \(c.requests) · cache hits \(c.cacheHits) · coalesced \(c.coalesced) · failures \(c.failures)")
                                .font(.footnote.monospacedDigit())
                            if let e = c.lastError {
                                Text("last error: \(e)" + (c.lastErrorAt.map { " at " + $0.formatted(date: .omitted, time: .standard) } ?? ""))
                                    .font(.footnote).foregroundStyle(.red)
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            } header: {
                Text("Broker")
            } footer: {
                Text("The app's own screens' calls (search, Choose journey, Landing) go through BrokerClient and are not counted here.")
            }
        }
        .navigationTitle("Diagnostics")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        snapshot = await counter.snapshot()
    }
}
#endif
