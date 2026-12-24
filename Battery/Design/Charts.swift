import Charts
import SwiftUI

// MARK: - Helpers

extension DayResult {
    var dayEnd: Date { blocks.last.map { $0.start.addingTimeInterval(RawIndex.blockSeconds) } ?? day.addingTimeInterval(86400) }

    /// When a clock hour of this day starts. Steps and heart rate are stored by clock hour, and on the two
    /// days a year the clocks change, "midnight plus N hours" is not hour N.
    func hourStart(_ hour: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day.addingTimeInterval(Double(hour) * 3600)
    }

    /// The clock hour a moment of this day falls in, 0 to 23.
    func hour(at date: Date) -> Int {
        Calendar.current.component(.hour, from: min(max(date, day), dayEnd.addingTimeInterval(-1)))
    }

    /// The 5-minute block that contains a moment.
    func block(at date: Date) -> Block? {
        guard !blocks.isEmpty else { return nil }
        let i = Int(date.timeIntervalSince(day) / RawIndex.blockSeconds).clamped(0, blocks.count - 1)
        return blocks[i]
    }
}

extension Block {
    /// What this block was, in a word or two, for chart readouts.
    var stateLabel: String {
        switch kind {
        case .sleep: estimated ? "Asleep (estimated)" : "Asleep"
        case .activity: "Moving"
        case .still: "Still"
        case .noData: "No reading"
        case .future: "Forecast"
        }
    }
}

@AxisContentBuilder
private func sixHourAxis() -> some AxisContent {
    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
        AxisValueLabel(format: .dateTime.hour(), anchor: .topLeading)
            .foregroundStyle(Glow.mute)
    }
}

// MARK: - Touch to read

/// The line above every chart. At rest it is the chart's key: its legend, or a short caption.
/// While a finger is held on the chart it shows the reading there instead, and returns to the key on release.
struct ChartReadout: View {
    var title: String?
    var detail: String?
    var key: [(String, Color)] = []
    var caption: String?

    var body: some View {
        Group {
            if let title {
                HStack(spacing: 8) {
                    Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Glow.ink)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Glow.ink.opacity(0.75)) }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            } else if !key.isEmpty {
                LegendKey(items: key).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(caption ?? " ").font(.caption).foregroundStyle(Glow.mute).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .monospacedDigit()
        .frame(minHeight: 22)
    }
}

extension View {
    /// Press and hold on the chart to read a moment; slide to move through time. The reading goes away on release.
    /// This is the chart's own selection gesture, so a quick tap does nothing and vertical scrolling is left alone.
    func scrub<Value: Plottable & Equatable>(_ touch: Binding<Value?>, keep pick: Binding<Value?>) -> some View {
        chartXSelection(value: touch)
            .onChange(of: touch.wrappedValue) { _, new in pick.wrappedValue = new }
    }
}

@ChartContentBuilder
func scrubLine<Value: Plottable>(_ at: Value?) -> some ChartContent {
    if let at {
        RuleMark(x: .value("Picked", at))
            .foregroundStyle(Glow.ink.opacity(0.45))
            .lineStyle(StrokeStyle(lineWidth: 1))
    }
}

// MARK: - The day in capsules

/// Half an hour of a day. The battery and stress charts draw one capsule for each: the same rounded bar as the
/// pills under every hero and the heart page's range by hour, so the day charts read as one family.
/// Everything a chart asks of it is worked out once, when it is made: charts redraw on every move of a held finger.
struct HalfHour: Identifiable {
    let start: Date
    /// True when none of it has happened yet.
    let isFuture: Bool
    let asleep: Bool
    /// Some of it was calm rest that recharged.
    let resting: Bool
    /// Mostly without a measurement: the watch was off, or the night was estimated.
    let missing: Bool
    /// The average of the scored blocks. Nil when none was scored: asleep, moving, or no reading.
    let stress: Double?
    /// The average heart rate of the blocks that had one.
    let heartRate: Double?
    /// The level at the end of the half hour, or where the forecast puts it.
    let battery: Double
    /// What most of it was, when there is no number to give.
    let state: String

    var id: Date { start }
    var end: Date { start.addingTimeInterval(1800) }
    /// Capsules are drawn a little narrower than their half hour, so they stand apart.
    var left: Date { start.addingTimeInterval(270) }
    var right: Date { end.addingTimeInterval(-270) }
    var middle: Date { start.addingTimeInterval(900) }
    /// "2:00 to 2:30 PM": what the readout calls the capsule under the finger, as the heart chart names its hour.
    var title: String { "\(Fmt.time(start)) to \(Fmt.time(end))" }

    init(_ blocks: ArraySlice<Block>) {
        let past = blocks.filter { $0.kind != .future }
        start = blocks.first?.start ?? .distantPast
        isFuture = past.isEmpty
        asleep = past.filter { $0.kind == .sleep }.count * 2 > past.count
        resting = past.contains(where: \.resting)
        missing = !past.isEmpty && past.filter(\.isMissing).count * 2 > past.count
        stress = past.compactMap(\.stress).mean
        heartRate = past.compactMap(\.hr).mean
        battery = (past.last ?? blocks.last)?.battery ?? 0
        var kinds = [BlockKind: Int]()
        for block in past { kinds[block.kind, default: 0] += 1 }
        // On an even split the later kind wins, so the same half hour always reads the same.
        let most = past.reversed().max { kinds[$0.kind, default: 0] < kinds[$1.kind, default: 0] }?.kind
        state = past.first { $0.kind == most }?.stateLabel ?? "Forecast"
    }
}

extension DayResult {
    /// The half hour you woke in: the last one mostly asleep before 2 PM, up to the moment the waking level was read.
    func wakingHalf(in halves: [HalfHour]) -> HalfHour? {
        guard let wokeAt else { return nil }
        return halves.prefix(halves.count * 7 / 12).last { $0.asleep && $0.start <= wokeAt }
    }

    var halfHours: [HalfHour] {
        stride(from: 0, to: blocks.count, by: 6).map { HalfHour(blocks[$0..<min($0 + 6, blocks.count)]) }
    }
}

/// The pale capsule that stands for "nothing to show here": time not scored, or a forecast. It is the unlit pill
/// of the hero strips, so no chart needs a coloured wash behind it.
private let hollow = Glow.ink.opacity(0.10)
/// A pale capsule while it is the one being read.
private let hollowPicked = Glow.ink.opacity(0.22)

@AxisContentBuilder
private func capsuleScale() -> some AxisContent {
    AxisMarks(position: .trailing, values: [0, 50, 100]) { _ in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
        AxisValueLabel().foregroundStyle(Glow.mute)
    }
}

/// One capsule: a rounded bar from zero up to `height`, across its half hour.
private func capsule(_ half: HalfHour, height: Double, fill: Color) -> some ChartContent {
    RectangleMark(xStart: .value("Start", half.left), xEnd: .value("End", half.right),
                  yStart: .value("Zero", 0.0), yEnd: .value("Value", height))
        .foregroundStyle(fill)
        .clipShape(.capsule)
}

/// A figure written over a capsule: the peak, the waking level, the level now.
private func capsuleFigure(_ half: HalfHour, _ value: Double, label: String? = nil) -> some ChartContent {
    PointMark(x: .value("Time", half.middle), y: .value("Value", value))
        .opacity(0)
        .annotation(position: .top, spacing: 1) {
            Text(label ?? Fmt.whole(value)).font(Glow.serif(14)).foregroundStyle(Glow.ink)
        }
}

/// The capsule under a held finger: the last one that starts at or before it.
private func capsule(under pick: Date?, in halves: [HalfHour]) -> HalfHour? {
    guard let pick else { return nil }
    return halves.last { $0.start <= pick } ?? halves.first
}

// MARK: - Stress through the day

/// Stress as a capsule per half hour, coloured by zone. Time that was not scored (asleep, moving, no reading)
/// is a short pale capsule. Press and hold reads the capsule under the finger, as on every other chart.
struct StressTimeline: View {
    var day: DayResult
    var tuning: Tuning
    @State private var touch: Date?
    @State private var pick: Date?

    private func readout(_ half: HalfHour?) -> (String, String)? {
        guard let half else { return nil }
        guard let stress = half.stress else { return (half.title, "Not scored · \(half.state.lowercased())") }
        let heart = half.heartRate.map { " · \(Fmt.whole($0)) bpm" } ?? ""
        return (half.title, "Stress \(Fmt.whole(stress)) · \(tuning.zone(stress).rawValue)\(heart)")
    }

    private func fill(_ half: HalfHour, picked: Date?) -> Color {
        let strong = picked == nil || picked == half.start
        guard let stress = half.stress else { return picked == half.start ? hollowPicked : hollow }
        return Glow.stressColor(tuning.zone(stress)).opacity(strong ? 1 : Glow.dimmed)
    }

    var body: some View {
        // Only what has happened. Pressing on the part of the day still to come reads the latest capsule,
        // so a hold can start anywhere on the chart and slide back to the readings.
        let halves = day.halfHours.filter { !$0.isFuture }
        let peak = halves.max { ($0.stress ?? -1) < ($1.stress ?? -1) }
        let picked = capsule(under: pick, in: halves)
        let reading = readout(picked)
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: reading?.0, detail: reading?.1,
                         key: [("Low", Glow.stressColor(.low)), ("Medium", Glow.stressColor(.medium)), ("High", Glow.stressColor(.high)),
                               ("Not scored", Glow.ink.opacity(0.18))])
            Chart {
                ForEach(halves) { half in
                    capsule(half, height: max(7, half.stress ?? 0), fill: fill(half, picked: picked?.start))
                }
                // The day's highest half hour carries its number, when it stands clear of the rest.
                if let peak, let stress = peak.stress, stress >= tuning.lowMax {
                    capsuleFigure(peak, stress)
                }
                scrubLine(picked?.middle)
            }
            .chartXScale(domain: day.day...day.dayEnd)
            .chartYScale(domain: 0...118)
            .chartXAxis { sixHourAxis() }
            .chartYAxis { capsuleScale() }
            .scrub($touch, keep: $pick)
            .frame(height: 160)
            .accessibilityLabel("Stress through the day, one bar for each half hour")
        }
        .onChange(of: day.day) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.start)
    }
}

// MARK: - Battery through the day

/// The battery as a capsule per half hour, as tall as the level: indigo while sleep was charging it, the level's own
/// colour while it drained, paler where there was no reading, and pale and empty for the forecast to the end of
/// the day. Stress is not repeated here; it has its own page and the same chart. Press and hold reads the capsule
/// under the finger, with the line, the dimming and the tick every other chart has.
struct BatteryDayChart: View {
    var day: DayResult
    var tuning: Tuning
    @State private var touch: Date?
    @State private var pick: Date?

    private func readout(_ half: HalfHour?) -> (String, String)? {
        guard let half else { return nil }
        let second = half.isFuture ? "forecast" : half.resting ? "resting" : half.stress.map { "Stress \(Fmt.whole($0))" } ?? half.state
        return (half.title, "Battery \(Fmt.whole(half.battery)) · \(second)")
    }

    private func color(_ half: HalfHour, picked: Date?) -> Color {
        if half.isFuture { return picked == half.start ? hollowPicked : hollow }
        // Rest takes the calm colour, so a break that recharged stands out from the drain around it.
        let base = half.asleep ? Glow.asleep : half.resting ? Glow.stressColor(.low) : Glow.batteryColor(half.battery)
        let strong = picked == nil || picked == half.start
        return base.opacity((half.missing ? 0.45 : 1) * (strong ? 1 : Glow.dimmed))
    }

    /// Rests worth two points or more carry what they gave, over the half hour each ended in; never two figures
    /// within an hour of each other, and the bigger rest keeps its place.
    private func restFigures(past: [HalfHour], wake: HalfHour?) -> [(half: HalfHour, gained: Double)] {
        var out: [(half: HalfHour, gained: Double)] = []
        for rest in day.restStretches.filter({ $0.gained >= 2 }).sorted(by: { $0.gained > $1.gained }) {
            let end = rest.start.addingTimeInterval(rest.minutes * 60 - 1)
            guard let half = capsule(under: end, in: past), half.start != wake?.start,
                  !out.contains(where: { abs($0.half.start.timeIntervalSince(half.start)) < 3600 }) else { continue }
            out.append((half, rest.gained))
        }
        return out
    }

    private func showNow(_ latest: HalfHour, _ wake: HalfHour?) -> Bool {
        guard day.isToday else { return false }
        guard let wake else { return true }
        return latest.start.timeIntervalSince(wake.start) > 2 * 3600
    }

    var body: some View {
        let halves = day.halfHours
        let past = halves.filter { !$0.isFuture }
        // The half hour you woke in, and the latest one: the two figures worth writing on the chart.
        let wake = day.wakingHalf(in: halves)
        let latest = past.last
        let picked = capsule(under: pick, in: halves)
        let reading = readout(picked)
        // Each rest that gave at least a point carries what it gave, over the half hour it ended in.
        let rests = restFigures(past: past, wake: wake)
        // A rest close to now carries its figure instead of the level: the level is already the page's big number.
        let restNearNow = latest.map { now in rests.contains { abs(now.start.timeIntervalSince($0.half.start)) <= 3600 } } ?? false
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: reading?.0, detail: reading?.1,
                         key: [("Charging asleep", Glow.asleep)]
                             + (day.restMin > 0 ? [("Resting", Glow.stressColor(.low))] : [])
                             + [("Draining", latest.map { Glow.batteryColor($0.battery) } ?? Glow.ink)]
                             + (day.isToday ? [("Forecast", Glow.ink.opacity(0.18))] : []))
            Chart {
                ForEach(halves) { half in
                    capsule(half, height: max(7, half.battery), fill: color(half, picked: picked?.start))
                }
                if let wake { capsuleFigure(wake, wake.battery) }
                // Today's level, unless it would sit on top of the waking figure.
                if let latest, !restNearNow, showNow(latest, wake) { capsuleFigure(latest, latest.battery) }
                ForEach(rests, id: \.half.start) { rest in capsuleFigure(rest.half, rest.half.battery, label: "+\(Fmt.whole(rest.gained))") }
                scrubLine(picked?.middle)
            }
            .chartXScale(domain: day.day...day.dayEnd)
            .chartYScale(domain: 0...118)
            .chartXAxis { sixHourAxis() }
            .chartYAxis { capsuleScale() }
            .scrub($touch, keep: $pick)
            .frame(height: 190)
            .accessibilityLabel("Battery through the day, one bar for each half hour, with the forecast")
        }
        .onChange(of: day.day) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.start)
    }
}

// MARK: - Sleep stages

struct SleepStagesChart: View {
    var sleep: SleepResult
    @State private var touch: Date?
    @State private var pick: Date?

    private let order = ["Awake", "REM", "Core", "Deep"]

    private func row(_ stage: SleepStage) -> String {
        switch stage {
        case .awake, .inBed: "Awake"
        case .rem: "REM"
        case .core, .unspecified: "Core"
        case .deep: "Deep"
        }
    }

    private var readout: (String, String)? {
        guard let pick else { return nil }
        guard let seg = sleep.segments.first(where: { pick >= $0.start && pick < $0.end }) else {
            return (Fmt.time(pick), "Awake")
        }
        return (Fmt.time(pick), "\(row(seg.stage)) · \(Fmt.time(seg.start)) to \(Fmt.time(seg.end)) · \(Fmt.duration(seg.minutes))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: readout?.0, detail: readout?.1,
                         key: [("Awake", Glow.stageAwake), ("REM", Glow.stageREM), ("Core", Glow.stageCore), ("Deep", Glow.stageDeep)])
            Chart {
                // Thin risers join each stage to the next, so the night reads as one path.
                ForEach(Array(zip(sleep.segments, sleep.segments.dropFirst())), id: \.1.id) { a, b in
                    if row(a.stage) != row(b.stage), b.start.timeIntervalSince(a.end) < 180 {
                        RuleMark(x: .value("Change", b.start), yStart: .value("From", row(a.stage)), yEnd: .value("To", row(b.stage)))
                            .foregroundStyle(Glow.stageCore.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                }
                ForEach(sleep.segments) { seg in
                    RectangleMark(xStart: .value("Start", seg.start), xEnd: .value("End", seg.end), y: .value("Stage", row(seg.stage)), height: .fixed(22))
                        .foregroundStyle(Glow.stageColor(seg.stage))
                        .clipShape(.rect(cornerRadius: 5))
                }
                scrubLine(pick)
            }
            .chartXScale(domain: sleep.bedtime...sleep.wake)
            .chartYScale(domain: order)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.hour(), anchor: .topLeading).foregroundStyle(Glow.mute)
                }
            }
            // The rows are named by the coloured breakdown under the chart, so the axis only draws its lines.
            .chartYAxis {
                AxisMarks { _ in AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline) }
            }
            .scrub($touch, keep: $pick)
            .frame(height: 150)
            .accessibilityLabel("Sleep stages through the night")
        }
        .onChange(of: sleep.bedtime) { pick = nil }
        // A tick as the finger crosses into another stage, as the other charts tick from bar to bar.
        .sensoryFeedback(.selection, trigger: pick.flatMap { at in sleep.segments.first { at >= $0.start && at < $0.end }?.start })
    }
}

// MARK: - History

struct HistoryPoint: Identifiable {
    var day: Date
    var value: Double?
    var selected: Bool
    var id: Date { day }
}

struct HistoryBars: View {
    var points: [HistoryPoint]
    var usual: UsualRange?
    var top: Double
    var unit = ""
    var format: (Double) -> String = { Fmt.whole($0) }
    var color: (Double) -> Color
    @State private var touch: Date?
    @State private var pick: Date?

    /// The time axis: from the first day's start to the last day's end.
    private var span: ClosedRange<Date> {
        let first = points.first?.day ?? .now
        return first...((points.last?.day ?? first).addingTimeInterval(86400))
    }

    /// The day under the finger.
    private var picked: HistoryPoint? {
        guard let pick else { return nil }
        return points.last { $0.day <= pick } ?? points.first
    }

    private var readout: (String, String)? {
        guard let p = picked else { return nil }
        let day = p.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return (day, p.value.map { unit.isEmpty ? format($0) : "\(format($0)) \(unit)" } ?? "No reading")
    }

    var body: some View {
        let dense = points.count > 10
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: readout?.0, detail: readout?.1,
                         caption: usual == nil ? "Each bar is a day" : "Each bar is a day · the band is your usual range")
            Chart {
                if let usual, let first = points.first?.day, let last = points.last?.day {
                    RectangleMark(xStart: .value("From", first), xEnd: .value("To", last.addingTimeInterval(86400)),
                                  yStart: .value("Low", usual.lo), yEnd: .value("High", usual.hi))
                        .foregroundStyle(Glow.track.opacity(0.75))
                }
                ForEach(points) { p in
                    if let value = p.value {
                        let strong = picked.map { $0.day == p.day } ?? p.selected
                        BarMark(x: .value("Day", p.day, unit: .day), y: .value("Value", value), width: dense ? .ratio(0.7) : .ratio(0.62))
                            .foregroundStyle(color(value).opacity(strong ? 1 : 0.5))
                            .clipShape(.capsule)
                    }
                }
                scrubLine(picked.map { $0.day.addingTimeInterval(43200) })
            }
            .chartXScale(domain: span)
            .chartYScale(domain: 0...top)
            .chartXAxis {
                if dense {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day(), anchor: .topLeading).foregroundStyle(Glow.mute)
                    }
                } else {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).foregroundStyle(Glow.mute)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
            .scrub($touch, keep: $pick)
            .frame(height: 170)
            .accessibilityLabel("History by day")
        }
        .onChange(of: points.count) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.day)
    }
}

// MARK: - Steps and heart rate by hour

struct HourlyBars: View {
    var day: DayResult
    var values: [Double]
    var color: Color
    @State private var touch: Date?
    @State private var pick: Date?

    private var pickedHour: Int? {
        pick.map { day.hour(at: $0).clamped(0, values.count - 1) }
    }

    private var readout: (String, String)? {
        guard let hour = pickedHour else { return nil }
        let start = day.hourStart(hour)
        return ("\(Fmt.time(start)) to \(Fmt.time(start.addingTimeInterval(3600)))", "\(Fmt.whole(values[hour])) steps")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: readout?.0, detail: readout?.1, caption: "Each bar is an hour")
            Chart {
                ForEach(Array(values.enumerated()), id: \.offset) { hour, value in
                    BarMark(x: .value("Hour", day.hourStart(hour), unit: .hour), y: .value("Steps", value), width: .ratio(0.7))
                        .foregroundStyle(color.opacity(pickedHour == nil || pickedHour == hour ? 1 : 0.45))
                        .clipShape(.capsule)
                }
                scrubLine(pickedHour.map { day.hourStart($0).addingTimeInterval(1800) })
            }
            .chartXScale(domain: day.day...day.dayEnd)
            .chartXAxis { sixHourAxis() }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
            .scrub($touch, keep: $pick)
            .frame(height: 150)
            .accessibilityLabel("Steps by hour")
        }
        .onChange(of: day.day) { pick = nil }
        .sensoryFeedback(.selection, trigger: pickedHour)
    }
}

struct HeartRangeChart: View {
    var day: DayResult
    var resting: Double?
    @State private var touch: Date?
    @State private var pick: Date?

    private var pickedHour: Int? {
        pick.map { day.hour(at: $0) }
    }

    /// The clock hours that were mostly spent asleep.
    private var asleepHours: Set<Int> {
        var counts = [Int: Int]()
        // By the clock, not by counting blocks: on the two days a year the clocks change, block 12 is not 1 AM.
        for b in day.blocks where b.kind == .sleep { counts[day.hour(at: b.start), default: 0] += 1 }
        return Set(counts.filter { $0.value >= 7 }.keys)
    }

    private func tint(_ hour: Int, asleep: Set<Int>) -> Color {
        let base = asleep.contains(hour) ? Glow.asleep : Glow.heart
        return base.opacity(pickedHour == nil || pickedHour == hour ? 1 : Glow.dimmed)
    }

    private func readout(asleep: Set<Int>) -> (String, String)? {
        guard let hour = pickedHour else { return nil }
        let start = day.hourStart(hour)
        let title = "\(Fmt.time(start)) to \(Fmt.time(start.addingTimeInterval(3600)))"
        guard let range = day.hrHourly[hour] else { return (title, "No readings") }
        return (title, "\(Fmt.whole(range.min))–\(Fmt.whole(range.max)) bpm\(asleep.contains(hour) ? " · asleep" : "")")
    }

    var body: some View {
        let asleep = asleepHours
        let reading = readout(asleep: asleep)
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: reading?.0, detail: reading?.1,
                         key: [("Lowest to highest each hour", Glow.heart), ("Asleep", Glow.asleep)])
            Chart {
                // Sleeping hours are the same capsules in the sleep colour, as on the battery chart: no wash behind.
                ForEach(Array(day.hrHourly.enumerated()), id: \.offset) { hour, range in
                    if let range {
                        BarMark(x: .value("Hour", day.hourStart(hour), unit: .hour),
                                yStart: .value("Low", range.min), yEnd: .value("High", max(range.max, range.min + 2)), width: .ratio(0.45))
                            .foregroundStyle(tint(hour, asleep: asleep))
                            .clipShape(.capsule)
                    }
                }
                if let resting {
                    RuleMark(y: .value("Resting", resting))
                        .foregroundStyle(Glow.mute)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                scrubLine(pickedHour.map { day.hourStart($0).addingTimeInterval(1800) })
            }
            .chartXScale(domain: day.day...day.dayEnd)
            .chartYScale(domain: max(30, (day.hrMin ?? 50) - 10)...((day.hrMax ?? 150) + 10))
            .chartXAxis { sixHourAxis() }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
            .scrub($touch, keep: $pick)
            .frame(height: 170)
            .accessibilityLabel("Heart rate range by hour")
        }
        .onChange(of: day.day) { pick = nil }
        .sensoryFeedback(.selection, trigger: pickedHour)
    }
}

// MARK: - Weight

struct WeightChart: View {
    var entries: [PointSample]
    @State private var touch: Date?
    @State private var pick: Date?

    /// The time axis, padded a little so the first and last points are not cut off at the edges.
    private var span: ClosedRange<Date> {
        let first = entries.first?.date ?? .now, last = entries.last?.date ?? first
        let pad = max(43200, last.timeIntervalSince(first) * 0.03)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    /// The entry nearest the finger.
    private var picked: PointSample? {
        guard let pick else { return nil }
        return entries.min { abs($0.date.timeIntervalSince(pick)) < abs($1.date.timeIntervalSince(pick)) }
    }

    /// Each entry averaged with its neighbours, so the line shows the direction and not every wobble.
    private var trend: [PointSample] {
        entries.indices.map { i in
            let near = entries[max(0, i - 1)...min(entries.count - 1, i + 1)].map(\.value)
            return PointSample(date: entries[i].date, value: near.reduce(0, +) / Double(near.count))
        }
    }

    private let tint = Glow.hsl(34, 0.5, 0.5)

    var body: some View {
        let values = entries.map(\.value)
        let lo = (values.min() ?? 0) - 1.5, hi = (values.max() ?? 1) + 1.5
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { $0.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) },
                         detail: picked.map { "\(Fmt.one($0.value)) lb" },
                         key: [("Each entry", tint.opacity(0.6)), ("Trend", Glow.ink)])
            // The same drawing as the overnight chart: soft dots for what was measured, an ink line for the trend.
            Chart {
                ForEach(entries) { e in
                    PointMark(x: .value("Day", e.date), y: .value("Weight", e.value))
                        .foregroundStyle(tint.opacity(0.6))
                        .symbolSize(entries.count > 40 ? 18 : 34)
                }
                ForEach(trend) { e in
                    LineMark(x: .value("Day", e.date), y: .value("Trend", e.value))
                        .foregroundStyle(Glow.ink)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                scrubLine(picked?.date)
                if let p = picked {
                    PointMark(x: .value("Picked", p.date), y: .value("Weight", p.value))
                        .foregroundStyle(tint)
                        .symbolSize(90)
                }
            }
            .chartXScale(domain: span)
            .chartYScale(domain: lo...hi)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day(), anchor: .topLeading).foregroundStyle(Glow.mute)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
            .scrub($touch, keep: $pick)
            .frame(height: 170)
            .accessibilityLabel("Weight over time")
        }
        .onChange(of: entries.count) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.date)
    }
}
