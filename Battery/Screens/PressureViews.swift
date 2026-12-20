import Charts
import SwiftUI

/// One page, no period tabs: blood pressure is measured a few times a day at most, so the selected day,
/// the last 30 days and a summary all fit together and the page is never empty.
struct PressureView: View {
    @Environment(AppModel.self) private var model
    @State private var logging = false

    var body: some View {
        if let day = model.day {
            let average = day.pressure.average
            let latest = average == nil ? latestReading(before: day) : nil
            // The strip: where the figure on show sits between the lowest and highest day of the last 30, by the first
            // number. Days, not readings, because some blood pressure bands send Apple Health one value a day, which has
            // no range of its own.
            let daily = model.days.suffix(30).compactMap { $0.pressure.average }
            let lowest = daily.min { $0.systolic < $1.systolic }, highest = daily.max { $0.systolic < $1.systolic }
            let place = (average ?? latest).flatMap { shown in lowest.flatMap { lo in highest.flatMap { HeroGauge.share(shown.systolic, from: lo.systolic, to: $0.systolic) } } }
            GlowScreen(hue: 286, calm: true, strength: 0.68) {
                Hero(label: "Blood pressure", value: (average ?? latest)?.text ?? "–",
                     unit: average == nil && latest == nil ? nil : "mmHg",
                     // A day with readings gets the reading; a day without keeps the line that says how old the figure is.
                     // The same rule-written reading as every other page, whether or not the day has a reading of its own.
                     verdict: average == nil && latest == nil ? "No readings" : "",
                     sentence: average == nil && latest == nil ? nil
                        : Reading.pressure(day, month: Array(model.days.suffix(30)), latest: latest, latestWhen: latest.map(when)),
                     accessory: place == nil ? nil : AnyView(HeroGauge(fill: place, tint: Glow.hsl(286, 0.4, 0.34),
                                                                    low: "30-day low \(lowest?.text ?? "")", high: "30-day high \(highest?.text ?? "")")),
                     // With no strip the slot shrinks, so the button sits close under the words.
                     slot: place == nil ? 14 : 76)

                AddButton(title: "Log a reading") { logging = true }
                if !day.pressure.isEmpty { dayCards(day) }
                recentCards(day)
            }
            .sheet(isPresented: $logging) { PressureEntrySheet() }
        }
    }

    /// The most recent reading on an earlier day, for days that have none of their own.
    private func latestReading(before day: DayResult) -> PressureReading? {
        model.latestPressureDay(before: day)?.pressure.last
    }

    private static let about = "Blood pressure readings from Apple Health, including the ones you log here. The first number is systolic, the pressure as the heart beats; the second is diastolic, the pressure between beats."

    @ViewBuilder
    private func dayCards(_ day: DayResult) -> some View {
        Card(title: day.isToday ? "Today" : "Through the day", trailing: "mmHg") {
            PressureDayChart(day: day)
            Note(Self.about)
        }
        Card(title: "Awake and asleep") {
            Rows {
                StatRow(title: "Awake", detail: count(day.pressureAwake.count), value: day.pressureAwake.average?.text ?? "–")
                StatRow(title: "Asleep", detail: count(day.pressureAsleep.count), value: day.pressureAsleep.average?.text ?? "–")
                StatRow(title: "Below 120/80", detail: "Share of this day's readings", value: percent(day.pressure.shareBelowReference))
            }
        }
        Card(title: "Readings") {
            Rows {
                ForEach(day.pressure.reversed()) { reading in
                    StatRow(title: Fmt.time(reading.date),
                            detail: day.pressureAsleep.contains { $0.date == reading.date } ? "Asleep" : nil,
                            value: reading.text)
                }
            }
        }
    }

    /// The last 30 days as a chart and as numbers. Always shown, so a day without readings still has context.
    @ViewBuilder
    private func recentCards(_ day: DayResult) -> some View {
        let month = Array(model.days.suffix(30))
        let all = month.flatMap(\.pressure)
        let week = model.days.suffix(7).flatMap(\.pressure)
        if all.isEmpty {
            Card(title: "No readings yet") {
                Note("Nothing has reached Apple Health in the last 30 days. Some cuffs and bands save only a daily summary, or sync late. You can log a reading yourself with Log a reading, above.")
            }
            .padding(.top, day.pressure.isEmpty ? 14 : 0)
        } else {
            Card(title: "Last 30 days", trailing: "Daily average") {
                PressureHistoryChart(days: month, selected: day.day)
                Note(Self.about)
            }
            .padding(.top, day.pressure.isEmpty ? 14 : 0)
            Card(title: "Recently") {
                Rows {
                    StatRow(title: "Average, 7 days", detail: week.isEmpty ? "No readings this week" : count(week.count),
                            value: week.average?.text ?? "–")
                    StatRow(title: "Average, 30 days", detail: count(all.count), value: all.average?.text ?? "–")
                    StatRow(title: "Highest, 30 days", detail: all.highest.map(when), value: all.highest?.text ?? "–")
                    StatRow(title: "Lowest, 30 days", detail: all.lowest.map(when), value: all.lowest?.text ?? "–")
                    StatRow(title: "Below 120/80", detail: "Share of readings in 30 days", value: percent(all.shareBelowReference))
                }
            }
            weekCard
            highCard(month)
        }
    }

    /// The average for each of the last six calendar weeks that have a reading, newest first.
    @ViewBuilder
    private var weekCard: some View {
        let calendar = model.calendar
        let weeks = Dictionary(grouping: model.days.filter { !$0.pressure.isEmpty }) { day in
            calendar.dateInterval(of: .weekOfYear, for: day.day)?.start ?? day.day
        }
        let starts = weeks.keys.sorted(by: >).prefix(6)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now)?.start
        if starts.count >= 2 {
            Card(title: "By week", trailing: "Average") {
                Rows {
                    ForEach(Array(starts), id: \.self) { start in
                        let days = weeks[start] ?? [], readings = days.flatMap(\.pressure)
                        StatRow(title: start == thisWeek ? "This week" : "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))",
                                detail: "\(count(readings.count)) on \(days.count) day\(days.count == 1 ? "" : "s")",
                                value: readings.average?.text ?? "–")
                    }
                }
            }
        }
    }

    /// The days in the last 30 whose average was 130 over 80 or above, newest first.
    private func highCard(_ month: [DayResult]) -> some View {
        let high = month.filter { $0.pressure.average?.isHigh == true }.reversed()
        return Card(title: "Higher days", trailing: "130/80 or above") {
            if high.isEmpty {
                Note("No day in the last 30 averaged 130/80 or above.")
            } else {
                Rows {
                    ForEach(Array(high.prefix(8))) { day in
                        StatRow(title: Fmt.daySubtitle(day.day),
                                detail: "\(count(day.pressure.count))\(day.pressure.highest.map { " · highest \($0.text)" } ?? "")",
                                value: day.pressure.average?.text ?? "–")
                    }
                }
                if high.count > 8 { Note("And \(high.count - 8) more in the last 30 days.") }
            }
            Note("A day is listed when its average reaches 130 on top or 80 below, the line US heart guidelines use for high blood pressure over time. One day above it is something to notice, not a diagnosis.")
        }
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 reading" : "\(n) readings" }
    private func percent(_ share: Double?) -> String { share.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    /// "yesterday", or a short date for anything older.
    private func when(_ reading: PressureReading) -> String {
        model.calendar.isDateInYesterday(reading.date) ? "yesterday"
            : reading.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - Charts

struct PressureDayChart: View {
    var day: DayResult
    @State private var touch: Date?
    @State private var pick: Date?

    /// The reading nearest the finger.
    private var picked: PressureReading? {
        guard let pick else { return nil }
        return day.pressure.min { abs($0.date.timeIntervalSince(pick)) < abs($1.date.timeIntervalSince(pick)) }
    }

    var body: some View {
        let values = day.pressure.flatMap { [$0.systolic, $0.diastolic] }
        let lo = min(60, (values.min() ?? 60) - 6), hi = max(130, (values.max() ?? 130) + 6)
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { Fmt.time($0.date) },
                         detail: picked.map { r in
                             "\(r.text) mmHg\(day.pressureAsleep.contains { $0.date == r.date } ? " · asleep" : "")"
                         }, key: [("Systolic", Glow.ink), ("Diastolic", Glow.pressure), ("Asleep", Glow.sleep)])
            chart(lo: lo, hi: hi)
        }
        .onChange(of: day.day) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.date)
    }

    private func chart(lo: Double, hi: Double) -> some View {
        let asleep = Set(day.pressureAsleep.map(\.date))
        return Chart {
            scrubLine(picked?.date)
            RuleMark(y: .value("Reference", 120)).foregroundStyle(Glow.hairline).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
            RuleMark(y: .value("Reference", 80)).foregroundStyle(Glow.hairline).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
            ForEach(day.pressure) { r in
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
        .chartXScale(domain: day.day...day.dayEnd)
        .chartYScale(domain: lo...hi)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisValueLabel(format: .dateTime.hour(), anchor: .topLeading).foregroundStyle(Glow.mute)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                AxisValueLabel().foregroundStyle(Glow.mute)
            }
        }
        .scrub($touch, keep: $pick)
        .frame(height: 190)
        .accessibilityLabel("Blood pressure readings through the day")
    }
}

struct PressureHistoryChart: View {
    var days: [DayResult]
    var selected: Date?
    @State private var touch: Date?
    @State private var pick: Date?

    private struct Item: Identifiable {
        var day: Date
        var reading: PressureReading
        var count: Int
        var id: Date { day }
    }

    private var averages: [Item] {
        days.compactMap { d in d.pressure.average.map { Item(day: d.day, reading: $0, count: d.pressure.count) } }
    }

    /// The time axis: from the first day's start to the last day's end.
    private var span: ClosedRange<Date> {
        let first = days.first?.day ?? .now
        return first...((days.last?.day ?? first).addingTimeInterval(86400))
    }

    /// The day under the finger, or the nearest one that has readings.
    private var picked: Item? {
        guard let pick else { return nil }
        return averages.min { abs($0.day.addingTimeInterval(43200).timeIntervalSince(pick)) < abs($1.day.addingTimeInterval(43200).timeIntervalSince(pick)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartReadout(title: picked.map { $0.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) },
                         detail: picked.map { "\($0.reading.text) mmHg · \($0.count == 1 ? "1 reading" : "\($0.count) readings")" },
                         key: [("Systolic", Glow.ink), ("Diastolic", Glow.pressure)])
            chart
        }
        .onChange(of: days.count) { pick = nil }
        .sensoryFeedback(.selection, trigger: picked?.day)
    }

    private var chart: some View {
        let dense = days.count > 10
        let averages = averages
        let focus = picked?.day ?? selected
        let values = averages.flatMap { [$0.reading.systolic, $0.reading.diastolic] }
        let lo = min(60, (values.min() ?? 60) - 6), hi = max(130, (values.max() ?? 130) + 6)
        return Chart {
            scrubLine(picked.map { $0.day.addingTimeInterval(43200) })
            ForEach(averages) { item in
                // One capsule per day from the diastolic to the systolic average.
                BarMark(x: .value("Day", item.day, unit: .day),
                        yStart: .value("Diastolic", item.reading.diastolic), yEnd: .value("Systolic", item.reading.systolic),
                        width: dense ? .ratio(0.35) : .ratio(0.22))
                    .foregroundStyle(Glow.track)
                    .clipShape(.capsule)
                PointMark(x: .value("Day", item.day, unit: .day), y: .value("Systolic", item.reading.systolic))
                    .foregroundStyle(Glow.ink.opacity(item.day == focus ? 1 : 0.55))
                    .symbolSize(dense ? 22 : 46)
                PointMark(x: .value("Day", item.day, unit: .day), y: .value("Diastolic", item.reading.diastolic))
                    .foregroundStyle(Glow.pressure.opacity(item.day == focus ? 1 : 0.55))
                    .symbol(.diamond)
                    .symbolSize(dense ? 22 : 46)
            }
        }
        .scrub($touch, keep: $pick)
        .chartXScale(domain: span)
        .chartYScale(domain: lo...hi)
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
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4])).foregroundStyle(Glow.hairline)
                AxisValueLabel().foregroundStyle(Glow.mute)
            }
        }
        .frame(height: 190)
        .accessibilityLabel("Average blood pressure by day")
    }
}

// MARK: - Entry

struct PressureEntrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var systolic: Int?
    @State private var diastolic: Int?
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        let sys = systolic ?? 120, dia = diastolic ?? 80
        VStack(spacing: 0) {
            Text("Blood pressure · Now").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.mute).padding(.top, 22)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(sys)/\(dia)").font(Glow.serif(60)).contentTransition(.numericText())
                Text("mmHg").font(.title3.weight(.medium)).foregroundStyle(Glow.mute)
            }
            .padding(.top, 8)

            rulerLabel("Systolic", "the top number")
            Ruler(tick: $systolic, range: 70...220, divisor: 1, name: "Systolic", unit: "millimeters of mercury")
            rulerLabel("Diastolic", "the bottom number")
            Ruler(tick: $diastolic, range: 40...140, divisor: 1, name: "Diastolic", unit: "millimeters of mercury")

            Button {
                saving = true
                Task {
                    let ok = await model.savePressure(systolic: Double(sys), diastolic: Double(dia))
                    saving = false
                    if ok { dismiss() } else { failed = true }
                }
            } label: {
                Text(saving ? "Saving…" : "Save to Apple Health")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white)
                    .background(dia < sys ? Glow.ink : Glow.mute, in: Capsule())
            }
            .disabled(saving || dia >= sys)
            .padding(.horizontal, 24)
            .padding(.top, 10)
        }
        .foregroundStyle(Glow.ink)
        .onAppear {
            // Start from the latest reading, so a new one is usually a short drag away.
            let last = model.raw?.pressure.last
            systolic = Int((last?.systolic ?? 120).rounded()).clamped(70, 220)
            diastolic = Int((last?.diastolic ?? 80).rounded()).clamped(40, 140)
        }
        .sensoryFeedback(.selection, trigger: sys)
        .sensoryFeedback(.selection, trigger: dia)
        .alert("Could not save to Apple Health", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check that Battery is allowed to write Blood Pressure in Settings › Health › Data Access & Devices.")
        }
        .fittedSheet()
        .presentationDragIndicator(.visible)
        .presentationBackground(Glow.paper)
    }

    private func rulerLabel(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(Glow.mute)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }
}
