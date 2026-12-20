import SwiftUI

// Each main page draws its own picture behind or under the hero number, built from the measure's own shape:
// battery is a level, stress a band, sleep a strip, steps a climb, heart rate a beat.
// All of it uses Glow's vocabulary (the glow, pills, ink) and the springs in `Motion`.

// MARK: - Battery: the glow is the level

/// The glow fills the hero from the bottom up to the battery level, and breathes slowly.
struct BatteryLevelArt: View {
    /// 0 to 100.
    var level: Double

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The art's own height.
    var height: CGFloat = 650
    /// How far the art reaches up behind the navigation bar.
    static let lift: CGFloat = 150
    private let fade: CGFloat = 110

    /// Distance from the bottom of the art to the surface for a level: 100 sits just under the navigation bar.
    private func surface(_ value: Double) -> CGFloat { 90 + (height - 250) * value.clamped(0, 100) / 100 }

    var body: some View {
        let hue = Glow.batteryHue(level)
        let fill = (shown || reduceMotion ? surface(level) : 40) + fade
        ZStack(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                Ellipse().fill(Glow.hsl(hue, 0.95, 0.60, opacity: 0.9)).frame(width: 360, height: fill + 120).offset(x: -70, y: 40)
                Ellipse().fill(Glow.hsl(hue + 24, 0.90, 0.66, opacity: 0.75)).frame(width: 320, height: fill + 80).offset(x: 100, y: 60)
                Ellipse().fill(Glow.hsl(hue - 16, 0.95, 0.70, opacity: 0.6)).frame(width: 300, height: fill).offset(x: 10, y: 90)
            }
            .blur(radius: 46)
            .frame(maxWidth: .infinity)
            .frame(height: fill, alignment: .bottom)
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
                    Color.black
                    // The pool has no floor: it thins out into the paper under the hero.
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 90)
                }
            }
            // The level breathes: a slow rise and fall of a few points. With energy to spare it is fuller and a
            // little quicker; when the battery is low it barely moves. Small enough to miss unless you look.
            .modifier(Breathe(depth: 2 + 6 * level.clamped(0, 100) / 100, period: 11 - 4 * level.clamped(0, 100) / 100))
        }
        .frame(height: height, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : Motion.fill, value: level)
        .onAppear {
            guard !shown else { return }
            withAnimation(reduceMotion ? nil : Motion.fill.delay(0.1)) { shown = true }
        }
    }
}

/// A slow rise and fall. It stops while its page is off screen, and does nothing under Reduce Motion.
private struct Breathe: ViewModifier {
    /// Points of travel either side of rest.
    var depth: Double
    /// Seconds for one breath.
    var period: Double

    // Not visible until the page says so: pages are built before they are swiped to.
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageShowing) private var pageShowing

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !visible || !pageShowing || reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            content.offset(y: -sin(time * 2 * .pi / period) * depth)
        }
        .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
    }
}

// MARK: - Stress: the day as a band

/// The day's stress as a soft band of colour behind the number: low and level on a calm day, higher and
/// more uneven on a hard one. It is the page's glow given the day's shape, and nothing else: no line,
/// no pictures.
///
/// How it feels comes from how it moves. The band breathes: slowly and barely at all when stress is low,
/// a little quicker and deeper as it rises. The movement is small enough to miss unless you look for it.
struct StressBandArt: View {
    /// Stress readings through the day, oldest first, 0 to 100.
    var values: [Double]
    var hue: Double
    /// The stress being shown, 0 to 1, which sets how the band breathes.
    var tension: Double

    static let height: CGFloat = 460
    static let lift: CGFloat = 110

    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageShowing) private var pageShowing

    /// Half-hour averages of the scored blocks, which is as fine as the band can show.
    static func values(for day: DayResult) -> [Double] {
        stride(from: 0, to: day.blocks.count, by: 6).compactMap { i in
            day.blocks[i..<min(i + 6, day.blocks.count)].compactMap(\.stress).mean
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !visible || !pageShowing || reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                // Two layers a beat apart, so the band shifts within itself instead of bobbing as one piece.
                let back = band(width: geo.size.width, time: time, phase: 0)
                let front = band(width: geo.size.width, time: time, phase: 1.9)
                ZStack {
                    back.stroke(Glow.hsl(hue + 20, 0.85, 0.70, opacity: 0.42), lineWidth: 150).blur(radius: 40)
                    front.stroke(Glow.hsl(hue, 0.88, 0.62, opacity: 0.55), style: StrokeStyle(lineWidth: 64, lineCap: .round)).blur(radius: 24)
                }
            }
        }
        .frame(height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        .animation(Motion.glow, value: hue)
    }

    /// A smooth line through the readings, spread across the full width and a little past each edge,
    /// with a slow swell passing along it.
    private func band(width: CGFloat, time: Double, phase: Double) -> Path {
        // 0 sits just under the hero's description; 100 is up behind the label.
        let base = Self.lift + 300, perPoint: CGFloat = 2.0
        // Low stress: a breath every nine seconds, three points deep. High: every three seconds, eight points.
        let period = 9 - 6 * tension, depth = 3 + 5 * tension
        let points = values.enumerated().map { i, v in
            let along = Double(i) / Double(max(1, values.count - 1))
            let swell = sin(time * 2 * .pi / period + along * 3.2 + phase) * depth
            return CGPoint(x: -20 + (width + 40) * along, y: base - CGFloat(v.clamped(0, 100)) * perPoint + swell)
        }
        return Path { p in
            guard let first = points.first else { return }
            p.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                let mid = (a.x + b.x) / 2
                p.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
            }
        }
    }
}

// MARK: - Sleep: the night as a strip

/// The night as one row of tall pills, the same gauge Home uses for battery, but each pill takes the colour
/// of the sleep stage at that point of the night: bedtime at the left, waking at the right.
struct SleepStrip: View {
    var sleep: SleepResult
    private let columns = 34

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SleepStripPills(sleep: sleep, columns: columns, progress: shown || reduceMotion ? 1 : 0)
            .frame(height: 18)
            .padding(.horizontal, 36)
            .accessibilityHidden(true)
            // Pages in the pager are built before they are swiped to, so "on appear" fires off screen.
            // The strip fills each time it actually comes into view, like the battery gauge on Today.
            .onScrollVisibilityChange(threshold: 0.6) { visible in
                if visible {
                    withAnimation(reduceMotion ? nil : Motion.fill.delay(0.1)) { shown = true }
                } else {
                    shown = false
                }
            }
    }
}

/// The drawing behind `SleepStrip`. `progress` runs 0 to 1 as the pills take their colour from the left.
private struct SleepStripPills: View, Animatable {
    var sleep: SleepResult
    var columns: Int
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 2.4
            let w = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let night = sleep.wake.timeIntervalSince(sleep.bedtime)
            for col in 0..<columns {
                let share = (Double(col) + 0.5) / Double(columns)
                let moment = sleep.bedtime.addingTimeInterval(night * share)
                // Time between segments counts as awake.
                let stage = sleep.segments.first { $0.start <= moment && moment < $0.end }?.stage ?? .awake
                let rect = CGRect(x: CGFloat(col) * (w + gap), y: 0, width: w, height: size.height)
                let color = share <= progress ? Glow.stageColor(stage) : Color.white.opacity(0.6)
                ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(color))
            }
        }
    }
}

// MARK: - Heart rate: a beat

/// Makes a number beat at a heart rate: two small swells per beat, with a ring spreading out behind it.
/// With Reduce Motion on it stays still, and it stops while its page is off screen.
struct Beat: ViewModifier {
    /// Beats per minute; nil leaves the content alone.
    var bpm: Double?
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageShowing) private var pageShowing

    func body(content: Content) -> some View {
        if let bpm, bpm > 20, !reduceMotion {
            // Thirty frames a second is as smooth as a swell this slow can look; uncapped, a 120 Hz screen redraws it four times as often.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !visible || !pageShowing)) { timeline in
                let period = 60 / bpm
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                content
                    .scaleEffect(1 + 0.035 * swell(phase, at: 0.12) + 0.018 * swell(phase, at: 0.34), anchor: UnitPoint(x: 0.5, y: 0.6))
                    .background {
                        Circle()
                            // Soft and faint on purpose: a breath of colour, not a drawn ring. The timing is the heart rate itself.
                            .stroke(Glow.heart.opacity(0.36 * (1 - phase)), lineWidth: 30)
                            .frame(width: 250, height: 250)
                            .scaleEffect(0.55 + 0.8 * phase)
                            .blur(radius: 22)
                    }
            }
            .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        } else {
            content
        }
    }

    /// A smooth bump of width 0.24 centred on `centre`, 0 elsewhere.
    private func swell(_ phase: Double, at centre: Double) -> Double {
        let distance = abs(phase - centre) / 0.12
        return distance >= 1 ? 0 : 0.5 * (1 + cos(.pi * distance))
    }
}
