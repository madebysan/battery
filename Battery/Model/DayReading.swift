import Foundation

/// The reading: two or three sentences that say what mattered and why, shown as the description in each page's hero, written by rules from numbers the app
/// has already worked out. No model is involved (Apple's on-device one was tried and could not
/// compare numbers reliably), so the text is instant, always matches the figures, and changes as the day does.
/// No HealthKit, no UI.
nonisolated enum Reading {
    /// The battery page, and battery only: where the day started and what has moved it since. Sleep, stress and
    /// heart rate have their own pages and their own readings, so they are not gone over again here.
    static func battery(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> String {
        guard day.batteryKnown else {
            return "Battery is worked out from heart rate and sleep, and none reached Apple Health \(day.isToday ? "today" : "this day")."
        }
        // The morning before the watch has handed the night over: the number is yesterday's, and says so.
        if Summary.waitingForNight(day, baselines: baselines) {
            return "Waiting for last night's sleep. Until it arrives, this is yesterday's level carried forward."
        }
        // A rest takes the place of the forecast, which the chart's note under it repeats, so the reading keeps to four lines.
        let rest = rested(day)
        return [start(day, baselines: baselines, tuning: tuning), since(day), rest ?? ahead(day)].compactMap { $0 }.joined(separator: " ")
    }

    /// The day's rest, named so it is noticed: one rest by its length and time, several by what they gave together.
    /// Nothing when rest gave under a point.
    static func rested(_ day: DayResult, calendar: Calendar = .current) -> String? {
        let rests = day.restStretches.filter { $0.gained >= 0.5 }
        let gained = rests.reduce(0) { $0 + $1.gained }
        guard !rests.isEmpty, gained >= 1 else { return nil }
        if rests.count == 1, let rest = rests.first {
            let length = rest.minutes >= 60 ? duration(rest.minutes) : "\(Int(rest.minutes))-minute"
            var clock = Date.FormatStyle(date: .omitted, time: .shortened)
            clock.timeZone = calendar.timeZone
            return "A \(length) rest at \(rest.start.formatted(clock)) put \(whole(gained)) back."
        }
        return "Rest put \(whole(gained)) back across \(rests.count) breaks."
    }

    /// Third sentence: where today is heading, or how low an earlier day went.
    private static func ahead(_ day: DayResult) -> String? {
        if day.isToday {
            guard let forecast = day.forecastBedtime, abs(forecast - day.batteryNow) >= 3 else { return nil }
            return "On pace for \(whole(forecast)) by bedtime."
        }
        return day.batteryNow - day.batteryLow >= 3 ? "Its lowest point was \(whole(day.batteryLow))." : nil
    }

    // MARK: - First sentence: the level on waking

    private static func start(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> String {
        guard let wake = day.wakeLevel else {
            return day.isToday ? "No sleep was recorded last night, so today started from yesterday's level."
                : "No sleep was recorded for this night, so the day started from the level before it."
        }
        var text = "You woke at \(whole(wake))"
        if let place = position(wake, in: baselines.usualWake) { text += ", " + wakeWords(place) }
        guard let sleep = day.sleep else { return text + ", on a typical night since none was recorded." }
        // The night in a few words: only whether it was short, full or neither.
        let short = tuning.sleepGoalHours * 60 - sleep.asleepMin
        let night = short >= 45 ? "a short night of \(duration(sleep.asleepMin))" : "\(duration(sleep.asleepMin)) of sleep"
        return text + ", after \(night)."
    }

    private static func wakeWords(_ place: UsualRange.Position) -> String {
        switch place {
        case .below: "below your usual"
        case .within: "about your usual"
        case .above: "above your usual"
        }
    }

    // MARK: - Second sentence: what has moved it since

    private static func since(_ day: DayResult) -> String {
        let drains = [("stress", day.drainedStress), ("activity", day.drainedActivity), ("being awake", day.drainedIdle)]
        let biggest = drains.max { $0.1 < $1.1 }.flatMap { $0.1 >= 1 ? $0.0 : nil }
        if day.isToday {
            let dropped = (day.wakeLevel ?? day.batteryStart) - day.batteryNow
            if dropped >= 3 { return "Since then it has dropped \(whole(dropped))" + (biggest.map { ", mostly from \($0)." } ?? ".") }
            return dropped <= -3 ? "Since then it has risen \(whole(-dropped)) with calm rest." : "It has barely moved since."
        }
        return "It ended the day at \(whole(day.batteryNow))" + (day.totalDrain >= 3 ? biggest.map { ", drained mostly by \($0)." } ?? "." : ".")
    }

    // MARK: - Stress

    static func stress(_ day: DayResult, baselines: Baselines) -> String {
        guard let average = day.stressAvg else {
            return day.isToday ? "Nothing has been scored yet today. Stress is only read while you are awake and still."
                : "Nothing was scored this day. Stress is only read while you are awake and still."
        }
        let place = position(Double(average), in: baselines.usualStress)
        let high = day.highMin >= 1 ? "with \(duration(day.highMin)) in the high zone" : "with no time in the high zone"
        var first = "Stress \(day.isToday ? "has averaged" : "averaged") \(average)\(day.isToday ? " so far" : "")"
        if let place { first += ", " + words(place) }
        first += ", \(high)."
        var second: [String] = []
        if let peak = day.stressHi, let at = day.stressHiAt { second.append("It peaked at \(peak) around \(clock(at))") }
        if day.scoredMin >= 1 {
            let calm = Int((day.lowMin / day.scoredMin * 100).rounded())
            second.append("\(calm)% of the scored time was calm")
        }
        return second.isEmpty ? first : first + " " + sentence(second)
    }

    // MARK: - Sleep

    static func sleep(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> String {
        guard let sleep = day.sleep else { return "No sleep reached Apple Health for this night." }
        let goal = tuning.sleepGoalHours * 60, short = goal - sleep.asleepMin
        var first = "You slept \(duration(sleep.asleepMin))"
        first += short >= 45 ? ", \(duration(short)) short of your goal" : short <= 0 ? ", meeting your goal" : ", close to your goal"
        if let off = sleep.bedtimeOffMin {
            first += abs(off) >= 30 ? ", and went to bed \(duration(abs(off))) \(off > 0 ? "later" : "earlier") than usual" : ", and went to bed on time"
        }
        // The part of the score that kept the fewest of its points.
        let parts = [("duration", Double(sleep.durationPts) / SleepResult.durationMax), ("bedtime", Double(sleep.bedtimePts) / SleepResult.bedtimeMax),
                     ("interruptions", Double(sleep.interruptionPts) / SleepResult.interruptionMax), ("restoration", Double(sleep.restorePts) / SleepResult.restoreMax)]
        var second: [String] = []
        if let weakest = parts.min(by: { $0.1 < $1.1 }), weakest.1 < 0.9 {
            second.append("The score lost most to \(weakest.0)")
        } else {
            second.append("The score kept nearly all its points")
        }
        let (off, usual) = weigh([("HRV", day.vitals.hrv, baselines.usualHRV), ("breathing", day.vitals.resp, baselines.usualResp),
                                  ("blood oxygen", day.vitals.spo2, baselines.usualSpO2), ("wrist temperature", day.vitals.wristTemp, baselines.usualWristTemp)])
        // Named when one stands out; counted beyond that, so the reading stays inside the hero's four lines.
        if off.count > 1 {
            second.append("\(off.count) of your overnight vitals were outside your usual")
        } else if !off.isEmpty {
            second.append("overnight \(list(off))")
        } else if usual.count == 1 {
            second.append("overnight \(usual[0]) was as usual")
        } else if !usual.isEmpty {
            second.append("your overnight vitals were all as usual")
        }
        return first + ". " + sentence(second)
    }

    // MARK: - Weight

    /// The last step and the change over the period on show (30, 90 or 365 days).
    /// `recent` is false when the stretch on show ended before today, so it is not "the last" 30 days.
    static func weight(_ entries: [PointSample], days: Int, now: Date, recent: Bool = true) -> String {
        guard let latest = entries.last else { return "No weight entries yet." }
        guard entries.count >= 2 else { return "One entry so far. A second one starts the trend." }
        let step = latest.value - entries[entries.count - 2].value
        let first = abs(step) < 0.05 ? "The same as the entry before" : "\(step < 0 ? "Down" : "Up") \(one(abs(step))) lb from the entry before"
        let period = days >= 364 ? (recent ? "the last year" : "that year") : (recent ? "the last \(days) days" : "those \(days) days")
        let from = now.addingTimeInterval(-Double(days) * 86400)
        guard let start = entries.first(where: { $0.date >= from }), start.date < latest.date else { return first + "." }
        let d = latest.value - start.value
        let trend = first + (abs(d) < 0.05 ? ", and level over \(period)." : ", and \(d < 0 ? "down" : "up") \(one(abs(d))) lb over \(period).")
        let inPeriod = entries.filter { $0.date >= from }.map(\.value)
        guard inPeriod.count >= 3, let low = inPeriod.min(), let high = inPeriod.max(), high - low >= 0.05 else { return trend }
        return trend + " Across \(inPeriod.count) entries you ranged from \(one(low)) to \(one(high)) lb."
    }

    // MARK: - Blood pressure

    /// `month` is every reading in the last 30 days, the day's own included.
    /// `latest` is the most recent reading before a day that has none, and `latestWhen` says when it was
    /// ("yesterday", "Thu, Dec 17"). A band that sends one value a day, a day late, is the usual case for those.
    static func pressure(_ day: DayResult, month: [DayResult], latest: PressureReading? = nil, latestWhen: String? = nil) -> String {
        let all = month.flatMap(\.pressure)
        guard let usual = all.average else { return "No blood pressure readings have reached Apple Health in the last 30 days." }
        func place(_ r: PressureReading) -> String {
            let ds = r.systolic - usual.systolic, dd = r.diastolic - usual.diastolic
            return abs(ds) < 5 && abs(dd) < 4 ? "close to" : ds > 0 || dd >= 4 ? "above" : "below"
        }
        var first: String
        if let today = day.pressure.average {
            first = "\(day.isToday ? "Today's" : "This day's") \(day.pressure.count == 1 ? "reading is" : "readings average") \(today.text), \(place(today)) your 30-day average of \(usual.text)."
        } else if let latest, let latestWhen {
            first = "The latest reading, \(latestWhen), was \(latest.text), \(place(latest)) your 30-day average of \(usual.text)."
        } else {
            first = "No readings \(day.isToday ? "today" : "this day"); your 30-day average is \(usual.text)."
        }
        let high = month.filter { $0.pressure.average?.isHigh == true }.count
        let second = high == 0 ? "No day in the last 30 averaged 130/80 or above."
            : "\(high) \(high == 1 ? "day" : "days") in the last 30 averaged 130/80 or above."
        // The week, when it has enough days to mean something.
        let week = month.suffix(7).compactMap { $0.pressure.average }
        let third = week.count >= 3 ? week.average.map { " The last 7 averaged \($0.text)." } ?? "" : ""
        return first + " " + second + third
    }

    /// The blood pressure page over a week, a month or a year, and on days too far back for the day's own reading.
    static func pressure(_ period: PressurePeriod) -> String {
        guard !period.readings.isEmpty else {
            return "Nothing reached Apple Health \(period.span == .day ? "on this day" : "in this period")."
        }
        var parts: [String] = []
        if let change = period.change {
            parts.append(abs(change) < 2 ? "About level with \(period.span.before)."
                : "The top number is \(abs(change)) \(change > 0 ? "higher" : "lower") than \(period.span.before).")
        }
        let high = period.high.count, all = period.readings.count
        parts.append(high == 0 ? "No reading reached 130/80." : all == 1 ? "It reached 130/80." : "\(high.formatted()) of \(all.formatted()) readings reached 130/80.")
        // Which part of the day ran highest, when at least three parts can be compared and one stands out.
        let ranked = PressurePeriod.Part.allCases.compactMap { part in period.average(in: part).map { (part, $0) } }
            .sorted { $0.1.systolic > $1.1.systolic }
        if period.hasHours, ranked.count >= 3, ranked[0].1.systolic - ranked[1].1.systolic >= 1 {
            parts.append("Highest in the \(ranked[0].0.rawValue.lowercased()), at \(ranked[0].1.text).")
        }
        return parts.joined(separator: " ")
    }

    // MARK: - Sleep, battery and stress over a period

    static func sleepHistory(hours: [Double], goal: Double) -> String {
        guard let longest = hours.max(), let shortest = hours.min() else { return "No sleep reached Apple Health in this period." }
        let met = hours.filter { $0 >= goal }.count, short = hours.filter { $0 < 6 }.count
        return "You met your goal of \(duration(goal * 60)) on \(met) of \(hours.count) nights and slept under 6 hours on \(short). "
            + "Your longest night was \(duration(longest * 60)) and your shortest \(duration(shortest * 60))."
    }

    static func batteryHistory(wake: [Double], low: [Double]) -> String {
        guard let top = wake.max(), let bottom = wake.min(), let mean = wake.mean else { return "No night in this period had sleep recorded." }
        _ = mean   // The average is the hero's number, so the words give the spread.
        var text = "You woke between \(whole(bottom)) and \(whole(top))."
        if let lowMean = low.mean, let lowest = low.min() {
            text += " Days bottomed out at \(whole(lowMean)) on average, \(whole(lowest)) at the lowest."
        }
        if let week = lastWeek(wake, noun: "mornings") { text += " " + week }
        return text
    }

    /// `averages` is each day's stress average; `high` is each day's minutes in the high zone.
    static func stressHistory(averages: [Double], high: [Double]) -> String {
        guard let top = averages.max(), let bottom = averages.min(), let mean = averages.mean else { return "No still, awake time was scored in this period." }
        let long = high.filter { $0 >= 60 }.count
        _ = mean   // The average is the hero's number, so the words give the spread.
        return "Daily stress ran from \(whole(bottom)) to \(whole(top)). "
            + (long == 0 ? "No day had an hour or more in the high zone." : "\(long) of \(high.count) days had an hour or more in the high zone.")
            + (lastWeek(averages, noun: "days").map { " " + $0 } ?? "")
    }

    /// The last 7 values against the ones before them, in day order. Nil until there are 7 of each.
    private static func lastWeek(_ values: [Double], noun: String) -> String? {
        guard values.count >= 14, let recent = values.suffix(7).mean, let before = values.dropLast(7).mean else { return nil }
        let d = recent.rounded() - before.rounded()
        return "The last 7 \(noun) averaged \(whole(recent)), \(abs(d) < 2 ? "about the same as" : d > 0 ? "higher than" : "lower than") before."
    }

    // MARK: - Small helpers

    private static func words(_ place: UsualRange.Position) -> String {
        switch place {
        case .below: "below your usual"
        case .within: "within your usual"
        case .above: "above your usual"
        }
    }

    /// Sorts named measures into those outside their usual range (as "x was above your usual") and those inside it.
    private static func weigh(_ items: [(String, Double?, UsualRange?)]) -> (off: [String], usual: [String]) {
        var off: [String] = [], usual: [String] = []
        for (name, value, range) in items {
            guard let value, let place = position(value, in: range) else { continue }
            switch place {
            case .within: usual.append(name)
            case .above: off.append("\(name) was above your usual")
            case .below: off.append("\(name) was below your usual")
            }
        }
        return (off, usual)
    }

    /// Joins clauses into one sentence: the first keeps its capital, the rest follow after ", and".
    private static func sentence(_ clauses: [String]) -> String {
        guard let first = clauses.first else { return "" }
        let rest = clauses.dropFirst().map { $0.prefix(1).lowercased() + $0.dropFirst() }
        return ([first] + rest).joined(separator: ", and ") + "."
    }

    static func one(_ value: Double) -> String { String(format: "%.1f", value) }
    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// Where a value sits in a range, compared as whole numbers, the way both are shown.
    static func position(_ value: Double, in range: UsualRange?) -> UsualRange.Position? {
        guard let range else { return nil }
        return UsualRange(lo: range.lo.rounded(), hi: range.hi.rounded()).position(of: value.rounded())
    }

    static func whole(_ value: Double) -> String { String(Int(value.rounded())) }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}
