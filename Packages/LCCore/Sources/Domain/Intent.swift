import Foundation

// Actions flow up as intents (ADR-006, spec section 1). A control sends one
// of these; the app layer's handler is the only place that acts. Each slot
// may send only the intents spec section 4 lists for it. S3.2 adds the
// Station Board's; later steps add theirs.

/// A tab of the Station Board (`boardTabs`). Arrivals appear only when the
/// provider has the `arrivalsBoard` capability and the station is National
/// Rail.
public enum BoardTab: String, Sendable, Hashable, CaseIterable {
    case departures, arrivals, platforms
}

/// A chip of the Station Board (`boardFilters`).
public enum BoardFilter: Sendable, Hashable {
    case all
    case platform(String)
    case operatorName(String)
}

public enum Intent: Sendable, Equatable {
    // boardTabs, boardFilters
    case selectTab(BoardTab)
    case setFilter(BoardFilter)
    // boardFooter, states
    case refresh
    case retry
    // board, callingPoints
    case selectRow(id: String)
    /// A tap on a departure row (R89): follow that exact row's vehicle. The id is the row's own (`BoardRowModel.id`,
    /// "#n" for a repeated one), so a repeated service or vehicle opens the row that was tapped. On a board that
    /// cannot open a departure (arrivals, no handler) it expands the row, like `selectRow`.
    case openRow(id: String)
    case openService(serviceId: String)
    case openRoute(line: String, vehicleId: String?)
    // boardHeader
    case search
    case toggleFavourite
    case toggleLock
    // Platforms tab → platform view (platformHero)
    case openPlatform(String)
    case closePlatform
    // search, stationList (find a board)
    case setQuery(String)
    case openBoard(stationID: String, name: String)
    case dismiss
    // trip screen, On board pill (cycle 1 trip contract): TripSession is the only place they act
    case trip(TripIntent)
    // the Commute tab (Change 237): CommuteTabStore is the only place they act
    case commute(CommuteIntent)
}

/// The Commute tab's controls (Change 237, Labs `newCommute`). Each answers one of `CommuteScreen.Action`; the store acts
/// only on an action the screen offers now (none while locked).
public enum CommuteIntent: Sendable, Equatable {
    /// Switch to the other way (the commute only).
    case flip
    /// End the detour or the this-trip-only route.
    case endTrip
    /// Open Choose journey for this trip.
    case chooseJourney
    /// Edit Home, Work and the saved routes (Settings). The Commute tab never writes them itself.
    case editPlaces
    /// "Going somewhere else today?"
    case goElsewhere
    /// Follow this departure (the row's id): starts the trip with every leg of the route the row is on.
    case track(rowID: String)
}
