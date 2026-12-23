import SwiftUI

// MARK: - Battery

/// Everything about the day's battery beyond the number: how it moved, what charged and drained it.
/// It lives on Today, under the list; the battery page of its own is gone.
struct BatteryCards: View {
    @Environment(AppModel.self) private var model
    var day: DayResult
    var span: Period

    var body: some View {
        if span == .day {
            Card(title: day.isToday ? "Today so far" : "Through the day") {
                BatteryDayChart(day: day, tuning: model.tuning)
                Note("Each bar is half an hour. Paler bars had no reading\(day.isToday ? ", and the empty ones are the forecast" : ""). Press and hold to read one.")
                if day.isToday, let ahead = day.forecastBedtime {
                    Note("At your usual pace you will reach bedtime at about \(Fmt.whole(ahead)).")
                }
                if day.nightEstimated {
                    Note("No sleep was recorded for this night, so the recharge uses your typical night.")
                }
            }
            Card(title: "What charged it", trailing: "+\(Fmt.whole(day.chargedSleep + day.chargedRest))") {
                let total = max(1, day.chargedSleep + day.chargedRest)
                RowLink(route: .batteryHistory) { ZoneRow(name: "Sleep", color: Glow.sleep, share: day.chargedSleep / total, detail: "+\(Fmt.whole(day.chargedSleep))") }
                RowLink(route: .batteryHistory) { ZoneRow(name: "Rest", color: Glow.stressColor(.low), share: day.chargedRest / total, detail: "+\(Fmt.whole(day.chargedRest))") }
                Note(restNote(day))
            }
            Card(title: "What drained it", trailing: "−\(Fmt.whole(day.totalDrain))") {
                let total = max(1, day.totalDrain)
                RowLink(route: .batteryHistory) { ZoneRow(name: "Stress", color: Glow.stressColor(.high), share: day.drainedStress / total, detail: "−\(Fmt.whole(day.drainedStress))") }
                RowLink(route: .batteryHistory) { ZoneRow(name: "Activity", color: Glow.steps, share: day.drainedActivity / total, detail: "−\(Fmt.whole(day.drainedActivity))") }
                RowLink(route: .batteryHistory) { ZoneRow(name: "Being up", color: Glow.weight, share: day.drainedIdle / total, detail: "−\(Fmt.whole(day.drainedIdle))") }
            }
        } else {
            let points = model.history(span) { $0.wakeLevel }
            Card(title: "Level on waking", trailing: Fmt.range(model.baselines.usualWake).map { "Usual \($0)" }) {
                HistoryBars(points: points, usual: model.baselines.usualWake, top: 100) { Glow.hsl(Glow.batteryHue($0), 0.85, 0.48) }
            }
            HistorySummary(title: span == .week ? "7 mornings" : "30 mornings", points: points,
                           rows: ("Average on waking", "Best morning", "Lowest morning"))
        }
    }
}

/// Average, highest and lowest of a history, as three rows.
struct HistorySummary: View {
    var title: String
    var points: [HistoryPoint]
    var rows: (String, String, String)
    var format: (Double) -> String = { Fmt.whole($0) }

    var body: some View {
        let values = points.compactMap(\.value)
        Card(title: title) {
            if values.isEmpty {
                Note("No readings in this period.")
            } else {
                Rows {
                    StatRow(title: rows.0, detail: "\(values.count) days with data", value: values.mean.map(format) ?? "–")
                    StatRow(title: rows.1, detail: nil, value: values.max().map(format) ?? "–")
                    StatRow(title: rows.2, detail: nil, value: values.min().map(format) ?? "–")
                }
            }
        }
    }
}

// MARK: - Stress

struct StressView: View {
    #if DEBUG
    /// `-StressCheck 70` shows the page as if stress were 70, to look at the hero across its range on demo data.
    static let check: Int? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-StressCheck"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }()
    #else
    static let check: Int? = nil
    #endif

    /// The stress number the page and the bottom bar show for a day.
    static func shown(_ day: DayResult?) -> Int? { check ?? day?.stressShown }

    @Environment(AppModel.self) private var model
    /// Today, 7 days or 30 days, chosen from the menu on the day title and shared by every page.
    private var span: Period { model.period }

    /// How stress is worked out, with the levels and constants the formula is using right now.
    private var howCard: some View {
        let t = model.tuning, b = model.baselines, w = Fmt.whole
        return HowCard(title: "How stress is worked out", points: [
            ("What it reads", "Your heart rate and your heart rate variability (HRV) while you are awake and still, in 5-minute blocks. Sleep, movement and the \(w(t.cooldownMin)) minutes after a workout are not scored, since a raised heart rate there is not stress."),
            ("From heart rate", "0 is your sleeping heart rate, \(w(b.sleepHR)) bpm. \(w(t.stressAtStill)) is your usual level when still in the daytime, \(w(b.stillHR)) bpm. 100 is \(w(t.stressSpan)) bpm above that." + (b.stillMorning != nil && b.stillEvening != nil ? " Mornings and evenings each use their own usual (\(w(b.stillMorning ?? 0)) and \(w(b.stillEvening ?? 0)) bpm), since heart rate climbs through the day." : "")),
            ("From HRV", (b.dayHRV ?? 0) > 0
                ? "A steadier, less varied beat is a sign of strain. \(w(t.stressAtStill)) is your usual waking HRV, \(w(b.dayHRV ?? 0)) ms; half of that reads \(w(t.stressAtStill + t.hrvHalving)), and well above it reads near 0."
                : "A steadier, less varied beat is a sign of strain. Battery needs about ten waking HRV readings to learn your usual; until then heart rate decides alone."),
            ("How they combine", "One reading is noisy, so the middle of the last three is used. When the watch has just taken one, it counts for \(w(t.hrvShare * 100))% of the score and heart rate for the rest. The reading fades over \(w(t.hrvMinutes)) minutes, and between readings heart rate decides alone."),
            ("Smoothing", "Each block is blended with the one before, so a single odd reading does not make a spike."),
            ("The zones", "Low is under \(w(t.lowMax)), medium is up to \(w(t.medMax)), and high is above that. The day's number is the average of every scored block."),
            ("Fitted to you", "Your sleeping and still levels are learned from the days Battery has loaded, one figure a day, so the same heart rate can mean different stress for different people."),
        ], footer: "This is Battery's own formula. It reads how hard your heart is working, not how you feel, and it is not a medical measure.")
    }

    var body: some View {
        if let day = model.day {
            let shown = StressView.shown(day)
            let zone = shown.map { model.tuning.zone(Double($0)) }
            let band = StressBandArt.values(for: day)
            // No reading is not a warning: the page takes the calm colour, not the medium zone's amber.
            let stressHue = Glow.stressHue(zone ?? .low)
            GlowScreen(hue: stressHue, soft: zone != .high,
                       art: band.count >= 2 ? AnyView(StressBandArt(values: band, hue: stressHue, tension: Double(shown ?? 0) / 100)) : nil,
                       artLift: StressBandArt.lift, aura: band.count < 2) {
                Hero(label: day.isToday ? "Stress" : "Stress · average", value: shown.map(String.init) ?? "–",
                     verdict: "", sentence: Reading.stress(day, baselines: model.baselines),
                     accessory: AnyView(HeroGauge(fill: shown.map { Double($0) / 100 }, tint: Glow.hsl(stressHue, 0.7, 0.26), low: "Calm", high: "High stress")))
                TimeFramePicker(selection: Bindable(model).period, options: Period.allCases, name: \.name)

                if span == .day {
                    Card(title: day.isToday ? "Today so far" : "Through the day",
                         trailing: day.isToday ? day.stressNowAt.map { "Updated \(Fmt.time($0))" } : nil) {
                        StressTimeline(day: day, tuning: model.tuning)
                    }
                    Card(title: "Time in each zone", // Minutes after waking there is nothing to score yet; "0m measured" read as a fault.
                         trailing: day.scoredMin == 0 && day.isToday ? "Nothing scored yet" : "\(Fmt.duration(day.scoredMin)) measured") {
                        let total = max(1, day.scoredMin)
                        RowLink(route: .stressHistory) { ZoneRow(name: "Low", color: Glow.stressColor(.low), share: day.lowMin / total, detail: Fmt.duration(day.lowMin)) }
                        RowLink(route: .stressHistory) { ZoneRow(name: "Medium", color: Glow.stressColor(.medium), share: day.medMin / total, detail: Fmt.duration(day.medMin)) }
                        RowLink(route: .stressHistory) { ZoneRow(name: "High", color: Glow.stressColor(.high), share: day.highMin / total, detail: Fmt.duration(day.highMin)) }
                        Note("Only still, awake time is scored. \(Fmt.duration(day.activityMin)) of activity and your sleep are left out.")
                    }
                    Card(title: "Behind the number") {
                        Rows {
                            RowLink(route: .heart) { StatRow(title: "Heart rate", detail: day.hrLatest.map { "Reading at \(Fmt.time($0.date))" },
                                    value: day.hrLatest.map { Fmt.whole($0.value) } ?? "–", unit: "bpm") }
                            RowLink(route: .hrv) { StatRow(title: "HRV", detail: day.lastHRV.map { "Reading at \(Fmt.time($0.date))" } ?? "No reading this day",
                                    value: day.lastHRV.map { Fmt.whole($0.value) } ?? "–", unit: "ms") }
                            RowLink(route: .hrv) {
                                StatRow(title: "HRV overnight", detail: Fmt.range(model.baselines.usualHRV).map { "Average while asleep · usual \($0)" } ?? "Average while asleep",
                                        value: day.vitals.hrv.map(Fmt.whole) ?? "–", unit: "ms")
                            }
                        }
                    }
                } else {
                    let points = model.history(span) { $0.stressAvg.map(Double.init) }
                    Card(title: "Daily average", trailing: Fmt.range(model.baselines.usualStress).map { "Usual \($0)" }) {
                        HistoryBars(points: points, usual: model.baselines.usualStress, top: 80) { Glow.stressColor(model.tuning.zone($0)) }
                    }
                    HistorySummary(title: span == .week ? "7 days" : "30 days", points: points,
                                   rows: ("Average", "Most stressed day", "Calmest day"))
                }
                howCard
            }
        }
    }
}

// MARK: - Sleep

struct SleepView: View {
    @Environment(AppModel.self) var model
    /// Today, 7 days or 30 days, chosen from the menu on the day title and shared by every page.
    private var span: Period { model.period }

    var body: some View {
        if let day = model.day {
            GlowScreen(hue: 226, calm: true) {
                if let sleep = day.sleep {
                    // No "High" or "Low" word: the score says it. The strip under the description is the night by stage.
                    Hero(label: "Sleep score", value: "\(sleep.score)", verdict: "",
                         sentence: Reading.sleep(day, baselines: model.baselines, tuning: model.tuning),
                         accessory: AnyView(SleepStrip(sleep: sleep).stripEnds("Bed \(Fmt.time(sleep.bedtime))", "Woke \(Fmt.time(sleep.wake))")))
                } else {
                    let waiting = Summary.waitingForNight(day, baselines: model.baselines)
                    Hero(label: "Sleep score", value: "–", verdict: waiting ? "" : "No sleep recorded",
                         sentence: waiting ? "Waiting for last night's sleep. This may take a few minutes."
                            : day.nightEstimated ? "No sleep reached Apple Health for this night. Battery used a typical night instead."
                            : "No sleep reached Apple Health for this night.")
                }
                TimeFramePicker(selection: Bindable(model).period, options: Period.allCases, name: \.name)

                if span == .day, let sleep = day.sleep {
                    Card(title: "How the score adds up") {
                        RowLink(route: .sleepHistory) {
                            PointsRow(name: "Duration", points: sleep.durationPts, max: Int(SleepResult.durationMax),
                                      detail: "\(Fmt.duration(sleep.asleepMin)) asleep against a \(Fmt.duration(model.tuning.sleepGoalHours * 60)) goal")
                        }
                        RowLink(route: .sleepHistory) { PointsRow(name: "Bedtime", points: sleep.bedtimePts, max: Int(SleepResult.bedtimeMax), detail: bedtimeDetail(sleep)) }
                        RowLink(route: .sleepHistory) { PointsRow(name: "Interruptions", points: sleep.interruptionPts, max: Int(SleepResult.interruptionMax),
                                  detail: "\(Fmt.duration(sleep.awakeMin)) awake across \(sleep.wakeCount) wake-up\(sleep.wakeCount == 1 ? "" : "s")") }
                        PointsRow(name: "Restoration", points: sleep.restorePts, max: Int(SleepResult.restoreMax),
                                  detail: "\(Fmt.duration(sleep.deepMin)) deep sleep, overnight HRV and heart rate against your usual")
                    }
                    Card(title: day.isToday ? "Last night" : "That night", trailing: "While asleep") { NightVitalsRows(day: day, baselines: model.baselines) }
                    Card(title: "Stages", trailing: "\(Fmt.time(sleep.bedtime)) to \(Fmt.time(sleep.wake))") {
                        SleepStagesChart(sleep: sleep)
                        let total = max(1, sleep.asleepMin + sleep.awakeMin)
                        ZoneRow(name: "Awake", color: Glow.stageAwake, share: sleep.awakeMin / total, detail: Fmt.duration(sleep.awakeMin))
                        ZoneRow(name: "REM", color: Glow.stageREM, share: sleep.remMin / total, detail: Fmt.duration(sleep.remMin))
                        ZoneRow(name: "Core", color: Glow.stageCore, share: sleep.coreMin / total, detail: Fmt.duration(sleep.coreMin))
                        ZoneRow(name: "Deep", color: Glow.stageDeep, share: sleep.deepMin / total, detail: Fmt.duration(sleep.deepMin))
                    }
                    bedtimeCard(day, sleep)
                    Card(title: "Through the night") {
                        OvernightCharts(sleep: sleep)
                    }
                } else if span != .day {
                    let points = model.history(span) { $0.sleep.map { Double($0.score) } }
                    Card(title: "Sleep score", trailing: Fmt.range(model.baselines.usualSleep).map { "Usual \($0)" }) {
                        HistoryBars(points: points, usual: model.baselines.usualSleep, top: 100) { _ in Glow.sleep }
                    }
                    HistorySummary(title: span == .week ? "7 nights" : "30 nights", points: points,
                                   rows: ("Average score", "Best night", "Lowest night"))
                    let hours = model.history(span) { $0.sleep.map { $0.asleepMin / 60 } }
                    Card(title: "Hours asleep") {
                        HistoryBars(points: hours, usual: nil, top: 10, unit: "hours", format: { Fmt.one($0) }) { _ in Glow.stageCore }
                    }
                }
            }
        }
    }
}

extension SleepView {
    func bedtimeDetail(_ sleep: SleepResult) -> String {
        guard let off = sleep.bedtimeOffMin else { return "In bed at \(Fmt.time(sleep.bedtime))" }
        let minutes = Int(abs(off).rounded())
        return minutes < 5 ? "On time, at \(Fmt.time(sleep.bedtime))" : "\(Fmt.duration(Double(minutes))) \(off > 0 ? "later" : "earlier") than usual"
    }

    /// How last night's bedtime compares with the nights before it.
    @ViewBuilder
    func bedtimeCard(_ day: DayResult, _ sleep: SleepResult) -> some View {
        let nights = model.days.filter { $0.day <= day.day }.suffix(14).compactMap { d in
            d.sleep.map { Bedtime(day: d.day, relMin: $0.bedRelMin) }
        }
        if let usual = sleep.usualBedRelMin, let off = sleep.bedtimeOffMin, nights.count >= 4 {
            let minutes = Int(abs(off).rounded())
            Card(title: "Bedtime") {
                Text(minutes < 5 ? "You went to bed right on your usual time." : "Your bedtime was \(Fmt.duration(Double(minutes))) \(off > 0 ? "later" : "earlier") than usual.")
                    .font(.body.weight(.semibold))
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Usual bedtime").font(.footnote).foregroundStyle(Glow.mute)
                        Text(Fmt.time(day.day.addingTimeInterval(usual * 60))).font(Glow.serif(28))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("This night").font(.footnote).foregroundStyle(Glow.mute)
                        Text(Fmt.time(sleep.bedtime)).font(Glow.serif(28)).foregroundStyle(Glow.sleep)
                    }
                }
                .accessibilityElement(children: .combine)
                BedtimeChart(nights: nights, usual: usual, selected: day.day)
            }
        }
    }
}

// MARK: - Steps

struct StepsView: View {
    @Environment(AppModel.self) private var model
    /// Today, 7 days or 30 days, chosen from the menu on the day title and shared by every page.
    private var span: Period { model.period }

    var body: some View {
        if let day = model.day {
            GlowScreen(hue: 128, calm: true) {
                // The same hero as every other page: label, number, one description, and a one-row gauge in the slot.
                // The gauge fills toward the top of a usual day, or 10,000 until there is one.
                let goal = model.baselines.usualSteps?.hi ?? 10_000
                let gauge = DotStrip(columns: 34, rows: 1, fill: min(1, day.steps / max(1, goal)),
                                     tint: Glow.hsl(146, 0.6, 0.28), trackTint: Glow.track(Glow.hsl(146, 0.6, 0.28)), pillHeight: 18)
                    .padding(.horizontal, 36)
                    .accessibilityHidden(true)
                    .stripEnds("0", "\(model.baselines.usualSteps == nil ? "Goal" : "A usual day") \(Fmt.whole(goal))")
                Hero(label: "Steps", value: Fmt.whole(day.steps), verdict: verdict(day), sentence: week(day), accessory: AnyView(gauge))
                TimeFramePicker(selection: Bindable(model).period, options: Period.allCases, name: \.name)

                if span == .day {
                    Card(title: "By hour") {
                        HourlyBars(day: day, values: day.stepsHourly, color: Glow.steps)
                        Note(Self.about)
                    }
                    Card(title: "The day in numbers") {
                        Rows {
                            StatRow(title: "Busiest hour", detail: busiest(day), value: Fmt.whole(day.stepsHourly.max() ?? 0))
                            StatRow(title: "Time moving", detail: "Blocks with walking or a workout", value: Fmt.duration(day.activityMin))
                        }
                    }
                } else {
                    let points = model.history(span) { $0.steps }
                    let top = max(10_000, (points.compactMap(\.value).max() ?? 0) * 1.1)
                    Card(title: "Daily total", trailing: Fmt.range(model.baselines.usualSteps).map { "Usual \($0)" }) {
                        HistoryBars(points: points, usual: model.baselines.usualSteps, top: top, unit: "steps") { _ in Glow.steps }
                        Note(Self.about)
                    }
                    HistorySummary(title: span == .week ? "7 days" : "30 days", points: points,
                                   rows: ("Daily average", "Most steps", "Fewest steps"))
                }
            }
        }
    }

    private static let about = "Steps as Apple Health counts them, from your iPhone and your watch together. Your usual day is the middle half of your recent days."

    /// Today: how the count so far compares with where you usually are by this time of day.
    /// A finished day: how its total compares with a usual day.
    private func verdict(_ day: DayResult) -> String {
        if day.isToday {
            let now = Date.now
            let hour = model.calendar.component(.hour, from: now), share = Double(model.calendar.component(.minute, from: now)) / 60
            let before = Array(model.days.filter { !$0.isToday }.suffix(14))
            guard let usual = History.usualSteps(before, by: hour, share: share), usual >= 200 else { return "" }
            let ratio = day.steps / usual
            return ratio > 1.15 ? "Ahead of your usual pace" : ratio < 0.85 ? "Behind your usual pace" : "On your usual pace"
        }
        guard let usual = model.baselines.usualSteps else { return "" }
        return day.steps < usual.lo ? "Below usual" : day.steps > usual.hi ? "Above usual" : "A usual day"
    }

    /// The steps in the calendar week of the day on show, up to and including that day.
    private func week(_ day: DayResult) -> String? {
        guard let span = model.calendar.dateInterval(of: .weekOfYear, for: day.day) else { return nil }
        let total = model.days.filter { $0.day >= span.start && $0.day <= day.day }.map(\.steps).reduce(0, +)
        var text = day.isToday ? "\(Fmt.whole(total)) this week so far" : "\(Fmt.whole(total)) that week, up to this day"
        // The same stretch of the week before, when it is loaded.
        if let before = model.calendar.date(byAdding: .day, value: -7, to: span.start), let until = model.calendar.date(byAdding: .day, value: -7, to: day.day),
           model.days.contains(where: { $0.day <= before }) {
            let last = model.days.filter { $0.day >= before && $0.day <= until }.map(\.steps).reduce(0, +)
            let d = total - last
            if last > 0 { text += abs(d) < 500 ? ", level with the week before" : ", \(Fmt.whole(abs(d))) \(d > 0 ? "more" : "fewer") than at this point the week before" }
        }
        text += "."
        if let peak = day.stepsHourly.max(), peak >= 300, let hour = day.stepsHourly.firstIndex(of: peak) {
            text += " \(day.isToday ? "Your busiest hour so far" : "The busiest hour") started at \(Fmt.time(day.hourStart(hour)))."
        }
        return text
    }

    private func busiest(_ day: DayResult) -> String? {
        guard let peak = day.stepsHourly.max(), peak > 0, let hour = day.stepsHourly.firstIndex(of: peak) else { return nil }
        return "Starting \(Fmt.time(day.hourStart(hour)))"
    }
}

// MARK: - Heart rate

struct HeartView: View {
    @Environment(AppModel.self) private var model
    /// Today, 7 days or 30 days, chosen from the menu on the day title and shared by every page.
    private var span: Period { model.period }

    /// Blood pressure lives under heart: a card of its own right below the hero, with the day's figure or the latest one before it, opening its page.
    private func pressureCard(_ day: DayResult) -> some View {
        let average = day.pressure.average
        let earlier = average == nil ? model.latestPressureDay(before: day) : nil
        let detail: String = if average != nil {
            day.pressure.count == 1 ? "1 reading \(day.isToday ? "today" : "that day")" : "Average of \(day.pressure.count) readings"
        } else if let earlier {
            "Latest reading, \(earlier.day.formatted(.dateTime.month(.abbreviated).day()))"
        } else {
            "No readings yet"
        }
        return Card {
            RowLink(route: .pressure) {
                HStack(spacing: 10) {
                    StatRow(title: "Blood pressure", detail: detail, value: (average ?? earlier?.pressure.last)?.text ?? "–",
                            unit: average == nil && earlier == nil ? nil : "mmHg")
                    // A card on its own gives no other sign that it opens something.
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Glow.ink.opacity(0.28))
                        .accessibilityHidden(true)
                }
            }
        }
    }

    var body: some View {
        if let day = model.day {
            GlowScreen(hue: 352, calm: true) {
                Hero(label: "Heart rate",
                     value: day.hrLatest.map { Fmt.whole($0.value) } ?? "–", unit: day.hrLatest == nil ? nil : "bpm",
                     verdict: day.hrLatest.map { "At \(Fmt.time($0.date))" } ?? "No readings",
                     sentence: restingSummary(day), beat: day.isToday ? day.hrLatest?.value : nil,
                     // Where the latest reading sits between the day's lowest and highest.
                     accessory: AnyView(HeroGauge(fill: day.hrLatest.flatMap { now in day.hrMin.flatMap { lo in day.hrMax.flatMap { HeroGauge.share(now.value, from: lo, to: $0) } } },
                                                  tint: Glow.hsl(352, 0.6, 0.3),
                                                  low: day.hrMin.map { "\(day.isToday ? "Today's low" : "Low") \(Fmt.whole($0))" } ?? "Low",
                                                  high: day.hrMax.map { "\(day.isToday ? "Today's high" : "High") \(Fmt.whole($0))" } ?? "High")))
                TimeFramePicker(selection: Bindable(model).period, options: Period.allCases, name: \.name)

                pressureCard(day)
                if span == .day {
                    Card(title: "Range by hour", trailing: day.rhr.map { "Resting \(Fmt.whole($0))" }) {
                        HeartRangeChart(day: day, resting: day.rhr)
                    }
                    Card(title: "The day in numbers") {
                        Rows {
                            RowLink(route: .restingHR) { StatRow(title: "Resting heart rate", detail: restingDetail(day, model.baselines) ?? "From Apple Health",
                                    value: day.vitals.restingHR.map(Fmt.whole) ?? "–", unit: "bpm") }
                            RowLink(route: .sleepingHR) {
                                StatRow(title: "Sleeping heart rate", detail: "Average while asleep",
                                        value: day.sleep?.sleepingHR.map(Fmt.whole) ?? "–", unit: "bpm")
                            }
                            StatRow(title: "Lowest", detail: nil, value: day.hrMin.map(Fmt.whole) ?? "–", unit: "bpm")
                            StatRow(title: "Highest", detail: nil, value: day.hrMax.map(Fmt.whole) ?? "–", unit: "bpm")
                        }
                    }
                    restingCards
                } else {
                    let points = model.history(span) { $0.rhr }
                    Card(title: "Resting heart rate", trailing: Fmt.range(model.baselines.usualRHR).map { "Usual \($0)" }) {
                        HistoryBars(points: points, usual: model.baselines.usualRHR, top: 80, unit: "bpm") { _ in Glow.heart }
                    }
                    HistorySummary(title: span == .week ? "7 days" : "30 days", points: points,
                                   rows: ("Average resting", "Highest", "Lowest"))
                }
            }
        }
    }

    /// One sentence on how the day's resting heart rate compares with the usual, for the hero.
    private func restingSummary(_ day: DayResult) -> String? {
        guard let resting = day.vitals.restingHR else { return nil }
        let what = day.vitals.restingIsEstimate ? "Sleeping average" : "Resting"
        guard let usual = model.baselines.usualRHR else { return "\(what) \(Fmt.whole(resting)) bpm." + ranged(day) }
        let place = switch UsualRange(lo: usual.lo.rounded(), hi: usual.hi.rounded()).position(of: resting.rounded()) {
        case .below: "below your usual"
        case .within: "within your usual"
        case .above: "above your usual"
        }
        return "\(what) \(Fmt.whole(resting)) bpm, \(place) \(Fmt.range(usual) ?? "")." + ranged(day)
    }

    /// The day's lowest and highest reading, as a second sentence.
    private func ranged(_ day: DayResult) -> String {
        guard let lo = day.hrMin, let hi = day.hrMax, hi - lo >= 1 else { return "" }
        return " \(day.isToday ? "Today it has ranged" : "That day it ranged") from \(Fmt.whole(lo)) to \(Fmt.whole(hi)) bpm."
    }

    /// Resting heart rate over the last 30 days, as a chart and as numbers, so the day sits in context.
    @ViewBuilder
    private var restingCards: some View {
        let month = model.history(.month) { $0.rhr }
        let measured = month.filter { $0.value != nil }
        if !measured.isEmpty {
            Card(title: "Resting, last 30 days", trailing: Fmt.range(model.baselines.usualRHR).map { "Usual \($0)" }) {
                HistoryBars(points: month, usual: model.baselines.usualRHR, top: 80, unit: "bpm") { _ in Glow.heart }
            }
            Card(title: "Recently") {
                let week = month.suffix(7).compactMap(\.value), all = measured.compactMap(\.value)
                let high = measured.max { ($0.value ?? 0) < ($1.value ?? 0) }, low = measured.min { ($0.value ?? 0) < ($1.value ?? 0) }
                Rows {
                    StatRow(title: "Resting average, 7 days", detail: week.isEmpty ? "No resting readings this week" : days(week.count),
                            value: week.mean.map(Fmt.whole) ?? "–", unit: "bpm")
                    StatRow(title: "Resting average, 30 days", detail: days(all.count), value: all.mean.map(Fmt.whole) ?? "–", unit: "bpm")
                    StatRow(title: "Highest resting, 30 days", detail: high.map { Fmt.daySubtitle($0.day) },
                            value: high?.value.map(Fmt.whole) ?? "–", unit: "bpm")
                    StatRow(title: "Lowest resting, 30 days", detail: low.map { Fmt.daySubtitle($0.day) },
                            value: low?.value.map(Fmt.whole) ?? "–", unit: "bpm")
                }
            }
        }
    }

    private func days(_ n: Int) -> String { n == 1 ? "1 day with a figure" : "\(n) days with a figure" }
}

/// Says where the resting heart rate came from when it is not Apple's own, then the usual range.
func restingDetail(_ day: DayResult, _ base: Baselines) -> String? {
    let usual = Fmt.range(base.usualRHR).map { "Usual \($0)" }
    guard day.vitals.restingIsEstimate else { return usual }
    return ["Sleeping average for now", usual?.lowercased()].compactMap { $0 }.joined(separator: " · ")
}

/// The overnight numbers, each against the range it usually sits in.
struct NightVitalsRows: View {
    var day: DayResult
    var baselines: Baselines

    var body: some View {
        let v = day.vitals
        Rows {
            if let sleep = day.sleep {
                RowLink(route: .sleepingHR) {
                    VitalRow(title: "Sleeping heart rate", value: sleep.sleepingHR, unit: "bpm",
                             note: sleep.lowestHR.map { "Average · lowest \(Fmt.whole($0))" } ?? "Average")
                }
            }
            RowLink(route: .restingHR) { VitalRow(title: "Resting heart rate", value: v.restingHR, unit: "bpm", usual: baselines.usualRHR,
                     note: v.restingIsEstimate ? "Sleeping average, until Apple Health has today's" : nil) }
            RowLink(route: .hrv) { VitalRow(title: "HRV", value: v.hrv, unit: "ms", usual: baselines.usualHRV) }
            RowLink(route: .breathing) { VitalRow(title: "Breathing", value: v.resp, digits: 1, unit: "br/min", usual: baselines.usualResp) }
            RowLink(route: .oxygen) { VitalRow(title: "Blood oxygen", value: v.spo2, unit: "%", usual: baselines.usualSpO2) }
            RowLink(route: .wristTemp) { VitalRow(title: "Wrist temperature", value: v.wristTemp, digits: 1, unit: "°F", usual: baselines.usualWristTemp) }
        }
    }
}

/// Under What charged it: when and how long the day's rests were, and what counts as one.
private func restNote(_ day: DayResult) -> String {
    let rests = day.restStretches
    let how = "Lying down, meditating or a quiet break all count: 15 minutes or more, still, with your heart rate settled near its resting level. It counts without being logged."
    guard !rests.isEmpty else { return "No rest \(day.isToday ? "yet today" : "that day"). " + how }
    let minutes = Fmt.duration(rests.reduce(0) { $0 + $1.minutes })
    let when = rests.count == 1 ? "at \(Fmt.time(rests[0].start))" : "across \(rests.count) breaks"
    return "\(minutes) \(when). " + how
}
