#!/bin/bash
# make.sh <v4 ios folder>: writes the *.json beside this script with v4's OWN code, so LC Next's reader is tested against
# bytes v4 wrote and not against a copy of the format (used by DeviceTests/V4WatchCacheTests.swift).
# It compiles v4's CommuterCore, LondonCommuterWatch/WatchModels.swift and LondonCommuterWatch/SharedDepartureStore.swift
# unchanged, and encodes with a plain JSONEncoder(), as v4's WatchConnectivityClient.applyContext (the Watch cache) and
# SharedDepartureStore.save (the complication) do. save() itself is not called: it writes the Mac's copy of v4's App Group.
set -euo pipefail
v4=$1; out=$(cd "$(dirname "$0")" && pwd); w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
mkdir -p "$w/Sources/V4Watch"
cp -R "$v4/CommuterKit/Sources/CommuterCore" "$w/Sources/CommuterCore"
cp "$v4/LondonCommuterWatch/WatchModels.swift" "$v4/LondonCommuterWatch/SharedDepartureStore.swift" "$w/Sources/V4Watch/"
cat > "$w/Package.swift" <<'P'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "V4Watch", platforms: [.macOS(.v14)], targets: [
    .target(name: "CommuterCore", resources: [.copy("Resources/rail-track.json"), .copy("Resources/station-gazetteer.json")]),
    .executableTarget(name: "V4Watch", dependencies: ["CommuterCore"]),
])
P
cat > "$w/Sources/V4Watch/main.swift" <<'P'
import CommuterCore
import Foundation

let out = URL(fileURLWithPath: CommandLine.arguments[1])
func write<T: Encodable>(_ value: T, _ name: String) throws {
    try JSONEncoder().encode(value).write(to: out.appendingPathComponent(name))
}
let sent = Date(timeIntervalSince1970: 1_791_788_400)  // 2026-10-12T07:00:00Z
var late = Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "outbound",
                     destination: "London Cannon Street", expectedAt: "2026-10-12T08:06:00+01:00",
                     scheduledAt: "2026-10-12T08:04:00+01:00", secondsToArrive: 360, operatorName: "Southeastern",
                     status: "Delayed", currentLocation: "At Westcombe Park", vehicleId: "V1", serviceId: "S1")
late.via = "via Greenwich"
let bare = Departure(line: "Jubilee", mode: "tube", platform: "", direction: "", destination: "Stanmore", expectedAt: "",
                     scheduledAt: "", secondsToArrive: 60, operatorName: nil, status: nil)

// UserDefaults.standard["watch.snapshot.v1"]
try write(WatchSnapshot(departures: [late, bare], stationName: "Charlton", tripLabel: "TO WORK", tripFrom: "Charlton",
                        tripTo: "Euston", journeys: [WatchJourney(departureTime: "2026-10-12T08:06:00+01:00",
                        arrivalTime: "2026-10-12T08:49:00+01:00", durationMinutes: 43, summary: "Southeastern › Northern",
                        changes: "1 change · at London Bridge")], sentAt: sent), "watch.snapshot.v1.json")
try write(WatchSnapshot(), "watch.snapshot.v1-empty.json")

// App Group["widget.nextDeparture"]: since Change 200, and as a build before it wrote (no `upcoming`, no `dataAsOf`).
typealias Store = SharedDepartureStore
let first = Store.Item(line: "Southeastern", destination: "London Cannon Street", platform: "1", expectedAt: "2026-10-12T07:06:00Z")
let second = Store.Item(line: "Thameslink", destination: "Luton", platform: "1", expectedAt: "2026-10-12T07:15:00Z")
try write(Store.Snapshot(stationName: "Charlton", line: first.line, destination: first.destination, platform: first.platform,
                         expectedAt: first.expectedAt, savedAt: sent.addingTimeInterval(5), upcoming: [first, second],
                         dataAsOf: sent), "widget.nextDeparture.json")
try write(Store.Snapshot(stationName: "Charlton", line: first.line, destination: first.destination, platform: first.platform,
                         expectedAt: first.expectedAt, savedAt: sent.addingTimeInterval(5)), "widget.nextDeparture-before-change-200.json")
P
swift run --package-path "$w" -q V4Watch "$out"
ls -l "$out"
