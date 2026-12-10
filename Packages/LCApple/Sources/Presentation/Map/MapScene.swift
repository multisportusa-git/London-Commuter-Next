import Application
import Domain
import CoreLocation
import SwiftUI

// ADR-033 PR 2: what the map draws, as a value. `MapScene` is made from a `TripMapModel` (CommuterCore) and the theme's
// tokens, and nothing else: no MapKit, no clock, no state. The real map (`ChassisMapHost`, UIKit) and the fixed-clock
// drawing (`MapSceneDrawing`, every platform) both draw it, so what is tested on the Mac is what is drawn. A theme styles
// the map through tokens only; the words (the position-source line, the notes) are copy keys; the line keeps its official
// colour (spec 11.1 rule 8, CLAUDE.md "own-drawn mode glyphs in official line colours").

/// How the map looks in a theme: every colour and width comes from the tokens, except the line, which is the line's
/// official colour. `officialLine` is supplied by the app (the package has no source of line colours until ADR-027); until
/// it is, the line uses the theme's accent, and `lineIsOfficial` says so.
public struct MapStyle: Equatable, Sendable {
    public let ground: Color
    public let line: Color
    public let lineIsOfficial: Bool
    /// The part of the line already travelled.
    public let passed: Color
    public let casing: Color
    public let lineWidth: CGFloat
    public let casingWidth: CGFloat
    public let stopFill: Color
    public let stopStroke: Color
    public let stopStrokeWidth: CGFloat
    /// The legacy plate (card 4): white, with the near-black ink on it.
    public let plateFill: Color
    public let plateInk: Color
    /// The plate's frame: the line's official colour (the theme's accent when the app has none).
    public let plateFrame: Color
    public let plateRadius: CGFloat
    /// The plate's frame width (the legacy plate's is 3 pt).
    public let plateFrameWidth: CGFloat
    /// Card 4 (JB, 20 Oct): the leg from the verified GPS point to the next stop, its white casing (the ground's own in dark
    /// mode) and the casing's width.
    public let amber: Color
    public let amberCasing: Color
    public let amberCasingWidth: CGFloat
    /// The rider's dot and halo (the system's location blue is `info` in every theme).
    public let rider: Color
    public let buttonFill: Color
    public let buttonInk: Color
    public let buttonRadius: CGFloat
    /// The position-source line under the map.
    public let caption: Color
    public let captionGround: Color
    /// Defect V (JB 26 Oct): the stale-data notice's amber ground and the white or black ink that reads on it.
    public let noticeFill: Color
    public let noticeInk: Color

    /// The near-black of the spec's vehicle plate (COMMON 6.5), #14171C.
    static let darkInk = Color(.sRGB, red: 0x14 / 255, green: 0x17 / 255, blue: 0x1C / 255)

    /// White or near-black, whichever has the higher contrast on `fill`.
    static func ink(on fill: Color) -> Color {
        CommuterContrast.ratio(.white, fill) >= CommuterContrast.ratio(darkInk, fill) ? .white : darkInk
    }

    /// The words that must reach 4.5:1 on `fill`: white or pure black, whichever is higher. One of them always reaches 4.58:1
    /// (the near-black of `ink(on:)` gives only about 4:1 on a fill of luminance 0.18 to 0.21).
    static func readableInk(on fill: Color) -> Color {
        CommuterContrast.ratio(.white, fill) >= CommuterContrast.ratio(.black, fill) ? .white : .black
    }

    static func casingColour(line: Color?, ground: Color) -> Color {
        guard let line, CommuterContrast.ratio(line, ground) < 3 else { return ground }
        return CommuterContrast.ratio(.white, ground) >= CommuterContrast.ratio(darkInk, ground) ? .white : darkInk
    }

    /// The colour and width a layer of the line is stroked with (one place, both drawers).
    public func colour(for kind: MapScene.LineLayer.Kind) -> Color {
        switch kind {
        case .casing: casing
        case .amberCasing: amberCasing
        case .passed: passed
        case .ahead: line
        case .amber: amber
        }
    }

    public func width(for kind: MapScene.LineLayer.Kind) -> CGFloat {
        switch kind {
        case .casing: casingWidth
        case .amberCasing: amberCasingWidth
        case .passed, .ahead, .amber: lineWidth
        }
    }

    public init(tokens t: ThemeTokens, officialLine: Color? = nil) {
        let c = t.colors
        ground = c.background
        line = officialLine ?? c.accent
        lineIsOfficial = officialLine != nil
        passed = c.textSecondary.opacity(0.55)
        // R348: the casing is what keeps a line apart from the tiles (WCAG 1.4.11, 3:1). Usually it is the ground itself; where
        // the line's own colour is under 3:1 against the ground (Circle on light, Northern on dark) it is the better of white
        // and near-black, which the ground always reads against.
        casing = Self.casingColour(line: officialLine, ground: c.background)
        lineWidth = CGFloat(RouteOffset.lineWidth)
        casingWidth = CGFloat(RouteOffset.casingWidth)
        stopFill = c.surface
        stopStroke = c.textPrimary
        stopStrokeWidth = max(1, t.shape.stroke)
        // Card 4 (JB, 20 Oct: "legacy plate"): on every theme the plate is the legacy one: white, the line's colour as a 3 pt frame
        // (the theme's accent when the app has no official colour), a near-black glyph (#14171C, 17:1 on white), radius 7.
        plateFill = .white
        plateFrame = officialLine ?? c.accent
        plateInk = Self.darkInk
        plateRadius = 7
        plateFrameWidth = 3
        amber = AmberLeg.colour
        // White casing on a light ground; on a dark one the casing is what it is today.
        amberCasing = CommuterContrast.ratio(Self.darkInk, c.background) > CommuterContrast.ratio(.white, c.background) ? .white : casing
        amberCasingWidth = CGFloat(RouteOffset.casingWidth)
        rider = c.info
        buttonFill = c.surfaceRaised
        // P2-M-1: the Re-centre words on the pill fill read at 4.5:1 in every theme. The theme's own text roles first, the
        // primary text and then the words it puts on an accent; Wayfinder's raised surface is its dark night plate, which its
        // dark primary text does not read on, so there the pair falls to white / near-black, whichever reads better.
        buttonInk = [c.textPrimary, c.textOnAccent].first { CommuterContrast.ratio($0, c.surfaceRaised) >= 4.5 }
            ?? Self.readableInk(on: c.surfaceRaised)
        buttonRadius = max(8, t.shape.radiusM)
        caption = c.textSecondary
        captionGround = c.surface
        noticeFill = AmberLeg.colour
        noticeInk = Self.readableInk(on: AmberLeg.colour)
    }
}

/// The app's source of a line's official colour (nil: it has none for this line). Set once at the root with
/// `.chassisLineColour(_:)`; a theme never reads or changes it.
public typealias ChassisLineColour = @Sendable (LineRef?, WireMode) -> Color?

private struct ChassisLineColourKey: EnvironmentKey {
    static let defaultValue: ChassisLineColour? = nil
}

extension EnvironmentValues {
    public var chassisLineColour: ChassisLineColour? {
        get { self[ChassisLineColourKey.self] }
        set { self[ChassisLineColourKey.self] = newValue }
    }
}

extension View {
    /// Where the map gets a line's official colour.
    public func chassisLineColour(_ source: ChassisLineColour?) -> some View { environment(\.chassisLineColour, source) }
}

/// Where the glide has the glyph this frame (the model only knows where the evidence puts it).
public struct MapGlyphDraw: Equatable, Sendable {
    public let point: GeoPoint
    /// Compass bearing of the line there; nil when it cannot be said.
    public let heading: Double?
    /// Metres along the DRAWN line (not the model's track scale) where the glide has it; nil when the glide did not work it out.
    /// A line that retraces a road is never read back from `point`: that finds the first pass.
    public let chainage: Double?

    public init(point: GeoPoint, heading: Double?, chainage: Double? = nil) { self.point = point; self.heading = heading; self.chainage = chainage }
}

public struct MapScene: Equatable, Sendable {
    /// A stop on the line, as the list has it (the status is the list's own answer, copied through the model).
    public struct StopMark: Equatable, Sendable, Identifiable {
        public enum Role: Equatable, Sendable { case passed, here, next, ahead, skipped }

        public let id: String
        public let name: String
        public let point: GeoPoint
        public let role: Role
        public let isBoarding: Bool
        public let isAlighting: Bool
        /// Defect V (JB 26 Oct): a stop of the run beyond the trip (before boarding: grey; after alighting: as ahead).
        public var isOutsideTrip = false
    }

    /// The vehicle's glyph: a plate in the line's colour with the mode's symbol, and a heading nose (decorative).
    public struct GlyphMark: Equatable, Sendable {
        public let point: GeoPoint
        public let heading: Double?
        public let symbol: String
        /// The place is worked out (from TfL's times, or carried on through a tunnel), not the rider's own fix: drawn with a
        /// dashed ring, so it is never mistaken for a measured one (R349).
        public let estimated: Bool
        /// Defect V (JB 26 Oct): the answer it rests on is old (over 180 s): drawn greyed with the dashed ring, still tracking.
        public let stale: Bool
        /// Defect V (JB 26 Oct): before boarding, more than 5 m past the boarding stop. Still drawn; the screen asks what to do.
        public let passedStop: Bool

        /// Side-on train glyphs point right; flip them when travelling left (heading has a westward component).
        /// Same rule as JourneyView.VehicleMarker.mirrored (build 30).
        public var isMirrored: Bool {
            guard let heading, symbol.hasPrefix("train.side") else { return false }
            return sin(heading * .pi / 180) < -0.05
        }

        public init(point: GeoPoint, heading: Double?, symbol: String, estimated: Bool, stale: Bool = false, passedStop: Bool = false) {
            self.point = point; self.heading = heading; self.symbol = symbol; self.estimated = estimated
            self.stale = stale; self.passedStop = passedStop
        }

        /// R349: the ring an estimated glyph wears, one description for the SwiftUI drawing and the MKMapView host (nil: measured).
        public struct Ring: Equatable, Sendable {
            public let inset: CGFloat
            public let lineWidth: CGFloat
            public let dash: [CGFloat]
            public let colour: Color
        }

        /// Defect V (JB 26 Oct): a stale glyph is greyed out: its frame and symbol are the theme's secondary roles, not the line's colour.
        public func frame(style: MapStyle) -> Color { stale ? style.caption : style.plateFrame }
        public func ink(style: MapStyle) -> Color { stale ? style.caption : style.plateInk }

        public func ring(style: MapStyle) -> Ring? {
            estimated ? Ring(inset: style.plateFrameWidth + 1, lineWidth: 1.5, dash: [4, 3], colour: style.plateInk) : nil
        }
    }

    /// The rider: a dot with its accuracy, or the halo round the glyph when on board close to it.
    public struct RiderMark: Equatable, Sendable {
        public let point: GeoPoint
        public let accuracy: Double
        public let halo: Bool
        /// Card 4: a verified GPS point the glyph is not synced with: drawn as the dotted GPS dot (`GPSDotSpec`), even inside the halo.
        public let gpsDot: Bool
    }

    /// The part of the leg the vehicle has passed (drawn dim), and the part ahead (in the line's colour). With no vehicle
    /// the whole leg is ahead. Each is empty or has two points or more.
    public let passed: [GeoPoint]
    public let ahead: [GeoPoint]
    /// Card 4: the leg the vehicle is on, in amber, when the rider's GPS and the glyph are not tracked and synced (`AmberLeg`). It is
    /// drawn over the line; past it the line keeps its colour. Empty when synced, or when there is no leg to show.
    public let amber: [GeoPoint]
    public let mode: AmberLeg.Mode
    /// The line is drawn between the stops: no geometry exists (said, never passed off as the road).
    public let isChords: Bool
    public let stops: [StopMark]
    public let glyph: GlyphMark?
    public let rider: RiderMark?
    /// The visible lines under the map, first the position source: VoiceOver reads them as the map's value.
    public let lines: [Phrase]
    public let framing: GeoRegion?
    public let followPoints: [GeoPoint]
    public let style: MapStyle
    /// Defect V (JB 26 Oct): `lines[0]` is the stale-data notice, drawn on an amber background (the theme-aware ink on it).
    public var staleNoticeFirst = false
    /// Defect V (JB 26 Oct): the pop-up asked when the coming vehicle shows past the rider's stop; nil otherwise.
    public var passedPrompt: PassedPrompt?
    /// Defect V (JB 26 Oct, Q4-B): "I'm on this", offered on the map that watches the vehicle come (before the rider is at the stop,
    /// where the trip screen has no such button). nil otherwise.
    public var imOnThis: Phrase?

    /// "The bus shows past your stop": keep tracking it, show the next one coming, or stop showing vehicles.
    public struct PassedPrompt: Equatable, Sendable {
        public let title: Phrase
        public let continueTracking: Phrase
        public let showNext: Phrase
        public let stopShowing: Phrase

        public init(title: Phrase, continueTracking: Phrase, showNext: Phrase, stopShowing: Phrase) {
            self.title = title; self.continueTracking = continueTracking; self.showNext = showNext; self.stopShowing = stopShowing
        }
    }

    /// One stroke of the line, in drawing order (bottom first): the host and the SwiftUI drawing draw the same list.
    public struct LineLayer: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case casing, amberCasing, passed, ahead, amber }
        public let kind: Kind
        public let points: [GeoPoint]
    }

    public var lineLayers: [LineLayer] {
        func layer(_ k: LineLayer.Kind, _ p: [GeoPoint]) -> LineLayer? { p.count >= 2 ? LineLayer(kind: k, points: p) : nil }
        // The amber leg is on top of the line (and on its own casing), whatever colour the line is: past the leg the line is drawn as before.
        return [layer(.casing, passed), layer(.casing, ahead), layer(.passed, passed), layer(.ahead, ahead),
                layer(.amberCasing, amber), layer(.amber, amber)].compactMap { $0 }
    }

    /// How a layer is dashed: on chords (no road geometry) the line and the amber leg on it are dashed, so neither passes for the road.
    public func dash(for kind: LineLayer.Kind) -> [CGFloat] { isChords && (kind == .ahead || kind == .amber) ? [6, 5] : [] }

    /// Nothing to draw: no line, no stop with a place, no glyph, no dot.
    public var isEmpty: Bool { passed.isEmpty && ahead.isEmpty && stops.isEmpty && glyph == nil && rider == nil }

    /// The line's points in order (passed then ahead), for fitting and drawing as one.
    public var linePoints: [GeoPoint] { passed.isEmpty ? ahead : ahead.isEmpty ? passed : passed + ahead.dropFirst() }

    /// The scene for `model` at `now`. `glyph` is where the glide has the glyph; nil draws it where the evidence puts it.
    /// `officialLine` is the line's official colour from the app, if it has one.
    public static func make(_ model: TripMapModel?, tokens: ThemeTokens, officialLine: Color? = nil, now: Date,
                            glyph glide: MapGlyphDraw? = nil) -> MapScene {
        make(model, style: MapStyle(tokens: tokens, officialLine: officialLine), now: now, glyph: glide)
    }

    public static func make(_ model: TripMapModel?, style: MapStyle, now: Date, glyph glide: MapGlyphDraw? = nil) -> MapScene {
        guard let model else {
            return MapScene(passed: [], ahead: [], amber: [], mode: .none, isChords: false, stops: [], glyph: nil, rider: nil,
                            lines: [Phrase(.mapUnavailable)], framing: nil, followPoints: [], style: style)
        }
        // Defect V: before boarding the line drawn is the coming vehicle's approach then the leg's route, one line; the amber
        // leg is an on-board idea (the glyph against the rider's GPS), so it has no evidence here.
        let route = glidePath(run: model.run?.value, route: model.route?.value, approach: model.approach?.value) ?? []
        var passed: [GeoPoint] = [], ahead: [GeoPoint] = [], amber: [GeoPoint] = []
        let path = route.count >= 2 ? RoutePath(route.map(\.coordinate)) : nil
        // Card 4: what the rider's GPS and the glyph say to each other decides whether the leg is amber.
        let evidence = AmberLeg.evidence(model, path: [.onBoard, .approaching].contains(model.phase) && model.approach == nil ? path : nil, now: now)
        var glyphChainage: Double?
        if let path {
            if path.isUsable {
                // The line is grey behind `c` and in the line's colour from it. Within a metre of an end is at that end (the
                // projection of an end point is not exactly the end).
                func split(at c: Double) {
                    if c <= 1 {
                        ahead = route
                    } else if c >= path.length - 1 {
                        passed = route
                    } else {
                        passed = path.slice(from: 0, to: c).compactMap(GeoPoint.init)
                        ahead = path.slice(from: c, to: path.length).compactMap(GeoPoint.init)
                        if passed.count < 2 { passed = [] }
                        if ahead.count < 2 { ahead = []; passed = route }
                    }
                }
                // Where a track-scale chainage is on the drawn line: the model says where the line begins, so a run that retraces a
                // road (a spur, a loop) is read by its own metres. Only a line with no origin (chords) is read by projecting.
                func drawn(_ trackChainage: Double?, _ point: GeoPoint) -> Double? {
                    if let o = model.pathOrigin, let c = trackChainage, c.isFinite {
                        return min(max(c - o, 0), path.length)
                    }
                    guard let on = path.project(point.coordinate), on.chainage.isFinite else { return nil }
                    return on.chainage
                }
                var glyphAt: Double?
                if let v = model.vehicle {
                    if let g = glide {
                        glyphAt = g.chainage.flatMap { $0.isFinite ? min(max($0, 0), path.length) : nil } ?? drawn(nil, g.point)
                    } else {
                        glyphAt = drawn(v.chainage, v.point)
                    }
                }
                if let c = glyphAt {
                    glyphChainage = c
                    split(at: c)
                } else if model.run != nil, let start = model.stops.first(where: \.isBoarding),
                          let c = drawn(start.chainage, start.point.value) {
                    // JB 26 Oct: the run behind the trip's start is greyed even with no vehicle to split it.
                    split(at: c)
                } else {
                    ahead = route
                }
            }
        }
        if let path, path.isUsable {
            var span: (from: Double, to: Double)?
            switch evidence.mode {
            case .gps:
                if let g = evidence.gpsPoint, let on = path.project(g.coordinate), on.chainage.isFinite {
                    span = AmberLeg.span(path: path, vehicleAt: on.chainage, stops: model.stops)
                }
            case .estimated:
                if let c = glyphChainage { span = AmberLeg.estimatedSpan(path: path, glyphAt: c, stops: model.stops) }
            case .synced, .none: break
            }
            if let span { amber = path.slice(from: span.from, to: span.to).compactMap(GeoPoint.init) }
            if amber.count < 2 { amber = [] }
        }
        let tripStops = model.stops.map { stop in
            StopMark(id: stop.id, name: stop.name, point: stop.point.value, role: role(stop.status),
                     isBoarding: stop.isBoarding, isAlighting: stop.isAlighting)
        }
        // JB 26 Oct: the run's other stops are on the map too: those before the trip's start grey (behind), those after its end as ahead.
        let outside = model.runStops.map { stop in
            StopMark(id: stop.id, name: stop.name, point: stop.point.value, role: stop.position < 0 ? .passed : .ahead,
                     isBoarding: false, isAlighting: false, isOutsideTrip: true)
        }
        let stops = outside.filter { $0.role == .passed } + tripStops + outside.filter { $0.role == .ahead }
        // A glyph only with a vehicle the evidence can place; the glide may move it, never create one.
        var glyphMark: GlyphMark?
        if let v = model.vehicle {
            let at = glide ?? MapGlyphDraw(point: v.point, heading: v.heading)
            glyphMark = GlyphMark(point: at.point, heading: at.heading, symbol: symbol(model.mode), estimated: v.source != .fromYourGPS,
                                 stale: v.isStale, passedStop: v.passedBoardingStop)
        }
        let rider = model.rider.map { RiderMark(point: $0.point, accuracy: $0.accuracy, halo: $0.style == .halo, gpsDot: evidence.mode == .gps) }

        var lines = [positionSource(model, now: now)]
        // Defect V (JB 26 Oct): a stale coming vehicle is said first, on amber; it is not dropped.
        let staleNotice = model.vehicle.flatMap { v -> Phrase? in
            guard v.isStale, let dataAsOf = v.dataAsOf else { return nil }
            return Phrase(.mapVehicleStale, ["age": .phrase(BoardFormat.age(max(0, now.timeIntervalSince(dataAsOf))))])
        }
        if let staleNotice { lines.insert(staleNotice, at: 0) }
        if let dataAsOf = model.vehicle?.dataAsOf {
            // An estimate from TfL's calls says how old they are, live or not: it is never passed off as where the bus is now.
            lines.append(Phrase(.mapDataAge, ["age": .phrase(BoardFormat.age(max(0, now.timeIntervalSince(dataAsOf))))]))
        } else if model.freshness.kind != .live, let asOf = model.freshness.asOf {
            lines.append(Phrase(.mapDataAge, ["age": .phrase(BoardFormat.age(now.timeIntervalSince(asOf)))]))
        }
        let chords = model.geometry == .chords && !(passed.isEmpty && ahead.isEmpty)
        if chords { lines.append(Phrase(.mapChords)) }
        if let why = model.riderAbsence { lines.append(Phrase(absence(why))) }
        var scene = MapScene(passed: passed, ahead: ahead, amber: amber, mode: evidence.mode, isChords: chords, stops: stops, glyph: glyphMark, rider: rider, lines: lines,
                             framing: model.framing, followPoints: model.followPoints, style: style)
        scene.staleNoticeFirst = staleNotice != nil
        if model.vehicle?.passedBoardingStop == true, model.vehicle?.promptDismissed != true {
            let noun: [String: Phrase.Value] = ["vehicle": .phrase(Phrase(vehicleNoun(model.mode)))]
            scene.passedPrompt = PassedPrompt(title: Phrase(.mapPassedPrompt, noun), continueTracking: Phrase(.mapPassedContinue),
                                              showNext: Phrase(.mapPassedNext, noun), stopShowing: Phrase(.mapPassedStop, noun))
        }
        if model.vehicle != nil, model.phase == .planned || model.phase == .walking { scene.imOnThis = Phrase(.tripActionImOn) }
        return scene
    }

    /// What the rider calls the vehicle in the pop-up ("bus", "train", ...): a catalogue word, never built here.
    static func vehicleNoun(_ mode: WireMode) -> CopyKey {
        switch mode {
        case .bus, .replacementBus: .mapVehicleBus
        case .tram: .mapVehicleTram
        case .riverBus: .mapVehicleBoat
        case .cableCar: .mapVehicleCableCar
        case .tube, .dlr, .overground, .elizabethLine, .nationalRail: .mapVehicleTrain
        case .walking, .unknown: .mapVehicleGeneric
        }
    }

    /// The line a glyph runs on: the approach (before boarding) joined to the leg's route at the boarding stop, else the route
    /// alone. nil for no route. A join whose ends are not the same place keeps both points.
    public static func glidePath(run: [GeoPoint]? = nil, route: [GeoPoint]?, approach: [GeoPoint]?) -> [GeoPoint]? {
        // The whole run's line already holds the approach and the trip: one path.
        if let run, run.count >= 2 { return run }
        guard let route, route.count >= 2 else { return route }
        guard let approach, approach.count >= 2, let end = approach.last, let start = route.first else { return route }
        let same = abs(end.latitude - start.latitude) < 1e-7 && abs(end.longitude - start.longitude) < 1e-7
        return approach + (same ? Array(route.dropFirst()) : route)
    }

    /// The position-source line (brief decision 4, spec 11.1 rule 2): how the glyph's place is known, with the age of the
    /// rider's fix when it is the rider's. The map never says "live" alone.
    public static func positionSource(_ model: TripMapModel, now: Date) -> Phrase {
        guard let v = model.vehicle else { return Phrase(.mapSourceNone) }
        let age = Phrase.Value.phrase(BoardFormat.age(now.timeIntervalSince(v.asOf)))
        // By the basis the rules gave, not by `source`: a train carried through a tunnel is `.estimated` (the model's rule)
        // but its place is the rider's last fix carried on, and the line must say so.
        switch v.basis {
        // Drawn at the list's next stop, not at the rider's fix: said, so the rider's dot ahead of the glyph is not a fault.
        case .riderGPS where v.heldAtList: return Phrase(.mapSourceListHold)
        case .riderGPS: return Phrase(.mapSourceGPS, ["age": age])
        case .riderHeld: return Phrase(.mapSourceHeld, ["age": age])
        case .tunnelCarry: return Phrase(.mapSourceCarried, ["age": age])
        // Darwin's times are the railway's, not TfL's.
        case .interpolated: return Phrase(model.isLive ? (model.mode == .nationalRail ? .mapSourceRail : .mapSourceTfL) : .mapSourceDue)
        }
    }

    /// The lines under the map as one string, for VoiceOver (or the visible caption).
    public func text(_ variant: CopyVariant = .full) -> String { lines.map { $0.text(variant) }.joined(separator: ". ") }

    static func role(_ status: StopStatus?) -> StopMark.Role {
        switch status {
        case .passed: .passed
        case .current: .here
        case .next: .next
        case .skipped: .skipped
        case .upcoming, .unknown, nil: .ahead
        }
    }

    static func absence(_ why: RiderAbsence) -> CopyKey {
        switch why {
        case .notAsked: .mapRiderNotAsked
        case .denied: .mapRiderDenied
        case .restricted: .mapRiderRestricted
        case .approximateOnly: .mapRiderApproximate
        case .noFix: .mapRiderNoFix
        case .stale: .mapRiderStale
        }
    }

    /// The glyph's SF Symbol for a mode (a stand-in until the mode glyph is a Chassis part, ADR-027). A bus is a bus.
    static func symbol(_ mode: WireMode) -> String {
        switch mode {
        case .bus, .replacementBus: "bus.fill"
        case .riverBus: "ferry.fill"
        case .cableCar: "cablecar.fill"
        case .walking: "figure.walk"
        case .tube: "tram.fill.tunnel"
        case .dlr: "lightrail.fill"
        case .tram: "tram.fill"
        case .overground, .elizabethLine, .nationalRail: "train.side.front.car"
        case .unknown: "tram.fill"
        }
    }
}
