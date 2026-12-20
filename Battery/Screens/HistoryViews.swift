import SwiftUI

// The history pages: what a measure has done over the last 30 or 60 days. They open from the page the
// measure lives on and draw only from the days the app has already worked out, so they ask Apple Health for nothing.

// MARK: - Shared pieces

extension AppModel {
    /// The days a history page shows, oldest first.
    var historyShown: [DayResult] { Array(days.suffix(historySpan)) }
}

/// The pill on a history page: 30 or 60 days.
struct HistoryPeriodMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Show", selection: $model.historySpan) {
                Text("Last 30 days").tag(30)
                Text("Last 60 days").tag(60)
            }
        } label: {
            // Plain text like the date on the main pages, not a glass pill.
            TitlePill(text: "Last \(model.historySpan) days", color: Glow.ink.opacity(0.72), ownGlass: false)
        }
        .sensoryFeedback(.selection, trigger: model.historySpan)
        .accessibilityHint("Chooses 30 or 60 days")
    }
}

extension View {
    func historyToolbar() -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { HistoryPeriodMenu() } }
    }
}

/// Turns a row that is already on a page into the way in to another page. There are no separate link cards.
struct RowLink<Row: View>: View {
    var route: Route
    @ViewBuilder var row: Row

    @Environment(\.openSection) private var open

    var body: some View {
        Group {
            // One of the bar's four pages slides the pager across; anything else is pushed.
            if let open, PagerView.sections.contains(route) {
                Button { open(route) } label: { label }
            } else {
                NavigationLink(value: route) { label }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Opens its page")
    }

    // No chevron: nearly every row on these pages opens something, so the mark said nothing.
    private var label: some View { row.contentShape(.rect) }
}

// MARK: - Night measures

/// The measures with a history page of their own: five taken while asleep, and the day's resting heart rate.
enum NightMeasure: String, CaseIterable, Identifiable {
    case sleepingHR, restingHR, hrv, breathing, oxygen, wristTemp

    /// Resting heart rate is a figure for the day; the rest belong to the night.
    var noun: String { self == .restingHR ? "day" : "night" }

    var id: String { rawValue }
    var route: Route { Route(rawValue: rawValue) ?? .vitals }

    var title: String {
        switch self {
        case .sleepingHR: "Sleeping heart rate"
        case .restingHR: "Resting heart rate"
        case .hrv: "HRV overnight"
        case .breathing: "Breathing"
        case .oxygen: "Blood oxygen"
        case .wristTemp: "Wrist temperature"
        }
    }

    var unit: String {
        switch self {
        case .sleepingHR, .restingHR: "bpm"
        case .hrv: "ms"
        case .breathing: "br/min"
        case .oxygen: "%"
        case .wristTemp: "°F"
        }
    }

    var digits: Int { self == .breathing || self == .wristTemp ? 1 : 0 }

    var hue: Double {
        switch self {
        case .sleepingHR, .restingHR: 352
        case .hrv: 168
        case .breathing: 212
        case .oxygen: 236
        case .wristTemp: 28
        }
    }

    var color: Color {
        switch self {
        case .sleepingHR, .restingHR: Glow.heart
        case .hrv: Glow.hsl(168, 0.45, 0.42)
        case .breathing: Glow.hsl(212, 0.6, 0.58)
        case .oxygen: Glow.sleep
        case .wristTemp: Glow.hsl(28, 0.72, 0.55)
        }
    }

    /// Wrist temperature is read as distance from your own baseline, not as a temperature.
    var isOffset: Bool { self == .wristTemp }
    /// Blood oxygen is sampled loosely, so its nights are not joined into an average line.
    var averaged: Bool { self != .oxygen }

    func value(_ day: DayResult) -> Double? {
        switch self {
        case .sleepingHR: day.sleep?.sleepingHR
        case .restingHR: day.vitals.restingHR
        case .hrv: day.vitals.hrv
        case .breathing: day.vitals.resp
        case .oxygen: day.vitals.spo2
        case .wristTemp: day.vitals.wristTemp
        }
    }

    /// The usual range the rest of the app already uses, where it keeps one.
    func kept(_ base: Baselines) -> UsualRange? {
        switch self {
        case .sleepingHR: nil
        case .restingHR: base.usualRHR
        case .hrv: base.usualHRV
        case .breathing: base.usualResp
        case .oxygen: base.usualSpO2
        case .wristTemp: base.usualWristTemp
        }
    }

    var why: String {
        switch self {
        case .sleepingHR: "Your average heart rate while asleep. It drifts over weeks: lower usually goes with being fitter or better rested, higher with illness, alcohol or a hard day."
        case .restingHR: "Apple Health's resting heart rate: your heart rate when you have been still for a while, one figure a day. Apple writes it late, so until it arrives the sleeping average stands in."
        case .hrv: "The variation between heartbeats, averaged over the night. Single nights jump around, so read the line and the band. Your watch takes a few readings a night."
        case .breathing: "Breaths a minute while asleep. It hardly moves when you are well, so a night outside the band is the thing to notice."
        case .oxygen: "Blood oxygen while asleep. The watch samples it now and then, so each night is a rough figure."
        case .wristTemp: "How far each night was from your own middle night. A run of warmer nights often comes with illness, alcohol or a warm room."
        }
    }

    func text(_ v: Double) -> String {
        if isOffset { return OffsetBarsChart.signed(v) }
        return digits == 0 ? Fmt.whole(v) : Fmt.one(v)
    }

    private func shownRound(_ v: Double) -> Double {
        let scale = digits == 0 ? 1.0 : 10.0
        return (v * scale).rounded() / scale
    }

    /// Where a value sits against a range, compared as shown so 55 never reads "below 55–61".
    func place(_ v: Double, in usual: UsualRange?) -> UsualRange.Position? {
        guard let usual else { return nil }
        return UsualRange(lo: shownRound(usual.lo), hi: shownRound(usual.hi)).position(of: shownRound(v))
    }

    func rangeText(_ usual: UsualRange) -> String {
        isOffset ? "\(text(usual.lo)) to \(text(usual.hi))" : Fmt.range(usual, digits: digits) ?? ""
    }
}

/// A measure's nights, ready to draw: in the units the page shows, with the range they are judged against.
struct NightSeries {
    var measure: NightMeasure
    /// The nights in the period on show.
    var points: [DayValue]
    /// Every loaded night, for comparisons that reach further back.
    var all: [DayValue]
    var usual: UsualRange?
    /// Last night's figure, if there was one.
    var last: Double?
    /// Wrist temperature only: the temperature the offsets are measured from.
    var baseline: Double?

    init(_ measure: NightMeasure, model: AppModel) {
        self.measure = measure
        var all = model.days.compactMap { day in measure.value(day).map { DayValue(day: day.day, value: $0) } }
        var usual = measure.kept(model.baselines)
            ?? Engine.usualRange(model.days.filter { !$0.isToday }.compactMap(measure.value))
        if measure.isOffset, let middle = all.map(\.value).median {
            baseline = middle
            all = all.map { DayValue(day: $0.day, value: $0.value - middle) }
            usual = usual.map { UsualRange(lo: $0.lo - middle, hi: $0.hi - middle) }
        }
        self.all = all
        self.usual = usual
        let from = model.historyShown.first?.day ?? .distantPast
        points = all.filter { $0.day >= from }
        last = model.today.flatMap { today in all.last { $0.day == today.day }?.value }
    }

    var place: UsualRange.Position? { last.flatMap { measure.place($0, in: usual) } }

    var placeText: String {
        guard last != nil else { return measure == .restingHR ? "No reading yet today" : "No reading last night" }
        return switch place {
        case .below: "Below your usual"
        case .within: "In your usual range"
        case .above: "Above your usual"
        case nil: "Usual range needs a few more \(measure.noun)s"
        }
    }

    /// The last 7 nights against the 30 before them, in a sentence. Nil until there is enough of both.
    var drift: String? {
        let recent = all.suffix(7).map(\.value), before = all.dropLast(7).suffix(30).map(\.value)
        guard recent.count >= 4, before.count >= 10, let now = recent.mean, let then = before.mean else { return nil }
        let diff = now - then
        let size = measure.digits == 0 ? Fmt.whole(abs(diff)) : Fmt.one(abs(diff))
        if size == (measure.digits == 0 ? Fmt.whole(0) : Fmt.one(0)) { return "The last 7 \(measure.noun)s match the month before." }
        return "The last 7 \(measure.noun)s run \(size) \(measure.unit) \(diff < 0 ? "lower" : "higher") than the month before."
    }
}

struct NightMeasureView: View {
    var measure: NightMeasure
    @Environment(AppModel.self) private var model

    var body: some View {
        let series = NightSeries(measure, model: model)
        GlowScreen(hue: measure.hue, calm: true) {
            Hero(label: measure.title, value: series.last.map(measure.text) ?? "–", unit: series.last == nil ? nil : measure.unit,
                 verdict: series.placeText + (series.last != nil ? (series.usual.map { " of \(measure.rangeText($0))\(measure.unit == "%" ? "" : " ")\(measure.unit)" } ?? "") : ""), sentence: sentence(series))

            Card(title: "Each \(measure.noun)", trailing: measure.isOffset ? "From your baseline" : measure.unit) {
                if series.points.count < 2 {
                    Note("Not enough \(measure.noun)s with a reading in this period yet.")
                } else if measure.isOffset {
                    OffsetBarsChart(points: series.points, usual: series.usual, color: measure.color, unit: measure.unit)
                } else {
                    NightTrendChart(points: series.points, usual: series.usual, color: measure.color, unit: measure.unit,
                                    digits: measure.digits, averaged: measure.averaged, noun: measure.noun)
                }
                Note(measure.why)
            }
            if !series.points.isEmpty {
                // No list of recent nights: the chart above already shows them, one by one.
                numbers(series)
            }
        }
        .historyToolbar()
    }

    private func sentence(_ series: NightSeries) -> String? {
        let text = [lead(series), spread(series)].compactMap { $0 }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// The lowest and highest reading in the period on show.
    private func spread(_ series: NightSeries) -> String? {
        let values = series.points.map(\.value)
        guard values.count >= 5, let lo = values.min(), let hi = values.max(), measure.text(lo) != measure.text(hi) else { return nil }
        return "Over \(values.count) \(measure.noun)s it ran from \(measure.text(lo)) to \(measure.text(hi))\(measure.unit == "%" ? "" : " ")\(measure.unit)."
    }

    private func lead(_ series: NightSeries) -> String? {
        guard measure.isOffset else { return series.drift }
        if let hi = series.usual?.hi {
            let run = History.streak(series.all, above: hi)
            if run >= 2 { return "Warmer than usual for \(run) nights running." }
        }
        return series.baseline.map { "Measured from your middle night, \(Fmt.one($0)) °F." }
    }

    private func numbers(_ series: NightSeries) -> some View {
        let shown = series.points, values = shown.map(\.value)
        let week = series.all.suffix(7).map(\.value)
        let high = shown.max { $0.value < $1.value }, low = shown.min { $0.value < $1.value }
        return Card(title: "In numbers") {
            Rows {
                if let usual = series.usual {
                    StatRow(title: "Usual range", detail: "The middle half of your \(measure.noun)s", value: measure.rangeText(usual), unit: measure.unit)
                }
                if measure.isOffset, let hi = series.usual?.hi {
                    StatRow(title: "Nights above usual", detail: "Of \(shown.count) with a reading", value: "\(values.filter { $0 > hi }.count)")
                } else {
                    StatRow(title: "Last 7 \(measure.noun)s", detail: nights(week.count), value: week.mean.map(measure.text) ?? "–", unit: measure.unit)
                    StatRow(title: "Last \(model.historySpan) \(measure.noun)s", detail: nights(values.count), value: values.mean.map(measure.text) ?? "–", unit: measure.unit)
                }
                if let high {
                    StatRow(title: measure.isOffset ? "Warmest" : "Highest", detail: Fmt.daySubtitle(high.day), value: measure.text(high.value), unit: measure.unit)
                }
                if let low {
                    StatRow(title: measure.isOffset ? "Coolest" : "Lowest", detail: Fmt.daySubtitle(low.day), value: measure.text(low.value), unit: measure.unit)
                }
            }
        }
    }

    private func nights(_ n: Int) -> String { n == 1 ? "1 \(measure.noun) with a reading" : "\(n) \(measure.noun)s with a reading" }
}

/// All five night measures on one page: each against its usual range, each opening its own page.
struct NightVitalsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let all = NightMeasure.allCases.filter { $0 != .restingHR }.map { NightSeries($0, model: model) }
        let read = all.filter { $0.place != nil }, inside = read.filter { $0.place == .within }
        GlowScreen(hue: 236, calm: true) {
            Hero(label: "Last night", value: read.isEmpty ? "–" : "\(inside.count) of \(read.count)",
                 verdict: read.isEmpty ? "Nothing to compare yet" : "In your usual range", sentence: outside(read))

            Card(title: "\(model.historySpan) nights", trailing: "Against your usual") {
                Rows(gap: 0) {
                    ForEach(all, id: \.measure) { series in
                        NavigationLink(value: series.measure.route) { row(series) }
                            .accessibilityHint("Opens \(series.measure.title.lowercased())")
                    }
                }
                .buttonStyle(RowPressStyle())
            }
            Card {
                Note("The band behind each line is your usual range: the middle half of your own nights, not a medical reference.")
            }
        }
        .historyToolbar()
    }

    private func outside(_ read: [NightSeries]) -> String? {
        let off = read.filter { $0.place != .within }
        guard !read.isEmpty else { return "The measures need a few nights before they have a usual range." }
        guard let first = off.first else { return "Every measure is where it usually sits." }
        let word = first.place == .above ? "above" : "below"
        return off.count == 1 ? "\(first.measure.title) is \(word) your usual." : "\(first.measure.title) and \(off.count - 1) more are outside your usual."
    }

    private func row(_ series: NightSeries) -> some View {
        let m = series.measure
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title).font(.body.weight(.semibold))
                Text(series.placeText).font(.footnote).foregroundStyle(Glow.mute)
            }
            Spacer(minLength: 6)
            if series.points.count >= 2 { SparkLine(points: series.points, usual: series.usual, color: m.color) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(series.last.map(m.text) ?? "–").font(Glow.serif(26))
                Text(m.unit).font(.caption.weight(.medium)).foregroundStyle(Glow.mute)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            // One width for every row, so the small charts line up in a column.
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.vertical, 13)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sleep

struct SleepHistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let nights = model.historyShown.compactMap { day in
            day.sleep.map { SleepNight(day: day.day, hours: $0.asleepMin / 60, score: $0.score, bedRel: $0.bedRelMin, wakeRel: $0.wakeRelMin,
                                    awakeMin: $0.awakeMin, wakeCount: $0.wakeCount) }
        }
        GlowScreen(hue: 226, calm: true) {
            if let hours = nights.map(\.hours).mean {
                Hero(label: "Sleep · average night", value: Fmt.duration(hours * 60), verdict: "",
                     sentence: Reading.sleepHistory(hours: nights.map(\.hours), goal: model.tuning.sleepGoalHours))
                Card(title: "Hours asleep", trailing: "Goal \(Fmt.duration(model.tuning.sleepGoalHours * 60))") {
                    SleepHoursChart(nights: nights, goal: model.tuning.sleepGoalHours)
                    Note("Each night's sleep as Apple Health recorded it: how long, when, and how broken. The score is Battery's own, out of 100: 50 for duration, 30 for bedtime, 20 for interruptions.")
                }
                Card(title: "Bedtime to waking", trailing: "Regularity") {
                    BedWakeChart(nights: nights, calendar: model.calendar)
                }
                Card(title: "Interruptions", trailing: "Time awake in the night") {
                    AwakeChart(nights: nights)
                }
                numbers(nights)
            } else {
                Hero(label: "Sleep · average night", value: "–", verdict: "No sleep recorded", sentence: "No sleep reached Apple Health in this period.")
            }
        }
        .historyToolbar()
    }

    private func clock(_ minutes: Double) -> String {
        Fmt.time(model.calendar.startOfDay(for: .now).addingTimeInterval(minutes * 60))
    }

    private func numbers(_ nights: [SleepNight]) -> some View {
        let best = nights.max { $0.score < $1.score }
        let short = nights.filter { $0.hours < 6 }.count
        return Card(title: "In numbers") {
            Rows {
                StatRow(title: "Average score", detail: best.map { "Best \($0.score), \(Fmt.daySubtitle($0.day))" },
                        value: nights.map { Double($0.score) }.mean.map(Fmt.whole) ?? "–")
                StatRow(title: "Usual bedtime", detail: "The middle of \(nights.count) nights", value: nights.map(\.bedRel).median.map(clock) ?? "–")
                StatRow(title: "Usual waking time", detail: nil, value: nights.map(\.wakeRel).median.map(clock) ?? "–")
                StatRow(title: "Awake in the night", detail: nights.map { Double($0.wakeCount) }.mean.map { "About \(Fmt.whole($0)) wake-ups a night" },
                        value: nights.map(\.awakeMin).mean.map(Fmt.duration) ?? "–")
                StatRow(title: "Nights under 6 hours", detail: "Of \(nights.count) recorded", value: "\(short)")
            }
        }
    }
}

// MARK: - Battery

struct BatteryHistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = model.historyShown
        let days = shown.compactMap { day in day.wakeLevel.map { BatteryDay(day: day.day, wake: $0, low: min($0, day.batteryLow)) } }
        // Whole days only for the averages: today is still running.
        let whole = shown.filter { !$0.isToday }
        GlowScreen(hue: Glow.batteryHue(days.map(\.wake).mean ?? 60), calm: true) {
            if let wake = days.map(\.wake).mean {
                Hero(label: "Battery · on waking", value: Fmt.whole(wake), verdict: "",
                     sentence: Reading.batteryHistory(wake: days.map(\.wake), low: whole.map(\.batteryLow)))
                Card(title: "Each day", trailing: "Lowest point to waking level") {
                    BatteryRangeChart(days: days)
                    Note("Battery is this app's estimate of your energy, from 0 to 100. Sleep and calm rest charge it; stress, activity and being awake drain it. Each bar is one day, from its lowest point up to where you woke.")
                }
                moved(whole)
                Card(title: "By weekday", trailing: "Level on waking") {
                    WeekdayBars(values: History.byWeekday(days.map { DayValue(day: $0.day, value: $0.wake) }, calendar: model.calendar),
                                letters: History.weekdayLetters(model.calendar), color: Glow.hsl(Glow.batteryHue(wake), 0.85, 0.42))
                }
            } else {
                Hero(label: "Battery · on waking", value: "–", verdict: "No readings", sentence: "No night in this period had sleep recorded.")
            }
        }
        .historyToolbar()
    }

    @ViewBuilder
    private func moved(_ whole: [DayResult]) -> some View {
        if !whole.isEmpty {
            let mean: ((DayResult) -> Double) -> Double = { pick in whole.map(pick).mean ?? 0 }
            Card(title: "What moved it", trailing: "Average day") {
                Rows {
                    StatRow(title: "Sleep", detail: "Charged overnight", value: "+\(Fmt.whole(mean(\.chargedSleep)))")
                    StatRow(title: "Calm rest", detail: "Charged while awake and still", value: "+\(Fmt.whole(mean(\.chargedRest)))")
                    StatRow(title: "Activity", detail: nil, value: "−\(Fmt.whole(mean(\.drainedActivity)))")
                    StatRow(title: "Stress", detail: nil, value: "−\(Fmt.whole(mean(\.drainedStress)))")
                    StatRow(title: "Being awake", detail: nil, value: "−\(Fmt.whole(mean(\.drainedIdle)))")
                }
            }
        }
    }
}

// MARK: - Stress

struct StressHistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Whole days only: today's scored time is still growing.
        let shown = model.historyShown.filter { !$0.isToday && $0.scoredMin > 0 }
        let days = shown.map { StressDay(day: $0.day, low: $0.lowMin, medium: $0.medMin, high: $0.highMin) }
        let average = shown.compactMap { $0.stressAvg.map(Double.init) }.mean
        let zone = average.map { model.tuning.zone($0) }
        GlowScreen(hue: zone.map(Glow.stressHue) ?? 150, soft: true, calm: true) {
            if let average {
                Hero(label: "Stress · daily average", value: Fmt.whole(average), verdict: "",
                     sentence: Reading.stressHistory(averages: shown.compactMap { $0.stressAvg.map(Double.init) }, high: days.map(\.high)))
                Card(title: "Each day", trailing: "Scored time") {
                    StressStackChart(days: days)
                    Note("Stress is this app's reading of how hard your heart is working while you are awake and still, from 0 to 100. Each bar is the scored time in a day by zone, so a busy day on your feet has a short bar.")
                }
                Card(title: "By time of day", trailing: "Average stress") {
                    StressHoursChart(hours: History.stressByHour(shown, calendar: model.calendar), calendar: model.calendar)
                }
                Card(title: "By weekday", trailing: "Time in high") {
                    WeekdayBars(values: History.byWeekday(days.map { DayValue(day: $0.day, value: $0.high) }, calendar: model.calendar),
                                letters: History.weekdayLetters(model.calendar), color: Glow.stressColor(.high), format: { Fmt.duration($0) })
                }
            } else {
                Hero(label: "Stress · daily average", value: "–", verdict: "Nothing scored", sentence: "No still, awake time was scored in this period.")
            }
        }
        .historyToolbar()
    }
}
