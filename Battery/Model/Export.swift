import Foundation

/// The readings and results for the days the user exports.
/// It is built at the moment of export and handed to the share sheet; the app keeps no copy.
nonisolated struct ExportFile: Codable, Sendable {
    struct Day: Codable, Sendable {
        var day: Date
        var batteryStart: Double
        var batteryEnd: Double
        var batteryLow: Double
        var wakeLevel: Double?
        var chargedSleep: Double
        var chargedRest: Double
        var drainedStress: Double
        var drainedActivity: Double
        var drainedIdle: Double
        var nightEstimated: Bool
        var stressAverage: Int?
        var stressHighest: Int?
        var stressLowest: Int?
        var minutesLowStress: Double
        var minutesMediumStress: Double
        var minutesHighStress: Double
        var minutesActive: Double
        var sleep: Sleep?
        var steps: Double
        var stepsByHour: [Double]
        var heartRateLowest: Double?
        var heartRateHighest: Double?
        var restingHeartRateApple: Double?
        var vitals: NightVitals
        var weight: Double?
    }

    struct Sleep: Codable, Sendable {
        var score: Int
        var durationPoints: Int
        var bedtimePoints: Int
        var interruptionPoints: Int
        /// Absent in files made before the restoration part existed.
        var restorationPoints: Int?
        var bedtime: Date
        var wake: Date
        var minutesAsleep: Double
        var minutesAwake: Double
        var minutesREM: Double
        var minutesCore: Double
        var minutesDeep: Double
        var wakeUps: Int
        var sleepingHeartRate: Double?
        var lowestHeartRate: Double?
    }

    /// A series as a header and rows of numbers, which takes a third of the space of one object per reading.
    /// Times are seconds since 1970 (UTC).
    struct Table: Codable, Sendable {
        var columns: [String]
        var rows: [[Double]]
    }

    struct Readings: Codable, Sendable {
        var from: Date
        var to: Date
        var heartRate: Table
        var steps: Table
        var activeEnergy: Table
        var hrv: Table
        var restingHeartRate: Table
        var breathing: Table
        var bloodOxygen: Table
        var wristTemperature: Table
        var weight: Table
        var bloodPressure: Table
        var workouts: Table
        var sleep: [SleepSegment]

        init(_ raw: RawData) {
            func t(_ date: Date) -> Double { date.timeIntervalSince1970.rounded() }
            func points(_ samples: [PointSample]) -> Table { Table(columns: ["time", "value"], rows: samples.map { [t($0.date), $0.value] }) }
            func sums(_ buckets: [QtyBucket]) -> Table { Table(columns: ["blockStart", "sum"], rows: buckets.map { [t($0.start), $0.value] }) }
            from = raw.from
            to = raw.to
            heartRate = Table(columns: ["blockStart", "average", "lowest", "highest"], rows: raw.hr.map { [t($0.start), $0.avg, $0.min, $0.max] })
            steps = sums(raw.steps)
            activeEnergy = sums(raw.energy)
            hrv = points(raw.hrv)
            restingHeartRate = points(raw.rhr)
            breathing = points(raw.resp)
            bloodOxygen = points(raw.spo2)
            wristTemperature = points(raw.wristTemp)
            weight = points(raw.weight)
            // The app holds a year of blood pressure; the file keeps to the days it covers.
            bloodPressure = Table(columns: ["time", "systolic", "diastolic"], rows: raw.pressure.filter { $0.date >= raw.from }.map { [t($0.date), $0.systolic, $0.diastolic] })
            workouts = Table(columns: ["start", "end"], rows: raw.workouts.map { [t($0.start), t($0.end)] })
            sleep = raw.sleep
        }

        /// How many readings this holds, for telling a fuller record from a thinner one.
        var count: Int {
            [heartRate, steps, activeEnergy, hrv, restingHeartRate, breathing, bloodOxygen, wristTemperature, weight, bloodPressure, workouts]
                .reduce(sleep.count) { $0 + $1.rows.count }
        }
    }

    var about = "Exported from Battery. Stress, battery and sleep score are Battery's own untested formulas, not medical measures."
    var units = "Heart rate bpm, HRV ms (SDNN), breathing breaths/min, oxygen %, wrist temperature °F, weight lb, blood pressure mmHg, energy kcal. Heart rate, steps and energy are in 5-minute blocks. In the reading tables, times are seconds since 1970 (UTC); other dates are ISO 8601, UTC."
    var exportedAt: Date
    var appVersion: String
    var isDemoData: Bool
    var timeZone: String
    var baselines: Baselines
    var tuning: Tuning
    /// One entry per day: what the formulas made of the readings.
    var days: [Day]
    /// The readings as loaded from Apple Health.
    var readings: Readings

    init(raw: RawData, days: [DayResult], baselines: Baselines, tuning: Tuning, isDemo: Bool, version: String,
         now: Date = .now, timeZone: TimeZone = .current, includeWeightHistory: Bool = false) {
        exportedAt = now
        appVersion = version
        isDemoData = isDemo
        self.timeZone = timeZone.identifier
        self.baselines = baselines
        self.tuning = tuning
        // The weight chart loads a year. Only the wider Health archives include that extra history.
        var source = raw
        if !includeWeightHistory {
            source.weight = raw.weight.filter { $0.date >= raw.from && $0.date <= raw.to }
        }
        readings = Readings(source)
        self.days = days.enumerated().map { index, d in
            // A displayed day can carry a weight from before the export. Carry forward only exported entries.
            let nextDay = index + 1 < days.count ? days[index + 1].day : Date.distantFuture
            let weight = includeWeightHistory ? d.weight : source.weight.last { $0.date < nextDay }?.value
            return Day(day: d.day, batteryStart: d.batteryStart, batteryEnd: d.batteryNow, batteryLow: d.batteryLow, wakeLevel: d.wakeLevel,
                chargedSleep: d.chargedSleep, chargedRest: d.chargedRest, drainedStress: d.drainedStress,
                drainedActivity: d.drainedActivity, drainedIdle: d.drainedIdle, nightEstimated: d.nightEstimated,
                stressAverage: d.stressAvg, stressHighest: d.stressHi, stressLowest: d.stressLo,
                minutesLowStress: d.lowMin, minutesMediumStress: d.medMin, minutesHighStress: d.highMin, minutesActive: d.activityMin,
                sleep: d.sleep.map { s in
                    Sleep(score: s.score, durationPoints: s.durationPts, bedtimePoints: s.bedtimePts, interruptionPoints: s.interruptionPts, restorationPoints: s.restorePts,
                          bedtime: s.bedtime, wake: s.wake, minutesAsleep: s.asleepMin, minutesAwake: s.awakeMin, minutesREM: s.remMin,
                          minutesCore: s.coreMin, minutesDeep: s.deepMin, wakeUps: s.wakeCount,
                          sleepingHeartRate: s.sleepingHR, lowestHeartRate: s.lowestHR)
                },
                steps: d.steps, stepsByHour: d.stepsHourly, heartRateLowest: d.hrMin, heartRateHighest: d.hrMax,
                restingHeartRateApple: d.rhr, vitals: d.vitals, weight: weight)
        }
    }

    /// The file's contents, with keys in a stable order. Numbers are rounded to two decimals
    /// (four for values under 1, so small tuning constants such as 0.002 survive):
    /// averages otherwise carry fifteen digits each, which triples the size for nothing.
    func json() throws -> Data { try Self.compactJSON(self) }

    /// Shared with the wider export, so both files are written the same way.
    static func compactJSON(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let tree = try JSONSerialization.jsonObject(with: encoder.encode(value))
        return try JSONSerialization.data(withJSONObject: rounded(tree), options: [.sortedKeys])
    }

    private static func rounded(_ value: Any) -> Any {
        switch value {
        case let list as [Any]: return list.map(rounded)
        case let object as [String: Any]: return object.mapValues(rounded)
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            let d = number.doubleValue
            // A decimal number prints as 64.46; a rounded Double would print as 64.459999999999994.
            return d == d.rounded() ? number : NSDecimalNumber(string: String(format: abs(d) < 1 ? "%.4f" : "%.2f", d))
        default: return value
        }
    }

    /// For example `battery-export-2026-12-18.json`.
    var fileName: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: exportedAt)
        return String(format: "battery-export-%04d-%02d-%02d.json", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

nonisolated extension RawData {
    /// The readings an export file holds, back as what Apple Health handed over. For replaying a real day
    /// through changed formulas on the Mac; the app itself always reads Apple Health live.
    init(_ r: ExportFile.Readings) {
        func date(_ v: Double) -> Date { Date(timeIntervalSince1970: v) }
        func points(_ t: ExportFile.Table) -> [PointSample] { t.rows.compactMap { $0.count >= 2 ? PointSample(date: date($0[0]), value: $0[1]) : nil } }
        func sums(_ t: ExportFile.Table) -> [QtyBucket] { t.rows.compactMap { $0.count >= 2 ? QtyBucket(start: date($0[0]), value: $0[1]) : nil } }
        self.init(from: r.from, to: r.to)
        hr = r.heartRate.rows.compactMap { $0.count >= 4 ? HRBucket(start: date($0[0]), avg: $0[1], min: $0[2], max: $0[3]) : nil }
        steps = sums(r.steps)
        energy = sums(r.activeEnergy)
        hrv = points(r.hrv)
        rhr = points(r.restingHeartRate)
        resp = points(r.breathing)
        spo2 = points(r.bloodOxygen)
        wristTemp = points(r.wristTemperature)
        weight = points(r.weight)
        pressure = r.bloodPressure.rows.compactMap { $0.count >= 3 ? PressureReading(date: date($0[0]), systolic: $0[1], diastolic: $0[2]) : nil }
        workouts = r.workouts.rows.compactMap { $0.count >= 2 ? WorkoutSpan(start: date($0[0]), end: date($0[1])) : nil }
        sleep = r.sleep
    }
}
