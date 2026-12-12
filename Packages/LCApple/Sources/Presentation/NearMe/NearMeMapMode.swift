import Application
import Domain
import SwiftUI

/// What the map reports back: the visible region and the view size. Drawn over by the markers layer.
struct StationMapState: Equatable {
    var region: GeoRegion?
    var size: CGSize = .zero
}

/// The map, its markers, the status capsule, the pin banner, the controls and the selected station's card.
struct NearMeMapMode: View {
    let model: NearMeModel
    let tokens: ThemeTokens
    let secondary: Color
    let send: (NearMeAction) -> Void
    let locked: Bool
    let appleTransit: Bool
    /// Settings > Maps > Station markers = Walk pills: a plain walk-time pill instead of the mode glyphs (a field test; Change 14).
    var walkPills = false
    @Binding var mapState: StationMapState
    @Binding var userTookMap: Bool
    @Binding var recentreCount: Int

    @Environment(\.chassisStaticLayout) private var staticLayout
    private var colors: ThemeColors { tokens.colors }
    private var lockState: AppLockState { AppLockState(isLocked: locked) }

    /// "Search this area": the rider took the map, nothing is loading, and the middle is over 400 m from the last lookup.
    private var searchHereOffered: Bool {
        Self.searchHereOffered(userTookMap: userTookMap, locked: locked, busy: model.status?.busy == true,
                               centre: mapState.region.map { NearMeCoordinate(latitude: $0.latitude, longitude: $0.longitude) },
                               lookupOrigin: model.lookupOrigin)
    }

    /// The rule behind "Search this area" (G15: never while the app is locked).
    static func searchHereOffered(userTookMap: Bool, locked: Bool, busy: Bool, centre: NearMeCoordinate?,
                                  lookupOrigin: NearMeCoordinate?) -> Bool {
        guard userTookMap, !locked, !busy, let centre else { return false }
        guard let origin = lookupOrigin else { return true }
        return NearMeFollow.metres(centre, origin) > 400
    }

    /// The locate button re-centres and asks for a fresh look; locked, it does nothing at all (G15).
    static func locateAllowed(locked: Bool) -> Bool { !locked }

    var body: some View {
        VStack(spacing: Space.s) {
            ZStack {
                #if canImport(UIKit)
                StationMapHost(framing: model.framing, framingRevision: model.framingRevision,
                               selected: model.markers.first(where: \.isSelected)?.coordinate, selectionToken: model.card?.stationID,
                               locked: locked, appleTransit: appleTransit, recentreCount: recentreCount, state: $mapState,
                               onUserMoved: { userTookMap = true }, onLongPress: { send(.dropPin($0)) })
                    .accessibilityLabel(Phrase(.nearMeMapLabel).text(.spoken))
                NearMeMarkersOverlay(model: model, tokens: tokens, state: mapState, walkPills: walkPills, send: send)
                    .chassisLockGated(lockState)
                #else
                // No MapKit here (the Mac renders goldens): the framing's own region stands in for the map's.
                GeometryReader { g in
                    ZStack {
                        colors.surface
                        NearMeMarkersOverlay(model: model, tokens: tokens, state: Self.stillState(model, size: g.size), walkPills: walkPills, send: send)
                    }
                }
                #endif
                controls.chassisLockGated(lockState)
            }
            .frame(minHeight: staticLayout ? 300 : 240, maxHeight: staticLayout ? 300 : .infinity)
            .clipShape(RoundedRectangle(cornerRadius: tokens.shape.radiusM))
            .padding(.horizontal, Space.l)
            .onChange(of: model.framingRevision) { _, _ in userTookMap = false }

            ChassisScroll(isStatic: staticLayout) {
                if let card = model.card {
                    NearMeCardView(card: card, tokens: tokens, secondary: secondary, send: send).chassisLockGated(lockState)
                } else if let empty = model.emptyCard {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(empty.text()).role(tokens.type.body).foregroundStyle(secondary)
                            .accessibilityLabel(empty.text(.spoken))
                        // M0-FIX3: the nearest place of the selected modes, one tap to show it (its card opens, the map frames it).
                        if let nearest = model.emptyNearest {
                            Button { send(.showNearest(nearest.id)) } label: {
                                Text(nearest.label.text()).role(tokens.type.body).foregroundStyle(tokens.colors.textOnAccent)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, Space.m).padding(.vertical, Space.xs).frame(minHeight: 44)
                                    .background(tokens.colors.accent)
                                    .clipShape(RoundedRectangle(cornerRadius: tokens.shape.radiusS))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .chassisLockGated(lockState)
                            .accessibilityLabel(nearest.label.text(.spoken))
                            .accessibilityAddTraits(.isButton)
                            .a11yID(A11yID.nearMeEmptyNearest)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Space.m)
                }
            }
            .frame(maxHeight: 340)
            .padding(.horizontal, Space.l)
        }
        .padding(.bottom, Space.s)
    }

    #if !canImport(UIKit)
    static func stillState(_ model: NearMeModel, size: CGSize) -> StationMapState {
        guard size.width > 0, size.height > 0 else { return StationMapState() }
        let r = NearMeFit.region(for: model.framing.points, padding: model.framing.riderCentred ? 1.0 : 1.45,
                                 minSpan: model.framing.riderCentred ? 0.002 : 0.01)
            .fitted(toViewWidth: Double(size.width), height: Double(size.height))
        return StationMapState(region: r, size: size)
    }
    #endif

    private var controls: some View {
        VStack(spacing: Space.s) {
            if model.pinBanner { pinBanner }
            if let status = model.status { statusCapsule(status) }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                Spacer(minLength: 0)
                if searchHereOffered {
                    Button {
                        if let r = mapState.region { send(.searchHere(NearMeCoordinate(latitude: r.latitude, longitude: r.longitude))) }
                    } label: {
                        capsule(Text(Phrase(.nearMeSearchHere).text()).role(tokens.type.body))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Phrase(.nearMeSearchHere).text(.spoken))
                    .a11yID(A11yID.nearMeSearchHere)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.s)
        .overlay(alignment: .topTrailing) {
            Button {
                guard Self.locateAllowed(locked: locked) else { return }
                userTookMap = false
                recentreCount += 1
                send(.locate)
            } label: {
                Image(systemName: "location.fill").font(.body.weight(.semibold)).foregroundStyle(colors.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(colors.surface))
                    .overlay(Circle().stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
            }
            .buttonStyle(.plain)
            .padding(Space.s)
            .padding(.top, model.pinBanner || model.status != nil ? 56 : 0)
            .accessibilityLabel(Phrase(.nearMeLocate).text(.spoken))
            .a11yID(A11yID.nearMeLocate)
        }
    }

    private func capsule<C: View>(_ content: C) -> some View {
        content.foregroundStyle(colors.textPrimary)
            .padding(.horizontal, Space.m).frame(minHeight: 44)
            .background(Capsule().fill(colors.surface))
            .overlay(Capsule().stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
    }

    @ViewBuilder
    private func statusCapsule(_ status: NearMeModel.Status) -> some View {
        let label = HStack(spacing: Space.s) {
            if status.busy { ProgressView().controlSize(.small) }
            Text(status.text.text()).role(tokens.type.caption).multilineTextAlignment(.center)
        }
        if status.action == .openSettings {
            Button { send(.openSettings) } label: { capsule(label) }
                .buttonStyle(.plain).accessibilityLabel(status.text.text(.spoken)).accessibilityAddTraits(.isButton)
                .a11yID(A11yID.nearMeStatus)
        } else {
            capsule(label).accessibilityElement(children: .combine).accessibilityLabel(status.text.text(.spoken))
        }
    }

    private var pinBanner: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "mappin.and.ellipse").accessibilityHidden(true)
            Text(Phrase(.nearMePinBanner).text()).role(tokens.type.caption)
            Spacer(minLength: 0)
            Button { send(.backToYou) } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Phrase(.nearMePinBack).text(.spoken))
            .a11yID(A11yID.nearMeBackToYou)
        }
        .foregroundStyle(colors.textPrimary)
        .padding(.leading, Space.m)
        .background(RoundedRectangle(cornerRadius: tokens.shape.radiusM).fill(colors.surface))
        .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusM).stroke(colors.separator, lineWidth: max(1, tokens.shape.stroke)))
    }
}

// MARK: - Markers

/// Station markers, the rider's dot with its accuracy glow, and the dropped pin, drawn over the map from the region the host
/// reports. Names are decluttered by `NearMeDeclutter`; the selected station is a callout; a lone bus stop is a small dot (a walk pill in the Walk pills style).
struct NearMeMarkersOverlay: View {
    let model: NearMeModel
    let tokens: ThemeTokens
    let state: StationMapState
    var walkPills = false
    let send: (NearMeAction) -> Void

    private var colors: ThemeColors { tokens.colors }

    var body: some View {
        if let region = state.region, state.size.width > 0 {
            let size = state.size
            let labelled = NearMeDeclutter.visible(
                model.markers.filter { !$0.isSelected && !$0.isBusStop }.map {
                    NearMeDeclutter.Item(id: $0.id, coordinate: $0.coordinate, text: $0.name.value, priority: max(1, $0.labelPriority))
                },
                region: region, width: size.width, height: size.height,
                avoiding: model.markers.filter(\.isSelected).map(\.coordinate))
            ZStack {
                ForEach(model.markers.filter { !$0.isSelected }) { m in
                    if let p = NearMeProjection.point(for: m.coordinate, in: region, width: size.width, height: size.height) {
                        marker(m, labelled: labelled.contains(m.id), atStation: model.rider?.atStationID == m.id)
                            .position(x: p.x, y: p.y - (m.isBusStop ? 0 : 14))
                    }
                }
                if let pin = model.pin, let p = NearMeProjection.point(for: pin, in: region, width: size.width, height: size.height) {
                    Image(systemName: "mappin").font(.title2.weight(.bold)).foregroundStyle(colors.danger)
                        .position(x: p.x, y: p.y - 12)
                        .accessibilityLabel(Phrase(.nearMeDropped).text(.spoken))
                }
                if let rider = model.rider, rider.atStationID == nil,
                   let p = NearMeProjection.point(for: rider.coordinate, in: region, width: size.width, height: size.height) {
                    riderDot(rider, region: region, height: size.height).position(x: p.x, y: p.y)
                }
                if let m = model.markers.first(where: \.isSelected),
                   let p = NearMeProjection.point(for: m.coordinate, in: region, width: size.width, height: size.height) {
                    callout(m, atStation: model.rider?.atStationID == m.id).position(x: p.x, y: p.y - 38)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func marker(_ m: NearMeMarker, labelled: Bool, atStation: Bool) -> some View {
        Button { send(.select(m.id)) } label: {
            Group {
                if walkPills, let minutes = m.walkMinutes {
                    walkPill(m, minutes: minutes, labelled: labelled && !m.isBusStop, atStation: atStation)
                } else if m.isBusStop {
                    Circle().fill(colors.surface).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(colors.textPrimary, lineWidth: 2))
                } else {
                    VStack(spacing: 2) {
                        NearMeGlyphs(glyphs: m.glyphs, tubeLines: m.tubeLines, tokens: tokens)
                            .padding(atStation ? 3 : 0)
                            .overlay { if atStation { RoundedRectangle(cornerRadius: tokens.shape.radiusS + 3).stroke(colors.info, lineWidth: 3) } }
                        if labelled {
                            Text(m.name.value).role(tokens.type.caption).foregroundStyle(colors.textPrimary)
                                .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 96)
                                .padding(.horizontal, 3)
                                .background(RoundedRectangle(cornerRadius: 3).fill(colors.surface.opacity(0.85)))
                        }
                    }
                }
            }
            .frame(minWidth: 44, minHeight: m.isBusStop ? 44 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilitySortPriority(Double(1000 - m.labelPriority))
        .a11yID(A11yID.nearMeMarker(m.id))
    }

    /// The Walk pills style: the walk time in a plain pill (the name above it when there is room), no mode glyphs.
    private func walkPill(_ m: NearMeMarker, minutes: Int, labelled: Bool, atStation: Bool) -> some View {
        VStack(spacing: 2) {
            if labelled {
                Text(m.name.value).role(tokens.type.caption).foregroundStyle(colors.textPrimary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 96)
            }
            Text(Phrase(.nearMeWalk, text: ["n": String(minutes)]).text()).role(tokens.type.caption).bold()
                .foregroundStyle(colors.textPrimary)
                .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
                .background(Capsule().fill(colors.surface))
                .overlay(Capsule().stroke(atStation ? colors.info : colors.separator,
                                          lineWidth: atStation ? 3 : max(1, tokens.shape.stroke)))
        }
    }

    private func callout(_ m: NearMeMarker, atStation: Bool) -> some View {
        let walk = m.walkMinutes.map { Phrase(.nearMeWalk, text: ["n": String($0)]) }
        return VStack(spacing: 2) {
            HStack(spacing: Space.xs) {
                Text(m.name.value).role(tokens.type.caption).lineLimit(2)
                if let walk { Text(walk.text()).role(tokens.type.caption).bold() }
            }
            .foregroundStyle(colors.textOnAccent)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
            .background(RoundedRectangle(cornerRadius: tokens.shape.radiusS).fill(colors.accent))
            .overlay { if walkPills && atStation { RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(colors.info, lineWidth: 3) } }
            // Walk pills style: the callout already carries the walk time, so the mode glyph row under it is dropped (P2-M-2).
            if !walkPills {
                NearMeGlyphs(glyphs: m.glyphs, tubeLines: m.tubeLines, tokens: tokens)
                    .padding(atStation ? 3 : 0)
                    .overlay { if atStation { RoundedRectangle(cornerRadius: tokens.shape.radiusS + 3).stroke(colors.info, lineWidth: 3) } }
            }
        }
        .frame(maxWidth: 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.accessibilityLabel)
        .accessibilityAddTraits([.isSelected, .isButton])
        .accessibilitySortPriority(2000)
    }

    private func riderDot(_ r: NearMeRider, region: GeoRegion, height: Double) -> some View {
        // The accuracy glow in points, capped, drawn only when it is wider than the dot.
        let glow: CGFloat = {
            guard let acc = r.accuracyMetres, let mpp = NearMeProjection.metresPerPoint(region: region, height: height), mpp > 0 else { return 0 }
            let pts = CGFloat(acc / mpp)
            return pts > 11 ? min(pts, 160) : 0
        }()
        return ZStack {
            if glow > 0 { Circle().fill(colors.info.opacity(0.18)).frame(width: glow * 2, height: glow * 2) }
            Circle().fill(colors.info).frame(width: 16, height: 16).overlay(Circle().stroke(Color.white, lineWidth: 3))
        }
        .allowsHitTesting(false)
        .accessibilityLabel(Phrase(.nearMeYou).text(.spoken))
    }
}

// MARK: - Glyphs

/// One plate in a row of glyphs: the glyph, the Underground line it stands for (so its frame takes that line's colour), and the
/// services' letters when one rail plate stands for several (KG2).
struct NearMeGlyphPlate: Equatable {
    let glyph: StationGlyph
    let lineName: String?
    let letters: String?
}

/// What NearMeGlyphs draws, decided apart from the drawing so it can be tested without pixels (KG2). `glyphs` is every mode the
/// place serves (no cap): the plan merges first, then caps.
/// Standard: the first three modes as today; the Underground draws one plate per line (at most three, each framed in that line's
/// colour), making room so a marker or row never holds more than four plates; never letters.
/// Muted looks (the line colours are gone): one plain tube plate, and two or more of Elizabeth / Overground / National Rail
/// merge into ONE plate at the first rail position carrying all their letters (E O R) in glyph order; at most three plates.
enum NearMeGlyphPlan {
    private static let railLetters: [StationGlyph: String] = [.elizabethLine: "E", .overground: "O", .nationalRail: "R"]
    static let maxGlyphs = 3
    static let maxTubePlates = 3
    static let maxStandardPlates = 4

    static func plates(glyphs: [StationGlyph], tubeLines: [String], muted: Bool) -> [NearMeGlyphPlate] {
        muted ? mutedPlates(glyphs) : standardPlates(Array(glyphs.prefix(maxGlyphs)), tubeLines)
    }

    private static func standardPlates(_ glyphs: [StationGlyph], _ tubeLines: [String]) -> [NearMeGlyphPlate] {
        let others = glyphs.filter { $0 != .tube }.count
        let tubePlates = max(1, min(maxTubePlates, maxStandardPlates - others))
        return glyphs.flatMap { g -> [NearMeGlyphPlate] in
            guard g == .tube, !tubeLines.isEmpty else { return [NearMeGlyphPlate(glyph: g, lineName: nil, letters: nil)] }
            return tubeLines.prefix(tubePlates).map { NearMeGlyphPlate(glyph: .tube, lineName: $0, letters: nil) }
        }
    }

    private static func mutedPlates(_ glyphs: [StationGlyph]) -> [NearMeGlyphPlate] {
        let rail = glyphs.filter { railLetters[$0] != nil }
        let letters = rail.count >= 2 ? rail.compactMap { railLetters[$0] }.joined(separator: "\u{2009}") : nil
        var mergedDrawn = false
        var out: [NearMeGlyphPlate] = []
        for g in glyphs {
            if letters != nil, railLetters[g] != nil {
                guard !mergedDrawn else { continue }
                mergedDrawn = true
                out.append(NearMeGlyphPlate(glyph: g, lineName: nil, letters: letters))
            } else {
                out.append(NearMeGlyphPlate(glyph: g, lineName: nil, letters: nil))
            }
        }
        return Array(out.prefix(maxGlyphs))
    }
}

/// The mode glyphs (see NearMeGlyphPlan for how many) on white plates framed in the line's official colour (CLAUDE.md "glyph and badge colours"):
/// black on white reads on any ground; own-drawn symbols only, never a logo. Decorative: the mode is said in the label.
struct NearMeGlyphs: View {
    let glyphs: [StationGlyph]
    var tubeLines: [String] = []
    let tokens: ThemeTokens
    @Environment(\.chassisLineColour) private var lineColour
    @Environment(\.chassisGlyphColours) private var glyphColours
    @Environment(\.solidContrast) private var solid

    /// The muted looks (Theme colours, High Contrast) drop the line colours: every plate is the same black frame.
    private var muted: Bool { glyphColours != .standard || solid != nil }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(NearMeGlyphPlan.plates(glyphs: glyphs, tubeLines: tubeLines, muted: muted).enumerated()), id: \.offset) { _, p in
                let official = muted ? nil : ChassisOfficial.colour(env: lineColour, glyphs: glyphColours, mode: Self.wireMode(p.glyph), lineName: p.lineName)
                HStack(spacing: 2) {
                    Image(systemName: p.glyph.symbolName).font(.caption.weight(.bold))
                    if let letters = p.letters { Text(letters).font(.caption2.weight(.heavy)).fixedSize() }
                }
                .foregroundStyle(Color.black)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: tokens.shape.radiusS).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: tokens.shape.radiusS).stroke(official ?? tokens.colors.textPrimary, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }

    static func wireMode(_ g: StationGlyph) -> WireMode? {
        switch g {
        case .tube: .tube
        case .elizabethLine: .elizabethLine
        case .overground: .overground
        case .dlr: .dlr
        case .nationalRail: .nationalRail
        case .tram: .tram
        case .riverBus: .riverBus
        case .cableCar: .cableCar
        case .bus: .bus
        case .neutral: nil
        }
    }
}
