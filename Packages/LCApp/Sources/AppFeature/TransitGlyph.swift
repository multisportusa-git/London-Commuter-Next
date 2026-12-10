import Presentation
import Application
import Domain
import SwiftUI

// TransitPalette (the ONE colour table) lives in its own file,
// TransitPalette.swift — it needs to compile into the Watch and
// Complications targets (via LineColors.swift) which don't carry the
// rest of this file's view layer. See that file's doc comment.

// MARK: - Mode badge (moved from NearbyView.swift; same API)
//
// How one mode of transport is drawn on a map marker, chip or cluster:
// an SF Symbol, a brand colour and a short name. Generic transport
// glyphs, not operator logos (spec §1 principle 4).
struct ModeBadge: Hashable {
    let mode: String
    let symbol: String
    let hex: String
    let name: String

    var color: Color { Color(hex: hex) }

    static func forMode(_ mode: String) -> ModeBadge {
        // "rail" is TransitMode.rail's raw value (Settings → Transit
        // modes); TransitPalette only keys "national-rail", so map it
        // here rather than duplicating the colour table entry.
        let key = mode == "rail" ? "national-rail" : mode
        switch key {
        case "tube":
            return ModeBadge(mode: mode, symbol: "tram.fill.tunnel", hex: TransitPalette.modeHex("tube"), name: "Underground")
        case "elizabeth-line":
            return ModeBadge(mode: mode, symbol: "train.side.front.car", hex: TransitPalette.modeHex("elizabeth-line"), name: "Elizabeth line")
        case "overground":
            return ModeBadge(mode: mode, symbol: "train.side.front.car", hex: TransitPalette.modeHex("overground"), name: "Overground")
        case "dlr":
            return ModeBadge(mode: mode, symbol: "lightrail.fill", hex: TransitPalette.modeHex("dlr"), name: "DLR")
        case "tram":
            return ModeBadge(mode: mode, symbol: "tram.fill", hex: TransitPalette.modeHex("tram"), name: "Tram")
        case "national-rail":
            return ModeBadge(mode: mode, symbol: "train.side.front.car", hex: TransitPalette.modeHex("national-rail"), name: "National Rail")
        case "river-bus":
            return ModeBadge(mode: mode, symbol: "ferry.fill", hex: TransitPalette.modeHex("river-bus"), name: "River Bus")
        case "cable-car":
            return ModeBadge(mode: mode, symbol: "cablecar.fill", hex: TransitPalette.modeHex("cable-car"), name: "Cable car")
        case "bus":
            return ModeBadge(mode: mode, symbol: "bus.doubledecker.fill", hex: TransitPalette.modeHex("bus"), name: "Bus")
        default:
            return ModeBadge(mode: mode, symbol: "tram.fill", hex: TransitPalette.neutralHex, name: mode.capitalized)
        }
    }

    /// Which mode leads when a place serves several: the one you would
    /// call it by ("Woolwich Arsenal DLR" before its buses).
    static let priority = ["tube", "elizabeth-line", "overground", "dlr", "national-rail", "tram", "river-bus", "cable-car", "bus"]

    /// Every mode at a station, most important first. National Rail CRS
    /// entries carry ["national-rail"]; a station with no modes is
    /// guessed from its id.
    static func badges(for station: Station) -> [ModeBadge] {
        var modes = station.modes ?? []
        if modes.isEmpty {
            if StationSearchCleanup.isNationalRailCRS(station.id) { modes = ["national-rail"] }
            else if station.id.hasPrefix("490") { modes = ["bus"] }
            else if station.id.hasPrefix("940GZZDL") { modes = ["dlr"] }
            else if station.id.hasPrefix("940GZZCR") { modes = ["tram"] }
            else if station.id.hasPrefix("930G") { modes = ["river-bus"] }
            else if station.id.hasPrefix("940GZZLU") { modes = ["tube"] }
            else { modes = ["national-rail"] }
        }
        let ordered = modes.sorted { (priority.firstIndex(of: $0) ?? 99) < (priority.firstIndex(of: $1) ?? 99) }
        var seen = Set<String>()
        return ordered.filter { seen.insert($0).inserted }.map(forMode)
    }
}

/// A bus stop before it is picked: a small red rounded square (the same
/// shape as the bus badge everywhere else, Change 27), so dozens of
/// them read as texture under the stations rather than competing.
struct BusStopDot: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 18 * 0.28, style: .continuous)
            .fill(Color(hex: "#DC241F").gradient)
            .frame(width: 18, height: 18)
            .overlay(Image(systemName: "bus.doubledecker.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
            .overlay(RoundedRectangle(cornerRadius: 18 * 0.28, style: .continuous).stroke(.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
    }
}

/// A rounded square in the mode's colour with its white glyph — the
/// building block every mode marker, cluster and board row leads with.
///
/// Geometry and shading follow Apple's own Maps/Wallet transit badges
/// rather than the bare spec snippet: a continuous (squircle) corner,
/// a restrained top-leading highlight instead of a loud full-face
/// gradient, and a 0.75pt inner white hairline for separation from the
/// fill so the glyph still reads crisply at 18pt. No drop shadow here —
/// callers that place `ModeGlyph` on a plate or pill (StationMarker,
/// ModeCluster) already shadow that container; a second shadow on the
/// glyph itself would double up and look muddy.
struct ModeGlyph: View {
    let badge: ModeBadge
    var size: CGFloat = 24
    /// nil = always-colour rendering (map markers, which aren't themed).
    /// Pass the current `LCStyle` anywhere High Contrast must turn this
    /// mono.
    var style: LCStyle? = nil
    /// A 2pt white ring, for map markers in High Contrast (spec §5) where
    /// colour is kept but needs a boundary against the (unthemed) map.
    var ring: Bool = false

    private var corner: CGFloat { size * 0.28 }

    /// Change 54: the Underground is JB's own artwork (asset `TubeGlyph`,
    /// one image for light and dark, cut to a circle): red ring, white
    /// band, a white train with lit headlamps in a dark tunnel. Still
    /// round, unlike the rounded square every other mode uses, so it can't
    /// be mistaken for the red bus badge. Replaces Change 26's drawn halo
    /// (Change 51's disc and Change 53's red-train art never shipped).
    /// High Contrast keeps the drawn achromatic disc.
    private var isTube: Bool { badge.mode == "tube" }

    var body: some View {
        let hc = style?.isHighContrast == true
        ZStack {
            if isTube {
                if hc {
                    // High Contrast unchanged from Change 26: white disc,
                    // thick black rim, black icon (achromatic, spec §5).
                    Circle().fill(Color.white)
                    Circle().strokeBorder(Color.black, lineWidth: max(1.5, size * 0.14))
                    Image(systemName: badge.symbol)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(Color.black)
                } else {
                    Image(decorative: "TubeGlyph")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                }
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(hc ? AnyShapeStyle(Color.black) : AnyShapeStyle(badge.color.gradient))
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(hc ? 0 : 0.16), lineWidth: 0.75)
                Image(systemName: badge.symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            Group {
                if isTube { Circle().stroke(.white, lineWidth: hc ? 1.5 : (ring ? 2 : 0)) }
                else { RoundedRectangle(cornerRadius: corner, style: .continuous).stroke(.white, lineWidth: hc ? 1.5 : (ring ? 2 : 0)) }
            }
        )
        .accessibilityLabel(badge.name)
    }
}

/// A named line, operator or route in its own colour and name — the
/// "which one" to ModeGlyph's "what kind" (spec §2.2). Continuous
/// corner to match ModeGlyph; text is tracked and allowed to tighten
/// slightly so "Hammersmith & City" at 12pt doesn't feel cramped.
struct LineChip: View {
    let line: String
    let mode: String?
    let style: LCStyle
    var compact = false
    var showsMode = false

    var body: some View {
        let hex = TransitPalette.identityHex(line: line, mode: mode)
        let badge = ModeBadge.forMode(mode ?? "")
        let hc = style.isHighContrast
        let dark = style.isDark && TransitPalette.luminance(hex) < 0.08
        HStack(spacing: 5) {
            if showsMode {
                Image(systemName: badge.symbol).font(.system(size: compact ? 10 : 11, weight: .bold))
            }
            Text(line)
                .font(style.f(compact ? 12 : 13, .bold))
                .tracking(0.1)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .allowsTightening(true)
        }
        .foregroundColor(hc ? .white : TransitPalette.textColor(onHex: hex))
        .padding(.horizontal, compact ? 6 : 8)
        .frame(height: compact ? 22 : 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hc ? Color.black : Color(hex: hex)))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(hc ? .white : style.tokens.muted.opacity(dark ? 0.6 : 0), lineWidth: hc ? 1.5 : 1)
        )
        .accessibilityLabel(badge.mode.isEmpty ? line : "\(badge.name) \(line)")
    }
}

/// Bus route numbers and river route codes (RB1…RB6) — spec §2.3.
///
/// Both carry their TransitPalette colour (bus red, river blue/specific):
/// `IdentityChip` is a general-purpose chip used standalone at most call
/// sites (board rows, journey headers — no adjacent ModeGlyph), so
/// leaving bus routes uncoloured would silently drop mode identity
/// everywhere except the handful of places a ModeGlyph does sit beside
/// it. A touch of colour repetition there is a smaller cost than a
/// colourless badge everywhere else.
struct RouteBadge: View {
    let route: String
    let style: LCStyle

    var body: some View {
        let river = TransitPalette.isRiverRoute(route)
        let hex: String? = river ? TransitPalette.identityHex(line: route, mode: "river-bus")
            : (TransitPalette.isBusRoute(route) ? TransitPalette.modeHex("bus") : nil)
        Text(route.uppercased())
            .font(style.f(13, .heavy))
            .tracking(0.2)
            .monospacedDigit()
            .lineLimit(1)
            .foregroundColor(style.isHighContrast ? .white : (hex.map(TransitPalette.textColor(onHex:)) ?? style.tokens.ink))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(style.isHighContrast ? Color.black : (hex.map { Color(hex: $0) } ?? style.tokens.background))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(style.isHighContrast ? .white : style.tokens.divider, lineWidth: style.isHighContrast ? 1.5 : 1)
            )
            .accessibilityLabel(river ? "River bus \(route)" : "Bus \(route)")
    }
}

/// Picks LineChip or RouteBadge for a departure/leg. Feature code calls
/// this, never the two above directly.
struct IdentityChip: View {
    let line: String
    let mode: String?
    let style: LCStyle
    var compact = false
    var showsMode = false

    var body: some View {
        if TransitPalette.isBusRoute(line) || TransitPalette.isRiverRoute(line) {
            RouteBadge(route: line, style: style)
        } else {
            LineChip(line: line, mode: mode, style: style, compact: compact, showsMode: showsMode)
        }
    }
}

/// Several modes at one place, most important first, capped with a
/// "+N" rather than ever wrapping (spec §2.4).
struct ModeCluster: View {
    let modes: [ModeBadge]
    let style: LCStyle
    var size: CGFloat = 18
    var max: Int = 4

    var body: some View {
        HStack(spacing: 4) {
            ForEach(modes.prefix(max), id: \.mode) { ModeGlyph(badge: $0, size: size, style: style) }
            if modes.count > max {
                Text("+\(modes.count - max)")
                    .font(style.f(11, .bold))
                    .foregroundColor(style.tokens.muted)
            }
            if style.isHighContrast, let lead = modes.first {
                Text(lead.name).font(style.f(12, .semibold)).foregroundColor(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(modes.map(\.name).joined(separator: ", "))
    }
}

/// A journey in one line: glyph+chip, a walk glyph between changes,
/// glyph+chip again — spec §2.5. Used by the Commute route summary,
/// Journey header, Choose-journey cards and saved-route rows.
struct RouteStrip: View {
    /// One position in the strip, built from either leg type so the
    /// Commute summary, the Journey chooser and saved routes all draw
    /// the same thing.
    private struct Item: Identifiable {
        let id: Int
        let isWalking: Bool
        let mode: String?
        let line: String
        let minutes: Int?
        /// Change 13: the ride's direction, worked out from its own end points (no official feed for a planned leg).
        /// R168 (Change 183): drawn in the Change 124 form, italic bound + compass needle, never "[EB]".
        var direction: DirectionLabel? = nil
    }

    private let items: [Item]
    let style: LCStyle

    /// Live journey legs (walking legs carry their minutes).
    init(legs: [JourneyLeg], style: LCStyle) {
        self.style = style
        items = legs.enumerated().map { index, leg in
            Item(id: index, isWalking: leg.isWalking, mode: leg.mode,
                 line: leg.lineName?.isEmpty == false ? leg.lineName! : leg.label,
                 minutes: leg.durationMinutes,
                 direction: leg.isWalking ? nil : DirectionLabel.legacy(sign: nil, workedOut: leg.inferredDirection))
        }
    }

    /// Saved routes (`CommuteRoute`) — always transit, never walking.
    init(commuteLegs: [CommuteLeg], style: LCStyle) {
        self.style = style
        items = commuteLegs.enumerated().map { index, leg in
            Item(id: index, isWalking: false, mode: leg.mode, line: leg.lineLabel, minutes: nil,
                 direction: DirectionLabel.legacy(sign: nil, workedOut: leg.inferredDirection))
        }
    }

    var body: some View {
        FlowRow(spacing: 6) {
            ForEach(items) { item in
                if item.id > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(style.tokens.muted)
                }
                if item.isWalking {
                    HStack(spacing: 3) {
                        Image(systemName: "figure.walk").font(.system(size: 14, weight: .semibold))
                        if let minutes = item.minutes, minutes > 0 {
                            // Change 12: with its unit, never a bare number.
                            Text("\(minutes) min").font(style.f(12, .semibold))
                        }
                    }
                    .foregroundColor(style.tokens.muted)
                    .accessibilityLabel("Walk \(item.minutes ?? 0) minutes")
                } else {
                    HStack(spacing: 4) {
                        ModeGlyph(badge: ModeBadge.forMode(item.mode ?? ""), size: 20, style: style)
                        // R69 (Change 141): its own width, never squeezed: the 486 chip drew as "…" on the card.
                        IdentityChip(line: item.line, mode: item.mode, style: style, compact: true).fixedSize()
                        // Change 13 (2026-10-10): every ride carries its direction, worked out from the leg's own
                        // end points (no official feed here). R168 (Change 183): italic bound + compass needle, the
                        // view the new screens use; VoiceOver "heading east, worked out by the app" (R165).
                        if let direction = item.direction {
                            TripDirectionText(TripDirectionModel(direction))
                                .legacyBoundFace(style, 12, .bold)
                                .font(style.f(12, .bold)).foregroundColor(style.tokens.muted)
                        }
                    }
                }
            }
        }
    }
}
