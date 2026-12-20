import Charts
import SwiftUI

// MARK: - Bedtime consistency

struct Bedtime: Identifiable {
    var day: Date
    /// Minutes from midnight of the wake day; negative is before midnight.
    var relMin: Double
    var id: Date { day }

    var clock: Date { day.addingTimeInterval(relMin * 60) }
}

/// Recent bedtimes as bars (taller is later) against the usual bedtime.
struct BedtimeChart: View {
    var nights: [Bedtime]
    var usual: Double?
    var selected: Date?
    @State private var touch: Date?
    @State private var pick: Date?

    // Bars are measured from 6 PM so a later bedtime is a taller bar.
    private func height(_ relMin: Double) -> Double { relMin + 360 }

    private var span: ClosedRange<Date> {
        let first = nights.first?.day ?? .now
        return first...((nights.last?.day ?? first).addingTimeInterval(86400))
    }

    private var picked: Bedtime? {
        guard let pick else { return nil }
        return nights.last { $0.day <= pick } ?? nights.first
    }

    var body: some View {
        let focus = picked?.day ?? selected
        let top = (nights.map { height($0.relMin) }.max() ?? 420) + 30
        let bottom = max(0, min(nights.map { height($0.relMin) }.min() ?? 300, usual.map(height) ?? 300) - 70)
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { "Night of \($0.day.addingTimeInterval(-86400).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))" },
                         detail: picked.map { "In bed \(Fmt.time($0.clock))" },
                         caption: "Each bar is a night, taller is later · the line is your usual")
            Chart {
                ForEach(nights) { night in
                    BarMark(x: .value("Night", night.day, unit: .day),
                            yStart: .value("Base", bottom), yEnd: .value("Bedtime", height(night.relMin)), width: .ratio(0.55))
                        .foregroundStyle(Glow.sleep.opacity(night.day == focus ? 1 : 0.28))
                        .clipShape(.rect(cornerRadius: 4))
                }
                if let usual {
                    RuleMark(y: .value("Usual", height(usual)))
                        .foregroundStyle(Glow.ink)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
            }
            .chartXScale(domain: span)
            .chartYScale(domain: bottom...top)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .scrub($touch, keep: $pick)
            .frame(height: 110)
            .accessibilityLabel("Bedtimes over recent nights against your usual bedtime")
        }
        .onChange(of: nights.count) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.day)
    }
}

// MARK: - Overnight readings

enum NightMetric: String, CaseIterable, Identifiable {
    case heart = "Heart rate", hrv = "HRV", breathing = "Breathing", oxygen = "Oxygen"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .heart: "Sleeping heart rate"
        case .hrv: "Heart rate variability"
        case .breathing: "Respiratory rate"
        case .oxygen: "Blood oxygen"
        }
    }

    var unit: String {
        switch self {
        case .heart: "bpm"
        case .hrv: "ms"
        case .breathing: "br/min"
        case .oxygen: "%"
        }
    }

    var digits: Int { self == .breathing ? 1 : 0 }
}

/// The four overnight readings one under another, each with its own chart, so nothing is hidden behind a tab.
struct OvernightCharts: View {
    var sleep: SleepResult

    var body: some View {
        Rows(gap: 18) {
            ForEach(NightMetric.allCases) { metric in
                OvernightChart(sleep: sleep, metric: metric, showsKey: metric == .heart)
            }
        }
        HStack {
            Text("In bed \(Fmt.time(sleep.bedtime))")
            Spacer()
            Text("Up \(Fmt.time(sleep.wake))")
        }
        .font(.caption)
        .foregroundStyle(Glow.mute)
    }
}

/// One overnight reading: every reading as a dot, a smoothed ink line through them,
/// and the night's average, between bedtime and wake.
struct OvernightChart: View {
    var sleep: SleepResult
    var metric: NightMetric
    /// The key to the dots and the line is shown on the first chart only; the rest read the same way.
    var showsKey = true
    @State private var touch: Date?
    @State private var pick: Date?

    private var points: [PointSample] {
        switch metric {
        case .heart: sleep.hrPoints
        case .hrv: sleep.hrvPoints
        case .breathing: sleep.respPoints
        case .oxygen: sleep.spo2Points
        }
    }

    /// A moving average, so the trend through the night reads past the scatter.
    private var smoothed: [PointSample] {
        let p = points
        guard p.count >= 3 else { return p }
        let reach = max(1, min(5, p.count / 8))
        return p.indices.map { i in
            let window = p[max(0, i - reach)...min(p.count - 1, i + reach)]
            return PointSample(date: p[i].date, value: window.map(\.value).reduce(0, +) / Double(window.count))
        }
    }

    private var picked: PointSample? {
        guard let pick else { return nil }
        return points.min { abs($0.date.timeIntervalSince(pick)) < abs($1.date.timeIntervalSince(pick)) }
    }

    private func text(_ value: Double) -> String { metric.digits == 0 ? Fmt.whole(value) : Fmt.one(value) }

    var body: some View {
        let points = points
        VStack(alignment: .leading, spacing: 12) {
            StatRow(title: metric.title,
                    detail: points.isEmpty ? "No readings this night" : "Average of \(points.count) reading\(points.count == 1 ? "" : "s")",
                    value: points.map(\.value).mean.map(text) ?? "–", unit: points.isEmpty ? nil : metric.unit)

            if points.isEmpty {
                Note("Nothing was recorded this night. Your watch may not measure it, or it may not have synced yet.")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ChartReadout(title: picked.map { Fmt.time($0.date) }, detail: picked.map { "\(text($0.value)) \(metric.unit)" },
                                 key: showsKey ? [("Each reading", Glow.sleep.opacity(0.5)), ("Trend", Glow.ink)] : [])
                    chart(points)
                }
            }
        }
        .onChange(of: sleep.bedtime) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.date)
    }

    private func chart(_ points: [PointSample]) -> some View {
        let values = points.map(\.value)
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.15, metric == .breathing ? 0.4 : 2)
        return Chart {
            ForEach(points) { p in
                PointMark(x: .value("Time", p.date), y: .value(metric.rawValue, p.value))
                    .foregroundStyle(Glow.sleep.opacity(0.5))
                    .symbolSize(points.count > 40 ? 18 : 34)
            }
            ForEach(smoothed) { p in
                LineMark(x: .value("Time", p.date), y: .value(metric.rawValue, p.value))
                    .foregroundStyle(Glow.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let p = picked {
                RuleMark(x: .value("Picked", p.date))
                    .foregroundStyle(Glow.ink.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Picked", p.date), y: .value(metric.rawValue, p.value))
                    .foregroundStyle(Glow.sleep)
                    .symbolSize(90)
            }
        }
        .chartXScale(domain: sleep.bedtime...sleep.wake)
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                AxisValueLabel().foregroundStyle(Glow.mute)
            }
        }
        .scrub($touch, keep: $pick)
        .frame(height: 124)
        .accessibilityLabel("\(metric.title) through the night")
    }
}
