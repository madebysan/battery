import Foundation

/// One day's or one night's figure on a history page.
nonisolated struct DayValue: Identifiable, Sendable, Equatable {
    var day: Date
    var value: Double
    var id: Date { day }
}

/// The sums behind the history pages. No HealthKit, no UI.
nonisolated enum History {
    /// Each point averaged with the points in the days before it, so a line shows the direction and not every
    /// wobble. A point with too few neighbours is left out, which keeps the line honest across gaps.
    static func rolling(_ points: [DayValue], days: Int = 7, atLeast: Int = 3) -> [DayValue] {
        points.compactMap { p in
            let from = p.day.addingTimeInterval(-Double(days - 1) * 86400 - 3600)
            let near = points.filter { $0.day > from && $0.day <= p.day }.map(\.value)
            guard near.count >= atLeast, let mean = near.mean else { return nil }
            return DayValue(day: p.day, value: mean)
        }
    }

    /// How many of the latest points in a row sit above a level.
    static func streak(_ points: [DayValue], above level: Double) -> Int {
        points.reversed().prefix { $0.value > level }.count
    }

    /// The average for each day of the week, in the calendar's own order (its first weekday first).
    static func byWeekday(_ points: [DayValue], calendar: Calendar) -> [Double?] {
        var sums = [[Double]](repeating: [], count: 7)
        for p in points {
            let slot = (calendar.component(.weekday, from: p.day) - calendar.firstWeekday + 7) % 7
            sums[slot].append(p.value)
        }
        return sums.map(\.mean)
    }

    /// The one-letter names that go with `byWeekday`.
    static func weekdayLetters(_ calendar: Calendar) -> [String] {
        let all = calendar.veryShortWeekdaySymbols
        return (0..<7).map { all[($0 + calendar.firstWeekday - 1) % 7] }
    }

    /// Steps taken by a point in the day: the whole hours before `hour`, plus that share of the hour in progress.
    static func steps(_ day: DayResult, by hour: Int, share: Double) -> Double {
        let done = day.stepsHourly.prefix(max(0, min(24, hour))).reduce(0, +)
        return done + (hour < 24 && hour >= 0 ? day.stepsHourly[hour] * min(1, max(0, share)) : 0)
    }

    /// How far along you usually are by that point, as the average over the days given. Nil with fewer than three days.
    static func usualSteps(_ days: [DayResult], by hour: Int, share: Double) -> Double? {
        guard days.count >= 3 else { return nil }
        return days.map { steps($0, by: hour, share: share) }.mean
    }

    /// Average stress in each hour of the day across the days given. Only scored blocks count,
    /// and an hour with fewer than three of them is left empty.
    static func stressByHour(_ days: [DayResult], calendar: Calendar) -> [Double?] {
        var sums = [Double](repeating: 0, count: 24), counts = [Int](repeating: 0, count: 24)
        for day in days {
            for block in day.blocks {
                guard let stress = block.stress else { continue }
                let hour = calendar.component(.hour, from: block.start)
                sums[hour] += stress
                counts[hour] += 1
            }
        }
        return (0..<24).map { counts[$0] >= 3 ? sums[$0] / Double(counts[$0]) : nil }
    }
}
