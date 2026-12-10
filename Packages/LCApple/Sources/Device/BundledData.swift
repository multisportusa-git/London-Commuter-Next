import Application
import Domain
import Foundation
/// Device: the data files shipped in the app, read once (moved out of Domain, trial COA B).
extension RailNetwork {
    public static let shared: RailNetwork? = Bundle.module.url(forResource: "rail-track", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { RailNetwork(json: $0) }
}
extension StationGazetteer {
    public static let bundled: StationGazetteer? = Bundle.module.url(forResource: "station-gazetteer", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { StationGazetteer(json: $0) }
}
extension StationSearch {
    /// The search over the app's shipped list; nil when that list could not be read (R384).
    public static let bundled: StationSearch? = StationGazetteer.bundled.map { StationSearch(gazetteer: $0) }
}
