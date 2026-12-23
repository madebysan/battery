import SwiftUI

/// Blood pressure over a day, a week, a month or a year. The number, the chart and the cards
/// all follow the period; the arrows in the top bar step back by one, and tapping a chart goes into that day or week.
struct PressureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logging = false
    /// The last day on show. Nil follows today.
    @State private var ending: Date?
    @State private var placed = false
    /// Changes when a row far down the page opens a day, so the page starts again from its top.
    @State private var arrival = 0

    private var today: Date { model.today?.day ?? model.calendar.startOfDay(for: .now) }

    var body: some View {
        @Bindable var model = model
        let all = model.raw?.pressure ?? []
        let period = PressurePeriod(model.pressureSpan, ending: ending ?? today, all: all, calendar: model.calendar)
        // Only the days Battery has loaded have sleep to go by.
        let asleep = Set(model.days.flatMap(\.pressureAsleep).map(\.date))
        GlowScreen(hue: 286, calm: true, strength: 0.68) {
            hero(period, all: all)
            PressureSpanPicker(span: $model.pressureSpan)
            if all.isEmpty {
                Card(title: "No readings yet") {
                    Note("Nothing has reached Apple Health in the last year. Some cuffs and bands save only a daily summary, or sync late. You can log a reading yourself with Log a reading, below.")
                }
            } else {
                chartCard(period, asleep: asleep)
            }
            AddButton(title: "Log a reading") { logging = true }
            if !period.readings.isEmpty {
                if period.span == .week, period.hasHours { PressureGridCard(period: period) { openFromBelow($0) } }
                if period.hasHours { partsCard(period) }
                sleepCard(period, asleep: asleep)
                if period.span == .day { readingsCard(period, asleep: asleep) } else { highCard(period) }
            }
        }
        .id(arrival)
        .sheet(isPresented: $logging) { PressureEntrySheet() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PeriodStepper(title: title(period), noun: period.span.rawValue,
                              canGoBack: all.first.map { $0.date < period.firstDay } ?? false, canGoForward: period.lastDay < today) { step($0) }
            }
        }
        .onAppear {
            // Opens on the day chosen on the page behind, once; coming back from another page keeps the place.
            guard !placed else { return }
            placed = true
            if let day = model.day, !day.isToday { ending = day.day }
        }
    }

    // MARK: Moving

    private func step(_ by: Int) {
        let to = model.calendar.date(byAdding: .day, value: by * model.pressureSpan.days, to: ending ?? today) ?? today
        ending = to >= today ? nil : to
    }

    private func open(_ day: Date, _ span: PressureSpan) {
        withAnimation(reduceMotion ? Motion.fade : Motion.select) {
            ending = day >= today ? nil : day
            model.pressureSpan = span
        }
    }

    /// From a row below the fold: the day opens at its top, not halfway down.
    private func openFromBelow(_ day: Date) {
        open(day, .day)
        arrival += 1
    }

    private func title(_ period: PressurePeriod) -> String {
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if period.span == .day {
            let short = period.lastDay.formatted(day)
            if model.calendar.isDateInToday(period.lastDay) || model.calendar.isDateInYesterday(period.lastDay) {
                return "\(Fmt.dayTitle(period.lastDay, calendar: model.calendar)) · \(short)"
            }
            return period.lastDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        if period.lastDay >= today { return period.span == .year ? "Last year" : "Last \(period.span.days) days" }
        return "\(period.firstDay.formatted(day)) – \(period.lastDay.formatted(day))"
    }

    // MARK: Cards

    private func hero(_ period: PressurePeriod, all: [PressureReading]) -> some View {
        // A day Battery has loaded keeps its own reading, against the 30-day average; a day with nothing yet
        // shows the latest figure and says how old it is.
        let day = period.span == .day ? model.days.first { $0.day == period.lastDay } : nil
        let latest = day != nil && period.readings.isEmpty ? model.latestPressureDay(before: day!)?.pressure.last : nil
        let shown = period.average ?? latest
        // The strip: where that figure sits between the lowest and highest day. One day has no days to compare, so it uses 30.
        let daily = day != nil ? model.days.suffix(30).compactMap { $0.pressure.average } : period.dailyAverages
        let low = daily.min { $0.systolic < $1.systolic }, high = daily.max { $0.systolic < $1.systolic }
        let place = shown.flatMap { s in low.flatMap { lo in high.flatMap { HeroGauge.share(s.systolic, from: lo.systolic, to: $0.systolic) } } }
        let name = day != nil ? ("30-day low", "30-day high") : ("Lowest day", "Highest day")
        return Hero(label: period.span == .day ? "Blood pressure" : "Average blood pressure", value: shown?.text ?? "–",
                    unit: shown == nil ? nil : "mmHg", verdict: shown == nil ? "No readings" : "",
                    sentence: shown == nil ? (all.isEmpty ? nil : Reading.pressure(period))
                        : day.map { Reading.pressure($0, month: Array(model.days.suffix(30)), latest: latest, latestWhen: latest.map(when)) } ?? Reading.pressure(period),
                    accessory: place == nil ? nil : AnyView(HeroGauge(fill: place, tint: Glow.hsl(286, 0.4, 0.34),
                                                                   low: "\(name.0) \(low?.text ?? "")", high: "\(name.1) \(high?.text ?? "")")),
                    slot: place == nil ? 14 : 76)
    }

    private static let about = "Blood pressure from Apple Health, including what you log or import here. The first number is systolic, the pressure as the heart beats; the second is diastolic, the pressure between beats."

    @ViewBuilder
    private func chartCard(_ period: PressurePeriod, asleep: Set<Date>) -> some View {
        let name = switch period.span {
        case .day: "Through the day"
        case .week: "Every reading"
        case .month: "Day by day"
        case .year: "Week by week"
        }
        Card(title: name, trailing: period.readings.isEmpty ? nil : period.span == .day ? count(period.readings.count) : period.span == .year ? "Tap a week" : "Tap a day") {
            if period.readings.isEmpty {
                Note("No readings \(period.span == .day ? "on" : "in") this \(period.span.rawValue).")
            } else {
                switch period.span {
                case .day: PressureDayChart(period: period, asleep: asleep)
                case .week: PressureWeekChart(period: period, asleep: asleep) { open($0, .day) }
                case .month: PressureRangeChart(period: period) { open($0.lastDay, .day) }
                case .year: PressureRangeChart(period: period) { open($0.lastDay, .week) }
                }
                Note(Self.about)
            }
        }
    }

    private func partsCard(_ period: PressurePeriod) -> some View {
        Card(title: "By time of day", trailing: "Average") {
            Rows {
                ForEach(PressurePeriod.Part.allCases) { part in
                    StatRow(title: part.rawValue, detail: part.detail, value: period.average(in: part)?.text ?? "–")
                }
            }
        }
    }

    /// Awake against asleep, only where every day on show has its sleep loaded.
    @ViewBuilder
    private func sleepCard(_ period: PressurePeriod, asleep: Set<Date>) -> some View {
        let night = period.readings.filter { asleep.contains($0.date) }, day = period.readings.filter { !asleep.contains($0.date) }
        let below = percent(period.readings.shareBelowReference)
        if !night.isEmpty, let first = model.days.first?.day, period.firstDay >= first {
            Card(title: "Awake and asleep", trailing: "Average") {
                Rows {
                    StatRow(title: "Awake", detail: count(day.count), value: day.average?.text ?? "–")
                    StatRow(title: "Asleep", detail: count(night.count), value: night.average?.text ?? "–")
                    StatRow(title: "Below 120/80", detail: "Share of all readings", value: below)
                }
            }
        } else {
            Card(title: "Below 120/80") {
                StatRow(title: "Share of readings", detail: count(period.readings.count), value: below)
            }
        }
    }

    private func readingsCard(_ period: PressurePeriod, asleep: Set<Date>) -> some View {
        Card(title: "Readings") {
            Rows {
                ForEach(period.readings.reversed()) { reading in
                    StatRow(title: Fmt.time(reading.date), detail: detail(reading, asleep: asleep.contains(reading.date)), value: reading.text)
                }
            }
        }
    }

    /// The highest readings of the period; each opens its day.
    private func highCard(_ period: PressurePeriod) -> some View {
        let high = period.high
        return Card(title: "Higher readings", trailing: "130/80 or above") {
            if high.isEmpty {
                Note("No reading in this \(period.span.rawValue) reached 130/80.")
            } else {
                Rows {
                    ForEach(high.prefix(5)) { reading in
                        Button { openFromBelow(model.calendar.startOfDay(for: reading.date)) } label: {
                            StatRow(title: Fmt.daySubtitle(reading.date),
                                    detail: ([Fmt.time(reading.date)] + [detail(reading, asleep: false)].compactMap(\.self)).joined(separator: " · "),
                                    value: reading.text)
                                .contentShape(.rect)
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityHint("Opens that day")
                    }
                }
                if high.count > 5 { Note("The five highest, of \(high.count.formatted()).") }
            }
            Note("130 on top or 80 below is the line US heart guidelines use for high blood pressure as an average over time. One reading above it is something to notice, not a diagnosis.")
        }
    }

    // MARK: Words

    /// Says when a figure is an imported average, and whether it was taken asleep.
    private func detail(_ reading: PressureReading, asleep: Bool) -> String? {
        let parts = [reading.averageOf.map { "Average of \($0)" }, asleep ? "Asleep" : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 reading" : "\(n.formatted()) readings" }
    private func percent(_ share: Double?) -> String { share.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }
    /// "yesterday", or a short date for anything older.
    private func when(_ reading: PressureReading) -> String {
        model.calendar.isDateInYesterday(reading.date) ? "yesterday"
            : reading.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - Controls

/// Day, Week, Month, Year: one capsule with the chosen one in ink.
private struct PressureSpanPicker: View {
    @Binding var span: PressureSpan
    @Namespace private var chosen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PressureSpan.allCases) { item in
                Button {
                    withAnimation(reduceMotion ? Motion.fade : Motion.select) { span = item }
                } label: {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(span == item ? .white : Glow.mute)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if span == item { Capsule().fill(Glow.ink).matchedGeometryEffect(id: "chosen", in: chosen) }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityAddTraits(span == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Glow.ink.opacity(0.07), in: Capsule())
        .padding(.horizontal, 16)
        .sensoryFeedback(.selection, trigger: span)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
    }
}

/// The period in the top bar between two arrows, like the date on the main pages. Swiping across it steps too.
private struct PeriodStepper: View {
    var title: String
    var noun: String
    var canGoBack: Bool
    var canGoForward: Bool
    var step: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous \(noun)", enabled: canGoBack, by: -1)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .contentTransition(.opacity)
                .frame(minWidth: 132, minHeight: 44)
                .accessibilityLabel("Showing \(title)")
                .accessibilityShowsLargeContentViewer { Text(title) }
            arrow("chevron.right", "Next \(noun)", enabled: canGoForward, by: 1)
        }
        .foregroundStyle(Glow.ink)
        .contentShape(.rect)
        .highPriorityGesture(DragGesture(minimumDistance: 14).onEnded { drag in
            let x = drag.translation.width
            guard abs(x) > 28, abs(x) > abs(drag.translation.height) * 1.5, x > 0 ? canGoBack : canGoForward else { return }
            step(x > 0 ? -1 : 1)
        })
        .sensoryFeedback(.selection, trigger: title)
    }

    private func arrow(_ symbol: String, _ name: String, enabled: Bool, by: Int) -> some View {
        Button { step(by) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Glow.ink.opacity(enabled ? 0.6 : 0.18))
                .frame(width: 36, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(name)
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
