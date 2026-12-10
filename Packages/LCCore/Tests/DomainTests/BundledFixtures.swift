import Foundation
@testable import Domain
/// Tests read the shipped data files from their own fixtures (Domain cannot open a file).
extension RailNetwork {
    static let shared: RailNetwork? = Bundle.module.url(forResource: "rail-track", withExtension: "json", subdirectory: "Fixtures")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { RailNetwork(json: $0) }
}
extension StationGazetteer {
    static let bundled: StationGazetteer? = Bundle.module.url(forResource: "station-gazetteer", withExtension: "json", subdirectory: "Fixtures")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { StationGazetteer(json: $0) }
}
extension StationSearch {
    static let bundled: StationSearch? = StationGazetteer.bundled.map { StationSearch(gazetteer: $0) }
}
