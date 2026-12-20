import SwiftUI

// The page scaffold of the Glow design system: the glow behind a page, the hero and its strips.

// MARK: - Background

struct GlowAura: View {
    var hue: Double
    var soft = false
    /// A quieter glow for pages whose colour names the measure rather than a state.
    /// Greens and pinks read far brighter than blues at the same strength, so these are desaturated, not just faded.
    var calm = false
    /// Turns the whole glow down. Purples read heavier than the other page colours at the same strength,
    /// so blood pressure uses about two thirds.
    var strength = 1.0

    var body: some View {
        let s = calm ? 0.62 : 0.95, lift = calm ? 0.16 : 0
        ZStack {
            Circle().fill(Glow.hsl(hue, s, 0.60 + lift, opacity: 0.9)).frame(width: 340, height: 340).offset(x: -50, y: 0)
            Circle().fill(Glow.hsl(hue + 24, s - 0.05, 0.66 + lift * 0.8, opacity: 0.7)).frame(width: 290, height: 290).offset(x: 95, y: -40)
            Circle().fill(Glow.hsl(hue - 16, s, 0.70 + lift * 0.7, opacity: 0.6)).frame(width: 310, height: 310).offset(x: 10, y: 130)
        }
        .blur(radius: 58)
        .opacity((calm ? 0.8 : soft ? 0.62 : 1) * strength)
        .frame(height: 520, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(Motion.glow, value: hue)
    }
}

/// A scrolling page on paper with the glow behind its top.
struct GlowScreen<Content: View>: View {
    var hue: Double
    var soft = false
    var calm = false
    var strength = 1.0
    /// A page's own picture behind its hero. `lift` is how far it reaches up behind the navigation bar.
    var art: AnyView?
    var artLift: CGFloat = 0
    /// False when the art is itself the glow (battery, stress).
    var aura = true
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var model
    @Environment(\.pager) private var pager
    @Environment(\.pageShowing) private var showing
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Group(subviews: content) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.element.id) { index, view in
                        view.modifier(Arrive(index: index))
                    }
                }
            }
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) { art?.offset(y: -artLift).modifier(HeldGlow(pager: pager)) }
                .background(alignment: .top) { if aura { GlowAura(hue: hue, soft: soft, calm: calm, strength: strength).offset(y: -150).modifier(HeldGlow(pager: pager)) } }
        }
        // Tells the top bar when this page has scrolled, and again when it becomes the page on show.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 28 } action: { _, now in
            scrolled = now
            if showing, pager != nil { model.pageScrolled = now }
        }
        .onChange(of: showing, initial: true) { if showing, pager != nil { model.pageScrolled = scrolled } }
        // In the pager a glow is drawn outside its own page while that page slides, so the page must not clip it.
        .scrollClipDisabled(pager != nil)
        // In the pager the page runs under the bars, so it leaves room for them itself.
        .contentMargins(.top, pager?.top ?? 0, for: .scrollContent)
        .contentMargins(.bottom, pager?.bottom ?? 0, for: .scrollContent)
        // Pulling down on any page reads Apple Health again.
        .refreshable { await model.refresh() }
        // The system's own iOS 26 treatment where the page passes under the bars: a soft blur, no hard line.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollIndicators(.hidden)
        // The pager has its own paper behind every page; a second sheet here would hide the neighbour's glow.
        .background(pager == nil ? Glow.paper : Color.clear)
        .foregroundStyle(Glow.ink)
    }
}

// MARK: - Hero

struct Hero: View {
    var label: String
    var value: String
    var unit: String?
    var verdict: String
    var sentence: String?
    /// Makes the number beat at this many beats a minute.
    var beat: Double?
    /// A drawing that belongs to the hero, placed under the description.
    var accessory: AnyView?
    /// Height kept under the description for the accessory, used or not, so every hero is
    /// the same height and what follows starts at the same place on every page. Nil lets a tall accessory
    /// take the room it needs (the steps climb).
    var slot: CGFloat? = 76

    /// The same on every page. Long values shrink to fit.
    private let size: CGFloat = 108
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            words
            if accessory == nil {
                // No strip: only a little air, so the first card sits close under the words.
                Color.clear.frame(height: 14)
            } else if let slot {
                // The strip sits at the foot of the slot, so the four lines of text above it have air.
                // The slot is a minimum: at large text sizes the strip's labels stack and it grows.
                ZStack(alignment: .bottom) {
                    Color.clear
                    if let accessory { accessory.padding(.bottom, 12) }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: slot)
            } else {
                accessory
            }
        }
    }

    /// The verdict and the sentence as one run of text: "Steady. Woke at 85 after 6h 10m of sleep."
    private var description: String {
        let parts = [verdict, sentence ?? ""].filter { !$0.isEmpty }
        guard parts.count == 2 else { return parts.first ?? " " }
        let first = parts[0].hasSuffix(".") ? parts[0] : parts[0] + "."
        return "\(first) \(parts[1])"
    }

    private var words: some View {
        VStack(spacing: 4) {
            Text(label.uppercased())
                .font(.footnote.weight(.semibold))
                .kerning(1.8)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Glow.ink.opacity(0.7))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(Glow.serif(size))
                    .foregroundStyle(Glow.ink)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(Motion.number, value: value)
                if let unit {
                    Text(unit).font(.title3.weight(.medium)).foregroundStyle(Glow.ink.opacity(0.6))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .modifier(Beat(bpm: beat))
            // Three text styles and no more: the label, the number, and this description.
            // The description is the page's reading (`Reading`). Four lines are always reserved, so what follows
            // the hero sits at the same height on every page. At the accessibility text sizes it gets up to eight.
            Text(description)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                // Four lines at the ordinary sizes, six at the two largest ordinary ones, and no limit at the
                // accessibility sizes: a reading cut off mid-sentence is worse than a taller hero.
                .lineLimit(typeSize.isAccessibilitySize ? 40 : typeSize >= .xxLarge ? 6 : 4, reservesSpace: !typeSize.isAccessibilitySize)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                .foregroundStyle(Glow.ink.opacity(0.78))
                .frame(maxWidth: 310)
                .padding(.top, 4)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Segmented strips

extension View {
    /// Names the two ends of a hero strip under it, so the strip explains itself:
    /// "Empty" and "Full", the day's lowest and highest, bedtime and waking.
    func stripEnds(_ low: String, _ high: String) -> some View {
        VStack(spacing: 5) {
            self
            // Side by side when both fit; one under the other at large text sizes, where they would be cut.
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(low)
                    Spacer(minLength: 8)
                    Text(high)
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(low)
                    Text(high)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(Glow.ink.opacity(0.72))
            .padding(.horizontal, 36)
        }
    }
}

/// The one-row gauge under a hero's description. Every page in the bar has one, so the six
/// heroes match: battery and stress fill toward 100, steps toward a usual day, heart rate and weight show where
/// the number sits between the lowest and highest of the day or period. Sleep draws its night instead (`SleepStrip`).
struct HeroGauge: View {
    /// Share filled, 0 to 1. Nil leaves the track empty.
    var fill: Double?
    var tint: Color
    /// What the two ends of the strip stand for.
    var low: String
    var high: String

    var body: some View {
        // A value at the very bottom of its range still lights one pill, so the strip never looks switched off.
        DotStrip(columns: 34, rows: 1, fill: fill.map { $0.clamped(1.0 / 34, 1) } ?? 0, tint: tint, trackTint: Glow.track(tint), pillHeight: 18)
            .padding(.horizontal, 36)
            .accessibilityHidden(true)
            .stripEnds(low, high)
    }

    /// Where a value sits between two ends. Nil when the ends are the same.
    static func share(_ value: Double, from lo: Double, to hi: Double) -> Double? {
        hi > lo ? (value - lo) / (hi - lo) : nil
    }
}

/// Rows of small pills, filled from the left. Today's battery gauge and every zone bar use it.
/// The pills fill up when the strip first appears and glide when the value changes.
struct DotStrip: View {
    var columns = 34
    var rows = 1
    /// Share filled, 0 to 1.
    var fill: Double
    /// Position of an extra marker, 0 to 1.
    var marker: Double?
    var tint: Color = Glow.ink
    var markerTint: Color = Glow.ink
    var trackTint: Color = Glow.ink.opacity(0.13)
    /// Height of one pill. The battery gauge uses a taller one.
    var pillHeight: CGFloat = 5.5

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DotStripPills(columns: columns, rows: rows, fill: shown || reduceMotion ? fill : 0, marker: marker,
                      tint: tint, markerTint: markerTint, trackTint: trackTint, pillHeight: pillHeight)
            .animation(reduceMotion ? nil : Motion.fill, value: fill)
            .onAppear {
                guard !shown else { return }
                withAnimation(reduceMotion ? nil : Motion.fill.delay(0.12)) { shown = true }
            }
    }
}

/// The drawing behind `DotStrip`. `fill` is animatable, so the pills light up one after another.
private struct DotStripPills: View, Animatable {
    var columns: Int
    var rows: Int
    var fill: Double
    var marker: Double?
    var tint: Color
    var markerTint: Color
    var trackTint: Color
    var pillHeight: CGFloat

    var animatableData: Double {
        get { fill }
        set { fill = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 2.4, rowGap: CGFloat = 3
            let w = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            let h = (size.height - rowGap * CGFloat(rows - 1)) / CGFloat(rows)
            let filled = Int((fill.clamped(0, 1) * Double(columns)).rounded())
            let markerColumn = marker.map { min(columns - 1, max(0, Int(($0 * Double(columns)).rounded()) - 1)) }
            for row in 0..<rows {
                for col in 0..<columns {
                    let rect = CGRect(x: CGFloat(col) * (w + gap), y: CGFloat(row) * (h + rowGap), width: w, height: h)
                    let color = col < filled ? tint : col == markerColumn ? markerTint : trackTint
                    ctx.fill(Path(roundedRect: rect, cornerRadius: h / 2), with: .color(color))
                }
            }
        }
        .frame(height: CGFloat(rows) * pillHeight + CGFloat(rows - 1) * 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Arriving and the pager

/// A card rising into place as its page arrives, each a moment after the one above.
private struct Arrive: ViewModifier {
    var index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 16)
            .onAppear {
                guard !shown else { return }
                let animation = reduceMotion ? Motion.fade : Motion.enter.delay(Double(min(index, 6)) * Motion.stagger)
                withAnimation(animation) { shown = true }
            }
    }
}

/// Set on pages shown side by side in the main pager. The pager runs edge to edge so each page's glow
/// reaches behind the bars, and tells its pages how much room the bars take.
struct PagerContext: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    /// The width of a page, so a page's glow can tell how far it is from the middle of the screen.
    var width: CGFloat = 0
}

/// Holds a page's glow still while the page slides sideways, and fades it by how far the page has gone.
/// With every page doing this, the content moves but the backgrounds blend into each other in place,
/// so two colours never meet in a line. Outside the pager it does nothing.
private struct HeldGlow: ViewModifier {
    var pager: PagerContext?

    func body(content: Content) -> some View {
        if let width = pager?.width, width > 0 {
            content.visualEffect { view, proxy in
                let away = width / 2 - proxy.frame(in: .global).midX
                return view.offset(x: away).opacity(1 - min(1, abs(away) / width))
            }
        } else {
            content
        }
    }
}

extension EnvironmentValues {
    @Entry var pager: PagerContext?
    /// False on a pager page that is not the one on screen, so anything that keeps moving can stop.
    /// Pages beside the one showing are built and laid out, and count as "visible" to their own scroll view.
    @Entry var pageShowing = true
}
