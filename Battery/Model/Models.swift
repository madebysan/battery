import Foundation

// MARK: - Raw readings, in the shape both Apple Health and the demo generator produce

nonisolated enum SleepStage: String, Codable, CaseIterable, Sendable {
    case awake, rem, core, deep, unspecified, inBed

    var isAsleep: Bool { self == .rem || self == .core || self == .deep || self == .unspecified }

    var label: String {
        switch self {
        case .awake: "Awake"
        case .rem: "REM"
        case .core: "Core"
        case .deep: "Deep"
        case .unspecified: "Asleep"
        case .inBed: "In bed"
        }
    }
}

/// Heart rate summarised over one 5-minute block.
nonisolated struct HRBucket: Sendable, Codable {
    var start: Date
    var avg: Double
    var min: Double
    var max: Double
}

/// A summed quantity (steps, active energy) over one 5-minute block.
nonisolated struct QtyBucket: Sendable, Codable {
    var start: Date
    var value: Double
}

nonisolated struct PointSample: Sendable, Identifiable, Codable {
    var date: Date
    var value: Double
    var id: Date { date }
}

nonisolated struct SleepSegment: Sendable, Identifiable, Codable {
    var start: Date
    var end: Date
    var stage: SleepStage
    var id: Date { start }
    var minutes: Double { end.timeIntervalSince(start) / 60 }
}

nonisolated struct WorkoutSpan: Sendable, Codable {
    var start: Date
    var end: Date
}

nonisolated struct RawData: Sendable, Codable {
    var from: Date
    var to: Date
    var hr: [HRBucket] = []
    var steps: [QtyBucket] = []
    var energy: [QtyBucket] = []
    var hrv: [PointSample] = []
    var sleep: [SleepSegment] = []
    var workouts: [WorkoutSpan] = []
    var rhr: [PointSample] = []
    var resp: [PointSample] = []
    /// Blood oxygen, percent.
    var spo2: [PointSample] = []
    /// Wrist temperature while asleep, °F: one value per night, dated at the end of the night.
    var wristTemp: [PointSample] = []
    /// Pounds, oldest first.
    var weight: [PointSample] = []
    /// Oldest first. Up to a year, like weight.
    var pressure: [PressureReading] = []
    var latestHR: PointSample?
}

nonisolated extension RawData {
    /// Swaps in a fresh read of everything from `start` onward and keeps what came before it.
    /// This is how the frequent refresh works: it asks Apple Health for today only.
    mutating func replace(from start: Date, with part: RawData) {
        hr = hr.filter { $0.start < start } + part.hr.filter { $0.start >= start }
        steps = steps.filter { $0.start < start } + part.steps.filter { $0.start >= start }
        energy = energy.filter { $0.start < start } + part.energy.filter { $0.start >= start }
        hrv = hrv.filter { $0.date < start } + part.hrv.filter { $0.date >= start }
        rhr = rhr.filter { $0.date < start } + part.rhr.filter { $0.date >= start }
        resp = resp.filter { $0.date < start } + part.resp.filter { $0.date >= start }
        spo2 = spo2.filter { $0.date < start } + part.spo2.filter { $0.date >= start }
        wristTemp = wristTemp.filter { $0.date < start } + part.wristTemp.filter { $0.date >= start }
        weight = weight.filter { $0.date < start } + part.weight.filter { $0.date >= start }
        pressure = pressure.filter { $0.date < start } + part.pressure.filter { $0.date >= start }
        // A night begins the evening before, and its sources are chosen for the night as a whole, so it is swapped whole.
        let evening = RawIndex.nightWindow(start).lowerBound
        sleep = sleep.filter { $0.start < evening } + part.sleep.filter { $0.start >= evening }
        // Workouts can begin before `start` and run past it; those come back in the fresh read.
        workouts = workouts.filter { $0.end <= start } + part.workouts.filter { $0.end > start }
        latestHR = part.latestHR ?? latestHR
        to = part.to
    }

    /// Adds an entry made by hand and moves the end forward to include it. False when it is already there.
    mutating func add(weight entry: PointSample) -> Bool {
        guard !weight.contains(where: { abs($0.date.timeIntervalSince(entry.date)) < 1 }) else { return false }
        weight.append(entry)
        to = max(to, entry.date)
        return true
    }

    mutating func add(pressure entry: PressureReading) -> Bool {
        guard !pressure.contains(where: { abs($0.date.timeIntervalSince(entry.date)) < 1 }) else { return false }
        pressure.append(entry)
        return true
    }
}

/// One blood pressure reading, in mmHg.
nonisolated struct PressureReading: Sendable, Identifiable, Codable {
    var date: Date
    var systolic: Double
    var diastolic: Double
    /// Set when this is an imported average, not a single reading: how many measurements it covers.
    var averageOf: Int?
    var id: Date { date }

    var isBelowReference: Bool { systolic < 120 && diastolic < 80 }
    /// At or above 130 over 80, the line US heart guidelines use for high blood pressure when it is an average
    /// over time. Used to point out days, not to diagnose anything.
    var isHigh: Bool { systolic.rounded() >= 130 || diastolic.rounded() >= 80 }
    var text: String { "\(Int(systolic.rounded()))/\(Int(diastolic.rounded()))" }
}

nonisolated extension Array where Element == PressureReading {
    /// The average reading, or nil when there are none.
    var average: PressureReading? {
        guard let first, let sys = map(\.systolic).mean, let dia = map(\.diastolic).mean else { return nil }
        return PressureReading(date: last?.date ?? first.date, systolic: sys, diastolic: dia)
    }

    /// The reading with the highest top number; ties go to the higher bottom number.
    var highest: PressureReading? { self.max { ($0.systolic, $0.diastolic) < ($1.systolic, $1.diastolic) } }

    /// The reading with the lowest top number; ties go to the lower bottom number.
    var lowest: PressureReading? { self.min { ($0.systolic, $0.diastolic) < ($1.systolic, $1.diastolic) } }

    /// Share of readings with both numbers under 120/80, 0 to 1. Nil when there are none.
    var shareBelowReference: Double? { isEmpty ? nil : Double(filter(\.isBelowReference).count) / Double(count) }
}

// MARK: - Computed results

nonisolated enum BlockKind: Sendable {
    case sleep, activity, still, noData, future
}

/// One 5-minute block of a day after scoring.
nonisolated struct Block: Sendable, Identifiable {
    var start: Date
    var kind: BlockKind
    var stage: SleepStage?
    var hr: Double?
    var steps: Double = 0
    var kcal: Double = 0
    var stress: Double?
    var battery: Double
    /// Sleep filled in from the typical night because none was recorded.
    var estimated = false
    /// A calm, still stretch long enough to recharge (see `Tuning.restBlocks`).
    var resting = false
    var id: Date { start }

    /// No measurement behind this block: the watch was off, or the night was estimated.
    var isMissing: Bool { kind == .noData || estimated }
}

nonisolated enum StressZone: String, CaseIterable, Sendable {
    case low = "Low", medium = "Medium", high = "High"
}

nonisolated struct SleepResult: Sendable {
    var bedtime: Date
    var wake: Date
    var asleepMin: Double
    var awakeMin: Double
    var remMin: Double
    var coreMin: Double
    var deepMin: Double
    var wakeCount: Int
    var durationPts: Int
    var bedtimePts: Int
    var interruptionPts: Int
    /// How restoring the night was: deep sleep, overnight HRV and sleeping heart rate against your usual.
    var restorePts: Int = 0
    var segments: [SleepSegment]
    var sleepingHR: Double?
    var lowestHR: Double?
    var resp: Double?
    var hrv: Double?

    var score: Int { durationPts + bedtimePts + interruptionPts + restorePts }

    /// The most each part can give. Duration, bedtime and interruptions follow Apple's own sleep score; restoration
    /// keeps a night with little deep sleep or low HRV from scoring as well as a restoring one.
    static let durationMax = 40.0, bedtimeMax = 25.0, interruptionMax = 15.0, restoreMax = 20.0
    /// How much of a night's charge the battery gets: all of it for a fully restoring night, 70% for none.
    var chargeFactor: Double { 0.7 + 0.3 * Double(restorePts) / Self.restoreMax }
    /// Bedtime as minutes from midnight of the wake day; negative means before midnight.
    var bedRelMin: Double = 0
    var wakeRelMin: Double = 0
    /// Your usual bedtime over the nights before this one, in the same units. Nil until there are a few nights.
    var usualBedRelMin: Double?

    /// Readings through the night, for the overnight chart.
    var hrPoints: [PointSample] = []
    var hrvPoints: [PointSample] = []
    var respPoints: [PointSample] = []
    var spo2Points: [PointSample] = []

    /// Minutes later (positive) or earlier (negative) than usual.
    var bedtimeOffMin: Double? { usualBedRelMin.map { bedRelMin - $0 } }
}

/// The body's overnight numbers for the night that ended on a day.
nonisolated struct NightVitals: Sendable, Equatable, Codable {
    /// Breaths per minute, averaged over the night.
    var resp: Double?
    /// Apple's resting heart rate for the day when it exists, otherwise the average heart rate while asleep.
    var restingHR: Double?
    /// True when `restingHR` is the sleeping average standing in for Apple's figure.
    var restingIsEstimate = false
    /// HRV (SDNN) averaged over the night, ms.
    var hrv: Double?
    /// Blood oxygen averaged over the night, percent.
    var spo2: Double?
    /// Wrist temperature while asleep, °F.
    var wristTemp: Double?

    var isEmpty: Bool { resp == nil && restingHR == nil && hrv == nil && spo2 == nil && wristTemp == nil }
}

nonisolated struct HourRange: Sendable {
    var min: Double
    var max: Double
}

nonisolated struct DayResult: Sendable, Identifiable {
    var day: Date
    var isToday: Bool
    var blocks: [Block]
    /// Index of the last block that is not in the future.
    var lastIndex: Int

    var batteryStart: Double
    var batteryNow: Double
    var wakeLevel: Double?
    /// The 5-minute block `wakeLevel` was read from, for the mark on the battery chart.
    var wokeAt: Date?
    var batteryLow: Double
    var chargedSleep: Double = 0
    var chargedRest: Double = 0
    /// Minutes of calm rest that recharged the battery while awake.
    var restMin: Double = 0
    var drainedStress: Double = 0
    var drainedActivity: Double = 0
    var drainedIdle: Double = 0
    var nightEstimated = false
    /// True when the day had any heart rate or recorded sleep. A day with neither leaves the battery where it was.
    var hasReadings = false
    /// False when there was nothing to work the battery out from: no readings this day, nor (for today) the day before.
    var batteryKnown = true
    /// Today only: where the battery is heading by your usual bedtime, at your typical drain.
    var forecastBedtime: Double?

    var stressNow: Int?
    var stressNowAt: Date?
    var stressAvg: Int?
    var stressHi: Int?
    var stressHiAt: Date?
    var stressLo: Int?
    var lowMin: Double = 0
    var medMin: Double = 0
    var highMin: Double = 0
    var activityMin: Double = 0

    var sleep: SleepResult?

    var steps: Double = 0
    var stepsHourly: [Double] = Array(repeating: 0, count: 24)

    var hrLatest: PointSample?
    var hrMin: Double?
    var hrMax: Double?
    var hrHourly: [HourRange?] = Array(repeating: nil, count: 24)
    /// Apple's resting heart rate for the day. Apple writes it late, so it is often missing in the morning.
    var rhr: Double?
    var vitals = NightVitals()
    var lastHRV: PointSample?
    var weight: Double?
    var pressure: [PressureReading] = []
    /// Readings taken while a sleep block was in progress.
    var pressureAsleep: [PressureReading] = []

    var pressureAwake: [PressureReading] {
        let asleep = Set(pressureAsleep.map(\.date))
        return pressure.filter { !asleep.contains($0.date) }
    }

    var id: Date { day }
    var scoredMin: Double { lowMin + medMin + highMin }
    var totalDrain: Double { drainedStress + drainedActivity + drainedIdle }
}

nonisolated struct UsualRange: Codable, Sendable, Equatable {
    var lo: Double
    var hi: Double
}

nonisolated struct Baselines: Codable, Sendable {
    var sleepHR: Double = 52
    var stillHR: Double = 66
    var hrv: Double = 45
    /// Your usual HRV while awake and still, which stress is scored against. Nil until there are enough readings.
    /// HRV runs higher asleep, so the all-day figure above would make every waking reading look low.
    var dayHRV: Double?
    /// Your usual still heart rate before 2 PM and from 2 PM, once five days of each exist. Heart rate climbs
    /// through the day, so one figure reads mornings as calm and evenings as tense. Nil falls back to `stillHR`.
    var stillMorning: Double?
    var stillEvening: Double?
    /// Your usual share of the night in deep sleep, and usual overnight HRV, for the restoration part of the sleep score.
    var deepShare: Double?
    var nightHRV: Double?
    /// Typical bedtime and wake, minutes from midnight of the wake day.
    var bedRelMin: Double = -25
    var wakeRelMin: Double = 415
    var drainScale: Double = 1
    var nights: Int = 0
    var stillBlocks: Int = 0

    var usualWake: UsualRange?
    var usualStress: UsualRange?
    var usualSleep: UsualRange?
    var usualSteps: UsualRange?
    var usualRHR: UsualRange?
    var usualResp: UsualRange?
    /// Overnight averages, from the nights before today.
    var usualHRV: UsualRange?
    var usualSpO2: UsualRange?
    var usualWristTemp: UsualRange?
}

nonisolated extension UsualRange {
    enum Position: Sendable { case below, within, above }

    func position(of value: Double) -> Position {
        value < lo ? .below : value > hi ? .above : .within
    }
}

// MARK: - Small helpers

nonisolated extension Array where Element == Double {
    var median: Double? { percentile(0.5) }

    func percentile(_ p: Double) -> Double? {
        guard !isEmpty else { return nil }
        let s = sorted()
        let pos = p * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }

    var mean: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}

nonisolated extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}

/// One unbroken stretch of calm rest that recharged the battery while awake.
nonisolated struct RestStretch: Sendable, Equatable {
    var start: Date
    var minutes: Double
    /// Points the level rose across it.
    var gained: Double
}

nonisolated extension DayResult {
    /// The day's rests, oldest first: runs of blocks that recharged while awake and still.
    var restStretches: [RestStretch] {
        var out: [RestStretch] = []
        var before = batteryStart
        var open: (start: Date, from: Double, count: Int)?
        for b in blocks where b.kind != .future {
            if b.resting {
                if open == nil { open = (b.start, before, 0) }
                open?.count += 1
            } else if let o = open {
                out.append(RestStretch(start: o.start, minutes: Double(o.count) * 5, gained: before - o.from))
                open = nil
            }
            before = b.battery
        }
        if let o = open { out.append(RestStretch(start: o.start, minutes: Double(o.count) * 5, gained: before - o.from)) }
        return out
    }
}
