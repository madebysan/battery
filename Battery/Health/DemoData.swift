import Foundation

/// A generated history in the same shape Apple Health returns, so the whole app runs in the
/// Simulator (where Apple Health is empty). Every value here is invented.
enum DemoData {

    struct Random {
        private var state: UInt64
        init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + next() * (hi - lo) }
        mutating func chance(_ p: Double) -> Bool { next() < p }
    }

    /// Invented people whose data reaches Apple Health in different shapes, so every page can be checked against
    /// more than an Apple Watch worn all day. `-Persona <name>` picks one at launch; tests run all of them.
    enum Persona: String, CaseIterable, Sendable {
        /// An Apple Watch worn day and night: the original demo person.
        case watch
        /// A ring: heart rate and HRV only while asleep, steps from the phone, no workouts or wrist temperature.
        case ringOnly
        /// A watch plus a second app that also writes each night as one plain "asleep" stretch.
        case twoSleepSources
        /// A tracker that writes sleep with no stages.
        case unstagedSleep
        /// Someone who sleeps through the day and is up at night.
        case daySleeper
        /// A new watch: only the last four days have any data.
        case firstWeek
        /// No wearable at all: steps from the phone and the odd weight entry.
        case phoneOnly
        /// A blood pressure band that sends Apple Health one value a day, stamped noon, a day late.
        case dailyPressure
        /// Just woken: the watch has not handed last night to the phone yet. The clock is held at 8:15 AM.
        case nightPending

        static var requested: Persona {
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "-Persona"), i + 1 < args.count else { return .watch }
            return Persona(rawValue: args[i + 1]) ?? .watch
        }
    }

    static func make(days: Int = 62, now: Date = .now, calendar cal: Calendar = .current, persona: Persona) -> RawData {
        let shift: TimeInterval = 12 * 3600
        let morning = cal.date(bySettingHour: 8, minute: 15, second: 0, of: now) ?? now
        var raw = make(days: days, now: persona == .daySleeper ? now.addingTimeInterval(shift) : persona == .nightPending ? morning : now, calendar: cal)
        func asleep(_ date: Date) -> Bool { raw.sleep.contains { $0.stage.isAsleep && $0.start <= date && date < $0.end } }
        switch persona {
        case .watch:
            break
        case .nightPending:
            // Nothing from the watch since late yesterday evening; the phone's own steps keep coming.
            let cut = cal.startOfDay(for: morning).addingTimeInterval(-3600)
            raw.sleep = raw.sleep.filter { $0.end <= cut }
            raw.hr = raw.hr.filter { $0.start < cut }
            raw.hrv = raw.hrv.filter { $0.date < cut }
            (raw.rhr, raw.resp, raw.spo2) = (raw.rhr.filter { $0.date < cut }, raw.resp.filter { $0.date < cut }, raw.spo2.filter { $0.date < cut })
            raw.wristTemp = raw.wristTemp.filter { $0.date < cut }
            raw.latestHR = raw.hr.last.map { PointSample(date: $0.start, value: $0.avg.rounded()) }
        case .ringOnly:
            raw.hr = raw.hr.filter { asleep($0.start.addingTimeInterval(150)) }
            raw.hrv = raw.hrv.filter { asleep($0.date) }
            raw.latestHR = raw.hr.last.map { PointSample(date: $0.start, value: $0.avg.rounded()) }
            raw.workouts = []
            raw.energy = []
            raw.wristTemp = []
            raw.pressure = []
        case .twoSleepSources:
            // The second source sees each night as one stretch, starting a little early and ending a little late.
            let nights = Dictionary(grouping: raw.sleep) { RawIndex.wakeDay(for: $0.start, calendar: cal) }
            for (_, night) in nights {
                guard let bed = night.map(\.start).min(), let wake = night.map(\.end).max() else { continue }
                raw.sleep.append(SleepSegment(start: bed.addingTimeInterval(-600), end: min(now, wake.addingTimeInterval(300)), stage: .unspecified))
            }
            raw.sleep = raw.sleep.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        case .unstagedSleep:
            raw.sleep = raw.sleep.map { SleepSegment(start: $0.start, end: $0.end, stage: $0.stage == .awake ? .awake : .unspecified) }
            raw.wristTemp = []
        case .daySleeper:
            // The same person, twelve hours round: generated half a day ahead, then moved back.
            func back(_ d: Date) -> Date { d.addingTimeInterval(-shift) }
            raw.hr = raw.hr.map { HRBucket(start: back($0.start), avg: $0.avg, min: $0.min, max: $0.max) }
            raw.steps = raw.steps.map { QtyBucket(start: back($0.start), value: $0.value) }
            raw.energy = raw.energy.map { QtyBucket(start: back($0.start), value: $0.value) }
            raw.sleep = raw.sleep.map { SleepSegment(start: back($0.start), end: back($0.end), stage: $0.stage) }
            raw.workouts = raw.workouts.map { WorkoutSpan(start: back($0.start), end: back($0.end)) }
            raw.pressure = raw.pressure.map { PressureReading(date: back($0.date), systolic: $0.systolic, diastolic: $0.diastolic) }
            func moved(_ samples: [PointSample]) -> [PointSample] { samples.map { PointSample(date: back($0.date), value: $0.value) } }
            (raw.hrv, raw.rhr, raw.resp, raw.spo2) = (moved(raw.hrv), moved(raw.rhr), moved(raw.resp), moved(raw.spo2))
            (raw.wristTemp, raw.weight) = (moved(raw.wristTemp), moved(raw.weight))
            raw.latestHR = raw.latestHR.map { PointSample(date: back($0.date), value: $0.value) }
            raw.from = cal.startOfDay(for: back(raw.from))
            raw.to = now
        case .firstWeek:
            let start = cal.startOfDay(for: now.addingTimeInterval(-3 * 86400))
            raw.hr = raw.hr.filter { $0.start >= start }
            raw.steps = raw.steps.filter { $0.start >= start }
            raw.energy = raw.energy.filter { $0.start >= start }
            raw.sleep = raw.sleep.filter { $0.start >= start }
            raw.workouts = raw.workouts.filter { $0.start >= start }
            raw.pressure = []
            func since(_ samples: [PointSample]) -> [PointSample] { samples.filter { $0.date >= start } }
            (raw.hrv, raw.rhr, raw.resp, raw.spo2) = (since(raw.hrv), since(raw.rhr), since(raw.resp), since(raw.spo2))
            (raw.wristTemp, raw.weight) = (since(raw.wristTemp), since(raw.weight))
        case .dailyPressure:
            let today = cal.startOfDay(for: now)
            let byDay = Dictionary(grouping: raw.pressure.filter { $0.date < today }) { cal.startOfDay(for: $0.date) }
            raw.pressure = byDay.compactMap { day, readings in
                readings.average.map { PressureReading(date: day.addingTimeInterval(12 * 3600), systolic: $0.systolic.rounded(), diastolic: $0.diastolic.rounded()) }
            }.sorted { $0.date < $1.date }
        case .phoneOnly:
            let weight = raw.weight, steps = raw.steps
            raw = RawData(from: raw.from, to: raw.to)
            raw.weight = weight
            raw.steps = steps.map { QtyBucket(start: $0.start, value: ($0.value * 0.6).rounded()) }
        }
        return raw
    }

    static func make(days: Int = 62, now: Date = .now, calendar cal: Calendar = .current) -> RawData {
        let today = cal.startOfDay(for: now)
        let first = cal.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        var raw = RawData(from: first, to: now)
        var weight = 173.6

        struct Night { var bed: Date; var wake: Date }
        var nights: [Date: Night] = [:]

        // Nights first, keyed by the day they end on, so each day knows both of its sleep stretches.
        for i in 0...days {
            guard let day = cal.date(byAdding: .day, value: i, to: first) else { continue }
            var rng = Random(seed: UInt64(1000 + i))
            let weekend = [1, 7].contains(cal.component(.weekday, from: day))
            let bed = day.addingTimeInterval(rng.range(-65, 50) * 60 + (weekend ? 35 * 60 : 0))
            let hours = (rng.range(6.1, 8.2) + (weekend ? 0.4 : 0)) - (i % 9 == 4 ? 1.3 : 0)
            let wake = bed.addingTimeInterval(hours * 3600)
            guard bed < now else { continue }
            nights[day] = Night(bed: bed, wake: wake)
            // Worked out from the day number, not the random stream, so the other invented values stay as they were.
            if wake < now { raw.wristTemp.append(PointSample(date: wake, value: 96.8 + 0.35 * sin(Double(i) * 1.7))) }

            // Stages: cycles of core, deep, core, REM, with the odd short wake.
            var t = bed, cycle = 0
            func add(_ stage: SleepStage, _ minutes: Double) {
                let end = min(wake, t.addingTimeInterval(minutes * 60))
                // Past "now" there is nothing more to invent. Jumping to the end of the night is what ends the
                // loop below; without it, generating demo data during an invented night never finished.
                guard end > t, t < now else { t = wake; return }
                raw.sleep.append(SleepSegment(start: t, end: min(end, now), stage: stage))
                t = end
            }
            while t < wake {
                let late = cycle >= 2
                add(.core, rng.range(16, 34))
                add(.deep, late ? rng.range(6, 16) : rng.range(26, 46))
                add(.core, rng.range(14, 28))
                add(.rem, late ? rng.range(24, 44) : rng.range(9, 20))
                if rng.chance(0.5) { add(.awake, rng.range(2, 9)) }
                cycle += 1
            }
            for _ in 0..<9 {
                let at = bed.addingTimeInterval(rng.range(0.05, 0.95) * hours * 3600)
                if at < now { raw.resp.append(PointSample(date: at, value: rng.range(13.6, 15.2))) }
            }
            for _ in 0..<7 {
                let at = bed.addingTimeInterval(rng.range(0.05, 0.95) * hours * 3600)
                if at < now { raw.spo2.append(PointSample(date: at, value: rng.range(94, 99).rounded())) }
            }
        }
        raw.resp.sort { $0.date < $1.date }
        raw.spo2.sort { $0.date < $1.date }

        for i in 0..<days {
            guard let day = cal.date(byAdding: .day, value: i, to: first),
                  let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            var rng = Random(seed: UInt64(7 + i * 31))
            let weekday = cal.component(.weekday, from: day)
            let weekend = weekday == 1 || weekday == 7
            let morning = nights[day], evening = nights[next]

            // The day's events, in hours from midnight.
            let gym: ClosedRange<Double>? = [2, 4, 7].contains(weekday) ? (weekend ? 10.0...10.9 : 17.5...18.3) : nil
            var walks: [ClosedRange<Double>] = [8.4...8.75, 12.6...12.9]
            if rng.chance(0.6) { walks.append(18.9...19.3) }
            if weekend { walks.append(15.0...15.8) }
            var tense: [(ClosedRange<Double>, Double)] = []
            if !weekend {
                tense.append((rng.range(9.5, 11)...rng.range(11.2, 12.2), rng.range(8, 18)))
                tense.append((13.6...rng.range(14.6, 15.6), rng.range(14, 30)))
            }
            if rng.chance(0.35) { tense.append((20.0...21.0, rng.range(8, 16))) }
            let calm: ClosedRange<Double>? = rng.chance(0.4) ? 16.0...16.5 : nil
            let offWrist: ClosedRange<Double>? = rng.chance(0.5) ? 21.6...22.2 : nil
            let dayBase = rng.range(63, 68)

            if let gym {
                raw.workouts.append(WorkoutSpan(start: day.addingTimeInterval(gym.lowerBound * 3600), end: day.addingTimeInterval(gym.upperBound * 3600)))
            }

            for b in 0..<288 {
                let start = day.addingTimeInterval(Double(b) * 300)
                guard start < now else { break }
                let mid = start.addingTimeInterval(150)
                let hour = Double(b) / 12
                let asleep = (morning.map { mid >= $0.bed && mid < $0.wake } ?? false) || (evening.map { mid >= $0.bed && mid < $0.wake } ?? false)

                var hr: Double
                if asleep {
                    hr = rng.range(49, 56)
                } else if let gym, gym.contains(hour) {
                    hr = rng.range(128, 152)
                    raw.energy.append(QtyBucket(start: start, value: rng.range(32, 48)))
                    raw.steps.append(QtyBucket(start: start, value: rng.range(120, 420)))
                } else if walks.contains(where: { $0.contains(hour) }) {
                    hr = rng.range(94, 112)
                    raw.steps.append(QtyBucket(start: start, value: rng.range(430, 610)))
                    raw.energy.append(QtyBucket(start: start, value: rng.range(18, 26)))
                } else {
                    if let offWrist, offWrist.contains(hour) { continue }
                    hr = dayBase + rng.range(-4, 5)
                    if let calm, calm.contains(hour) { hr = rng.range(53, 57) }
                    for (span, lift) in tense where span.contains(hour) { hr += lift + rng.range(-3, 3) }
                    if hour > 21.5 { hr -= 4 }
                    if rng.chance(0.45) { raw.steps.append(QtyBucket(start: start, value: rng.range(4, 38))) }
                    if rng.chance(0.3) { raw.energy.append(QtyBucket(start: start, value: rng.range(0.5, 2.5))) }
                }
                let spread = asleep ? 3.0 : 6.0
                raw.hr.append(HRBucket(start: start, avg: hr, min: hr - rng.range(1, spread), max: hr + rng.range(1, spread)))

                // HRV about every three hours, as an older Apple Watch records it.
                if b % 36 == 17 {
                    let stressed = tense.contains { $0.0.contains(hour) }
                    let value = asleep ? rng.range(48, 68) : stressed ? rng.range(26, 38) : rng.range(36, 52)
                    raw.hrv.append(PointSample(date: start.addingTimeInterval(rng.range(0, 240)), value: value))
                }
                // And about every half hour while awake and still, as an Apple Watch records it:
                // lower when the heart is working harder. No random draw, so the rest of the invented history is unchanged.
                if !asleep, hr < 90, b % 6 == 2, b % 36 != 17 {
                    let value = max(18, 44 - (hr - dayBase) * 1.1 + Double((b * 37) % 7) - 3)
                    raw.hrv.append(PointSample(date: start.addingTimeInterval(120), value: value))
                }
            }

            // Blood pressure about every two hours, lower overnight, as a wrist band would record it.
            for slot in 0..<12 {
                let at = day.addingTimeInterval((Double(slot) * 2 + rng.range(0.1, 0.9)) * 3600)
                guard at < now else { break }
                let asleep = (morning.map { at >= $0.bed && at < $0.wake } ?? false) || (evening.map { at >= $0.bed && at < $0.wake } ?? false)
                let hour = Double(slot) * 2
                let lift = tense.contains { $0.0.contains(hour) || $0.0.contains(hour + 1) } ? rng.range(4, 11) : 0
                raw.pressure.append(PressureReading(
                    date: at,
                    systolic: ((asleep ? rng.range(106, 116) : rng.range(115, 126)) + lift).rounded(),
                    diastolic: ((asleep ? rng.range(62, 70) : rng.range(70, 79)) + lift * 0.5).rounded()))
            }

            if let morning, morning.wake < now {
                raw.rhr.append(PointSample(date: morning.wake.addingTimeInterval(3600), value: rng.range(52.5, 57.5).rounded()))
            }
            if i % 4 == 1 {
                weight -= rng.range(-0.3, 0.6)
                raw.weight.append(PointSample(date: day.addingTimeInterval(7.2 * 3600), value: (weight * 10).rounded() / 10))
            }
        }

        // Blood pressure goes back further than everything else, for the page's Month and Year. Its own random
        // stream, so the rest of the invented history is unchanged. A few days have nothing, as with a band left off.
        var older: [PressureReading] = []
        for back in stride(from: 110, through: 1, by: -1) where back % 13 > 1 {
            guard let day = cal.date(byAdding: .day, value: -back, to: first) else { continue }
            var rng = Random(seed: UInt64(90_000 + back))
            let drift = 4 * sin(Double(back) / 17)
            for slot in 0..<12 where rng.chance(slot < 4 ? 0.9 : 0.6) {
                let asleep = slot < 4
                older.append(PressureReading(date: day.addingTimeInterval((Double(slot) * 2 + 1) * 3600),
                                             systolic: ((asleep ? rng.range(105, 116) : rng.range(114, 129)) + drift).rounded(),
                                             diastolic: ((asleep ? rng.range(62, 70) : rng.range(69, 79)) + drift / 2).rounded()))
            }
        }
        raw.pressure = older + raw.pressure

        if let last = raw.hr.last { raw.latestHR = PointSample(date: min(now, last.start.addingTimeInterval(180)), value: last.avg.rounded()) }
        return raw
    }
}
