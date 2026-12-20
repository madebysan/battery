import Charts
import SwiftUI

// The charts on the history pages. Each is one mark per day on the same frame: the readout line on top,
// days along the bottom, the scale down the right, press and hold to read a day.

/// The shared frame: readout, axes and the press-and-hold reading. The marks come from the page.
struct DayChart<Marks: ChartContent>: View {
    var days: [Date]
    var key: [(String, Color)] = []
    var caption: String?
    /// What the readout says for a day under the finger.
    var read: (Date) -> String?
    var domain: ClosedRange<Double>?
    /// Bedtimes read downwards, so that chart runs its scale the other way.
    var reversed = false
    var yLabel: ((Double) -> String)?
    var yValues: [Double]?
    var height: CGFloat = 170
    var label: String
    /// The marks, given the day under the finger.
    @ChartContentBuilder var marks: (Date?) -> Marks

    @State private var touch: Date?
    @State private var pick: Date?

    private var picked: Date? {
        guard let pick else { return nil }
        return days.last { $0 <= pick } ?? days.first
    }

    private var span: ClosedRange<Date> {
        let first = days.first ?? .now
        return first...((days.last ?? first).addingTimeInterval(86400))
    }

    /// A date every week (every two on the long view), stopping short of the right edge so the last one is not cut to "D…".
    private var dateMarks: [Date] {
        guard let first = days.first, let last = days.last else { return [] }
        let step = Double(days.count > 40 ? 14 : 7) * 86400
        return Array(stride(from: first, through: last.addingTimeInterval(-4 * 86400), by: step))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) },
                         detail: picked.map { read($0) ?? "No reading" }, key: key, caption: caption)
            Chart {
                marks(picked)
                scrubLine(picked.map { $0.addingTimeInterval(43200) })
            }
            .chartXScale(domain: span)
            .modifier(YScale(domain: domain, reversed: reversed))
            .chartXAxis {
                AxisMarks(values: dateMarks) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day(), anchor: .topLeading).foregroundStyle(Glow.mute)
                }
            }
            .chartYAxis {
                if let yValues {
                    AxisMarks(position: .trailing, values: yValues) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                        AxisValueLabel { Text(text(value)).foregroundStyle(Glow.mute) }
                    }
                } else {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                        AxisValueLabel { Text(text(value)).foregroundStyle(Glow.mute) }
                    }
                }
            }
            .scrub($touch, keep: $pick)
            .frame(height: height)
            .accessibilityLabel(label)
        }
        .onChange(of: days.count) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func text(_ value: AxisValue) -> String {
        guard let v = value.as(Double.self) else { return "" }
        if let yLabel { return yLabel(v) }
        return v == v.rounded() ? Fmt.whole(v) : Fmt.one(v)
    }
}

private struct YScale: ViewModifier {
    var domain: ClosedRange<Double>?
    var reversed: Bool

    func body(content: Content) -> some View {
        if reversed {
            content.chartYScale(domain: .automatic(includesZero: false, reversed: true))
        } else if let domain {
            content.chartYScale(domain: domain)
        } else {
            content.chartYScale(domain: .automatic(includesZero: false))
        }
    }
}

private extension Date {
    /// Noon of a day, where a dot or a line point for that day is drawn.
    var noon: Date { addingTimeInterval(43200) }
}

/// A scale that fits the values and the usual band with a little air, so a flat measure does not look dramatic
/// and a band is never cut off.
func historyDomain(_ values: [Double], usual: UsualRange?, floor: Double = 1) -> ClosedRange<Double> {
    let all = values + [usual?.lo, usual?.hi].compactMap { $0 }
    guard let lo = all.min(), let hi = all.max() else { return 0...1 }
    let pad = max(floor, (hi - lo) * 0.18)
    return (lo - pad)...(hi + pad)
}

// MARK: - A night measure

/// Each night as a soft dot, a line for the 7-night average, and a band for the usual range.
struct NightTrendChart: View {
    var points: [DayValue]
    var usual: UsualRange?
    var color: Color
    var unit: String
    var digits: Int
    /// False where single nights are all there is to trust (blood oxygen).
    var averaged = true
    /// "night" or "day".
    var noun = "night"

    var body: some View {
        let line = averaged ? History.rolling(points) : []
        let format: (Double) -> String = { digits == 0 ? Fmt.whole($0) : Fmt.one($0) }
        DayChart(days: points.map(\.day),
                 key: [("Each \(noun)", color.opacity(0.55))] + (line.isEmpty ? [] : [("7-\(noun) average", Glow.ink)]) + (usual == nil ? [] : [("Usual", color.opacity(0.22))]),
                 read: { day in points.first { $0.day == day }.map { "\(format($0.value)) \(unit)" } },
                 domain: historyDomain(points.map(\.value), usual: usual, floor: digits == 0 ? 2 : 0.3),
                 yLabel: format, label: "Each \(noun)") { picked in
            if let usual, let first = points.first?.day, let last = points.last?.day {
                RectangleMark(xStart: .value("From", first), xEnd: .value("To", last.addingTimeInterval(86400)),
                              yStart: .value("Low", usual.lo), yEnd: .value("High", usual.hi))
                    .foregroundStyle(color.opacity(0.13))
            }
            ForEach(points) { p in
                PointMark(x: .value("Night", p.day.noon), y: .value("Value", p.value))
                    .foregroundStyle(color.opacity(p.day == picked ? 1 : 0.55))
                    .symbolSize(p.day == picked ? 80 : points.count > 40 ? 16 : 26)
            }
            ForEach(line) { p in
                LineMark(x: .value("Night", p.day.noon), y: .value("Average", p.value))
                    .foregroundStyle(Glow.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
        }
    }
}

/// Each night as a bar up or down from your own baseline: warm above the usual band, cool below, grey inside it.
struct OffsetBarsChart: View {
    var points: [DayValue]
    var usual: UsualRange?
    var color: Color
    var unit: String

    static func signed(_ v: Double) -> String {
        let text = Fmt.one(abs(v))
        return text == Fmt.one(0) ? text : (v < 0 ? "−" : "+") + text
    }

    private func tone(_ v: Double) -> Color {
        guard let usual else { return color }
        return v > usual.hi ? color : v < usual.lo ? Glow.stageCore : Glow.mute.opacity(0.45)
    }

    var body: some View {
        let reach = max(0.6, (points.map { abs($0.value) }.max() ?? 0) * 1.15)
        DayChart(days: points.map(\.day),
                 key: [("Warmer", color), ("Cooler", Glow.stageCore)] + (usual == nil ? [] : [("Usual", Glow.mute.opacity(0.3))]),
                 read: { day in points.first { $0.day == day }.map { "\(Self.signed($0.value)) \(unit)" } },
                 domain: -reach...reach, yLabel: Self.signed, yValues: [-reach, 0, reach].map { ($0 * 10).rounded() / 10 },
                 label: "Each night against your baseline") { picked in
            if let usual, let first = points.first?.day, let last = points.last?.day {
                RectangleMark(xStart: .value("From", first), xEnd: .value("To", last.addingTimeInterval(86400)),
                              yStart: .value("Low", usual.lo), yEnd: .value("High", usual.hi))
                    .foregroundStyle(Glow.track.opacity(0.7))
            }
            ForEach(points) { p in
                BarMark(x: .value("Night", p.day, unit: .day), yStart: .value("Baseline", 0), yEnd: .value("Offset", p.value), width: .ratio(0.6))
                    .foregroundStyle(tone(p.value).opacity(picked == nil || picked == p.day ? 1 : 0.5))
                    .clipShape(.capsule)
            }
        }
    }
}

/// A measure's last nights in the space of a word: the usual band and a line. Not for reading values.
struct SparkLine: View {
    var points: [DayValue]
    var usual: UsualRange?
    var color: Color

    var body: some View {
        Chart {
            if let usual, let first = points.first?.day, let last = points.last?.day {
                RectangleMark(xStart: .value("From", first), xEnd: .value("To", last),
                              yStart: .value("Low", usual.lo), yEnd: .value("High", usual.hi))
                    .foregroundStyle(color.opacity(0.14))
            }
            ForEach(points) { p in
                LineMark(x: .value("Night", p.day), y: .value("Value", p.value))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            if let last = points.last {
                PointMark(x: .value("Night", last.day), y: .value("Value", last.value))
                    .foregroundStyle(color)
                    .symbolSize(22)
            }
        }
        .chartYScale(domain: historyDomain(points.map(\.value), usual: usual, floor: 0.2))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(width: 84, height: 32)
        .accessibilityHidden(true)
    }
}

// MARK: - Sleep

/// One night of sleep on the history page.
struct SleepNight: Identifiable {
    var day: Date
    var hours: Double
    var score: Int
    /// Minutes from midnight of the wake day; bedtime is negative before midnight.
    var bedRel: Double
    var wakeRel: Double
    var awakeMin: Double = 0
    var wakeCount = 0
    var id: Date { day }
}

/// Hours asleep per night. A better score is a deeper bar; the dashed line is the goal.
struct SleepHoursChart: View {
    var nights: [SleepNight]
    var goal: Double

    var body: some View {
        let top = max(goal + 1, (nights.map(\.hours).max() ?? 0) + 0.5)
        DayChart(days: nights.map(\.day), caption: "Each bar is a night · darker is a better score · the line is your goal",
                 read: { day in nights.first { $0.day == day }.map { "\(Fmt.duration($0.hours * 60)) · score \($0.score)" } },
                 domain: 0...top, yLabel: { "\(Fmt.whole($0))h" }, label: "Hours asleep each night") { picked in
            ForEach(nights) { n in
                BarMark(x: .value("Night", n.day, unit: .day), y: .value("Hours", n.hours), width: .ratio(0.7))
                    .foregroundStyle(Glow.sleep.opacity(picked == n.day ? 1 : 0.25 + 0.65 * min(1, max(0, Double(n.score - 50) / 45))))
                    .clipShape(.capsule)
            }
            RuleMark(y: .value("Goal", goal))
                .foregroundStyle(Glow.ink.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }
}

/// Minutes awake in the night, one bar a night.
struct AwakeChart: View {
    var nights: [SleepNight]

    var body: some View {
        DayChart(days: nights.map(\.day), caption: "Each bar is the time awake between falling asleep and getting up",
                 read: { day in nights.first { $0.day == day }.map { "\(Fmt.duration($0.awakeMin)) awake · \($0.wakeCount) wake-up\($0.wakeCount == 1 ? "" : "s")" } },
                 domain: 0...max(30, (nights.map(\.awakeMin).max() ?? 0) * 1.15), yLabel: { "\(Fmt.whole($0))m" },
                 label: "Time awake in the night") { picked in
            ForEach(nights) { n in
                BarMark(x: .value("Night", n.day, unit: .day), y: .value("Awake", n.awakeMin), width: .ratio(0.7))
                    .foregroundStyle(Glow.stageAwake.opacity(picked == nil || picked == n.day ? 0.9 : 0.45))
                    .clipShape(.capsule)
            }
        }
    }
}

/// Each night from bedtime down to waking. Regular nights line up into straight edges.
struct BedWakeChart: View {
    var nights: [SleepNight]
    var calendar: Calendar

    private func clock(_ minutes: Double) -> String {
        Fmt.time(calendar.startOfDay(for: .now).addingTimeInterval(minutes * 60))
    }

    var body: some View {
        // Clock marks every three hours, only inside the span of the nights, so the scale hugs them.
        let from = (((nights.map(\.bedRel).min() ?? -60) / 180).rounded(.up)) * 180
        let to = (((nights.map(\.wakeRel).max() ?? 480) / 180).rounded(.down)) * 180
        DayChart(days: nights.map(\.day), caption: "Each bar runs from bedtime down to waking",
                 read: { day in nights.first { $0.day == day }.map { "\(clock($0.bedRel)) to \(clock($0.wakeRel))" } },
                 reversed: true, yLabel: clock, yValues: Array(stride(from: from, through: to, by: 180)),
                 label: "Bedtime to waking each night") { picked in
            ForEach(nights) { n in
                BarMark(x: .value("Night", n.day, unit: .day), yStart: .value("Bedtime", n.bedRel), yEnd: .value("Wake", n.wakeRel), width: .ratio(0.55))
                    .foregroundStyle(Glow.sleep.opacity(picked == nil || picked == n.day ? 0.75 : 0.35))
                    .clipShape(.capsule)
            }
        }
    }
}

// MARK: - Battery

/// One day of battery on the history page.
struct BatteryDay: Identifiable {
    var day: Date
    var wake: Double
    var low: Double
    var id: Date { day }
}

/// Each day as a pale bar from its lowest point up to a dot at the level on waking.
struct BatteryRangeChart: View {
    var days: [BatteryDay]

    private func tint(_ level: Double) -> Color { Glow.hsl(Glow.batteryHue(level), 0.85, 0.42) }

    var body: some View {
        DayChart(days: days.map(\.day), key: [("Woke at", tint(85)), ("Down to", tint(85).opacity(0.3))],
                 read: { day in days.first { $0.day == day }.map { "Woke at \(Fmt.whole($0.wake)) · low \(Fmt.whole($0.low))" } },
                 domain: 0...100, yValues: [0, 50, 100], label: "Battery each day, lowest point to waking level") { picked in
            ForEach(days) { d in
                BarMark(x: .value("Day", d.day, unit: .day), yStart: .value("Low", d.low), yEnd: .value("Wake", d.wake), width: .ratio(0.5))
                    .foregroundStyle(tint(d.wake).opacity(picked == d.day ? 0.6 : 0.28))
                    .clipShape(.capsule)
                PointMark(x: .value("Day", d.day.noon), y: .value("Wake", d.wake))
                    .foregroundStyle(tint(d.wake))
                    .symbolSize(days.count > 40 ? 18 : 30)
            }
        }
    }
}

// MARK: - Stress

/// One day of scored time on the history page, in minutes.
struct StressDay: Identifiable {
    var day: Date
    var low: Double
    var medium: Double
    var high: Double
    var id: Date { day }
}

/// Scored time per day, stacked low, medium, high.
struct StressStackChart: View {
    var days: [StressDay]

    var body: some View {
        DayChart(days: days.map(\.day),
                 key: StressZone.allCases.map { ($0.rawValue, Glow.stressColor($0)) },
                 read: { day in
                     days.first { $0.day == day }.map { "Low \(Fmt.duration($0.low)) · medium \(Fmt.duration($0.medium)) · high \(Fmt.duration($0.high))" }
                 },
                 yLabel: { "\(Fmt.whole($0))h" }, label: "Scored time in each stress zone, by day") { picked in
            ForEach(days) { d in
                let fade = picked == nil || picked == d.day ? 1 : 0.45
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Low", d.low / 60), width: .ratio(0.7))
                    .foregroundStyle(Glow.stressColor(.low).opacity(fade))
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Medium", d.medium / 60), width: .ratio(0.7))
                    .foregroundStyle(Glow.stressColor(.medium).opacity(fade))
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("High", d.high / 60), width: .ratio(0.7))
                    .foregroundStyle(Glow.stressColor(.high).opacity(fade))
            }
        }
    }
}

/// Average stress across the hours of the day. Hours with nothing scored (the night) leave a gap.
struct StressHoursChart: View {
    /// 24 values, midnight first.
    var hours: [Double?]
    var calendar: Calendar

    private struct Hour: Identifiable {
        var id: Int
        var value: Double
        /// Runs of hours with readings are drawn as separate lines.
        var run: Int
    }

    private var points: [Hour] {
        var out: [Hour] = [], run = 0
        for (hour, value) in hours.enumerated() {
            if let value { out.append(Hour(id: hour, value: value, run: run)) } else { run += 1 }
        }
        return out
    }

    private func name(_ hour: Int) -> String {
        (calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now).formatted(.dateTime.hour())
    }

    @State private var touch: Int?
    @State private var pick: Int?

    /// The hour under the finger, read like a bar on any other chart: its name, its figure, a line and a tick.
    private var picked: Int? { pick.map { $0.clamped(0, 23) } }

    var body: some View {
        let points = points
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { "\(name($0)) to \(name(($0 + 1) % 24))" },
                         detail: picked.map { hour in hours[hour].map { "Stress \(Fmt.whole($0)), on average" } ?? "No readings" },
                         caption: points.max { $0.value < $1.value }.map { "Highest around \(name($0.id)), on average" })
            Chart {
                ForEach(points) { p in
                    LineMark(x: .value("Hour", p.id), y: .value("Stress", p.value), series: .value("Run", p.run))
                        .foregroundStyle(Glow.ink)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    AreaMark(x: .value("Hour", p.id), y: .value("Stress", p.value), series: .value("Run", p.run))
                        .foregroundStyle(Glow.stressColor(.low).opacity(0.12))
                        .interpolationMethod(.monotone)
                }
                scrubLine(picked)
                if let picked, let value = hours[picked] {
                    PointMark(x: .value("Picked", picked), y: .value("Stress", value))
                        .foregroundStyle(Glow.ink)
                        .symbolSize(40)
                }
            }
            .scrub($touch, keep: $pick)
            .sensoryFeedback(.selection, trigger: picked)
            .chartXScale(domain: 0...23)
            .chartYScale(domain: 0...max(50, (points.map(\.value).max() ?? 0) + 8))
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { value in
                    AxisValueLabel(anchor: .topLeading) { Text(name(value.as(Int.self) ?? 0)).foregroundStyle(Glow.mute) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
            .frame(height: 140)
            .accessibilityLabel("Average stress by hour of the day")
        }
    }
}

// MARK: - By weekday

/// Seven bars, one per day of the week, each with its figure above it.
struct WeekdayBars: View {
    var values: [Double?]
    var letters: [String]
    var color: Color
    var format: (Double) -> String = { Fmt.whole($0) }

    var body: some View {
        let top = max(1, values.compactMap { $0 }.max() ?? 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<7, id: \.self) { i in
                VStack(spacing: 5) {
                    Text(values[i].map(format) ?? "–").font(.caption2.weight(.medium)).foregroundStyle(Glow.mute).lineLimit(1).minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color.opacity(values[i] == nil ? 0.12 : 0.8))
                        .frame(height: max(3, 64 * (values[i] ?? 0) / top))
                    Text(letters[i]).font(.caption).foregroundStyle(Glow.mute)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 112, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("By day of the week")
        .accessibilityValue(zip(letters, values).map { "\($0): \($1.map(format) ?? "nothing")" }.joined(separator: ", "))
    }
}
