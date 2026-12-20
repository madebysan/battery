import SwiftUI
import UIKit

/// The Glow design system: warm paper, dark ink, serif numerals, and a soft glow whose colour carries the state.
enum Glow {
    static let paper = Color(red: 0.984, green: 0.973, blue: 0.957)
    /// Corner radius of every card.
    static let cardRadius: CGFloat = 8
    static let ink = Color(red: 0.114, green: 0.102, blue: 0.090)
    /// `#746B62`: 5.2 to 1 on white and 4.9 to 1 on paper, so footnote-size text passes the 4.5 guideline.
    static let mute = Color(red: 0.455, green: 0.420, blue: 0.384)
    static let hairline = Color(red: 0.941, green: 0.922, blue: 0.894)
    static let track = Color(red: 0.937, green: 0.914, blue: 0.886)

    static let sleep = Color(red: 0.357, green: 0.400, blue: 0.788)
    static let steps = Color(red: 0.227, green: 0.655, blue: 0.427)
    static let heart = Color(red: 0.898, green: 0.282, blue: 0.302)
    static let weight = Color(red: 0.725, green: 0.659, blue: 0.573)
    static let pressure = Color(red: 0.557, green: 0.345, blue: 0.639)

    static let stageAwake = Color(red: 0.941, green: 0.659, blue: 0.420)
    static let stageREM = Color(red: 0.561, green: 0.706, blue: 0.949)
    static let stageCore = Color(red: 0.357, green: 0.498, blue: 0.878)
    static let stageDeep = Color(red: 0.227, green: 0.247, blue: 0.620)

    /// Hue, saturation and lightness, the way the prototype's colours were specified.
    static func hsl(_ h: Double, _ s: Double, _ l: Double, opacity: Double = 1) -> Color {
        let v = l + s * min(l, 1 - l)
        let sv = v == 0 ? 0 : 2 * (1 - l / v)
        let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        return Color(hue: hue, saturation: sv, brightness: v, opacity: opacity)
    }

    /// Red-orange when empty, through amber, to yellow-green when full.
    static func batteryHue(_ level: Double) -> Double { 10 + level * 0.95 }
    /// The battery's colour at a level, as the day chart and its key draw it.
    static func batteryColor(_ level: Double) -> Color { hsl(batteryHue(level), 0.88, 0.45) }
    /// Sleep on a chart: the capsules, bars and points that happened asleep.
    static let asleep = sleep.opacity(0.85)
    /// How far the bars not being read fade while a finger is held on a chart.
    static let dimmed = 0.45

    static func stressHue(_ zone: StressZone) -> Double {
        switch zone {
        case .low: 164
        case .medium: 40
        case .high: 14
        }
    }

    static func stressColor(_ zone: StressZone) -> Color {
        switch zone {
        case .low: hsl(168, 0.70, 0.44)
        case .medium: hsl(42, 0.72, 0.50)
        case .high: hsl(12, 0.72, 0.50)
        }
    }

    static func stageColor(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake, .inBed: stageAwake
        case .rem: stageREM
        case .core, .unspecified: stageCore
        case .deep: stageDeep
        }
    }

    /// The colour of a score part's word: green, blue, orange, red from best to worst, each deep enough to read as text.
    static func gradeColor(_ word: String) -> Color {
        switch word {
        case "Excellent": hsl(140, 0.55, 0.33)
        case "Good": hsl(218, 0.62, 0.46)
        case "Fair": hsl(28, 0.85, 0.38)
        default: hsl(6, 0.68, 0.46)
        }
    }

    /// The unlit pills of a hero strip: a faint wash of the strip's own colour. It darkens whatever is behind it a
    /// little, the way a multiply layer would, so the pills sit in the glow and still show on plain paper.
    /// White pills stood out against the gradient and vanished below it.
    static func track(_ tint: Color) -> Color { tint.opacity(0.14) }

    static func serif(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }

    /// The serif for a page heading: the given size at the ordinary text setting, growing and shrinking with the
    /// reader's text size like a title. Hero numbers stay on `serif`, which is fixed and shrinks to fit instead.
    static func heading(_ size: CGFloat) -> Font {
        .system(size: UIFontMetrics(forTextStyle: .title1).scaledValue(for: size), weight: .regular, design: .serif)
    }
}

// MARK: - Formatting

enum Fmt {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    static func whole(_ value: Double) -> String { Int(value.rounded()).formatted() }
    static func one(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    static func dayTitle(_ day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    static func daySubtitle(_ day: Date) -> String { day.formatted(.dateTime.weekday(.abbreviated).month(.wide).day()) }

    static func range(_ r: UsualRange?, digits: Int = 0) -> String? {
        guard let r else { return nil }
        let f: (Double) -> String = { digits == 0 ? whole($0) : one($0) }
        return "\(f(r.lo))–\(f(r.hi))"
    }
}

// MARK: - Motion

/// Every animation in the app uses one of these, so the feel stays consistent and can be tuned in one place.
/// They are springs: a new change picks up from wherever the last one had got to, so nothing has to finish first.
enum Motion {
    /// A touch landing on a control.
    static let press = Animation.spring(response: 0.2, dampingFraction: 0.9)
    /// The chosen tab sliding to its new place.
    static let select = Animation.spring(response: 0.34, dampingFraction: 0.84)
    /// Pills filling along a strip.
    static let fill = Animation.spring(response: 0.75, dampingFraction: 0.92)
    /// A card arriving on a page.
    static let enter = Animation.spring(response: 0.5, dampingFraction: 0.9)
    /// The list of pages opening from the navigation button: quick, since it is used many times a day.
    static let menuOpen = Animation.spring(response: 0.3, dampingFraction: 0.82)
    /// The list closing: quicker still, so it is gone before the page it chose arrives.
    static let menuClose = Animation.spring(response: 0.22, dampingFraction: 0.95)
    /// Seconds for one pass of light along the loader's strip, and for its glow to move to the next colour.
    static let loaderBeat = 1.25
    /// A number changing.
    static let number = Animation.spring(response: 0.42, dampingFraction: 0.9)
    /// What Reduce Motion gets instead of movement: a short fade.
    static let fade = Animation.easeOut(duration: 0.18)
    /// Delay between one card and the next as a page arrives.
    static let stagger = 0.045
    /// The glow easing to a new colour when the state changes.
    static let glow = Animation.easeInOut(duration: 0.5)
}

/// Rows and cards that open a page: they dim the moment a finger lands, before the tap is finished.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(configuration.isPressed ? nil : Motion.press, value: configuration.isPressed)
    }
}
