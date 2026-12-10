#if DEBUG
import Domain
import Application
import SwiftUI

/// Diagnostics (DEBUG, Settings › Developer): build and SHA, Labs flags,
/// broker requests per endpoint (requests, cache hits, coalesced, failures,
/// last error), GPS accuracy, the theme. S3 acceptance 7 compares the board's
/// request count here with the legacy board's.
public struct DiagnosticsView: View {
    let labs: LabsFlags
    let buildLabel: String
    let counter: RequestCounter
    let gpsAccuracy: Double?
    let themeID: String
    @State private var snapshot: RequestCounter.Snapshot?

    public init(labs: LabsFlags, counter: RequestCounter, buildLabel: String, gpsAccuracy: Double?, themeID: String) {
        self.labs = labs; self.counter = counter; self.buildLabel = buildLabel
        self.gpsAccuracy = gpsAccuracy
        self.themeID = themeID
    }

    public var body: some View {
        List {
            Section("Build") {
                LabeledContent("Version", value: buildLabel)
                LabeledContent("Theme", value: themeID)
            }
            Section("Labs flags") {
                ForEach(LabsFlag.allCases, id: \.self) { f in
                    LabeledContent(f.rawValue, value: labs.isOn(f) ? (labs.isForcedOn(f) ? "on (launch)" : "on") : "off")
                }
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
                Text("Broker (new journeys only)")
            } footer: {
                Text("The legacy board's calls go through BrokerClient and are not counted here.")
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
