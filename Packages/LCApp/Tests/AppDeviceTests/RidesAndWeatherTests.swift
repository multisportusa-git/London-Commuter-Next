@testable import AppDevice
import Application
import CoreLocation
import Device
import Domain
import Foundation
import Testing
import WeatherKit

private func emptyFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("AppDeviceTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct RidesFolderSinkTests {
    @Test func aRideIsWrittenToItsFileLineByLine() throws {
        let folder = try emptyFolder().appendingPathComponent("Rides", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sink = RidesFolderSink(directory: folder)
        sink.append(Data("before any file\n".utf8))
        #expect(sink.open(name: "a.jsonl") == "a.jsonl", "the folder is made when missing")
        sink.append(Data("one\n".utf8)); sink.append(Data("two\n".utf8))
        sink.close()   // waits for the lines queued before it
        sink.append(Data("after the close\n".utf8))
        #expect(try String(contentsOf: folder.appendingPathComponent("a.jsonl"), encoding: .utf8) == "one\ntwo\n")
        #expect(sink.build.isEmpty == false)
    }

    @Test func aFileThatCannotBeMadeIsSaid() throws {
        let file = try emptyFolder().appendingPathComponent("not-a-folder")
        try Data().write(to: file)
        #expect(RidesFolderSink(directory: file).open(name: "a.jsonl") == nil)
    }

    @Test func onlyRidesAreListedNewestFirst() throws {
        let folder = try emptyFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["2026-10-01.jsonl", "2026-10-03.jsonl", "2026-10-02.jsonl", "notes.txt"] { try Data().write(to: folder.appendingPathComponent(name)) }
        #expect(RidesFolderSink.allRides(in: folder).map(\.lastPathComponent) == ["2026-10-03.jsonl", "2026-10-02.jsonl", "2026-10-01.jsonl"])
        #expect(RidesFolderSink.allRides(in: folder.appendingPathComponent("none")).isEmpty)
        #expect(RidesFolderSink.directory.lastPathComponent == "Rides")
    }

    /// Over the 50 MB cap the oldest rides go; the open one stays whatever its age. The files are sparse: no disk is used.
    @Test func pruningBoundsTheFolderAndKeepsTheOpenRide() throws {
        let folder = try emptyFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        for (name, days) in [("open.jsonl", 60.0), ("old.jsonl", 50), ("new.jsonl", 1)] {
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            let handle = try FileHandle(forWritingTo: url); try handle.truncate(atOffset: 30 * 1024 * 1024); try handle.close()
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86_400)], ofItemAtPath: url.path)
        }
        RidesFolderSink(directory: folder).prune(protecting: "open.jsonl")
        RidesFolderSink.pruneQueue.sync {}   // the pruning was queued before this
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["new.jsonl", "open.jsonl"])
    }
}

private struct Now: CurrentReading {
    let symbolName = "cloud.rain", condition = WeatherCondition.rain
    let temperature = Measurement(value: 50, unit: UnitTemperature.fahrenheit), apparentTemperature = Measurement(value: 280.15, unit: UnitTemperature.kelvin)
}
private struct Hour: HourReading {
    let date = Date(timeIntervalSince1970: 3600), symbolName = "sun.max", condition = WeatherCondition.clear
    let temperature = Measurement(value: 59, unit: UnitTemperature.fahrenheit), precipitationChance = 0.2
}
private struct Day: DayReading {
    let date = Date(timeIntervalSince1970: 86_400), symbolName = "cloud", precipitationChance = 0.7
    let lowTemperature = Measurement(value: 5, unit: UnitTemperature.celsius), highTemperature = Measurement(value: 68, unit: UnitTemperature.fahrenheit)
}
private struct Marks: WeatherMarks {
    let combinedMarkLightURL = URL(string: "https://w.test/light")!, combinedMarkDarkURL = URL(string: "https://w.test/dark")!, legalPageURL = URL(string: "https://w.test/legal")!
}

@Suite(.timeLimit(.minutes(1))) struct WeatherKitSourceTests {
    private struct Down: Error {}
    private func source(_ folder: URL? = nil) -> WeatherKitSource {
        WeatherKitSource(weather: { place in
            #expect(place.coordinate.latitude == 51.5 && place.coordinate.longitude == -0.1)
            return WeatherAnswer(current: Now(), hours: [Hour()], days: [Day()])
        }, attribution: { Marks() }, savedURL: folder?.appendingPathComponent("weather-last.json"))
    }
    private func near(_ a: Double?, _ b: Double) -> Bool { abs((a ?? .infinity) - b) < 0.001 }

    @Test func theReportIsInCelsiusWithWeatherKitsWords() async throws {
        let r = try await source().report(at: Coordinate(latitude: 51.5, longitude: -0.1))
        #expect(r.symbol == "cloud.rain" && near(r.celsius, 10) && near(r.apparentCelsius, 7) && r.condition == WeatherCondition.rain.description)
        #expect(r.hours.count == 1 && r.hours[0].date == Date(timeIntervalSince1970: 3600) && r.hours[0].symbol == "sun.max")
        #expect(near(r.hours.first?.celsius, 15) && r.hours[0].chance == 0.2 && r.hours[0].condition == WeatherCondition.clear.description)
        #expect(r.days.count == 1 && r.days[0].date == Date(timeIntervalSince1970: 86_400) && r.days[0].symbol == "cloud")
        #expect(near(r.days.first?.lowCelsius, 5) && near(r.days.first?.highCelsius, 20) && r.days[0].chance == 0.7)
        #expect(await source().credit() == WeatherCredit(markLight: URL(string: "https://w.test/light")!, markDark: URL(string: "https://w.test/dark")!,
                                                         legalPage: URL(string: "https://w.test/legal")!))
    }

    @Test func aFailureIsPassedOnAndNoCreditIsNone() async {
        let down = WeatherKitSource(weather: { _ in throw Down() }, attribution: { throw Down() }, savedURL: nil)
        await #expect(throws: Down.self) { try await down.report(at: Coordinate(latitude: 51.5, longitude: -0.1)) }
        #expect(await down.credit() == nil)
    }

    @Test func theLastReportIsKeptInItsFile() async throws {
        let folder = try emptyFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let source = source(folder)
        #expect(source.lastSaved() == nil)
        let report = try await source.report(at: Coordinate(latitude: 51.5, longitude: -0.1))
        // The save runs on its own: the folder's change is the event waited for.
        let (changes, tell) = AsyncStream.makeStream(of: Void.self)
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write)
        watch.setEventHandler { tell.yield() }; watch.setCancelHandler { Darwin.close(descriptor) }; watch.resume()
        defer { watch.cancel() }
        source.save(SavedWeather(savedAt: Date(timeIntervalSince1970: 7), latitude: 51.5, longitude: -0.1, name: "Bank", report: report))
        for await _ in changes where source.lastSaved() != nil { break }
        #expect(source.lastSaved()?.name == "Bank" && source.lastSaved()?.savedAt == Date(timeIntervalSince1970: 7) && source.lastSaved()?.report == report)
        try Data("{".utf8).write(to: folder.appendingPathComponent("weather-last.json"))
        #expect(source.lastSaved() == nil, "a damaged file is no report")
        WeatherKitSource(weather: source.weather, attribution: source.attribution, savedURL: nil).save(SavedWeather(savedAt: .distantPast, latitude: 0, longitude: 0, name: "", report: report))
    }
}
