import Charts
import SwiftUI

// The blood pressure page's charts: a day as lines, a week with every reading, a month or a year as bars from
// low to high, and the week as a grid of two-hour squares. Ink is the top number, plum the bottom one.

// MARK: - Shared

private extension View {
    /// The scale on the right, dashed hairlines, and a range that always holds 60 to 130.
    func pressureScale(_ values: [Double]) -> some View {
        chartYScale(domain: min(60, (values.min() ?? 60) - 6)...max(130, (values.max() ?? 130) + 6))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                    AxisValueLabel().foregroundStyle(Glow.mute)
                }
            }
    }

    /// Hold to read a moment, as `scrub` does, and tap to open it. Both live on one layer: a tap layer laid over
    /// `scrub` takes its touches.
    func holdOrTap(_ pick: Binding<Date?>, open: @escaping (Date) -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                let date = { (at: CGPoint) -> Date? in proxy.plotFrame.flatMap { proxy.value(atX: at.x - geo[$0].minX) } }
                Color.clear.contentShape(.rect)
                    .onTapGesture { at in if let date = date(at) { open(date) } }
                    .gesture(HoldGesture { at in pick.wrappedValue = at.flatMap(date) })
            }
        }
    }
}

private func key(asleep: Bool) -> [(String, Color)] {
    [("Systolic", Glow.ink), ("Diastolic", Glow.pressure)] + (asleep ? [("Asleep", Glow.sleep)] : [])
}

// MARK: - A day

struct PressureDayChart: View {
    var period: PressurePeriod
    var asleep: Set<Date>
    @State private var touch: Date?
    @State private var pick: Date?

    /// The reading nearest the finger.
    private var picked: PressureReading? {
        guard let pick else { return nil }
        return period.readings.min { abs($0.date.timeIntervalSince(pick)) < abs($1.date.timeIntervalSince(pick)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { Fmt.time($0.date) },
                         detail: picked.map { "\($0.text) mmHg\(asleep.contains($0.date) ? " · asleep" : "")" },
                         key: key(asleep: period.readings.contains { asleep.contains($0.date) }))
            chart
        }
        .onChange(of: period.lastDay) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.date)
    }

    private var chart: some View {
        Chart {
            scrubLine(picked?.date)
            RuleMark(y: .value("Reference", 120)).foregroundStyle(Glow.hairline).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
            RuleMark(y: .value("Reference", 80)).foregroundStyle(Glow.hairline).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
            ForEach(period.readings) { r in
                LineMark(x: .value("Time", r.date), y: .value("mmHg", r.systolic), series: .value("Kind", "Systolic"))
                    .foregroundStyle(Glow.ink.opacity(0.35))
                // A reading taken asleep keeps its shape and takes the sleep colour, in place of a wash behind the chart.
                PointMark(x: .value("Time", r.date), y: .value("mmHg", r.systolic))
                    .foregroundStyle(asleep.contains(r.date) ? Glow.sleep : Glow.ink)
                    .symbolSize(46)
                LineMark(x: .value("Time", r.date), y: .value("mmHg", r.diastolic), series: .value("Kind", "Diastolic"))
                    .foregroundStyle(Glow.pressure.opacity(0.35))
                PointMark(x: .value("Time", r.date), y: .value("mmHg", r.diastolic))
                    .foregroundStyle(asleep.contains(r.date) ? Glow.sleep : Glow.pressure)
                    .symbol(.diamond)
                    .symbolSize(46)
            }
        }
        .chartXScale(domain: period.firstDay...period.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisValueLabel(format: .dateTime.hour(), anchor: .topLeading).foregroundStyle(Glow.mute)
            }
        }
        .pressureScale(period.readings.flatMap { [$0.systolic, $0.diastolic] })
        .scrub($touch, keep: $pick)
        .frame(height: 190)
        .accessibilityLabel("Blood pressure readings through the day")
    }
}

// MARK: - A week

/// Every reading of the week: a thin capsule from the bottom number to the top one.
struct PressureWeekChart: View {
    var period: PressurePeriod
    var asleep: Set<Date>
    /// Opens a day.
    var open: (Date) -> Void
    @State private var pick: Date?

    private var picked: PressureReading? {
        guard let pick else { return nil }
        return period.readings.min { abs($0.date.timeIntervalSince(pick)) < abs($1.date.timeIntervalSince(pick)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { "\($0.date.formatted(.dateTime.weekday(.abbreviated))) \(Fmt.time($0.date))" },
                         detail: picked.map { "\($0.text) mmHg\(asleep.contains($0.date) ? " · asleep" : "")" },
                         key: key(asleep: period.readings.contains { asleep.contains($0.date) }))
            chart
        }
        .onChange(of: period.lastDay) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.date)
    }

    private var chart: some View {
        // Few readings (a daily value, or a cuff) get bigger marks than a band's twelve a day.
        let dense = period.readings.count > 21, size: CGFloat = dense ? 13 : 40
        return Chart {
            scrubLine(picked?.date)
            ForEach(period.readings) { r in
                let sleeping = asleep.contains(r.date), dim = picked == nil || picked?.date == r.date ? 1 : Glow.dimmed
                BarMark(x: .value("Time", r.date), yStart: .value("Diastolic", r.diastolic), yEnd: .value("Systolic", r.systolic),
                        width: .fixed(dense ? 2.5 : 5))
                    .foregroundStyle((sleeping ? Glow.sleep : Glow.pressure).opacity(0.24 * dim))
                    .clipShape(.capsule)
                PointMark(x: .value("Time", r.date), y: .value("Systolic", r.systolic))
                    .foregroundStyle((sleeping ? Glow.sleep : Glow.ink).opacity(dim))
                    .symbolSize(size)
                PointMark(x: .value("Time", r.date), y: .value("Diastolic", r.diastolic))
                    .foregroundStyle((sleeping ? Glow.sleep : Glow.pressure).opacity(dim))
                    .symbol(.diamond)
                    .symbolSize(size)
            }
        }
        .chartXScale(domain: period.firstDay...period.end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisGridLine().foregroundStyle(Glow.hairline)
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true).foregroundStyle(Glow.mute)
            }
        }
        .pressureScale(period.readings.flatMap { [$0.systolic, $0.diastolic] })
        .holdOrTap($pick) { date in
            let calendar = Calendar.current
            open(calendar.startOfDay(for: min(max(date, period.firstDay), period.end.addingTimeInterval(-1))))
        }
        .frame(height: 200)
        .accessibilityLabel("Every blood pressure reading of the week")
    }
}

// MARK: - A month or a year

/// One pair of bars a day, or a week over a year: lowest to highest, with a mark at the average.
struct PressureRangeChart: View {
    var period: PressurePeriod
    var open: (PressurePeriod.Bin) -> Void
    @State private var pick: Date?

    var body: some View {
        let bins = period.bins
        let picked = pick.flatMap { nearest($0, bins) }
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map(name), detail: picked.map {
                "\($0.average.text) · top number \(Fmt.whole($0.systolic.lowerBound))–\(Fmt.whole($0.systolic.upperBound))"
            }, key: key(asleep: false) + [("Lowest to highest", Glow.ink.opacity(0.2))])
            chart(bins, picked)
        }
        .onChange(of: period.lastDay) { pick = nil }
        .onChange(of: period.span) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.id)
    }

    /// Every other month, or every seventh day, stopping short of the right edge so the last label is not cut to "…".
    private var dateMarks: [Date] {
        let calendar = Calendar.current, year = period.span == .year
        let room = period.end.addingTimeInterval(year ? -35 * 86400 : -4 * 86400)
        var next = year ? calendar.nextDate(after: period.firstDay, matching: DateComponents(day: 1), matchingPolicy: .nextTime) : period.firstDay
        var marks: [Date] = []
        while let mark = next, mark <= room {
            marks.append(mark)
            next = calendar.date(byAdding: year ? .month : .day, value: year ? 2 : 7, to: mark)
        }
        return marks
    }

    private func nearest(_ date: Date, _ bins: [PressurePeriod.Bin]) -> PressurePeriod.Bin? {
        bins.min { abs($0.middle.timeIntervalSince(date)) < abs($1.middle.timeIntervalSince(date)) }
    }

    private func name(_ bin: PressurePeriod.Bin) -> String {
        period.span == .year ? "Week of \(bin.start.formatted(.dateTime.month(.abbreviated).day()))"
            : bin.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func chart(_ bins: [PressurePeriod.Bin], _ picked: PressurePeriod.Bin?) -> some View {
        let width: CGFloat = period.span == .year ? 4 : 6, dot: CGFloat = period.span == .year ? 14 : 24
        return Chart {
            scrubLine(picked?.middle)
            ForEach(bins) { bin in
                let dim = picked == nil || picked?.id == bin.id ? 1 : Glow.dimmed
                BarMark(x: .value("Day", bin.middle), yStart: .value("Lowest", bin.systolic.lowerBound), yEnd: .value("Highest", bin.systolic.upperBound),
                        width: .fixed(width))
                    .foregroundStyle(Glow.ink.opacity(0.18 * dim))
                    .clipShape(.capsule)
                BarMark(x: .value("Day", bin.middle), yStart: .value("Lowest", bin.diastolic.lowerBound), yEnd: .value("Highest", bin.diastolic.upperBound),
                        width: .fixed(width))
                    .foregroundStyle(Glow.pressure.opacity(0.26 * dim))
                    .clipShape(.capsule)
                PointMark(x: .value("Day", bin.middle), y: .value("Systolic", bin.average.systolic))
                    .foregroundStyle(Glow.ink.opacity(dim))
                    .symbolSize(dot)
                PointMark(x: .value("Day", bin.middle), y: .value("Diastolic", bin.average.diastolic))
                    .foregroundStyle(Glow.pressure.opacity(dim))
                    .symbol(.diamond)
                    .symbolSize(dot)
            }
        }
        .chartXScale(domain: period.firstDay...period.end)
        .chartXAxis {
            if period.span == .year {
                AxisMarks(values: dateMarks) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), anchor: .topLeading).foregroundStyle(Glow.mute)
                }
            } else {
                AxisMarks(values: dateMarks) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day(), anchor: .topLeading).foregroundStyle(Glow.mute)
                }
            }
        }
        .pressureScale(bins.flatMap { [$0.systolic.upperBound, $0.diastolic.lowerBound] })
        .holdOrTap($pick) { date in if let bin = nearest(date, bins) { open(bin) } }
        .frame(height: 200)
        .accessibilityLabel(period.span == .year ? "Blood pressure by week" : "Blood pressure by day")
    }
}

// MARK: - The week as a grid

/// Seven rows, one a day, newest first, with a square for every two hours: darker where the top number was higher.
/// It shows when in the day blood pressure runs high, which the chart above cannot.
struct PressureGridCard: View {
    var period: PressurePeriod
    var open: (Date) -> Void

    private struct Spot: Equatable { var row: Int, slot: Int }
    /// Tapped, and stays; or under a held finger, and goes on release.
    @State private var tapped: Spot?
    @State private var held: Spot?
    @State private var width: CGFloat = 1

    private let labels: CGFloat = 54, height: CGFloat = 28, gap: CGFloat = 4

    var body: some View {
        let rows = period.grid
        let spot = held ?? tapped
        let picked = spot.flatMap { s in rows.indices.contains(s.row) ? rows[s.row].slots[s.slot] : nil }
        Card(title: "Hour by hour", trailing: "Darker is higher") {
            VStack(alignment: .leading, spacing: 8) {
                ChartReadout(title: picked == nil ? nil : spot.map { "\(rows[$0.row].day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(hours($0.slot))" },
                             detail: picked.map { "\($0.text) mmHg" }, caption: "Tap a square to read it, or a day to open it")
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in dayButton(row) }
                    }
                    .frame(width: labels, alignment: .leading)
                    squares(rows, spot: picked == nil ? nil : spot)
                }
                hourLabels
                scale
            }
            Note("Each square is two hours, by the top number. A dot means nothing was measured.")
        }
        .onChange(of: period.lastDay) { tapped = nil }
        .sensoryFeedback(.selection, trigger: spot)
    }

    private func dayButton(_ row: PressurePeriod.GridDay) -> some View {
        let today = Calendar.current.isDateInToday(row.day)
        let spoken = row.readings.average.map { "average \($0.text), highest \(row.readings.highest?.text ?? "")" } ?? "no readings"
        return Button { open(row.day) } label: {
            Text(today ? "Today" : row.day.formatted(.dateTime.weekday(.abbreviated).day()))
                .font(.caption.weight(today ? .semibold : .regular))
                .foregroundStyle(today ? Glow.ink : Glow.mute)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: height + gap)
                .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("\(row.day.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(spoken)")
        .accessibilityHint("Opens that day")
    }

    private func squares(_ rows: [PressurePeriod.GridDay], spot: Spot?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { r, row in
                HStack(spacing: 0) {
                    ForEach(0..<12, id: \.self) { s in
                        Group {
                            if let reading = row.slots[s] {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.color(reading.systolic))
                                    .overlay {
                                        if spot == Spot(row: r, slot: s) {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Glow.ink, lineWidth: 2).padding(-2)
                                        }
                                    }
                            } else {
                                Circle().fill(Glow.ink.opacity(0.16)).frame(width: 3, height: 3)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .padding(gap / 2)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(.rect)
        .onTapGesture { at in
            let new = place(at, rows)
            tapped = new == tapped ? nil : new
        }
        // Press and hold, then slide, as on every chart.
        .gesture(HoldGesture { at in held = at.flatMap { place($0, rows) } })
        .accessibilityHidden(true)
    }

    private func place(_ at: CGPoint, _ rows: [PressurePeriod.GridDay]) -> Spot? {
        let spot = Spot(row: Int(at.y / (height + gap)).clamped(0, rows.count - 1), slot: Int(at.x / (width / 12)).clamped(0, 11))
        return rows[spot.row].slots[spot.slot] == nil ? nil : spot
    }

    private var hourLabels: some View {
        HStack(spacing: 0) {
            ForEach([0, 3, 6, 9], id: \.self) { slot in
                Text(hour(slot * 2)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.caption2)
        .foregroundStyle(Glow.mute)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.leading, labels + gap / 2)
        .accessibilityHidden(true)
    }

    private var scale: some View {
        HStack(spacing: 5) {
            Text("105")
            ForEach([105.0, 113, 121, 129, 137], id: \.self) { value in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Self.color(value)).frame(width: 18, height: 9)
            }
            Text("137")
        }
        .font(.caption2)
        .foregroundStyle(Glow.mute)
        .padding(.leading, labels + gap / 2)
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    /// Fixed ends, so one week's colours mean the same as another's.
    private static func color(_ systolic: Double) -> Color {
        let k = ((systolic - 102) / 38).clamped(0, 1)
        return Glow.hsl(286 - 6 * k, 0.34 + 0.12 * k, 0.91 - 0.63 * k)
    }

    private func hour(_ h: Int) -> String { "\(h % 12 == 0 ? 12 : h % 12) \(h % 24 < 12 ? "AM" : "PM")" }
    private func hours(_ slot: Int) -> String {
        let a = hour(slot * 2), b = hour(slot * 2 + 2)
        return a.suffix(2) == b.suffix(2) ? "\(a.dropLast(3))–\(b)" : "\(a)–\(b)"
    }
}

/// A finger held still for a moment, then followed until it lifts. UIKit's own long press: the SwiftUI one, joined
/// to a drag, stopped the page from scrolling when a swipe began on the grid.
private struct HoldGesture: UIGestureRecognizerRepresentable {
    /// Where the finger is, or nil once it has lifted.
    var moved: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.2
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(context.converter.localLocation)
        default: moved(nil)
        }
    }
}
