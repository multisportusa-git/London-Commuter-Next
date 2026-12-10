import Presentation
import Application
import Domain
import SwiftUI

// The brand mark and splash screen, drawn from the exact geometry in
// the Design canvas's Logo.dc.html (64×64 grid: rounded-square badge,
// corner radius 14; top chevron 23,11→38,20→23,29; bottom chevron
// 41,35→26,44→41,53; stroke 5.2, round caps/joins) with the Day /
// Night / High Contrast colorings from LogoDayNight.dc.html.

// MARK: - Chevron path on the 64-unit logo grid

struct LogoChevron: Shape {
    let points: [(CGFloat, CGFloat)] // 64-grid coordinates

    func path(in rect: CGRect) -> Path {
        let s = rect.width / 64
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: rect.minX + first.0 * s, y: rect.minY + first.1 * s))
        for p in points.dropFirst() {
            path.addLine(to: CGPoint(x: rect.minX + p.0 * s, y: rect.minY + p.1 * s))
        }
        return path
    }
}

// MARK: - The badge mark

struct LogoMark: View {
    let tokens: ThemeTokens

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let corner = size * 14 / 64
            let stroke = size * 5.2 / 64

            ZStack {
                VStack(spacing: 0) {
                    // Top half — morning out.
                    UnevenRoundedRectangle(
                        topLeadingRadius: corner,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: corner
                    )
                    .fill(tokens.markTop)
                    // Bottom half — evening back.
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: corner,
                        bottomTrailingRadius: corner,
                        topTrailingRadius: 0
                    )
                    .fill(tokens.markBottom)
                }

                LogoChevron(points: [(23, 11), (38, 20), (23, 29)])
                    .stroke(tokens.markTopChevron,
                            style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))

                LogoChevron(points: [(41, 35), (26, 44), (41, 53)])
                    .stroke(tokens.markBottomChevron,
                            style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

// MARK: - Wordmark

struct Wordmark: View {
    let tokens: ThemeTokens
    var fontSize: CGFloat = 24

    var body: some View {
        HStack(spacing: 0) {
            Text("London")
                .fontWeight(.regular)
                .foregroundColor(tokens.ink)
            Text("Commuter")
                .fontWeight(.bold)
                .foregroundColor(tokens.wordmarkAccent)
        }
        .font(.system(size: fontSize))
    }
}

// MARK: - Splash screen

struct SplashScreenView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = AppAmbient.now()

    /// Whole sequence, start to hand-off.
    static let duration: TimeInterval = 4.0

    /// DEBUG: `-qaSplashAt 1.3` holds the splash on that moment so each
    /// beat can be screenshotted.
    static var frozenTime: Double? {
        #if DEBUG
        if let raw = AppAmbient.launch.string(.qaSplashAt) { return Double(raw) }
        #endif
        return nil
    }

    // One idea, told quietly: the lines of a city drawing themselves and
    // resolving into the mark - out in the morning, back in the evening.
    // No scenery, no characters; line, light and type only.
    private static let ink = Color(hex: "#0A0A0C")
    private static let lines: [(points: [CGPoint], color: Color, delay: Double)] = [
        ([CGPoint(x: -30, y: 250), CGPoint(x: 90, y: 300), CGPoint(x: 150, y: 372), CGPoint(x: 195, y: 404)], Color(hex: "#FF6A00"), 0.00),
        ([CGPoint(x: 420, y: 205), CGPoint(x: 322, y: 262), CGPoint(x: 252, y: 352), CGPoint(x: 195, y: 404)], Color(hex: "#3DA5FF"), 0.10),
        ([CGPoint(x: -30, y: 640), CGPoint(x: 72, y: 572), CGPoint(x: 142, y: 470), CGPoint(x: 195, y: 404)], Color(hex: "#9B7BEA"), 0.20),
        ([CGPoint(x: 420, y: 668), CGPoint(x: 330, y: 590), CGPoint(x: 250, y: 468), CGPoint(x: 195, y: 404)], Color(hex: "#19C3B1"), 0.30),
        ([CGPoint(x: 195, y: -30), CGPoint(x: 204, y: 150), CGPoint(x: 188, y: 300), CGPoint(x: 195, y: 404)], Color(hex: "#F2F2F7"), 0.15),
    ]
    private static let river: [CGPoint] = [
        CGPoint(x: -40, y: 520), CGPoint(x: 70, y: 470), CGPoint(x: 150, y: 520), CGPoint(x: 230, y: 560),
        CGPoint(x: 300, y: 500), CGPoint(x: 360, y: 430), CGPoint(x: 440, y: 450),
    ]

    private func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
    private func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
    private func easeOut(_ x: Double) -> Double { let c = min(1, max(0, x)); return 1 - pow(1 - c, 3) }

    var body: some View {
        TimelineView(.animation) { context in
            let t = Self.frozenTime ?? (reduceMotion ? Self.duration : min(Self.duration, context.date.timeIntervalSince(start)))
            let settle = ease(ramp(t, 1.25, 2.0))          // lines give way to the mark
            let mark = easeOut(ramp(t, 1.35, 2.05))
            GeometryReader { geo in
                let scale = max(geo.size.width / 390, geo.size.height / 844)
                ZStack {
                    Self.ink
                    // A single soft light behind where the mark will land.
                    RadialGradient(colors: [Color(hex: "#FF6A00").opacity(0.22 * mark), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.478), startRadius: 0, endRadius: 300 * scale)
                    RadialGradient(colors: [Color.white.opacity(0.06), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.2), startRadius: 0, endRadius: 520 * scale)

                    ZStack {
                        // The river: wide, dark, barely there.
                        SplashCurve(points: Self.river)
                            .trim(from: 0, to: easeOut(ramp(t, 0.0, 1.1)))
                            .stroke(Color(hex: "#1B2B44"), style: StrokeStyle(lineWidth: 44, lineCap: .round, lineJoin: .round))
                            .opacity(0.9 - 0.55 * settle)

                        // Five lines converge on one point.
                        ForEach(Array(Self.lines.enumerated()), id: \.offset) { _, line in
                            let drawn = easeOut(ramp(t, 0.15 + line.delay, 1.25 + line.delay))
                            let curve = SplashCurve(points: line.points)
                            ZStack {
                                curve.trim(from: 0, to: drawn)
                                    .stroke(line.color.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                                    .blur(radius: 8)
                                curve.trim(from: 0, to: drawn)
                                    .stroke(line.color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                                // The train: a point of light at the head of the line.
                                curve.trim(from: max(0, drawn - 0.012), to: drawn)
                                    .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                                    .shadow(color: line.color, radius: 8)
                                    .opacity(drawn > 0.01 && drawn < 0.995 ? 1 : 0)
                                // Stations, appearing as the line passes them.
                                ForEach(1..<3, id: \.self) { index in
                                    let p = line.points[index]
                                    Circle().fill(Self.ink)
                                        .overlay(Circle().stroke(line.color, lineWidth: 2.5))
                                        .frame(width: 11, height: 11)
                                        .position(p)
                                        .opacity(ramp(drawn, Double(index) * 0.33, Double(index) * 0.33 + 0.08))
                                }
                            }
                            .opacity(1 - 0.82 * settle)
                        }
                    }
                    .frame(width: 390, height: 844)
                    .scaleEffect(scale * (1 + 0.06 * settle))
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                    // The mark draws in where the lines met; the wordmark follows.
                    VStack(spacing: 26) {
                        SplashMark(progress: ramp(t, 1.35, 2.25))
                            .frame(width: 112, height: 112)
                            .shadow(color: Color(hex: "#FF6A00").opacity(0.35 * mark), radius: 30, y: 12)
                            .scaleEffect(0.9 + 0.1 * mark)
                            .opacity(mark)
                        VStack(spacing: 8) {
                            HStack(spacing: 0) {
                                Text("London").fontWeight(.regular).foregroundColor(.white)
                                Text("Commuter").fontWeight(.semibold).foregroundColor(Color(hex: "#FF8A3D"))
                            }
                            .font(.system(size: 30, design: .default))
                            .tracking(-0.4)
                            // Soft backglow behind the subtitle (no ripple); slow pulse, static under Reduce Motion.
                            let pulse = reduceMotion ? 0.0 : 0.5 + 0.5 * sin(max(0, t - 2.25) * 1.6)
                            Text("Know Before You Go")
                                .font(.system(size: 15, weight: .regular))
                                .foregroundColor(.white.opacity(0.55))
                                .shadow(color: Color(hex: "#FF8A3D").opacity(0.30 + 0.20 * pulse), radius: 8)
                                .shadow(color: Color(hex: "#FF8A3D").opacity(0.18 + 0.12 * pulse), radius: 14)
                                .opacity(ramp(t, 2.25, 2.6))
                        }
                        .opacity(ramp(t, 1.95, 2.35))
                        .offset(y: 8 * (1 - ease(ramp(t, 1.95, 2.35))))
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.478 + 62)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("London Commuter. Know Before You Go.")
                }
            }
            .ignoresSafeArea()
        }
        .onAppear { start = AppAmbient.now() }
    }
}

/// A smooth curve through points given on the 390 x 844 design grid.
struct SplashCurve: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        for i in 1..<points.count {
            let previous = points[i - 1], current = points[i]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            if i == 1 { path.addLine(to: mid) } else { path.addQuadCurve(to: mid, control: previous) }
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}

/// The brand mark as used everywhere in the app and as the app icon:
/// the gradient badge from the splash (JB, 2026-10-06), fully drawn.
struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        SplashMark(progress: 1)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The approved brand mark, assembling itself: the badge fades up, then
/// the outbound chevron draws, then the return one.
struct SplashMark: View {
    let progress: Double

    private func phase(_ a: Double, _ b: Double) -> Double { min(1, max(0, (progress - a) / (b - a))) }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let corner = size * 14 / 64
            let stroke = size * 5.2 / 64
            ZStack {
                VStack(spacing: 0) {
                    UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner)
                        .fill(LinearGradient(colors: [Color(hex: "#FF8A2A"), Color(hex: "#FF6A00")], startPoint: .top, endPoint: .bottom))
                    UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner)
                        .fill(LinearGradient(colors: [Color(hex: "#2A2A2E"), Color(hex: "#1C1C1E")], startPoint: .top, endPoint: .bottom))
                }
                .overlay(RoundedRectangle(cornerRadius: corner).stroke(Color.white.opacity(0.14), lineWidth: 1))
                LogoChevron(points: [(23, 11), (38, 20), (23, 29)])
                    .trim(from: 0, to: phase(0.25, 0.65))
                    .stroke(Color(hex: "#1C1C1E"), style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
                LogoChevron(points: [(41, 35), (26, 44), (41, 53)])
                    .trim(from: 0, to: phase(0.55, 1.0))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
            }
            .frame(width: size, height: size)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

#Preview("Day") {
    let s = AppSettings(defaults: MemoryKeyValueStore())
    s.theme = .day
    return SplashScreenView().environmentObject(s)
}

#Preview("Night") {
    let s = AppSettings(defaults: MemoryKeyValueStore())
    s.theme = .night
    return SplashScreenView().environmentObject(s)
}

#Preview("High Contrast") {
    let s = AppSettings(defaults: MemoryKeyValueStore())
    s.theme = .highContrast
    return SplashScreenView().environmentObject(s)
}
