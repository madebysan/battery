import Foundation

/// The words and the timing of Battery's notifications, as plain rules with no system calls, so each can be tested.
/// There are four, each with its own switch: a morning one once the night has reached Apple Health, an evening
/// one about the day, a late-afternoon battery tip, and one when stress has been high for a while (with a
/// follow-up when it eases). All are written from numbers the app has
/// already worked out, like `Reading`. Nothing is sent anywhere: they are local to the phone.
nonisolated enum Nudge {
    struct Message: Sendable, Equatable {
        var title: String
        var body: String
    }

    /// How long stress must have been high, out of the last hour, to be worth a notification.
    static let highMinutes = 30.0
    /// Hours before another high-stress notification may follow one.
    static let stressGapHours = 3.0

    /// A night at least 45 minutes short of the goal.
    static func shortNight(_ day: DayResult, tuning: Tuning) -> Bool {
        day.sleep.map { tuning.sleepGoalHours * 60 - $0.asleepMin >= 45 } ?? false
    }

    /// Resting heart rate above your usual range.
    static func raisedRestingHeart(_ day: DayResult, baselines: Baselines) -> Bool {
        day.vitals.restingHR.flatMap { Reading.position($0, in: baselines.usualRHR) } == .above
    }

    /// What the battery suggests late in the day, for the tip and for the widget's evening face. Running out comes
    /// first; room to use it is held back after a short night or with a raised resting heart rate, because the
    /// formula is untested and those are the days it is most likely to be wrong in the risky direction.
    enum LateDay: Equatable, Sendable { case runningOut(forecast: Double), room, nothing }

    static func lateDay(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> LateDay {
        if let forecast = day.forecastBedtime, forecast < 15 { return .runningOut(forecast: forecast) }
        if day.batteryNow >= 60, !shortNight(day, tuning: tuning), !raisedRestingHeart(day, baselines: baselines) { return .room }
        return .nothing
    }

    // MARK: - Morning: the night and where the battery starts

    /// How the day starts, in three kinds: a high start suggests a hard workout, a low one suggests an easy day,
    /// and an ordinary one says only the facts, so the suggestions keep their meaning. The workout line is held back
    /// after a short night or when resting heart rate is above usual: the formula is untested, and those are the
    /// days it is most likely to be wrong in the risky direction.
    static func morning(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> Message? {
        guard let sleep = day.sleep, let wake = day.wakeLevel, day.batteryKnown else { return nil }
        let title = "Slept \(Reading.duration(sleep.asleepMin)) · sleep score \(sleep.score)"
        let place = Reading.position(wake, in: baselines.usualWake)
        let short = shortNight(day, tuning: tuning)
        let raised = raisedRestingHeart(day, baselines: baselines)
        let high = place == .above || (place == nil && wake >= 90)
        let low = place == .below || (place == nil && wake < 70)
        var body = "Your battery starts at \(Reading.whole(wake))"
        if high, !short, !raised {
            return Message(title: title, body: body + (place == nil ? "." : ", above your usual.") + " A good day for a hard workout.")
        }
        if low {
            body += place == nil ? "" : ", below your usual"
            return Message(title: title, body: body + (short ? ", after a short night." : ".") + " Worth taking it easy today.")
        }
        if let place {
            let words = switch place {
            case .below: ", below your usual"
            case .within: ", about your usual"
            case .above: ", above your usual"
            }
            body += words
        }
        body += "."
        let shortBy = tuning.sleepGoalHours * 60 - sleep.asleepMin
        if short { body += " The night was \(Reading.duration(shortBy)) short of your goal." }
        else if let off = sleep.bedtimeOffMin, abs(off) >= 30 { body += " You went to bed \(Reading.duration(abs(off))) \(off > 0 ? "later" : "earlier") than usual." }
        return Message(title: title, body: body)
    }

    /// Once a day, in the morning, after the night is over and has been read. A night still arriving
    /// (its end is in the last few minutes) waits for the next read, so the figures are final.
    static func morningIsDue(_ day: DayResult, now: Date, lastSent: Date?, calendar: Calendar) -> Bool {
        guard day.isToday, let sleep = day.sleep, day.wakeLevel != nil else { return false }
        if let lastSent, calendar.isDate(lastSent, inSameDayAs: now) { return false }
        let since = now.timeIntervalSince(sleep.wake)
        let hour = calendar.component(.hour, from: now)
        return since >= 10 * 60 && since <= 6 * 3600 && hour >= 4 && hour < 14
    }

    // MARK: - Late afternoon: plenty left, or running out

    /// One battery tip a day, between 4 PM and 9 PM. Running out comes first: on pace to reach bedtime under 15,
    /// it suggests an early night. Otherwise, from 5 PM with 60 or more left, it suggests using it, unless the
    /// night was short or resting heart rate is raised.
    static func batteryTip(_ day: DayResult, now: Date, baselines: Baselines, tuning: Tuning, lastSent: Date?, calendar: Calendar) -> Message? {
        guard day.isToday, day.batteryKnown else { return nil }
        if let lastSent, calendar.isDate(lastSent, inSameDayAs: now) { return nil }
        let hour = calendar.component(.hour, from: now)
        guard hour >= 16, hour < 21 else { return nil }
        switch lateDay(day, baselines: baselines, tuning: tuning) {
        case .runningOut(let forecast):
            return Message(title: "Your battery is running out", body: "It is at \(Reading.whole(day.batteryNow)), on pace for \(Reading.whole(forecast)) by bedtime. An early night would suit it.")
        case .room where hour >= 17:
            return Message(title: "Your battery is still at \(Reading.whole(day.batteryNow))", body: "Room for a walk or a workout this evening.")
        default:
            return nil
        }
    }

    // MARK: - Evening: the day

    /// The day in the summary page's own words, then the two numbers behind it.
    static func evening(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> Message? {
        guard day.batteryKnown else { return nil }
        // By the evening the day is nearly done, so it is judged the way a finished day is ("A tiring day"),
        // not by where it is heading.
        var done = day
        done.isToday = false
        let tiles = [Summary.battery(done), Summary.stress(done, baselines: baselines, tuning: tuning), Summary.sleep(done, tuning: tuning)]
        let title = String(Summary.headline(done, tiles: tiles, tuning: tuning).dropLast())
        var body = "Your battery is at \(Reading.whole(day.batteryNow))"
        if let wake = day.wakeLevel, wake - day.batteryNow >= 3 { body += ", down \(Reading.whole(wake - day.batteryNow)) since waking" }
        body += "."
        if let average = day.stressAvg {
            body += " Your stress averaged \(average)" + (day.highMin >= 1 ? ", with \(Reading.duration(day.highMin)) in the high zone." : ", with no time in the high zone.")
        }
        return Message(title: title, body: body)
    }

    /// The evening notification to leave waiting with the system, and when it goes off. Nil means none should be
    /// waiting: it is switched off or not allowed, there is no day to write about, or its hour has passed.
    static func eveningToSchedule(_ day: DayResult?, isOn: Bool, isAllowed: Bool, minutes: Int, now: Date, baselines: Baselines,
                                  tuning: Tuning, calendar: Calendar) -> (message: Message, at: Date)? {
        guard isOn, isAllowed, let day, day.isToday,
              let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now), at > now,
              let message = evening(day, baselines: baselines, tuning: tuning) else { return nil }
        return (message, at)
    }

    // MARK: - High stress

    /// Minutes in the high zone among the scored blocks of the last hour.
    static func highMinutesLastHour(_ day: DayResult, now: Date, tuning: Tuning) -> Double {
        let from = now.addingTimeInterval(-3600)
        return Double(day.blocks.filter { $0.start >= from && $0.start < now && ($0.stress.map { tuning.zone($0) == .high } ?? false) }.count) * 5
    }

    /// `needed` is how many minutes of the last hour must have been high; Settings can change it.
    static func highStress(_ day: DayResult, now: Date, tuning: Tuning, needed: Double = highMinutes) -> Message? {
        let minutes = highMinutesLastHour(day, now: now, tuning: tuning)
        guard minutes >= needed else { return nil }
        return Message(title: "Your stress has been high", body: "\(Reading.duration(minutes)) of the last hour were in the high zone. A good moment for a break.")
    }

    /// Not more than one every few hours, and only on fresh readings: an old read says nothing about now.
    static func highStressIsDue(_ day: DayResult, now: Date, lastSent: Date?, tuning: Tuning, needed: Double = highMinutes) -> Bool {
        guard day.isToday, highStress(day, now: now, tuning: tuning, needed: needed) != nil else { return false }
        if let lastSent, now.timeIntervalSince(lastSent) < stressGapHours * 3600 { return false }
        guard let at = day.stressNowAt, now.timeIntervalSince(at) <= 20 * 60 else { return false }
        return true
    }

    /// The other half of the high-stress one: once after each, when stress is back in the low zone and the last
    /// hour has little high time left in it.
    static func eased(_ day: DayResult, now: Date, tuning: Tuning, highSentAt: Date?, easedFor: Date?) -> Message? {
        guard day.isToday, let highSentAt, easedFor != highSentAt else { return nil }
        let since = now.timeIntervalSince(highSentAt)
        guard since >= 20 * 60, since <= 4 * 3600 else { return nil }
        guard let current = day.stressNow, let at = day.stressNowAt, now.timeIntervalSince(at) <= 20 * 60,
              tuning.zone(Double(current)) == .low, highMinutesLastHour(day, now: now, tuning: tuning) <= 10 else { return nil }
        return Message(title: "Your stress has eased", body: "It is \(current) now, back in the low zone.")
    }
}
