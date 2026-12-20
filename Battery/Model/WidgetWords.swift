import Foundation

/// The sentences for the widget that changes with the day, and the night as a row of stages.
/// Written by rules from numbers the app has already worked out, like `Reading` and `Nudge`.
nonisolated enum WidgetWords {
    /// The night and where the battery starts. Nil with no recorded sleep.
    static func morning(_ day: DayResult) -> String? {
        guard let sleep = day.sleep else { return nil }
        var text = "Slept \(Reading.duration(sleep.asleepMin))."
        if day.batteryKnown, let wake = day.wakeLevel { text += " Your battery starts at \(Reading.whole(wake))." }
        return text
    }

    /// Where the battery is and where it is heading.
    static func now(_ day: DayResult) -> String {
        guard day.batteryKnown else { return "Your battery needs heart rate or sleep to go on." }
        var text = "Your battery is at \(Reading.whole(day.batteryNow))"
        if let forecast = day.forecastBedtime { text += ", on pace for \(Reading.whole(forecast)) by bedtime" }
        return text + "."
    }

    /// The day judged as a finished one, then one suggestion, held back as the notifications hold theirs back.
    static func evening(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> String {
        guard let message = Nudge.evening(day, baselines: baselines, tuning: tuning) else { return now(day) }
        switch Nudge.lateDay(day, baselines: baselines, tuning: tuning) {
        case .runningOut: return message.title + ". An early night would suit your battery."
        case .room: return message.title + ". Room for a walk or a workout this evening."
        case .nothing: return message.title + ". Your battery is at \(Reading.whole(day.batteryNow))."
        }
    }

    /// The night cut into equal pieces, each the stage at its middle: 0 awake, 1 REM, 2 core, 3 deep.
    static func stages(_ sleep: SleepResult, count: Int = 34) -> [Int] {
        let span = sleep.wake.timeIntervalSince(sleep.bedtime)
        guard span > 0, count > 0 else { return [] }
        return (0..<count).map { i in
            let at = sleep.bedtime.addingTimeInterval(span * (Double(i) + 0.5) / Double(count))
            switch sleep.segments.first(where: { $0.start <= at && at < $0.end })?.stage {
            case .rem: return 1
            case .core, .unspecified: return 2
            case .deep: return 3
            default: return 0
            }
        }
    }
}
