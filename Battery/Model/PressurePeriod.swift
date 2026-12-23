import Foundation

/// What the blood pressure page shows at once, and weight too. Its own type, not `Period`: these pages reach back a year.
nonisolated enum PressureSpan: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year
    var id: String { rawValue }

    /// A year is 52 whole weeks, so its bars are all full weeks.
    var days: Int {
        switch self {
        case .day: 1
        case .week: 7
        case .month: 30
        case .year: 364
        }
    }

    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// How a sentence names the stretch just before one of these.
    var before: String {
        switch self {
        case .day: "the day before"
        case .week: "the 7 days before"
        case .month: "the 30 days before"
        case .year: "the year before"
        }
    }
}

/// The readings in one day, week, month or year, and everything the page works out from them.
nonisolated struct PressurePeriod {
    /// The four parts of a day the page compares, by hour.
    enum Part: String, CaseIterable, Identifiable {
        case night = "Night", morning = "Morning", afternoon = "Afternoon", evening = "Evening"
        var id: String { rawValue }

        var hours: Range<Int> {
            switch self {
            case .night: 0..<8
            case .morning: 8..<12
            case .afternoon: 12..<18
            case .evening: 18..<24
            }
        }

        var detail: String {
            switch self {
            case .night: "Midnight to 8 AM"
            case .morning: "8 AM to noon"
            case .afternoon: "Noon to 6 PM"
            case .evening: "6 PM to midnight"
            }
        }
    }

    /// One bar: a day of a month, or a week of a year.
    struct Bin: Identifiable {
        var start: Date
        /// The last day it covers. The same as `start` for a day.
        var lastDay: Date
        var readings: [PressureReading]
        var average: PressureReading
        var systolic: ClosedRange<Double>
        var diastolic: ClosedRange<Double>
        var id: Date { start }
        var middle: Date { start.addingTimeInterval(lastDay.addingTimeInterval(86400).timeIntervalSince(start) / 2) }
    }

    /// One row of the week grid: a day and its twelve two-hour squares.
    struct GridDay: Identifiable {
        var day: Date
        var slots: [PressureReading?]
        var readings: [PressureReading]
        var id: Date { day }
    }

    let span: PressureSpan
    /// The first and last day on show, both included.
    let firstDay: Date
    let lastDay: Date
    /// Midnight after the last day.
    let end: Date
    let readings: [PressureReading]
    /// The same length of time just before.
    let earlier: [PressureReading]
    private let calendar: Calendar

    /// `ending` is any moment of the last day to show.
    init(_ span: PressureSpan, ending: Date, all: [PressureReading], calendar: Calendar) {
        func move(_ day: Date, _ by: Int) -> Date { calendar.date(byAdding: .day, value: by, to: day) ?? day.addingTimeInterval(Double(by) * 86400) }
        self.span = span
        self.calendar = calendar
        lastDay = calendar.startOfDay(for: ending)
        let first = move(lastDay, 1 - span.days), before = move(first, -span.days), end = move(lastDay, 1)
        (firstDay, self.end) = (first, end)
        readings = all.filter { $0.date >= first && $0.date < end }
        earlier = all.filter { $0.date >= before && $0.date < first }
    }

    var average: PressureReading? { readings.average }

    /// Readings at 130/80 or above, highest first.
    var high: [PressureReading] { readings.filter(\.isHigh).sorted { ($0.systolic, $0.diastolic) > ($1.systolic, $1.diastolic) } }

    /// The top number against the stretch before, in whole mmHg. Nil when that stretch has too little to compare with.
    var change: Int? {
        guard earlier.count >= (span == .day ? 3 : 6), let now = average, let then = earlier.average else { return nil }
        return Int((now.systolic - then.systolic).rounded())
    }

    func average(in part: Part) -> PressureReading? {
        readings.filter { part.hours.contains(calendar.component(.hour, from: $0.date)) }.average
    }

    /// True when some day has more than one reading. A band that sends one value a day says nothing about the hour.
    var hasHours: Bool {
        var seen = Set<Date>()
        return readings.contains { !seen.insert(calendar.startOfDay(for: $0.date)).inserted }
    }

    /// The daily averages, for the lowest and highest day.
    var dailyAverages: [PressureReading] {
        Dictionary(grouping: readings) { calendar.startOfDay(for: $0.date) }.values.compactMap(\.average)
    }

    /// Days for a month, weeks for a year. Only the ones with readings.
    var bins: [Bin] {
        let step = span == .year ? 7 : 1
        let groups = Dictionary(grouping: readings) { reading in
            (calendar.dateComponents([.day], from: firstDay, to: calendar.startOfDay(for: reading.date)).day ?? 0) / step
        }
        return groups.keys.sorted().compactMap { i in
            guard let group = groups[i], let average = group.average,
                  let start = calendar.date(byAdding: .day, value: i * step, to: firstDay),
                  let last = calendar.date(byAdding: .day, value: step - 1, to: start) else { return nil }
            let top = group.map(\.systolic), bottom = group.map(\.diastolic)
            return Bin(start: start, lastDay: last, readings: group, average: average,
                       systolic: (top.min() ?? 0)...(top.max() ?? 0), diastolic: (bottom.min() ?? 0)...(bottom.max() ?? 0))
        }
    }

    /// A row a day, newest first, each with a square for every two hours. Empty days keep their row.
    var grid: [GridDay] {
        let byDay = Dictionary(grouping: readings) { calendar.startOfDay(for: $0.date) }
        return (0..<span.days).compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: lastDay) else { return nil }
            let own = byDay[day] ?? []
            let slots = Dictionary(grouping: own) { calendar.component(.hour, from: $0.date) / 2 }
            return GridDay(day: day, slots: (0..<12).map { slots[$0]?.average }, readings: own)
        }
    }
}
