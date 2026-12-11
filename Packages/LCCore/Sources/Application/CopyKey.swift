import Foundation

/// Which wording of a copy key to show (spec section 8). A theme may change case and size; it may
/// never change words, so themes ask for a variant and never build a string of their own.
public enum CopyVariant: String, Sendable, CaseIterable {
    /// The default wording.
    case full
    /// Tight layouts.
    case short
    /// VoiceOver and Siri.
    case spoken
}

/// One key of the copy catalogue (spec section 8). The words live in `Copy/Localizable.xcstrings` (generated into
/// `CopyTable.generated.swift` by Tools/gen_copy_table.py), three
/// entries per key (`board.onTime`, `board.onTime.short`, `board.onTime.spoken`); placeholders are
/// written `{name}` and filled from `Sourced` values by the caller. S2.2 holds only the keys the
/// Station Board step (S3) needs; later steps add rows from the spec, never invent words. ADR-020 adds the
/// board rows spec 8 lacked (minutes, due, origin, uncertainty, providers, direction words).
public enum CopyKey: String, Sendable, CaseIterable {
    /// Station Board  ·  used by doors, tabs
    case journeyBoard = "journey.board"
    /// Any board, live  ·  used by doors
    case doorHintBoard = "door.hint.board"
    /// Every TfL and National Rail board, live  ·  used by screenTitle
    case boardSubtitle = "board.subtitle"
    /// Station name or code  ·  used by search
    case boardSearchPrompt = "board.searchPrompt"
    /// Departures  ·  used by boardTabs
    case boardTabDepartures = "board.tab.departures"
    /// Arrivals  ·  used by boardTabs
    case boardTabArrivals = "board.tab.arrivals"
    /// Platforms  ·  used by boardTabs
    case boardTabPlatforms = "board.tab.platforms"
    /// Live · {provider} · {time}  ·  used by boardHeader
    case boardSource = "board.source"
    /// Live · {provider} · {age} ago  ·  used by boardHeader: the data's age, never the fetch clock (R43)
    case boardSourceAge = "board.sourceAge"
    /// Updated {age}  ·  used by boardFooter
    case boardUpdated = "board.updated"
    /// Tap a train to follow it · Stops for calling points  ·  used by boardFooter (R89: a tap follows the vehicle)
    case boardHint = "board.hint"
    /// Tap a bus to follow it · Stops for calling points  ·  used by boardFooter at a bus-only stop (JB, 14 Oct; R89)
    case boardHintBus = "board.hintBus"
    /// Tap a train to follow it  ·  used by boardFooter on a board whose rows have no calling points (TfL; R89: the hint
    /// never names a Stops control that is not there)
    case boardHintFollow = "board.hintFollow"
    /// Tap a bus to follow it  ·  used by boardFooter at a bus-only board whose rows have no calling points (R89)
    case boardHintBusFollow = "board.hintBusFollow"
    /// Stops  ·  used by board (R89: the small control that opens a row's calling points, no tracking)
    case boardStops = "board.stops"
    /// Show calling points (spoken label of the Stops control while the row is closed)  ·  used by board (R89)
    case boardStopsShow = "board.stopsShow"
    /// Hide calling points (spoken label of the Stops control while the row is open)  ·  used by board (R89)
    case boardStopsHide = "board.stopsHide"
    /// On time  ·  used by board
    case boardOnTime = "board.onTime"
    /// Exp {time}  ·  used by board
    case boardExpected = "board.expected"
    /// Cancelled  ·  used by board (A LED uses short)
    case boardCancelled = "board.cancelled"
    /// Delayed  ·  used by board
    case boardDelayed = "board.delayed"
    /// Delayed · last expected {time}  ·  used by board (R22: a late train with no estimate keeps the last one)
    case boardDelayedLastExpected = "board.delayedLastExpected"
    /// Left  ·  used by board (R21: its time has passed, never "Due")
    case boardLeft = "board.left"
    /// Calling at {stops}  ·  used by callingPoints
    case boardCallingAt = "board.callingAt"
    /// {n} coaches  ·  used by board, platformHero
    case boardCoaches = "board.coaches"
    /// Now platform {p}  ·  used by board
    case boardPlatformChanged = "board.platformChanged"
    /// Platform {p} · next: {destination}  ·  used by board (C; the direction is drawn beside it, italic heading and all)
    case boardPlatformGroup = "board.platformGroup"
    /// {lines} · Platform {p}  ·  used by board for tube platforms shared by multiple lines (Change 353)
    case boardPlatformGroupLines = "board.platformGroupLines"
    /// Favourites  ·  used by stationList
    case boardFavourites = "board.favourites"
    /// Nearby  ·  used by stationList
    case boardNearby = "board.nearby"
    /// Recent  ·  used by stationList (stations opened lately, Change 229)
    case boardRecent = "board.recent"
    /// Loading…  ·  used by states
    case stateLoading = "state.loading"
    /// Updated {age} ago  ·  used by states
    case stateStale = "state.stale"
    /// Offline · last updated {time}  ·  used by states
    case stateOffline = "state.offline"
    /// Couldn't reach {provider}  ·  used by states
    case stateFailed = "state.failed"
    /// No departures in the next hour  ·  used by states
    case stateEmptyBoard = "state.empty.board"
    /// Can't show departures for this stop  ·  used by states (the broker has no source for the stop; never "no departures")
    case stateStopNoSource = "state.stopNoSource"
    /// Set Home and Work to see your commute  ·  used by states
    case stateEmptyPlaces = "state.empty.places"
    /// Location is off · Settings › Location  ·  used by states
    case stateLocationOff = "state.locationOff"
    /// All transit modes are off · Settings › Modes  ·  used by the board when Settings holds no mode (KQ, P1-E-4)
    case stateModesOff = "state.modesOff"
    /// {mode} is switched off in Settings › Transit Modes  ·  used by the board when it is empty and the stop's mode is off (M0-FIX1, P2-T-1; never "No departures")
    case stateModeHidden = "state.modeHidden"
    /// {modes} are switched off in Settings › Transit Modes  ·  as above, for a stop of several modes that are all off
    case stateModesHidden = "state.modesHidden"
    /// [{dir}]  ·  used by every estimated direction tag
    case directionEstimateBrackets = "direction.estimateBrackets"
    /// Due  ·  used by board (ADR-020)
    case boardDue = "board.due"
    /// Due, checking  ·  used by board: the row's time has passed while the data is older than one refresh (R43)
    case boardDueChecking = "board.dueChecking"
    /// {min} min  ·  used by board (ADR-020)
    case boardMinutes = "board.minutes"
    /// {min} min (spoken "in 1 minute")  ·  used by board and the Commute departures for exactly one minute (KO P1-B-1)
    case boardMinuteOne = "board.minuteOne"
    /// {sec} s  ·  used by board (a bus under a minute; R12)
    case boardSeconds = "board.seconds"
    /// {sec} s (spoken "1 second")  ·  used by board for exactly one second (KO P1-B-1)
    case boardSecondOne = "board.secondOne"
    /// From {origin}  ·  used by board (arrivals) (ADR-020)
    case boardFrom = "board.from"
    /// via {place}  ·  used by board (a tube row's branch, from TfL's towards: "via Bank", R400)
    case boardViaBranch = "board.viaBranch"
    /// Starts here  ·  used by board (ADR-020)
    case boardStartsHere = "board.startsHere"
    /// Terminates here  ·  used by board (arrivals) (ADR-020)
    case boardTerminatesHere = "board.terminatesHere"
    /// May be delayed  ·  used by board (ADR-020)
    case boardMayBeDelayed = "board.mayBeDelayed"
    /// May be cancelled  ·  used by board (ADR-020)
    case boardMayBeCancelled = "board.mayBeCancelled"
    /// Possible disruption  ·  used by board (ADR-020)
    case boardMayBeDisrupted = "board.mayBeDisrupted"
    /// {line}: {status}. {reason} Check before you go.  ·  used by the Commute card and Leave-by (R39, Change 196)
    case commuteLineCaution = "commute.lineCaution"
    /// {line}: {status}. Check before you go.  ·  the same with no reason from TfL (R39, Change 196)
    case commuteLineCautionNoReason = "commute.lineCautionNoReason"
    /// Couldn't check service status  ·  used by the Commute card and Leave-by (R39, Change 196)
    case commuteLineStatusUnchecked = "commute.lineStatusUnchecked"
    /// Service notice: {headline}  ·  the hazard row of a service notice; VoiceOver "Service notice, …" (Change 227)
    case serviceNoticeLabel = "serviceNotice.label"
    /// Expanded  ·  a service notice's state for VoiceOver (Change 227)
    case serviceNoticeExpanded = "serviceNotice.expanded"
    /// Collapsed  ·  a service notice's state for VoiceOver (Change 227)
    case serviceNoticeCollapsed = "serviceNotice.collapsed"
    /// Tap to show or hide the full notice  ·  a service notice's hint (Change 227)
    case serviceNoticeHint = "serviceNotice.hint"
    /// Disruption on this line. Details from National Rail.  ·  a notice whose message was only a National Rail link (K21)
    case serviceNoticeLinkNationalRail = "serviceNotice.linkNationalRail"
    /// Disruption on this line. Details online.  ·  a notice whose message was only a link to another site (K21)
    case serviceNoticeLinkOnline = "serviceNotice.linkOnline"
    /// Open the details  ·  the action that opens a notice's link (K21)
    case serviceNoticeOpenLink = "serviceNotice.openLink"
    /// Read full notice  ·  the button that opens the full text of a long service notice (D-8)
    case serviceNoticeReadMore = "serviceNotice.readMore"
    /// Platform {p}  ·  used by board (ADR-020)
    case boardPlatform = "board.platform"
    /// -  ·  used by board (ADR-020)
    case boardPlatformNotShown = "board.platformNotShown"
    /// Platform not yet known  ·  used by board (Platforms tab heading for trains with no platform announced; R143)
    case boardPlatformUnknown = "board.platformUnknown"
    /// Stop not yet known  ·  used by board (the same heading at a bus stop or pier; R143)
    case boardStopUnknown = "board.stopUnknown"
    /// Destination not yet known  ·  used by board (a row whose destination is TfL's stand-in "Check Front of Train"; R304)
    case boardDestinationUnknown = "board.destinationUnknown"
    /// That departure has changed  ·  used by board (a tap on a row the new answer no longer has and nothing like it; R150)
    case boardDepartureChanged = "board.departureChanged"
    /// Replacement bus  ·  used by board (ADR-020)
    case boardReplacementBus = "board.replacementBus"
    /// All  ·  used by boardFilters (ADR-020)
    case boardFilterAll = "board.filterAll"
    /// All  ·  used by boardFilters on a bus-only board; spoken "All buses" (P1-C-6)
    case boardFilterAllBuses = "board.filterAllBuses"
    /// {time} · {destination} {direction} · {platform} · {status} · {source}  ·  used by board (VoiceOver) (ADR-020)
    case boardRowSpoken = "board.rowSpoken"
    /// No National Rail information for this station right now  ·  used by states (ADR-020)
    case stateServicesUnavailable = "state.servicesUnavailable"
    /// No arrivals in the next hour  ·  used by states (ADR-020)
    case stateEmptyArrivals = "state.empty.arrivals"
    /// TfL  ·  used by boardHeader, states (ADR-020)
    case providerTfL = "provider.tfl"
    /// National Rail  ·  used by boardHeader, states (ADR-020)
    case providerNationalRail = "provider.nationalRail"
    /// NB  ·  used by direction tags (ADR-020)
    case directionNB = "direction.nb"
    /// SB  ·  used by direction tags (ADR-020)
    case directionSB = "direction.sb"
    /// EB  ·  used by direction tags (ADR-020)
    case directionEB = "direction.eb"
    /// WB  ·  used by direction tags (ADR-020)
    case directionWB = "direction.wb"
    /// {n} s  ·  used by board.updated, state.stale (ADR-020)
    case ageSeconds = "age.seconds"
    /// {n} min  ·  used by board.updated, state.stale (ADR-020)
    case ageMinutes = "age.minutes"
    /// {n} h  ·  used by board.updated, state.stale above an hour (R160, Change 190)
    case ageHours = "age.hours"
    /// {n} min (spoken "1 minute")  ·  used by board.updated, state.stale for exactly one minute (R189)
    case ageMinuteOne = "age.minuteOne"
    /// {n} h (spoken "1 hour")  ·  used by board.updated, state.stale for exactly one hour (R189)
    case ageHourOne = "age.hourOne"
    /// Offline · nothing loaded yet  ·  used by states (ADR-020)
    case stateOfflineNoData = "state.offlineNoData"
    /// Time  ·  used by board (LED headings) (ADR-020 addendum, S3.3)
    case boardColumnTime = "board.column.time"
    /// Destination  ·  used by board (LED headings) (ADR-020 addendum, S3.3)
    case boardColumnDestination = "board.column.destination"
    /// Plat  ·  used by board (LED headings) (ADR-020 addendum, S3.3)
    case boardColumnPlatform = "board.column.platform"
    /// Stop  ·  used by board (LED heading at a bus stop; audit B7)
    case boardColumnStop = "board.column.stop"
    /// Plat/Stop  ·  used by board (LED heading on a board with platforms and bus stops)
    case boardColumnPlatformOrStop = "board.column.platformOrStop"
    /// Stops  ·  used by boardTabs (the Platforms tab at a bus stop)
    case boardTabStops = "board.tab.stops"
    /// Platforms & stops  ·  used by boardTabs (a hub with platforms and bus stops)
    case boardTabPlatformsAndStops = "board.tab.platformsAndStops"
    /// -  (spoken "Stop not shown yet")  ·  used by board (a bus row with no stop letter)
    case boardStopNotShown = "board.stopNotShown"
    /// {place} · next: {destination}  ·  used by board (Stops tab group heading: "Stop M · next: North Greenwich")
    case boardPointGroup = "board.pointGroup"
    /// towards {place}  ·  used by board (the "towards" on a bus stop's flag: a sign, regular type)
    case boardTowards = "board.towards"
    /// Expected  ·  used by board (LED headings) (ADR-020 addendum, S3.3)
    case boardColumnExpected = "board.column.expected"
    /// Calling points  ·  used by callingPoints (ADR-020 addendum, S3.3)
    case boardCallingPointsTitle = "board.callingPointsTitle"
    /// {min} min walk · {distance}  ·  used by stationList (ADR-020 addendum, S3.3)
    case stationWalk = "station.walk"
    /// Favourite  ·  said (spoken: "favourite") after a find row's name when the station is a saved favourite (KL, P1-C-4: its star is the filled one)
    case stationFavourite = "station.favourite"
    /// {n} m  ·  used by stationList (ADR-020 addendum, S3.3)
    case distanceMetres = "distance.metres"
    /// {n} km  ·  used by stationList (ADR-020 addendum, S3.3)
    case distanceKm = "distance.km"
    /// Bus stop  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeBus = "station.mode.bus"
    /// Tram stop  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeTram = "station.mode.tram"
    /// Underground station  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeTube = "station.mode.tube"
    /// DLR station  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeDlr = "station.mode.dlr"
    /// Elizabeth line station  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeElizabethLine = "station.mode.elizabethLine"
    /// Overground station  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeOverground = "station.mode.overground"
    /// Rail station  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeRail = "station.mode.rail"
    /// Pier  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModePier = "station.mode.pier"
    /// Cable car  ·  used by stationList (spoken mode of a find row, Change 133)
    case stationModeCableCar = "station.mode.cableCar"
    /// No stations found  ·  used by states (ADR-020 addendum, S3.3)
    case stateEmptySearch = "state.empty.search"
    /// Showing {name} for "{query}"  ·  used by states (the query read as a typo or a short name, Change 229)
    case findBestMatch = "find.bestMatch"
    /// Offline · stations only  ·  used by states (search from the app's own list; bus stops need the broker, Change 229)
    case stateOfflineStationsOnly = "state.offlineStationsOnly"
    /// Location is off, so nearby stations are not shown  ·  used by states (Near me, Change 239)
    case findNearbyNoLocation = "find.nearby.noLocation"
    /// No stations or stops found near you  ·  used by states (Near me, Change 239)
    case findNearbyNone = "find.nearby.none"
    /// Offline · nearby as of {time}  ·  used by states (Near me, Change 239)
    case findNearbyOffline = "find.nearby.offline"
    /// Offline · can't look for nearby stations  ·  used by states (Near me, Change 239)
    case findNearbyOfflineNone = "find.nearby.offlineNone"
    /// Couldn't check what's nearby  ·  used by states (Near me, Change 239)
    case findNearbyFailed = "find.nearby.failed"
    /// Refresh  ·  used by footer, states (ADR-021)
    case actionRefresh = "action.refresh"
    /// Try again  ·  used by states (ADR-021)
    case actionRetry = "action.retry"
    /// Back  ·  used by platformHero (ADR-021)
    case actionBack = "action.back"
    /// Search isn't available right now  ·  used by search (ADR-021)
    case stateSearchFailed = "state.searchFailed"
    /// Leave by {time} · {stop}  ·  used by tripNow (cycle 1 trip contract)
    case tripLeaveBy = "trip.leaveBy"
    /// Walk to {place} · {stop} · {minutes} min  ·  used by tripNow (cycle 1 trip contract)
    case tripWalkTo = "trip.walkTo"
    /// You'll make the {time} · {place}  ·  used by tripNow (cycle 1 trip contract)
    case tripWalkMakeIt = "trip.walkMakeIt"
    /// {line} in {minutes} min · {place}  ·  used by tripNow (cycle 1 trip contract)
    case tripWaitAt = "trip.waitAt"
    /// {line} Due · {place}  ·  the wait when the departure is under a minute away: the Commute list's word (KJ3, P2-T-2)
    case tripWaitAtDue = "trip.waitAt.due"
    /// Board now · {place}  ·  used by tripNow (cycle 1 trip contract)
    case tripBoardNow = "trip.boardNow"
    /// Ride to {stop} · {count} stops  ·  used by tripNow (cycle 1 trip contract)
    case tripRideTo = "trip.rideTo"
    /// Get off next stop · {stop}  ·  used by tripNow (cycle 1 trip contract)
    case tripGetOffNext = "trip.getOffNext"
    /// You got off at {stop}  ·  used by the legacy tracker's alighting banner (Change 163, R124)
    case tripGotOffAt = "trip.gotOffAt"
    /// Location is off, so tracking pauses while your phone is locked  ·  used by the trip screen's Back bar (Change 236, R96)
    case tripTrackingPausesLocked = "trip.trackingPausesLocked"
    /// Tracking stopped: location was turned off  ·  used by the trip screen's Back bar (Change 240)
    case tripLocationStopped = "trip.locationStopped"
    /// Alerts are off in Settings, so you will not be told when to get off  ·  used by the trip screen's Back bar (Change 240)
    case tripAlertsOff = "trip.alertsOff"
    /// Approximate location: this trip runs on the timetable  ·  used by the trip screen's Back bar (Change 240)
    case tripLocationApproximate = "trip.locationApproximate"
    /// Tracking was interrupted while the app was closed  ·  used by the trip screen's Back bar (Change 240)
    case tripTrackingInterrupted = "trip.trackingInterrupted"
    /// {line} · {place} · {direction} · the {time} · {minutes} min walk  ·  used by tripNow (cycle 1 trip contract)
    case tripChangeTo = "trip.changeTo"
    /// You've arrived · {stop}  ·  used by tripNow (cycle 1 trip contract)
    case tripArrived = "trip.arrived"
    /// Trip ended  ·  used by tripNow, tripFooter (cycle 1 trip contract)
    case tripEnded = "trip.ended"
    /// Trip ended, app has stopped following this trip  ·  used by tripFooter (JB, 20 Oct, decision 3: his exact words) (R55: an ended trip's state; the instruction already says
    /// "Trip ended", the footer must not repeat it)
    case tripEndedState = "trip.endedState"
    /// Trip closed  ·  used by tripNow (cycle 1 trip contract)
    case tripAbandoned = "trip.abandoned"
    /// Starting your trip…  ·  used by tripNow (cycle 1 trip contract)
    case tripStarting = "trip.starting"
    /// Delayed · last expected {time}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripDelayed = "trip.delayed"
    /// Delayed · no estimate yet  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripDelayedNoEstimate = "trip.delayedNoEstimate"
    /// Now {time}, was {was} · Hurry  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripEarlierHurry = "trip.earlierHurry"
    /// Now {time}, was {was}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripLater = "trip.later"
    /// {time} didn't show · next {next}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripGhost = "trip.ghost"
    /// This {vehicle} now ends at {stop} · next {line} in {minutes} min  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripCurtailed = "trip.curtailed"
    /// This {vehicle} no longer calls at {stop}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripSkipsYourStop = "trip.skipsYourStop"
    /// The {time} is cancelled · next {next}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripCancelled = "trip.cancelled"
    /// You'll miss the {time} · next {next} · {stop} {arrive}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripMissedConnection = "trip.missedConnection"
    /// You're on the {line}; the {plannedLine} goes to {stop}  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripWrongVehicle = "trip.wrongVehicle"
    /// You don't seem to be on the {line} {vehicle}  ·  used by tripNow (Murphy: the rider's fixes contradict the run; R171, R196) (L0)
    case tripNotOnRun = "trip.notOnRun"
    /// Now platform {point} (was {wasPoint})  ·  used by tripNow, tripVehicle (Murphy) (cycle 1 trip contract)
    case tripPlatformChange = "trip.platformChange"
    /// Underground · following the train  ·  used by tripNow (Murphy) (cycle 1 trip contract)
    case tripNoGPSUnderground = "trip.noGPSUnderground"
    /// You're on the {time}  ·  used by tripNow (Murphy, cycle 3) (cycle 1 trip contract)
    case tripFirstTrainFull = "trip.firstTrainFull"
    /// Then {line} from {stop} · {time}  ·  used by tripNow (next step) (cycle 1 trip contract)
    case tripThenLeg = "trip.thenLeg"
    /// Then you're there · {arrive}  ·  used by tripNow (next step) (cycle 1 trip contract)
    case tripThenArrive = "trip.thenArrive"
    /// On board · {line} to {stop}  ·  used by pill (cycle 1 trip contract)
    case tripPillOnBoard = "trip.pill.onBoard"
    /// Next: {line} from {stop}  ·  used by pill (cycle 1 trip contract)
    case tripPillNextLeg = "trip.pill.nextLeg"
    /// Trip in progress  ·  used by tripNow (unknown kind or missing value) (cycle 1 trip contract)
    case tripFallback = "trip.fallback"
    /// No trip in progress  ·  used by tripNow, states (cycle 1 trip contract)
    case tripNoTrip = "trip.noTrip"
    /// End this trip?  ·  used by pill, tripNow (R44, Change 125) (cycle 1 trip contract)
    case tripPillCloseConfirm = "trip.pill.closeConfirm"
    /// End trip  ·  used by pill, tripFooter (cycle 1 trip contract)
    case tripActionEnd = "trip.action.end"
    /// Keep tracking  ·  used by pill, tripNow (R44, Change 125) (cycle 1 trip contract)
    case tripActionKeep = "trip.action.keep"
    /// Couldn't start this trip  ·  used by the overlay when a tap has nothing to track (L2, never silent)
    case tripStartFailed = "trip.startFailed"
    /// OK  ·  dismisses tripStartFailed
    case tripStartFailedOK = "trip.startFailedOK"
    /// I'm on  ·  used by tripFooter (cycle 1 trip contract)
    case tripActionImOn = "trip.action.imOn"
    /// I'm still on  ·  used by the legacy tracker's alighting banner: undoes "You got off" (Change 163, R124)
    case tripActionStillOn = "trip.action.stillOn"
    /// I made it  ·  used by tripNow (proposal) (cycle 1 trip contract)
    case tripActionMadeIt = "trip.action.madeIt"
    /// Undo  ·  used by tripFooter (cycle 1 trip contract)
    case tripActionUndo = "trip.action.undo"
    /// Take it  ·  used by tripNow (proposal) (cycle 1 trip contract)
    case tripActionAccept = "trip.action.accept"
    /// Keep my plan  ·  used by tripNow (proposal) (cycle 1 trip contract)
    case tripActionDecline = "trip.action.decline"
    /// {dir} (spoken "heading {dir}, worked out by the app")  ·  used by every computed heading, italic, with the
    /// theme's arrow after it (JB 14 Oct: "*NB* [arrow]") (cycle 1 trip contract)
    case tripHeading = "trip.heading"
    /// NB (spoken "north")  ·  used by trip.heading: the computed heading as a bound abbreviation (JB 14 Oct)
    case boundN = "bound.n"
    /// NEB  ·  used by trip.heading (JB approved the in-between points, 14 Oct)
    case boundNe = "bound.ne"
    /// EB  ·  used by trip.heading
    case boundE = "bound.e"
    /// SEB  ·  used by trip.heading
    case boundSe = "bound.se"
    /// SB  ·  used by trip.heading
    case boundS = "bound.s"
    /// SWB  ·  used by trip.heading
    case boundSw = "bound.sw"
    /// WB  ·  used by trip.heading
    case boundW = "bound.w"
    /// NWB  ·  used by trip.heading
    case boundNw = "bound.nw"
    /// {sign}  ·  used by tripVehicle, direction (regular) (cycle 1 trip contract)
    case tripDirectionSign = "trip.direction.sign"
    /// N  ·  used by trip.heading (cycle 1 trip contract)
    case compassN = "compass.n"
    /// NE  ·  used by trip.heading (cycle 1 trip contract)
    case compassNe = "compass.ne"
    /// E  ·  used by trip.heading (cycle 1 trip contract)
    case compassE = "compass.e"
    /// SE  ·  used by trip.heading (cycle 1 trip contract)
    case compassSe = "compass.se"
    /// S  ·  used by trip.heading (cycle 1 trip contract)
    case compassS = "compass.s"
    /// SW  ·  used by trip.heading (cycle 1 trip contract)
    case compassSw = "compass.sw"
    /// W  ·  used by trip.heading (cycle 1 trip contract)
    case compassW = "compass.w"
    /// NW  ·  used by trip.heading (cycle 1 trip contract)
    case compassNw = "compass.nw"
    /// bus  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounBus = "trip.noun.bus"
    /// train  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounTrain = "trip.noun.train"
    /// tram  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounTram = "trip.noun.tram"
    /// boat  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounBoat = "trip.noun.boat"
    /// cabin  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounCabin = "trip.noun.cabin"
    /// service  ·  used by {vehicle} (cycle 1 trip contract)
    case tripNounService = "trip.noun.service"
    /// Stop {point}  ·  used by {place}, tripVehicle (cycle 1 trip contract)
    case tripPointStopLetter = "trip.point.stopLetter"
    /// Platform {point}  ·  used by {place}, tripVehicle (cycle 1 trip contract)
    case tripPointPlatform = "trip.point.platform"
    /// Stand {point}  ·  used by {place}, tripVehicle (cycle 1 trip contract)
    case tripPointStand = "trip.point.stand"
    /// {point}  ·  used by {place}, tripVehicle (cycle 1 trip contract)
    case tripPointPier = "trip.point.pier"
    /// This side of the road  ·  used by tripVehicle (cycle 1 trip contract)
    case tripSideThisSide = "trip.side.thisSide"
    /// Across the road  ·  used by tripVehicle (cycle 1 trip contract)
    case tripSideAcross = "trip.side.across"
    /// The 2nd {vehicle}, not the next  ·  used by tripVehicle (cycle 1 trip contract)
    case tripVehicleSecond = "trip.vehicle.second"
    /// The 3rd {vehicle}, not the next  ·  used by tripVehicle (cycle 1 trip contract)
    case tripVehicleThird = "trip.vehicle.third"
    /// Not the next {vehicle}: number {count}  ·  used by tripVehicle (cycle 1 trip contract)
    case tripVehicleNth = "trip.vehicle.nth"
    /// {lines} · either works  ·  used by tripVehicle (cycle 1 trip contract)
    case tripVehicleEitherWorks = "trip.vehicle.eitherWorks"
    /// Live  ·  used by tripFooter (cycle 1 trip contract)
    case tripFreshLive = "trip.fresh.live"
    /// Timetable  ·  used by tripFooter, tripProgress (cycle 1 trip contract)
    case tripFreshTimetable = "trip.fresh.timetable"
    /// Offline · from your GPS  ·  used by tripFooter (cycle 1 trip contract)
    case tripFreshOfflineGPS = "trip.fresh.offlineGPS"
    /// Arrive {time}  ·  used by tripETA (cycle 1 trip contract)
    case tripEta = "trip.eta"
    /// Next: {stop}  ·  used by tripNextStop (cycle 1 trip contract)
    case tripNextStop = "trip.nextStop"
    /// {count} stops  ·  used by tripProgress (cycle 1 trip contract)
    case tripStopsLeft = "trip.stopsLeft"
    /// Locked  ·  used by lock cover (cycle 1 trip contract)
    case lockLocked = "lock.locked"
    /// Hold to unlock  ·  used by lock cover (cycle 1 trip contract)
    case lockHoldToUnlock = "lock.holdToUnlock"
    /// Estimated  ·  used by tripFooter, tripProgress, tripETA (cycle 1 trip contract)
    case tripFreshEstimated = "trip.fresh.estimated"
    /// Lost track of this {vehicle} since {time}  ·  used by tripFooter (R49: the run went from fresh answers; the stops
    /// shown are the last known) (Change 125)
    case tripFreshLostTrack = "trip.fresh.lostTrack"
    /// Can't follow this {vehicle} live  ·  used by tripFooter (R53: the run's own calls were refused, not unreachable,
    /// and nothing live replaced them) (Change 134)
    case tripFreshCannotFollow = "trip.fresh.cannotFollow"
    /// On the {line} towards {towards}  ·  used by tripNow (alighting stop unknown) (cycle 1 trip contract)
    case tripRideTowards = "trip.rideTowards"
    /// On board · {line} towards {towards}  ·  used by pill (alighting stop unknown) (cycle 1 trip contract)
    case tripPillOnBoardTowards = "trip.pill.onBoardTowards"
    /// On board · {line} to {stop} · {direction}  ·  used by pill when the leg's direction is known (R265)
    case tripPillOnBoardDirection = "trip.pill.onBoardDirection"
    /// On board · {line} towards {towards} · {direction}  ·  used by pill (alighting stop unknown) when the direction is known (R265)
    case tripPillOnBoardTowardsDirection = "trip.pill.onBoardTowardsDirection"
    /// Opens your trip  ·  used by pill (accessibility hint) (cycle 1 trip contract)
    case tripPillHint = "trip.pill.hint"
    /// Close trip  ·  used by pill (close button) (cycle 1 trip contract)
    case tripPillCloseLabel = "trip.pill.closeLabel"
    /// Trip  ·  used by trip screen title (cycle 1 trip contract)
    case tripTitle = "trip.title"
    /// Unlock  ·  used by lock cover (VoiceOver action) (cycle 1 trip contract)
    case lockUnlockAction = "lock.unlockAction"
    /// Unlocked  ·  used by lock cover (announcement) (cycle 1 trip contract)
    case lockUnlocked = "lock.unlocked"
    /// Locked · hold the lock to unlock  ·  used by pill, tab bar, actions while locked (cycle 1 trip contract)
    case lockInertHint = "lock.inertHint"
    /// Lock screen  ·  used by the lock control in the new Board's and the trip screen's top bar (G4, JB 20 Oct 21:5x)
    case lockLockScreen = "lock.lockScreen"
    /// Screen locked  ·  what VoiceOver says for the new layer's lock control while locked (G4 7C, JB 21 Oct 00:1x: "USE \"SCREEN LOCKED\"")
    case lockScreenLocked = "lock.screenLocked"
    /// {time} didn't show  ·  used by tripNow (Murphy, no next departure) (PR-A3)
    case tripGhostNoNext = "trip.ghostNoNext"
    /// The {time} is cancelled  ·  used by tripNow (Murphy, no next departure) (PR-A3)
    case tripCancelledNoNext = "trip.cancelledNoNext"
    /// This {vehicle} now ends at {stop}  ·  used by tripNow (Murphy, no next departure) (PR-A3)
    case tripCurtailedNoNext = "trip.curtailedNoNext"
    /// Did you get on the {time}?  ·  used by tripNow (Murphy: the run left, no evidence the rider is on it) (PR-A3)
    case tripDidYouBoard = "trip.didYouBoard"
    /// Trip in progress · Open  ·  used by the legacy screen that started a trip, before boarding (wiring PR) (PR-A3)
    case tripInProgressOpen = "trip.inProgressOpen"
    /// {stop}, passed  ·  used by stop status in tripProgress (PR-A3 for PR-B)
    case tripStopPassed = "trip.stop.passed"
    /// {stop}, at this stop  ·  used by stop status in tripProgress (PR-A3 for PR-B)
    case tripStopCurrent = "trip.stop.current"
    /// {stop}, next  ·  used by stop status in tripProgress (PR-A3 for PR-B)
    case tripStopNext = "trip.stop.next"
    /// {stop}, to come  ·  used by stop status in tripProgress (PR-A3 for PR-B)
    case tripStopUpcoming = "trip.stop.upcoming"
    /// {stop}, not calling  ·  used by stop status in tripProgress (PR-A3 for PR-B)
    case tripStopSkipped = "trip.stop.skipped"
    /// Next stop  ·  used by tripProgress when a stop name is an unresolved code (J7)
    case tripStopUnknown = "trip.stop.unknown"
    /// You board here  ·  used by boarding-stop marker in tripProgress (PR-A3 for PR-B)
    case tripMarkerBoard = "trip.marker.board"
    /// You get off here  ·  used by alighting-stop marker in tripProgress (PR-A3 for PR-B)
    case tripMarkerAlight = "trip.marker.alight"
    /// Leg {n} of {m}  ·  used by tripHeader (PR-A3 for PR-B)
    case tripLegOf = "trip.legOf"
    /// Towards {place}  ·  used by a stop's expanded panel: where the vehicle is heading (Change 231)
    case tripStopDetailTowards = "trip.stopDetail.towards"
    /// Served by {vehicle} {lines}  ·  ("Served by bus 486"; the vehicle word follows the leg's mode) used by a stop's expanded panel: the lines the data says call here (Change 231)
    case tripStopDetailServedBy = "trip.stopDetail.servedBy"
    /// Departs {time}  ·  used by a stop's expanded panel: the boarding stop's time (Change 231)
    case tripStopDetailDeparts = "trip.stopDetail.departs"
    /// Arrives {time}  ·  used by a stop's expanded panel: a stop still to come (Change 231)
    case tripStopDetailArrives = "trip.stopDetail.arrives"
    /// Called at {time}  ·  used by a stop's expanded panel: a stop already passed (Change 231)
    case tripStopDetailCalled = "trip.stopDetail.called"
    /// No more details for this stop yet  ·  used by a stop's expanded panel when the data has nothing beyond the name and time (Change 231)
    case tripStopDetailNothingMore = "trip.stopDetail.nothingMore"
    /// Show stop details  ·  used by hint on a collapsed stop row (Change 231)
    case tripStopDetailShow = "trip.stopDetail.show"
    /// Hide stop details  ·  used by hint on an expanded stop row (Change 231)
    case tripStopDetailHide = "trip.stopDetail.hide"
    /// Expanded  ·  used by state of an expanded stop row (Change 231)
    case tripStopDetailOpen = "trip.stopDetail.open"
    /// Collapsed  ·  used by state of a collapsed stop row (Change 231)
    case tripStopDetailClosed = "trip.stopDetail.closed"

    /// now  ·  used by the Line rail on the station or action node (P1, Line)
    case lineNow = "line.now"
    /// here  ·  used by the Line rail on the platform or stop node (P1, Line)
    case lineHere = "line.here"
    /// you are here  ·  used by the Line rider's dot (P1, Line)
    case lineYouAreHere = "line.youAreHere"
    /// arrive  ·  used by the Line rail under the arrival time (P1, Line)
    case lineArrive = "line.arrive"
    /// leave  ·  used by the Line rail under a departure time (P1, Line)
    case lineLeave = "line.leave"
    /// left  ·  used by the Line rail under a past departure time (on board) (J6)
    case lineLeft = "line.left"
    /// Other platform  ·  used by the Line platform board, card heading at a station (P1, Line)
    case lineOtherPlatform = "line.otherPlatform"
    /// Other stop  ·  used by the Line platform board, card heading at a bus stop or pier (P1, Line)
    case lineOtherStop = "line.otherStop"
    /// Other platform or stop  ·  used by the Line platform board, card heading at a hub (P1, Line)
    case lineOtherPlatformOrStop = "line.otherPlatformOrStop"
    /// Next three trains  ·  used by the Line platform board, list heading for trains (P1, Line)
    case lineNextThreeTrains = "line.nextThreeTrains"
    /// Next three buses  ·  used by the Line platform board, list heading for buses (P1, Line)
    case lineNextThreeBuses = "line.nextThreeBuses"
    /// Next three services  ·  used by the Line platform board, list heading for trams, boats and other services (P1, Line)
    case lineNextThreeServices = "line.nextThreeServices"
    /// Platform changes appear here first  ·  used by the Line platform board footer note (P1, Line)
    case linePlatformChangesHere = "line.platformChangesHere"
    /// then {place}  ·  used by Line, what follows an arrival node (P1, Line)
    case lineThen = "line.then"
    /// ·  ·  used by Line, between two parts of one line (Next: Greenwich, then the stops left) (P1, Line)
    case lineSeparator = "line.separator"
    /// —  ·  used by the Line rail, a stop with no time (P1, Line)
    case lineNoTime = "line.noTime"
    /// Look  ·  used by the Settings › How it looks row and the Look page title (Change 217)
    case lookTitle = "look.title"
    /// {template} · {theme}  ·  used by the Look row's value and the fallback lines (Change 217)
    case lookSummary = "look.summary"
    /// Template  ·  used by the Look page, template picker header (Change 217)
    case lookTemplateHeader = "look.template.header"
    /// Theme  ·  used by the Look page, theme picker header (Change 217)
    case lookThemeHeader = "look.theme.header"
    /// Commuter  ·  used by the template picker, the default template (Change 217)
    case lookTemplateCommuter = "look.template.commuter"
    /// Line  ·  used by the template picker, the line diagram template (Change 217)
    case lookTemplateLine = "look.template.line"
    /// Traveler  ·  used by the template picker, the map-first template (offered once registered) (Change 217)
    case lookTemplateTraveler = "look.template.traveler"
    /// Wayfinder  ·  used by the theme picker (Change 217)
    case lookThemeWayfinder = "look.theme.wayfinder"
    /// Wireframe (test)  ·  used by the theme picker, DEBUG builds only (the QA skin) (Change 217)
    case lookThemeWireframe = "look.theme.wireframe"
    /// Convoy  ·  used by the theme picker (Change 217)
    case lookThemeConvoy = "look.theme.convoy"
    /// Grid  ·  used by the theme picker (Change 217)
    case lookThemeGrid = "look.theme.grid"
    /// Light only  ·  used by the theme picker, a theme drawn light in both modes (Change 217)
    case lookAppearanceLightOnly = "look.appearance.lightOnly"
    /// Dark only  ·  used by the theme picker, a theme drawn dark in both modes (Change 217)
    case lookAppearanceDarkOnly = "look.appearance.darkOnly"
    /// Light and dark  ·  used by the theme picker, a theme with Day and Night forms (Change 217)
    case lookAppearanceBoth = "look.appearance.both"
    /// Preview  ·  used by the Look page, preview card header (Change 217)
    case lookPreviewHeader = "look.preview.header"
    /// Sample departures, not live  ·  used by the Look page, under the preview card (Change 217)
    case lookPreviewSample = "look.preview.sample"
    /// Preview of {look}, sample departures, not live  ·  used by VoiceOver label of the preview card (Change 217)
    case lookPreviewSpoken = "look.preview.voice"
    /// {name}, template  ·  used by VoiceOver label of a template option (Change 217)
    case lookSpokenTemplate = "look.voice.template"
    /// {name}, theme, {appearance}  ·  used by VoiceOver label of a theme option (Change 217)
    case lookSpokenTheme = "look.voice.theme"
    /// Changes to template, theme and glyph colours apply at once.  ·  used by the Look page footer (Change 295)
    case lookAppliesNow = "look.appliesNow"
    /// Classic starts next time you open the app.  ·  used by the Look page footer, Classic chosen in a new-screens run (Change 295)
    case lookAppliesClassicNext = "look.applies.classicNext"
    /// The new screens come back next time you open the app.  ·  used by the Look page footer, a template chosen in a Classic run (Change 295)
    case lookAppliesLeaveClassicNext = "look.applies.leaveClassicNext"
    /// Glyph colours  ·  used by the Look page, glyph colour section header (Change 262)
    case lookGlyphHeader = "look.glyph.header"
    /// Theme  ·  used by the Look page, the default glyph colour option (Change 262)
    case lookGlyphTheme = "look.glyph.theme"
    /// Glyphs and line badges use the theme's colours  ·  used by the Look page, under the Theme glyph option (Change 262)
    case lookGlyphThemeDetail = "look.glyph.theme.detail"
    /// Standard  ·  used by the Look page, the official glyph colour option (Change 262)
    case lookGlyphStandard = "look.glyph.standard"
    /// Official colours: red bus, each line in its own  ·  used by the Look page, under the Standard glyph option (Change 262)
    case lookGlyphStandardDetail = "look.glyph.standard.detail"
    /// {name}, glyph colours. {detail}  ·  used by VoiceOver on a glyph colour option (Change 262)
    case lookGlyphSpoken = "look.glyph.voice"
    /// High Contrast always uses the theme's own colours.  ·  used by the Look page, under the glyph colour options (Change 262, 295)
    case lookGlyphFooter = "look.glyph.footer"
    /// The look applies to the new screens. Turn on New Board or New Trip in Labs to see it.  ·  used by the Look page, while New Board and New Trip are both off (Change 217)
    case lookNewScreensOnly = "look.newScreensOnly"
    /// Safe mode is on, so this run uses the default look.  ·  used by the Look page, during a -themeSafeMode run (Change 217)
    case lookSafeMode = "look.safeMode"
    /// Your saved look isn't available in this version, so {look} is shown.  ·  used by the Look page, saved look unknown or unreadable (R326, R328) (Change 217)
    case lookFallbackSaved = "look.fallback.saved"
    /// {theme} isn't ready for {template} yet, so {chosen} is chosen.  ·  used by the Look page, a pair not built (R327, R329) (Change 217)
    case lookFallbackNotBuilt = "look.fallback.notBuilt"
    /// Classic  ·  used by the template picker, the original screens, listed last (Change 222)
    case lookTemplateClassic = "look.template.classic"
    /// The original screens  ·  used by the template picker, under Classic (Change 222)
    case lookClassicDetail = "look.classic.detail"
    /// Classic, template, the original screens  ·  used by VoiceOver label of the Classic option (Change 222)
    case lookSpokenClassic = "look.voice.classic"
    /// Classic uses the original look.  ·  used by the Look page footer while Classic is chosen (the theme list is hidden) (Change 222)
    case lookClassicNote = "look.classic.note"
    /// Classic uses the original look, except {screens}, turned on in Labs.  ·  used by the Look page footer, Classic chosen with a new screen turned on in Labs (Change 222)
    case lookClassicExcept = "look.classic.except"
    /// Uses this look: {themed}. Not themed yet: {rest}.  ·  used by the Look page footer, which screens the look reaches and which are not themed yet (Change 222)
    case lookScreensThemed = "look.screens.themed"
    /// Uses this look: {themed}.  ·  used by the Look page footer, once every screen is themed (Change 222)
    case lookScreensAllThemed = "look.screens.allThemed"
    /// {first} and {last}  ·  used by the Look page footer, joining screen names (Change 222)
    case lookListAnd = "look.list.and"
    /// Board  ·  used by the Look page footer, the Board screens (Change 222)
    case lookScreenNewBoard = "look.screen.newBoard"
    /// Navigation  ·  used by the Look page footer, the tab bar and navigation (Change 222)
    case lookScreenNewNavigation = "look.screen.newNavigation"
    /// Trip  ·  used by the Look page footer, the trip screens (Change 222)
    case lookScreenNewTrip = "look.screen.newTrip"
    /// Near Me  ·  used by the Look page footer, Near Me (Change 222)
    case lookScreenNewNearMe = "look.screen.newNearMe"
    /// Planner  ·  used by the Look page footer, the Planner (Change 222)
    case lookScreenNewPlanner = "look.screen.newPlanner"
    /// Commute  ·  used by the Look page footer, the Commute tab (Change 222)
    case lookScreenNewCommute = "look.screen.newCommute"
    /// Settings  ·  used by the Look page footer, Settings (Change 222)
    case lookScreenNewSettings = "look.screen.newSettings"
    /// TO WORK  ·  used by the Commute header chip, going to work (Change 166)
    case journeyChipToWork = "journey.chip.toWork"
    /// HOME  ·  used by the Commute header chip, going home (Change 166)
    case journeyChipHome = "journey.chip.home"
    /// ONE-OFF TRIP  ·  used by the Commute header chip, a detour or a this-trip-only route (Change 166)
    case journeyChipOneOff = "journey.chip.oneOff"
    /// One-off trip  ·  used by the Commute header reason, a detour (Change 166)
    case journeyReasonDetour = "journey.reason.detour"
    /// Just this trip  ·  used by the Commute header reason, a this-trip-only route (Change 158/166)
    case journeyReasonThisTripOnly = "journey.reason.thisTripOnly"
    /// Switch to going home  ·  used by the Commute header flip button (Change 166)
    case journeyEndFlipToHome = "journey.end.flipToHome"
    /// Switch to going to work  ·  used by the Commute header flip button (Change 166)
    case journeyEndFlipToWork = "journey.end.flipToWork"
    /// End this one-off trip  ·  used by the Commute header X on a detour (Change 166)
    case journeyEndDetour = "journey.end.detour"
    /// End this one-off trip  ·  used by the Commute header X on a this-trip-only route (Change 158/166)
    case journeyEndThisTripOnly = "journey.end.thisTripOnly"
    /// End this one-off trip  ·  used by the Commute header X on a this-trip-only route made on a detour (Change 158/166)
    case journeyEndThisTripOnlyToDetour = "journey.end.thisTripOnlyToDetour"
    /// Your morning route  ·  used by the journey card source label (Change 166)
    case journeySourceSavedMorning = "journey.source.savedMorning"
    /// Your evening route  ·  used by the journey card source label (Change 166)
    case journeySourceSavedEvening = "journey.source.savedEvening"
    /// Your morning route, reversed  ·  used by the journey card source label (Change 166)
    case journeySourceMorningReversed = "journey.source.morningReversed"
    /// Picked for this trip  ·  used by the journey card source label, picked or built for this trip (Change 166)
    case journeySourcePickedForTrip = "journey.source.pickedForTrip"
    /// TfL's fastest  ·  used by the journey card source label, nothing chosen (Change 166, R103)
    case journeySourceTflFastest = "journey.source.tflFastest"
    /// TfL's fastest · your pick can't be planned now  ·  used by the journey card source label, the chosen route could not be planned (Change 158/166, R103)
    case journeySourceTflFastestInstead = "journey.source.tflFastestInstead"
    /// Planning your route…  ·  used by the journey card source label while the chosen route is planned (review of #220)
    case journeySourcePlanning = "journey.source.planning"
    /// Going somewhere else today?  ·  used by the Commute screen's elsewhere button, 04:00-16:59 London (Change 169, R101)
    case commuteElsewhereToday = "commute.elsewhere.today"
    /// Going somewhere else tonight?  ·  used by the Commute screen's elsewhere button, 17:00-03:59 London (Change 169, R101)
    case commuteElsewhereTonight = "commute.elsewhere.tonight"
    /// Leave {place}  ·  used by the Leave-by hero place line (Change 158/166)
    case journeyHeroLeave = "journey.hero.leave"
    /// Arrive {place} {time}  ·  used by the Leave-by hero arrival line (Change 158/166)
    case journeyHeroArrive = "journey.hero.arrive"
    /// Arrive {place} about {time}  ·  used by the Leave-by hero arrival line, approximate (Change 158/166)
    case journeyHeroArriveAbout = "journey.hero.arriveAbout"
    /// {origin} to {destination}  ·  used by the journey screen title (Change 166)
    case journeyTrackerTitle = "journey.tracker.title"
    /// Can't plan this trip right now  ·  used by the Leave-by hero when the planner failed (Change 187, R26)
    case leaveByCantPlanTitle = "leaveBy.cantPlan.title"
    /// The journey planner isn't answering.  ·  used by the Leave-by hero when the planner failed (Change 187, R26)
    case leaveByCantPlanDetail = "leaveBy.cantPlan.detail"
    /// The planner last answered at {time}.  ·  used by the Leave-by hero when the planner failed within the hour of its last answer (Change 187, R26)
    case leaveByCantPlanLastPlan = "leaveBy.cantPlan.lastPlan"
    /// The board below is live.  ·  used by the Leave-by hero when the planner failed, only while the board is live (Change 187, R26)
    case leaveByCantPlanBoardLive = "leaveBy.cantPlan.boardLive"
    /// Leave by  ·  used by the Commute hero's label over the time to leave (Change 237)
    case commuteHeroLeaveBy = "commute.hero.leaveBy"
    /// Leave now  ·  used by the Commute hero when it is time to go (Change 237)
    case commuteHeroLeaveNow = "commute.hero.leaveNow"
    /// Board now  ·  used by the Commute hero and a row, at the stop with it due (Change 237)
    case commuteHeroBoardNow = "commute.hero.boardNow"
    /// Wait at the stop  ·  used by the Commute hero and a row, at the stop with time to spare (Change 237)
    case commuteHeroWait = "commute.hero.wait"
    /// Departs  ·  used by the Commute hero's label when no walk time is known (Change 237)
    case commuteHeroDeparts = "commute.hero.departs"
    /// By the timetable  ·  used by the Commute hero when the plan's ride is not on the live board (Change 237)
    case commuteHeroPlannedLabel = "commute.hero.plannedLabel"
    /// {line} at {time}, by the timetable  ·  used by the Commute hero's detail for the plan's ride by the timetable (Change 237)
    case commuteHeroPlanned = "commute.hero.planned"
    /// {line}: every planned time has passed  ·  used by the Commute hero when the plan's times have all gone (Change 237)
    case commuteHeroPlannedPassed = "commute.hero.plannedPassed"
    /// {line} at {time}, by the timetable. Can't tell from the signs which train goes your way  ·  used by the Commute hero when trains on the plan's line are on the board but their sign can't be judged against the leg (Change 299)
    case commuteHeroSignUnjudged = "commute.hero.signUnjudged"
    /// {line}: every planned time has passed. Can't tell from the signs which train goes your way  ·  as commuteHeroSignUnjudged once every planned time has gone (Change 299)
    case commuteHeroSignUnjudgedPassed = "commute.hero.signUnjudgedPassed"
    /// Nothing to catch for this route  ·  used by the Commute hero with no plan to point at (Change 237)
    case commuteHeroNothing = "commute.hero.nothing"
    /// No journey found for this trip  ·  used by the Commute hero when the planner says there is no journey (422 no_journey) (Change 237)
    case commuteNoJourney = "commute.noJourney"
    /// Leave by {time}  ·  used by a Commute departure row's reach (Change 237)
    case commuteRowLeaveBy = "commute.row.leaveBy"
    /// Leave now  ·  used by a Commute departure row's reach (Change 237)
    case commuteRowLeaveNow = "commute.row.leaveNow"
    /// Too tight from here  ·  used by a Commute departure row's reach (Change 237)
    case commuteRowTooTight = "commute.row.tooTight"
    /// Leaves before you get there  ·  used by a Commute departure row on a later leg's board (Change 237)
    case commuteRowBeforeArrival = "commute.row.beforeArrival"
    /// Route planned {age} ago  ·  used by the Commute screen's plan line when the plan is not live (Change 237)
    case commutePlanAge = "commute.planAge"
    /// This stop's board isn't available  ·  used by the Commute screen's state line when the board was refused (not a network fault) (Change 237)
    case commuteBoardRefused = "commute.boardRefused"
    /// Next departures  ·  used by the Commute screen's departures heading (Change 237)
    case commuteDeparturesTitle = "commute.departures.title"
    /// Every departure from this stop · none tied to your route  ·  used by the Commute screen when no departure matches the plan (Change 237)
    case commuteDeparturesAll = "commute.departures.all"
    /// Track  ·  used by a Commute departure row's Track control (Change 237)
    case commuteTrack = "commute.track"
    /// Choose another journey  ·  used by the Commute journey card's control (Change 237)
    case commuteChooseJourney = "commute.chooseJourney"
    /// Set Home and Work  ·  used by the Commute setup screen's control (Change 237)
    case commuteEditPlaces = "commute.editPlaces"
    /// Walk  ·  used by a walking leg on the Commute journey card (Change 237)
    case commuteLegWalk = "commute.leg.walk"
    /// {minutes} min · {changes}  ·  used by the Commute journey card's summary (Change 237)
    case commuteRouteSummary = "commute.route.summary"

    /// From your GPS, {age} ago  ·  used by the map's position line, while a fresh fix places the vehicle (ADR-033, spec 11.1 rule 2)
    case mapSourceGPS = "map.source.gps"
    /// Held at your last GPS fix, {age} ago  ·  used by the map's position line, while the vehicle is held at the last good fix
    case mapSourceHeld = "map.source.held"
    /// From your GPS, held at the next stop the list shows  ·  used by the map's position line, while the glyph is held at the list's next stop (the rider's fix is ahead of the list)
    case mapSourceListHold = "map.source.listHold"
    /// Carried on from your last GPS fix, {age} ago  ·  used by the map's position line, for a train carried through a tunnel
    case mapSourceCarried = "map.source.carried"
    /// Estimated from TfL's times  ·  used by the map's position line, when TfL's predictions place the vehicle
    case mapSourceTfL = "map.source.tfl"
    case mapSourceRail = "map.source.rail"
    /// Estimated from the time due  ·  used by the map's position line, when only the time due places the vehicle
    case mapSourceDue = "map.source.due"
    /// Position not known  ·  used by the map's position line, when the vehicle cannot be placed
    case mapSourceNone = "map.source.none"
    /// Last answer {age} ago  ·  used by the map's second line, when the trip's data is not live
    case mapDataAge = "map.dataAge"
    /// Out of date: last answer {age} ago, position estimated  ·  used by the map's amber notice, when the coming vehicle's data is over three minutes old (Defect V)
    case mapVehicleStale = "map.vehicle.stale"
    /// bus  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleBus = "map.vehicle.bus"
    /// tram  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleTram = "map.vehicle.tram"
    /// boat  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleBoat = "map.vehicle.boat"
    /// cable car  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleCableCar = "map.vehicle.cableCar"
    /// train  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleTrain = "map.vehicle.train"
    /// vehicle  ·  what the map's pop-up calls the coming vehicle (Defect V)
    case mapVehicleGeneric = "map.vehicle.generic"
    /// The {vehicle} shows past your stop  ·  used by the map's pop-up, when the coming vehicle is more than 5 m past the boarding stop (Defect V)
    case mapPassedPrompt = "map.passed.prompt"
    /// Continue to track  ·  used by the map's past-your-stop pop-up (Defect V)
    case mapPassedContinue = "map.passed.continue"
    /// Show next approaching {vehicle}  ·  used by the map's past-your-stop pop-up (Defect V)
    case mapPassedNext = "map.passed.next"
    /// Stop showing {vehicle}  ·  used by the map's past-your-stop pop-up (Defect V)
    case mapPassedStop = "map.passed.stop"
    /// Re-centre  ·  used by the map's Re-centre button, while following is paused
    case mapRecentre = "map.recentre"
    /// Map of your trip  ·  used by the map's accessibility label
    case mapLabel = "map.label"
    /// Map not available for this leg  ·  used by the map host, when the leg has no line to draw
    case mapUnavailable = "map.unavailable"
    /// Line drawn between the stops  ·  used by the map's note when no route geometry exists
    case mapChords = "map.chords"
    /// Location has not been asked for  ·  used by the map, why the rider's dot is not shown
    case mapRiderNotAsked = "map.rider.notAsked"
    /// Location is off for this app  ·  used by the map, why the rider's dot is not shown
    case mapRiderDenied = "map.rider.denied"
    /// Location is restricted on this phone  ·  used by the map, why the rider's dot is not shown
    case mapRiderRestricted = "map.rider.restricted"
    /// Precise Location is off, so your dot is not shown  ·  used by the map, why the rider's dot is not shown
    case mapRiderApproximate = "map.rider.approximate"
    /// Waiting for a GPS fix  ·  used by the map, why the rider's dot is not shown
    case mapRiderNoFix = "map.rider.noFix"
    /// Your last GPS fix is too old to show  ·  used by the map, why the rider's dot is not shown
    case mapRiderStale = "map.rider.stale"

    // Change 252b (lane N): the Near me screen, appended as a block to keep rebases easy.
    /// Stations  ·  used by the Stations screen title (Near me, Change 252b)
    case nearMeTitle = "nearMe.title"
    /// Map  ·  used by the Map / List toggle (Near me, Change 252b)
    case nearMeToggleMap = "nearMe.toggle.map"
    /// List  ·  used by the Map / List toggle (Near me, Change 252b)
    case nearMeToggleList = "nearMe.toggle.list"
    /// Search this area  ·  used by the map's search-here button (Near me, Change 252b)
    case nearMeSearchHere = "nearMe.searchHere"
    /// Centre on my location  ·  used by the map's locate button (Near me, Change 252b)
    case nearMeLocate = "nearMe.locate"
    /// Stations near the dropped pin  ·  used by the dropped-pin banner (Near me, Change 252b)
    case nearMePinBanner = "nearMe.pin.banner"
    /// Back to stations near you  ·  used by the dropped-pin banner (Near me, Change 252b)
    case nearMePinBack = "nearMe.pin.back"
    /// Finding stations near you  ·  used by the status capsule (Near me, Change 252b)
    case nearMeStatusFinding = "nearMe.status.finding"
    /// Updating stations near you  ·  used by the status capsule (Near me, Change 252b)
    case nearMeStatusUpdating = "nearMe.status.updating"
    /// Finding stations near the pin  ·  used by the status capsule (Near me, Change 252b)
    case nearMeStatusFindingPin = "nearMe.status.findingPin"
    /// Turn on Location to see stations near you  ·  used by the status capsule; tapping opens Settings (Near me, Change 252b)
    case nearMeStatusNoLocation = "nearMe.status.noLocation"
    /// Couldn't load stations. Try again.  ·  used by the status capsule (Near me, Change 252b)
    case nearMeStatusFailed = "nearMe.status.failed"
    /// Search for a station above, or turn on Location.  ·  used by the empty card (Near me, Change 252b)
    case nearMeCardEmpty = "nearMe.card.empty"
    /// No stations within {radius} m  ·  used by the empty card (Near me, Change 252b)
    case nearMeCardNone = "nearMe.card.none"
    // M0-FIX3 (Change 300, P2-S-1): the empty map panel with Location on never says "turn on Location".
    /// Search for a station above.  ·  used by the empty map panel when Location is on and there is nothing to pick
    case nearMeCardSearchOnly = "nearMe.card.searchOnly"
    /// Tap a station on the map.  ·  used by the empty map panel when stations are on the map but none is selected
    case nearMeCardPick = "nearMe.card.pick"
    /// No {modes} stops on the map.  ·  used by the empty map panel when the filter's places are all off the map
    case nearMeCardNoneOnMap = "nearMe.card.noneOnMap"
    /// No stops on the map.  ·  as above with no mode filter on
    case nearMeCardNoneOnMapAny = "nearMe.card.noneOnMapAny"
    /// Nearest: {name}, {n} min  ·  the empty map panel's tap to show the nearest place
    case nearMeCardNearest = "nearMe.card.nearest"
    /// Nearest: {name}  ·  as above when no walk time is known
    case nearMeCardNearestNoWalk = "nearMe.card.nearestNoWalk"
    /// No regular buses  ·  used by a bus stop the latest answer lists with no routes (event-day stop, K24)
    case nearMeNoRegularBuses = "nearMe.noRegularBuses"
    /// {n} min  ·  used by a station's walk time (Near me, Change 252b)
    case nearMeWalk = "nearMe.walk"
    /// walk · {distance}  ·  used by a station's walk time (Near me, Change 252b)
    case nearMeWalkDistance = "nearMe.walkDistance"
    /// from pin · {distance}  ·  used by a station's distance from the dropped pin (Near me, Change 252b)
    case nearMeFromPin = "nearMe.fromPin"
    /// Saved  ·  used by the list sections (Near me, Change 252b)
    case nearMeSectionSaved = "nearMe.section.saved"
    /// Near you  ·  used by the list sections (Near me, Change 252b)
    case nearMeSectionNear = "nearMe.section.near"
    /// Near the pin  ·  used by the list sections (Near me, Change 252b)
    case nearMeSectionPin = "nearMe.section.pin"
    /// Loading departures  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesLoading = "nearMe.departures.loading"
    /// No live departures right now  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesNone = "nearMe.departures.none"
    /// No live departures from this stop right now  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesNoneStop = "nearMe.departures.noneStop"
    /// Couldn't refresh departures · as of {time}  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesStale = "nearMe.departures.stale"
    /// Departures unavailable  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesUnavailable = "nearMe.departures.unavailable"
    /// National Rail times unavailable  ·  used by the card's notes (Near me, Change 252b)
    case nearMeDeparturesRailUnavailable = "nearMe.departures.railUnavailable"
    /// Open departure board  ·  used by the card's button (Near me, Change 252b)
    case nearMeOpenBoard = "nearMe.openBoard"
    /// Home  ·  used by the card's detour button (Near me, Change 252b)
    case nearMeHome = "nearMe.home"
    /// Work  ·  used by the card's detour button (Near me, Change 252b)
    case nearMeWork = "nearMe.work"
    /// Bus stop  ·  used by the card's kind label (Near me, Change 252b)
    case nearMeKindBusStop = "nearMe.kind.busStop"
    /// Bus station  ·  used by the card's kind label (Near me, Change 252b)
    case nearMeKindBusStation = "nearMe.kind.busStation"
    /// Pier  ·  used by the card's kind label (Near me, Change 252b)
    case nearMeKindPier = "nearMe.kind.pier"
    /// Lines: {lines}  ·  used by the card's line chips (Near me, Change 252b)
    case nearMeLines = "nearMe.lines"
    /// Stations map  ·  used by the map's accessibility label (Near me, Change 252b)
    case nearMeMapLabel = "nearMe.map.label"
    /// Your location  ·  used by the rider marker (Near me, Change 252b)
    case nearMeYou = "nearMe.you"
    /// Dropped pin  ·  used by the dropped pin marker (Near me, Change 252b)
    case nearMeDropped = "nearMe.dropped"
    /// {name}, {minutes} minutes walk  ·  used by a station marker (Near me, Change 252b)
    case nearMeMarkerLabel = "nearMe.marker.label"
    /// {notice}  ·  used by the card's notes (the broker's own words about times it could not fetch, R208)
    case nearMeDeparturesNotice = "nearMe.departures.notice"
    /// {text}  ·  used by the list section for a list that is only where stations were last found (R284)
    case nearMeSectionLastFound = "nearMe.section.lastFound"
    /// Remove  ·  used by the saved list's swipe action (Near me, Change 252b)
    case nearMeRemoveSaved = "nearMe.removeSaved"
    // KF (JB 21 Oct): the mode filter pills under the Stations search box.
    /// Filter by mode  ·  used by the Stations filter row (its group label)
    case nearMeFilterGroup = "nearMe.filter.group"
    /// Bus  ·  used by the Stations filter pill
    case nearMeFilterBus = "nearMe.filter.bus"
    /// Rail  ·  used by the Stations filter pill
    case nearMeFilterRail = "nearMe.filter.rail"
    /// Underground  ·  used by the Stations filter pill
    case nearMeFilterTube = "nearMe.filter.tube"
    /// Ferry  ·  used by the Stations filter pill
    case nearMeFilterFerry = "nearMe.filter.ferry"
    /// Overground  ·  used by the Stations filter pill
    case nearMeFilterOverground = "nearMe.filter.overground"
    /// Elizabeth line  ·  used by the Stations filter pill
    case nearMeFilterElizabethLine = "nearMe.filter.elizabethLine"
    /// DLR  ·  used by the Stations filter pill
    case nearMeFilterDlr = "nearMe.filter.dlr"
    /// Tram  ·  used by the Stations filter pill
    case nearMeFilterTram = "nearMe.filter.tram"
    /// Cable car  ·  used by the Stations filter pill
    case nearMeFilterCableCar = "nearMe.filter.cableCar"
    /// Clear filters  ·  used by the empty state of the Stations filter
    case nearMeFilterClear = "nearMe.filter.clear"
    /// No {modes} stops nearby  ·  used by the empty state of the Stations filter (map and list)
    case nearMeFilterEmpty = "nearMe.filter.empty"
    /// No {modes} stops match this search  ·  used by the empty state of the Stations filter (search results)
    case nearMeFilterEmptySearch = "nearMe.filter.emptySearch"
    /// The new Station Board, Trip, Commute and Near me are on by default. Turn one off to go back.  ·  used by the Settings Labs section footer (JB, 20 Oct, decision 7)
    case settingsLabsFooter = "settings.labsFooter"
    /// Choose this journey  ·  used by journey preview primary action (J13)
    case journeyChooseThis = "journey.choose.this"
    /// I'm on board, start trip  ·  used by journey preview start action (J1)
    case journeyStartOnBoard = "journey.start.onBoard"
    /// Looks like you're at the station — start your trip?  ·  proximity prompt title (J1)
    case journeyStartPrompt = "journey.start.prompt"
    /// Start  ·  proximity prompt confirm (J1)
    case journeyStartPromptConfirm = "journey.start.prompt.confirm"
    /// Not now  ·  proximity prompt dismiss (J1)
    case journeyStartPromptNotNow = "journey.start.prompt.notNow"
    /// Walk {minutes} min to {place}  ·  used by journey detail panel walk row (J8, Change 351)
    case journeyWalkLeg = "journey.walkLeg"

    /// The catalogue entry for `variant`, or the full wording when that variant is missing, or the
    /// key itself when the catalogue has nothing (visible in the UI and caught by the tests).
    public func text(_ variant: CopyVariant = .full, _ values: [String: String] = [:]) -> String {
        var out = Self.lookup(rawValue, variant)
        // F1: one stop is singular ("1 stop", "1 stop to go"); every "{count} stops" wording shares this rule.
        if values["count"] == "1" { out = out.replacingOccurrences(of: "{count} stops", with: "{count} stop") }
        for (name, value) in values { out = out.replacingOccurrences(of: "{\(name)}", with: value) }
        return out
    }

    /// Names of the `{placeholders}` in the `variant` wording, in order of appearance.
    public func placeholders(_ variant: CopyVariant = .full) -> [String] {
        let text = Self.lookup(rawValue, variant)
        var names: [String] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            names.append(String(rest[rest.index(after: open)..<close]))
            rest = rest[rest.index(after: close)...]
        }
        return names
    }

    private static func lookup(_ key: String, _ variant: CopyVariant) -> String {
        // The words are generated into Swift (Tools/gen_copy_table.py -> Copy/CopyTable.generated.swift): no bundle read.
        func string(_ k: String) -> String? { CopyTable.english[k] }
        switch variant {
        case .full: return string(key) ?? key
        case .short, .spoken: return string("\(key).\(variant.rawValue)") ?? string(key) ?? key
        }
    }
}
