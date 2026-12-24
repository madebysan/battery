import Foundation

/// Raw readings indexed by 5-minute block so a day can be scored with dictionary lookups.
nonisolated struct RawIndex {
    static let blockSeconds: TimeInterval = 300

    let raw: RawData
    let hr: [Int: HRBucket]
    let steps: [Int: Double]
    let energy: [Int: Double]
    let hrv: [Int: Double]
    /// Sleep stage covering the middle of a block. Only asleep and awake stages are stored.
    let stage: [Int: SleepStage]
    /// Blocks inside a workout.
    let workout: Set<Int>
    /// The blocks after a workout while heart rate comes down: not scored as stress, and not charged as exercise.
    let settling: Set<Int>
    /// Wake days whose night was recorded (`nightDay`). An afternoon nap is not one: the night before it is still missing.
    let nightsWithData: Set<Date>
    /// Minutes of sleep that began on the afternoon of a wake day, followed to its end: naps, and the main sleep of
    /// someone who goes to bed after noon.
    let daySleep: [Date: Double]

    static func key(_ date: Date) -> Int {
        Int((date.timeIntervalSinceReferenceDate / blockSeconds).rounded(.down))
    }

    static func mid(_ key: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(key) * blockSeconds + blockSeconds / 2)
    }

    /// The day a stretch of sleep belongs to: the day you wake up on. Evening sleep counts toward tomorrow.
    static func wakeDay(for date: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: date.addingTimeInterval(6 * 3600))
    }

    /// Falling asleep again within this long is still the same sleep.
    static let sameSleep: TimeInterval = 3600

    /// When sleep must begin to be the night that ends on `day`: from 6 PM the evening before until noon.
    static func nightWindow(_ day: Date) -> Range<Date> {
        day.addingTimeInterval(-6 * 3600)..<day.addingTimeInterval(12 * 3600)
    }

    /// The day whose night this segment is part of. Nil when it makes no night: not asleep, or begun in the afternoon.
    /// A day has a sleep score exactly when one of its segments passes this.
    static func nightDay(of seg: SleepSegment, calendar: Calendar) -> Date? {
        guard seg.stage.isAsleep, seg.end > seg.start else { return nil }
        let day = wakeDay(for: seg.start, calendar: calendar)
        return nightWindow(day).contains(seg.start) ? day : nil
    }

    init(_ raw: RawData, tuning: Tuning, calendar: Calendar) {
        self.raw = raw
        hr = Dictionary(raw.hr.map { (Self.key($0.start), $0) }, uniquingKeysWith: { a, _ in a })
        steps = Dictionary(raw.steps.map { (Self.key($0.start), $0.value) }, uniquingKeysWith: +)
        energy = Dictionary(raw.energy.map { (Self.key($0.start), $0.value) }, uniquingKeysWith: +)
        hrv = Dictionary(raw.hrv.map { (Self.key($0.date), $0.value) }, uniquingKeysWith: { _, b in b })

        var stage: [Int: SleepStage] = [:]
        var nights: Set<Date> = []
        for seg in raw.sleep where seg.stage != .inBed {
            if let night = Self.nightDay(of: seg, calendar: calendar) { nights.insert(night) }
            guard seg.end > seg.start else { continue }
            for k in Self.key(seg.start)...Self.key(seg.end) {
                let m = Self.mid(k)
                guard m >= seg.start, m < seg.end else { continue }
                // Asleep wins over awake when two sources overlap.
                if let existing = stage[k], existing.isAsleep, !seg.stage.isAsleep { continue }
                // A named stage wins over plain "asleep", whichever source wrote last.
                if let existing = stage[k], existing.isAsleep, existing != .unspecified, seg.stage == .unspecified { continue }
                stage[k] = seg.stage
            }
        }
        self.stage = stage
        nightsWithData = nights
        var daySleep: [Date: Double] = [:]
        var current: (day: Date, end: Date)?
        for seg in raw.sleep.filter({ $0.stage.isAsleep && $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if Self.nightDay(of: seg, calendar: calendar) == nil {
                let day = Self.wakeDay(for: seg.start, calendar: calendar)
                if current?.day != day { current = (day, max(seg.start, current?.end ?? seg.start)) }
            } else if let last = current, seg.start > last.end.addingTimeInterval(Self.sameSleep) {
                current = nil
            }
            // A sleep recorded in stages goes on past 6 PM, where its later stages would count as the next night's.
            guard let last = current else { continue }
            // Two sources can overlap, so only the time after what is already counted is added.
            daySleep[last.day, default: 0] += max(0, seg.end.timeIntervalSince(max(seg.start, last.end)) / 60)
            current?.end = max(last.end, seg.end)
        }
        self.daySleep = daySleep

        var workout: Set<Int> = [], settling: Set<Int> = []
        for w in raw.workouts where w.end > w.start {
            for k in Self.key(w.start)...Self.key(w.end) { workout.insert(k) }
            let end = w.end.addingTimeInterval(tuning.cooldownMin * 60)
            for k in Self.key(w.end)...Self.key(end) { settling.insert(k) }
        }
        self.workout = workout
        self.settling = settling.subtracting(workout)
    }
}

/// Several apps can write the same sleep to Apple Health. This makes one set of it, so nothing is counted twice.
nonisolated enum SleepSources {
    /// Decided day by day. Where the Apple Watch recorded the night, only the watch counts, naps included. Where it did
    /// not (it was charging, or it only saw a nap), the other sources stay, less the time the watch covers itself.
    /// A day on which no source has a night is judged by all its sleep, so sleeping by day is not counted twice either.
    static func merged(watch: [SleepSegment], others: [SleepSegment], calendar: Calendar) -> [SleepSegment] {
        func day(_ seg: SleepSegment) -> Date { RawIndex.wakeDay(for: seg.start, calendar: calendar) }
        let watchDays = Dictionary(grouping: watch, by: day)
        var out = watch
        for (day, segments) in Dictionary(grouping: others, by: day) {
            guard let seen = watchDays[day] else { out += segments; continue }
            func isNight(_ seg: SleepSegment) -> Bool { RawIndex.nightDay(of: seg, calendar: calendar) != nil }
            let anyNight = (seen + segments).contains(where: isNight)
            func main(_ all: [SleepSegment]) -> [SleepSegment] { asleep(anyNight ? all.filter(isNight) : all) }
            let recorded = minutes(main(seen))
            // Time in bed or awake alone says nothing about a night, so then only sleep is taken out of the others.
            let covered = recorded > 0 ? Engine.resolved(seen) : asleep(seen)
            // A watch put on for a morning nap has a "night" too. It missed the real one when another source has more
            // sleep the watch knows nothing of than the watch recorded, and more than the two have in common.
            let theirs = main(segments), missed = minutes(without(covered, in: theirs))
            guard missed > max(recorded, minutes(theirs) - missed) else { continue }
            for seg in segments {
                let left = without(covered, in: [seg])
                // Cut in the afternoon, a sleep that ran past noon would lose its end, because what is left there no longer
                // begins at night. It stays whole; the sleep score lays the two sources over each other.
                out += isNight(seg) && !left.allSatisfy(isNight) ? [seg] : left
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    private static func asleep(_ segments: [SleepSegment]) -> [SleepSegment] { Engine.resolved(segments.filter(\.stage.isAsleep)) }
    private static func minutes(_ segments: [SleepSegment]) -> Double { segments.reduce(0) { $0 + $1.minutes } }

    /// `segments` with the stretches in `covered` (in order, not overlapping) cut out. Time in bed is left whole: no formula reads it.
    private static func without(_ covered: [SleepSegment], in segments: [SleepSegment]) -> [SleepSegment] {
        segments.flatMap { seg -> [SleepSegment] in
            guard seg.stage != .inBed else { return [seg] }
            var left: [SleepSegment] = [], from = seg.start
            for c in covered where c.end > from && c.start < seg.end {
                if c.start > from { left.append(SleepSegment(start: from, end: c.start, stage: seg.stage)) }
                from = c.end
            }
            if from < seg.end { left.append(SleepSegment(start: from, end: seg.end, stage: seg.stage)) }
            return left
        }
    }
}

nonisolated struct EngineOutput: Sendable {
    var baselines: Baselines
    var days: [DayResult]
}

/// The formulas. Plain Swift: no Apple Health and no UI, so every rule here is unit-testable.
nonisolated enum Engine {

    // MARK: - Whole history

    static func run(raw: RawData, tuning t: Tuning, now: Date, calendar cal: Calendar) -> EngineOutput {
        let idx = RawIndex(raw, tuning: t, calendar: cal)
        var days: [Date] = []
        var d = cal.startOfDay(for: raw.from)
        while d <= now {
            days.append(d)
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }

        var base = Baselines()
        measureBody(&base, idx: idx, days: days, t: t, cal: cal)

        // Pass 1 with neutral drain, to learn how much a typical day takes off.
        let first = simulate(days: days, idx: idx, base: base, t: t, now: now, cal: cal)
        // Only days that had readings: an empty day's drain is the app's own guess, and learning from it
        // made a new watch's first days drain far too fast.
        let fullDays = first.filter { !$0.isToday && $0.lastIndex >= 280 && $0.hasReadings }
        if fullDays.count >= 3, let typical = fullDays.map(\.totalDrain).median, typical > 5 {
            base.drainScale = (t.targetDailyDrain / typical).clamped(0.6, 1.8)
        }

        let results = simulate(days: days, idx: idx, base: base, t: t, now: now, cal: cal)
        measureUsual(&base, results: results, raw: raw)
        return EngineOutput(baselines: base, days: results)
    }

    /// Works out today again and leaves every earlier day and the baselines as they were. This is the
    /// frequent refresh: about a hundredth of the work of `run`. Nil when `previous` does not end on today,
    /// which means a full `run` is needed.
    static func updateToday(raw: RawData, tuning t: Tuning, now: Date, calendar cal: Calendar, previous: EngineOutput) -> EngineOutput? {
        guard let last = previous.days.last, last.day == cal.startOfDay(for: now) else { return nil }
        let idx = RawIndex(raw, tuning: t, calendar: cal)
        let earlier = Array(previous.days.dropLast())
        var today = computeDay(day: last.day, idx: idx, base: previous.baselines, t: t, startLevel: earlier.last?.batteryNow ?? 60,
                               priorBeds: earlier.compactMap { $0.sleep?.bedRelMin }, now: now, cal: cal)
        today.batteryKnown = known(today, after: earlier.last)
        return EngineOutput(baselines: previous.baselines, days: earlier + [today])
    }

    /// Whether a day's battery means anything. Today is given the benefit of yesterday's readings, so the first
    /// minutes after midnight are not called unknown.
    private static func known(_ day: DayResult, after previous: DayResult?) -> Bool {
        day.hasReadings || (day.isToday && previous?.hasReadings == true)
    }

    private static func simulate(days: [Date], idx: RawIndex, base: Baselines, t: Tuning, now: Date, cal: Calendar) -> [DayResult] {
        var level = 60.0
        var priorBeds: [Double] = []
        var out: [DayResult] = []
        out.reserveCapacity(days.count)
        for day in days {
            var r = computeDay(day: day, idx: idx, base: base, t: t, startLevel: level, priorBeds: priorBeds, now: now, cal: cal)
            r.batteryKnown = known(r, after: out.last)
            level = r.batteryNow
            if let s = r.sleep { priorBeds.append(s.bedRelMin) }
            out.append(r)
        }
        return out
    }

    // MARK: - Baselines

    /// Sleeping and still heart rate, HRV, and typical bed and wake times, from whatever history is loaded.
    private static func measureBody(_ base: inout Baselines, idx: RawIndex, days: [Date], t: Tuning, cal: Calendar) {
        var sleeping: [Double] = []
        var stillByDay: [Date: [(hour: Int, hr: Double)]] = [:]
        func quiet(_ k: Int) -> Bool {
            idx.stage[k] == nil && !idx.workout.contains(k) && !idx.settling.contains(k) && (idx.steps[k] ?? 0) < 10 && (idx.energy[k] ?? 0) < 3
        }
        for (k, b) in idx.hr {
            if let s = idx.stage[k], s.isAsleep {
                sleeping.append(b.avg)
            } else if quiet(k) {
                let hour = cal.component(.hour, from: b.start)
                if hour >= 8, hour < 22 { stillByDay[cal.startOfDay(for: b.start), default: []].append((hour, b.avg)) }
            }
        }
        if sleeping.count >= 24, let m = sleeping.median { base.sleepHR = m }

        // One figure a day, then the middle of the days. Pooling every block let a day spent sitting
        // count several times over a day spent out.
        func daily(least: Int, _ keep: (Int) -> Bool) -> [Double] {
            stillByDay.values.compactMap { day in
                let values = day.filter { keep($0.hour) }.map(\.hr)
                return values.count >= least ? values.median : nil
            }
        }
        let all = stillByDay.values.flatMap { $0.map(\.hr) }
        let perDay = daily(least: 6) { _ in true }
        if perDay.count >= 3, let m = perDay.median {
            base.stillHR = max(m, base.sleepHR + 4)
        } else if all.count >= 24, let m = all.median {
            // The first days of a history: every block together is better than another person's default.
            base.stillHR = max(m, base.sleepHR + 4)
        }
        base.stillBlocks = all.count
        let mornings = daily(least: 4) { $0 < 14 }, evenings = daily(least: 4) { $0 >= 14 }
        base.stillMorning = mornings.count >= 5 ? mornings.median.map { max($0, base.sleepHR + 4) } : nil
        base.stillEvening = evenings.count >= 5 ? evenings.median.map { max($0, base.sleepHR + 4) } : nil

        if idx.raw.hrv.count >= 5, let m = idx.raw.hrv.map(\.value).median { base.hrv = m }
        // The waking level: readings taken awake and still. Ten are enough to call it a usual.
        let waking = idx.raw.hrv.filter { $0.value > 0 && quiet(RawIndex.key($0.date)) }
        let hrvDays = Dictionary(grouping: waking) { cal.startOfDay(for: $0.date) }.values.compactMap { $0.count >= 2 ? $0.map(\.value).median : nil }
        base.dayHRV = waking.count < 10 ? nil : hrvDays.count >= 3 ? hrvDays.median : waking.map(\.value).median

        let nights = days.compactMap { computeSleep(day: $0, idx: idx, t: t, priorBeds: []) }
        base.nights = nights.count
        let staged = nights.filter { $0.deepMin > 0 && $0.asleepMin > 120 }
        if staged.count >= 5 { base.deepShare = staged.map { $0.deepMin / $0.asleepMin }.median }
        let hrvNights = nights.compactMap(\.hrv)
        if hrvNights.count >= 5 { base.nightHRV = hrvNights.median }
        if nights.count >= 3 {
            base.bedRelMin = nights.map(\.bedRelMin).median ?? base.bedRelMin
            base.wakeRelMin = nights.map(\.wakeRelMin).median ?? base.wakeRelMin
        }
    }

    /// The middle half of a set of days or nights: 25th to 75th percentile. Nil until there are five.
    static func usualRange(_ v: [Double]) -> UsualRange? {
        guard v.count >= 5, let lo = v.percentile(0.25), let hi = v.percentile(0.75) else { return nil }
        return UsualRange(lo: lo, hi: hi)
    }

    private static func measureUsual(_ base: inout Baselines, results: [DayResult], raw: RawData) {
        let past = results.filter { !$0.isToday }
        let range = usualRange
        base.usualWake = range(past.compactMap(\.wakeLevel))
        base.usualStress = range(past.compactMap { $0.stressAvg.map(Double.init) })
        base.usualSleep = range(past.compactMap { $0.sleep.map { Double($0.score) } })
        base.usualSteps = range(past.filter { $0.steps > 0 }.map(\.steps))
        base.usualRHR = range(raw.rhr.map(\.value))
        base.usualResp = range(past.compactMap { $0.sleep?.resp })
        base.usualHRV = range(past.compactMap(\.vitals.hrv))
        base.usualSpO2 = range(past.compactMap(\.vitals.spo2))
        base.usualWristTemp = range(past.compactMap(\.vitals.wristTemp))
    }

    /// The overnight numbers for one night. Resting heart rate is Apple's when it has been written;
    /// until then the average heart rate while asleep stands in, marked as an estimate.
    static func vitals(sleep: SleepResult?, appleRHR: Double?, wristTemp: Double?) -> NightVitals {
        var v = NightVitals(resp: sleep?.resp, restingHR: appleRHR, hrv: sleep?.hrv,
                            spo2: sleep?.spo2Points.map(\.value).mean, wristTemp: wristTemp)
        if appleRHR == nil, let sleeping = sleep?.sleepingHR {
            v.restingHR = sleeping
            v.restingIsEstimate = true
        }
        return v
    }

    // MARK: - One day

    static func computeDay(day: Date, idx: RawIndex, base: Baselines, t: Tuning, startLevel: Double,
                           priorBeds: [Double], now: Date, cal: Calendar) -> DayResult {
        let dayEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
        let n = Int(dayEnd.timeIntervalSince(day) / RawIndex.blockSeconds)
        var r = DayResult(day: day, isToday: now < dayEnd, blocks: [], lastIndex: -1,
                          batteryStart: startLevel, batteryNow: startLevel, batteryLow: startLevel)
        r.blocks.reserveCapacity(n)

        // A night with no sleep data at all is replaced by the typical night.
        var estimated: [Range<Date>] = []
        func typicalNight(wakeDay: Date) -> Range<Date>? {
            guard base.nights >= 3, !idx.nightsWithData.contains(wakeDay) else { return nil }
            let bed = wakeDay.addingTimeInterval(base.bedRelMin * 60)
            let wake = wakeDay.addingTimeInterval(base.wakeRelMin * 60)
            // Only once the night is clearly over, so an evening still in progress is not guessed.
            guard wake > bed, now > wake.addingTimeInterval(3 * 3600) else { return nil }
            // Hours of sleep after noon are no nap: they were that day's sleep, and nothing is missing.
            guard (idx.daySleep[wakeDay] ?? 0) < t.nightGapMin else { return nil }
            return bed..<wake
        }
        let guessed = typicalNight(wakeDay: day)
        if let guessed { estimated.append(guessed); r.nightEstimated = true }
        if let night = typicalNight(wakeDay: dayEnd) { estimated.append(night) }

        // The night is scored first: how restoring it was sets how much of its sleep charges the battery.
        r.sleep = computeSleep(day: day, idx: idx, t: t, priorBeds: priorBeds, base: base)
        let night = r.sleep.map { ($0.bedtime..<$0.wake, $0.chargeFactor) }

        var level = startLevel
        var projected: Double?
        let tonightBed = dayEnd.addingTimeInterval(base.bedRelMin * 60)
        let awakeBlocks = max(60, (1440 - (base.wakeRelMin - base.bedRelMin)) / 5)
        let typicalDrain = t.targetDailyDrain / awakeBlocks
        var prevStress: Double?
        var cooldown = 0
        var stressBlocks: [(value: Double, at: Date)] = []
        var hourMin = [Double?](repeating: nil, count: 24), hourMax = [Double?](repeating: nil, count: 24)
        // The last sleep before 2 PM, and the last that belongs to the night: a nap at 1 PM is not when you woke.
        var lastSleepIndex: Int?, lastNightIndex: Int?
        let nightEnd = r.sleep.map { ($0.wake, $0.asleepMin) } ?? guessed.map { ($0.upperBound, $0.upperBound.timeIntervalSince($0.lowerBound) / 60) }
        let woke = nightEnd.map { wakingTime(from: $0.0, asleepMin: $0.1, day: day, idx: idx, base: base, t: t) }
        // The latest still block that had a real reading. A watch at rest often skips a 5-minute block,
        // so that reading stands in for the next `carryBlocks` blocks instead of counting them as "watch off".
        var lastStill: (index: Int, hr: Double)?
        // Calm still blocks in a row. Rest recharges only once the run is long enough to be a real rest, so a
        // calm minute here and there in an ordinary day does not add up to a charge.
        var calmRun = 0
        // The HRV readings taken so far while still, newest last.
        var recentHRV: [(index: Int, value: Double)] = []

        for i in 0..<n {
            let start = day.addingTimeInterval(Double(i) * RawIndex.blockSeconds)
            if start >= now {
                // Forecast: the rest of the day at your typical awake drain, then charging from your usual bedtime.
                var p = projected ?? level
                if start >= tonightBed {
                    p += (100 - p) * t.sleepRate
                } else {
                    p -= typicalDrain * max(0.15, min(1, p / t.slowBelow))
                    r.forecastBedtime = p.clamped(1, 100)
                }
                p = p.clamped(1, 100)
                projected = p
                r.blocks.append(Block(start: start, kind: .future, battery: p))
                continue
            }
            let k = RawIndex.key(start)
            let bucket = idx.hr[k]
            let steps = idx.steps[k] ?? 0, kcal = idx.energy[k] ?? 0
            var b = Block(start: start, kind: .noData, hr: bucket?.avg, steps: steps, kcal: kcal, battery: level)
            let mid = start.addingTimeInterval(RawIndex.blockSeconds / 2)
            let hour = min(23, cal.component(.hour, from: start))
            r.steps += steps
            r.stepsHourly[hour] += steps
            if let bucket {
                hourMin[hour] = min(hourMin[hour] ?? bucket.min, bucket.min)
                hourMax[hour] = max(hourMax[hour] ?? bucket.max, bucket.max)
            }

            var stage = idx.stage[k]
            if bucket != nil || stage?.isAsleep == true { r.hasReadings = true }
            if stage == nil, estimated.contains(where: { $0.contains(mid) }) {
                stage = .unspecified
                b.estimated = true
            }
            let slow = max(0.15, min(1, level / t.slowBelow))
            var delta = 0.0

            if let stage, stage.isAsleep {
                b.kind = .sleep
                b.stage = stage
                let weight: Double = switch stage {
                case .deep: t.deepWeight
                case .rem: t.remWeight
                case .core: t.coreWeight
                default: 1
                }
                // A raised heart rate in light sleep is a restless stretch. In REM and deep sleep it is normal
                // (REM runs above the night's middle), so those are left alone.
                let light = stage == .core || stage == .unspecified
                let restless = light && (bucket?.avg ?? 0) > base.sleepHR + 8 ? 0.7 : 1.0
                let quality = night.map { $0.0.contains(mid) ? $0.1 : 1 } ?? 1
                delta = (100 - level) * t.sleepRate * weight * restless * quality
                r.chargedSleep += delta
                prevStress = nil
                lastStill = nil
                recentHRV.removeAll()
                cooldown = 0
                calmRun = 0
                // Only morning sleep sets the wake level; sleep after 2 PM belongs to tomorrow's night.
                if i < n * 7 / 12 {
                    lastSleepIndex = i
                    if let woke, start < woke { lastNightIndex = i }
                }
            } else if idx.workout.contains(k) || steps >= t.activitySteps || kcal >= t.activityKcal {
                b.kind = .activity
                delta = -(t.activityDrain + t.kcalDrain * kcal) * base.drainScale * slow
                r.drainedActivity -= delta
                r.activityMin += 5
                calmRun = 0
                prevStress = nil
                lastStill = nil
                cooldown = max(0, Int(t.settleBlocks))
            } else if cooldown > 0 || idx.settling.contains(k) {
                // Just after moving or a workout: heart rate is still settling, so it is not scored as stress,
                // and it costs what sitting costs, not what exercise does.
                cooldown = max(0, cooldown - 1)
                calmRun = 0
                b.kind = .activity
                delta = -t.idleDrain * base.drainScale * slow
                r.drainedIdle -= delta
                r.activityMin += 5
                prevStress = nil
                lastStill = nil
            } else if let hr = bucket?.avg ?? lastStill.flatMap({ i - $0.index <= Int(t.carryBlocks) ? $0.hr : nil }) {
                if let measured = bucket?.avg { lastStill = (i, measured) }
                b.kind = .still
                b.stage = stage
                // An HRV reading counts for the block it lands in and the next few, fading as it ages.
                // One reading is noisy, so the middle of the last three (within 90 minutes) stands for it.
                if let reading = idx.hrv[k] { recentHRV.append((i, reading)) }
                var hrv: Double?, fresh = 0.0
                if let latest = recentHRV.last {
                    let age = Double(i - latest.index) * 5
                    if age < t.hrvMinutes {
                        fresh = 1 - age / max(5, t.hrvMinutes)
                        hrv = recentHRV.suffix(3).filter { latest.index - $0.index <= 18 }.map(\.value).median
                    }
                }
                var s = stress(hr: hr, hrv: hrv, freshness: fresh, still: hour < 14 ? base.stillMorning : base.stillEvening, base: base, t: t)
                // Calm is judged on the block itself, before smoothing, so a calm moment does not carry over into the next.
                let calmNow = s < t.restBelow
                if let prevStress { s = prevStress + t.smoothing * (s - prevStress) }
                b.stress = s
                prevStress = s
                stressBlocks.append((s, start))
                switch t.zone(s) {
                case .low: r.lowMin += 5
                case .medium: r.medMin += 5
                case .high: r.highMin += 5
                }
                if calmNow, s < t.restBelow {
                    calmRun += 1
                    if Double(calmRun) >= t.restBlocks {
                        // The calmer, the faster: half the rate at the edge of calm, the full rate at its deepest.
                        delta = (100 - level) * t.restRate * (0.5 + 0.5 * (1 - s / t.restBelow))
                        r.chargedRest += delta
                        r.restMin += 5
                        b.resting = true
                    }
                } else {
                    calmRun = 0
                    let idle = t.idleDrain * base.drainScale * slow
                    let strain = t.stressDrain * s / 100 * base.drainScale * slow
                    delta = -(idle + strain)
                    r.drainedIdle += idle
                    r.drainedStress += strain
                }
            } else {
                // Watch off or no reading: assume an ordinary awake block.
                delta = -t.idleDrain * 1.6 * base.drainScale * slow
                r.drainedIdle -= delta
                calmRun = 0
                prevStress = nil
            }

            level = (level + delta).clamped(1, 100)
            b.battery = level
            r.batteryLow = min(r.batteryLow, level)
            r.lastIndex = i
            r.blocks.append(b)
        }

        r.batteryNow = level
        // A finished day with no heart rate and no sleep says nothing about energy, so it leaves the battery
        // where it was. Without this, the empty days before a new watch's first reading drained it to the floor.
        if !r.hasReadings, !r.isToday {
            r.batteryNow = startLevel
            r.batteryLow = startLevel
            // The curve and the sums say the same: level, with nothing charged or drained.
            for i in r.blocks.indices { r.blocks[i].battery = startLevel }
            (r.drainedIdle, r.drainedStress, r.drainedActivity, r.chargedSleep, r.chargedRest, r.restMin) = (0, 0, 0, 0, 0, 0)
        }
        // A waking level from a guessed night on an empty day is not a reading, so it stays out of "your usual".
        if let i = lastNightIndex ?? lastSleepIndex, r.hasReadings || r.isToday {
            r.wakeLevel = r.blocks[i].battery
            r.wokeAt = r.blocks[i].start
        }
        r.hrHourly = (0..<24).map { h in
            guard let lo = hourMin[h], let hi = hourMax[h] else { return nil }
            return HourRange(min: lo, max: hi)
        }
        r.hrMin = hourMin.compactMap { $0 }.min()
        r.hrMax = hourMax.compactMap { $0 }.max()

        if let last = stressBlocks.last {
            r.stressNow = Int(last.value.rounded())
            r.stressNowAt = last.at
            let values = stressBlocks.map(\.value)
            r.stressAvg = values.mean.map { Int($0.rounded()) }
            r.stressLo = values.min().map { Int($0.rounded()) }
            if let peak = stressBlocks.max(by: { $0.value < $1.value }) {
                r.stressHi = Int(peak.value.rounded())
                r.stressHiAt = peak.at
            }
        }

        let limit = min(now, dayEnd)
        if r.isToday, let latest = idx.raw.latestHR, latest.date >= day {
            r.hrLatest = latest
        } else if let lastBlock = r.blocks.last(where: { $0.hr != nil }), let hr = lastBlock.hr {
            r.hrLatest = PointSample(date: lastBlock.start, value: hr)
        }
        r.rhr = idx.raw.rhr.last(where: { $0.date >= day && $0.date < dayEnd })?.value
        r.lastHRV = idx.raw.hrv.last(where: { $0.date >= day && $0.date < limit })
        r.weight = idx.raw.weight.last(where: { $0.date < dayEnd })?.value
        r.pressure = idx.raw.pressure.filter { $0.date >= day && $0.date < limit }
        r.pressureAsleep = r.pressure.filter { idx.stage[RawIndex.key($0.date)]?.isAsleep == true }
        let temp = idx.raw.wristTemp.last(where: { $0.date >= day && $0.date < dayEnd })?.value
        r.vitals = vitals(sleep: r.sleep, appleRHR: r.rhr, wristTemp: temp)
        return r
    }

    // MARK: - Stress

    /// Two readings of the same thing, blended. From heart rate: 0 at your sleeping heart rate, `stressAtStill`
    /// at your usual still level for that part of the day (`still`, or the all-day `stillHR`), 100 at `stressSpan`
    /// beats above it. From HRV, when a reading is fresh: `stressAtStill` at your usual waking HRV, `hrvHalving`
    /// points more each time it halves, and as many fewer each time it doubles. HRV takes `hrvShare` of the score
    /// at the moment of the reading and less as it ages (`freshness`, 1 to 0). With no reading, or before a
    /// waking usual is known, heart rate decides alone.
    static func stress(hr: Double, hrv: Double?, freshness: Double = 1, still: Double? = nil, base: Baselines, t: Tuning) -> Double {
        let stillHR = still ?? base.stillHR
        var s: Double
        if hr <= stillHR {
            let span = max(4, stillHR - base.sleepHR)
            s = t.stressAtStill * max(0, (hr - base.sleepHR) / span)
        } else {
            s = t.stressAtStill + (100 - t.stressAtStill) * min(1, (hr - stillHR) / max(1, t.stressSpan))
        }
        if let hrv, hrv > 0, let usual = base.dayHRV, usual > 0 {
            let fromHRV = (t.stressAtStill - t.hrvHalving * log2(hrv / usual)).clamped(0, 100)
            let share = (t.hrvShare * freshness).clamped(0, 1)
            s = (1 - share) * s + share * fromHRV
        }
        return s.clamped(0, 100)
    }

    // MARK: - Sleep

    /// The main sleep that ends on `day`, scored on Apple's split: 50 duration, 30 bedtime, 20 interruptions.
    static func computeSleep(day: Date, idx: RawIndex, t: Tuning, priorBeds: [Double], base: Baselines? = nil) -> SleepResult? {
        let begins = RawIndex.nightWindow(day)
        // Two sources can describe the same night (a ring and an app, say). Laid over each other they are
        // resolved into one line of stages first, or the time asleep would be counted once per source.
        let window = resolved(idx.raw.sleep.filter { begins.contains($0.start) && $0.end > $0.start })
        let asleep = window.filter(\.stage.isAsleep).sorted { $0.start < $1.start }
        guard !asleep.isEmpty else { return nil }

        // Group into stretches separated by a long time awake (`nightGapMin`); the longest is the night, the rest
        // are naps. A shorter wake, even a long one, is an interruption inside the same night.
        var clusters: [[SleepSegment]] = [[asleep[0]]]
        var clusterEnd = asleep[0].end
        for seg in asleep.dropFirst() {
            if seg.start.timeIntervalSince(clusterEnd) > t.nightGapMin * 60 { clusters.append([seg]) } else { clusters[clusters.count - 1].append(seg) }
            clusterEnd = max(clusterEnd, seg.end)
        }
        func total(_ c: [SleepSegment]) -> Double { c.reduce(0) { $0 + $1.minutes } }
        guard let night = clusters.max(by: { total($0) < total($1) }) else { return nil }

        let bedtime = night[0].start
        let wake = night.map(\.end).max() ?? bedtime
        let asleepMin = total(night)
        let awakeMin = max(0, wake.timeIntervalSince(bedtime) / 60 - asleepMin)
        var wakeCount = 0
        var lastEnd = night[0].end
        for seg in night.dropFirst() {
            if seg.start.timeIntervalSince(lastEnd) >= 120 { wakeCount += 1 }
            lastEnd = max(lastEnd, seg.end)
        }
        func minutes(_ stage: SleepStage) -> Double { night.filter { $0.stage == stage }.reduce(0) { $0 + $1.minutes } }

        let bedRel = bedtime.timeIntervalSince(day) / 60
        let durationPts = Int(durationPoints(asleepMin: asleepMin, t: t).rounded())
        var bedtimePts = Int(SleepResult.bedtimeMax)
        let recent = Array(priorBeds.suffix(13))
        if recent.count >= 3, let usual = recent.median {
            let off = max(0, abs(bedRel - usual) - 15)
            bedtimePts = Int((SleepResult.bedtimeMax * max(0, 1 - off / max(1, t.bedtimeToleranceMin))).rounded())
        }
        // Seven tenths of the interruption points for time awake, three tenths for how often the night was broken.
        let awakePart = 0.7 * SleepResult.interruptionMax * max(0, 1 - awakeMin / max(1, t.interruptionFullMin))
        let brokenPart = 0.3 * SleepResult.interruptionMax * max(0, 1 - max(0, Double(wakeCount) - t.wakeUpsFree) / 4)
        let interruptionPts = Int((awakePart + brokenPart).rounded())

        var rates: [Double] = [], lows: [Double] = [], hrPoints: [PointSample] = []
        for k in RawIndex.key(bedtime)...RawIndex.key(wake) {
            guard let b = idx.hr[k] else { continue }
            hrPoints.append(PointSample(date: RawIndex.mid(k), value: b.avg))
            guard let stage = idx.stage[k], stage.isAsleep else { continue }
            rates.append(b.avg)
            lows.append(b.min)
        }
        func during(_ samples: [PointSample]) -> [PointSample] { samples.filter { $0.date >= bedtime && $0.date <= wake } }
        let shown = window.filter { $0.stage != .inBed && $0.start >= bedtime && $0.start < wake }.sorted { $0.start < $1.start }

        var result = SleepResult(
            bedtime: bedtime, wake: wake, asleepMin: asleepMin, awakeMin: awakeMin,
            remMin: minutes(.rem), coreMin: minutes(.core) + minutes(.unspecified), deepMin: minutes(.deep),
            wakeCount: wakeCount, durationPts: durationPts, bedtimePts: bedtimePts, interruptionPts: interruptionPts,
            segments: shown, sleepingHR: rates.mean, lowestHR: lows.min(),
            resp: during(idx.raw.resp).map(\.value).mean,
            hrv: during(idx.raw.hrv).map(\.value).mean,
            bedRelMin: bedRel, wakeRelMin: wake.timeIntervalSince(day) / 60)
        result.usualBedRelMin = recent.count >= 3 ? recent.median : nil
        let staged = result.deepMin + result.remMin > 0
        result.restorePts = Int(restorePoints(deepShare: staged ? result.deepMin / max(1, asleepMin) : nil, hrv: result.hrv,
                                              sleepingHR: result.sleepingHR, base: base).rounded())
        result.hrPoints = hrPoints
        result.hrvPoints = during(idx.raw.hrv)
        result.respPoints = during(idx.raw.resp)
        result.spo2Points = during(idx.raw.spo2)
        return result
    }

    /// When you woke for good, given the end of the night's longest stretch (or of the guessed night) and the minutes
    /// asleep in it. Falling asleep again within the hour is still that sleep, which also follows a day sleeper past noon.
    /// After a longer time awake, sleep is the rest of the night when it begins before your usual morning, or before noon
    /// and is long for a nap: half as long as the night was, or `nightGapMin`. Anything else is a nap.
    private static func wakingTime(from nightEnd: Date, asleepMin: Double, day: Date, idx: RawIndex, base: Baselines, t: Tuning) -> Date {
        let noon = RawIndex.nightWindow(day).upperBound
        // Someone who always sleeps in two parts has a usual wake time in the middle of the night, so not before the default.
        let morning = min(noon, day.addingTimeInterval(max(base.wakeRelMin, Baselines().wakeRelMin) * 60))
        var stretches = [(start: nightEnd, end: nightEnd, asleep: 0.0)]
        // 15 hours is far enough on the day the clocks go back, which has 25; the caller has its own limit.
        // Only sleep joins two stretches: a tracker may write "awake" for hours between the night and a nap.
        let after = idx.raw.sleep.filter { $0.end > nightEnd && $0.start < day.addingTimeInterval(15 * 3600) }
        for seg in resolved(after) where seg.stage.isAsleep {
            if seg.start > stretches[stretches.count - 1].end.addingTimeInterval(RawIndex.sameSleep) { stretches.append((seg.start, seg.start, 0)) }
            stretches[stretches.count - 1].end = max(stretches[stretches.count - 1].end, seg.end)
            stretches[stretches.count - 1].asleep += seg.minutes
        }
        let long = min(t.nightGapMin, asleepMin / 2)
        let last = stretches.last { $0.start <= nightEnd || $0.start < morning || ($0.start < noon && $0.asleep >= long) }
        return last?.end ?? nightEnd
    }

    /// Up to 20 points for how restoring the night was, against your own usual: ten for the share of it in deep sleep,
    /// five for overnight HRV, five for sleeping heart rate. A part with nothing to judge by gives half its points.
    static func restorePoints(deepShare: Double?, hrv: Double?, sleepingHR: Double?, base: Baselines?) -> Double {
        func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
        // A usual deep share around 13% when there is no history yet: the middle of what adults typically get.
        let deep = deepShare.map { 10 * clamp(($0 / (base?.deepShare ?? 0.13) - 0.4) / 0.6) } ?? 5
        let hrvPart = hrv.flatMap { h in base?.nightHRV.map { 5 * clamp((h / $0 - 0.75) / 0.25) } } ?? 2.5
        let hrPart = sleepingHR.flatMap { h in base.map { 5 * clamp(1 - (h - $0.sleepHR) / 8) } } ?? 2.5
        return deep + hrvPart + hrPart
    }

    /// Up to 40 points for time asleep. In proportion to the goal down to `shortNightHours`; under that it falls
    /// away faster, reaching nothing at `sleepFloorHours`, so a four-hour night is not scored as half a night.
    static func durationPoints(asleepMin: Double, t: Tuning) -> Double {
        let goal = max(60, t.sleepGoalHours * 60), knee = min(goal, t.shortNightHours * 60), floor = min(knee - 30, t.sleepFloorHours * 60)
        func plain(_ minutes: Double) -> Double { SleepResult.durationMax * min(1, minutes / goal) }
        if asleepMin >= knee { return plain(asleepMin) }
        return plain(knee) * max(0, (asleepMin - floor) / max(1, knee - floor))
    }

    /// One line of stages from segments that may overlap: at each moment the most detailed stage wins
    /// (deep, REM or core, then plain "asleep", then awake). Time in bed is left out. Segments that do not
    /// overlap come back as they were.
    static func resolved(_ segments: [SleepSegment]) -> [SleepSegment] {
        let used = segments.filter { $0.stage != .inBed && $0.end > $0.start }.sorted { $0.start < $1.start }
        var overlaps = false
        for (a, b) in zip(used, used.dropFirst()) where b.start < a.end { overlaps = true; break }
        guard overlaps else { return used }
        func rank(_ stage: SleepStage) -> Int { stage == .awake ? 2 : stage == .unspecified ? 1 : 0 }
        let cuts = Set(used.flatMap { [$0.start, $0.end] }).sorted()
        var out: [SleepSegment] = []
        for (start, end) in zip(cuts, cuts.dropFirst()) {
            guard let best = used.filter({ $0.start <= start && $0.end >= end }).min(by: { rank($0.stage) < rank($1.stage) }) else { continue }
            if let last = out.last, last.stage == best.stage, last.end == start {
                out[out.count - 1].end = end
            } else {
                out.append(SleepSegment(start: start, end: end, stage: best.stage))
            }
        }
        return out
    }

    /// A word for one part of the sleep score, from the share of its points it earned. The parts have
    /// different maximums (50, 30, 20), so the points themselves are hard to compare.
    static func partLabel(points: Int, max: Int) -> String {
        let share = max > 0 ? Double(points) / Double(max) : 0
        switch share {
        case 0.9...: return "Excellent"
        case 0.7...: return "Good"
        case 0.5...: return "Fair"
        default: return "Poor"
        }
    }

    static func batteryLabel(_ level: Double) -> String {
        switch level {
        case 80...: "Charged"
        case 55...: "Steady"
        case 30...: "Getting low"
        default: "Running low"
        }
    }
}
