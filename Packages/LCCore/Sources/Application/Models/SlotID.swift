/// The slots a theme draws (spec 3, 4). Skins of the Station Board journey;
/// later journeys add theirs.
public enum SlotID: String, CaseIterable, Sendable {
    case boardHeader, boardTabs, boardFilters, board, callingPoints, boardMessages, boardFooter, states
    case platformHero, screenTitle, search, stationList
    // The Commuter template trip screen (S5 design section 1 + plan decision 4: tripNow, tripVehicle). tripFooter
    // carries the trip's states line.
    case tripHeader, tripNow, tripVehicle, tripProgress, tripNextStop, tripETA, tripFooter

    /// The trip screen's slots (cycle 1 trip contract), drawn by `TripSkins`.
    public var isTrip: Bool {
        switch self {
        case .tripHeader, .tripNow, .tripVehicle, .tripProgress, .tripNextStop, .tripETA, .tripFooter: true
        default: false
        }
    }

    /// Optional slots (spec 3): a theme may leave them out.
    public var isOptional: Bool {
        switch self {
        case .boardFilters, .callingPoints, .boardMessages: true
        default: false
        }
    }
}
