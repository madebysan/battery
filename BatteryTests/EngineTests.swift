import Foundation
import Testing
@testable import battery

/// Synthetic days with known shapes, so each rule can be checked on its own.
struct Scenario {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    var days = 12
    var sleepHours: (Int) -> Double? = { _ in 7.5 }
    var bedHour: (Int) -> Double = { _ in 23.5 }
    /// Heart rate for an awake block, by day index and hour of day.
    var awakeHR: (Int, Double) -> Double = { _, _ in 66 }
    var workout: (Int) -> ClosedRange<Double>? = { _ in nil }

    var start: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 1))! }
    var now: Date { cal.date(byAdding: .day, value: days, to: start)!.addingTimeInterval(-60) }
    func day(_ i: Int) -> Date { cal.date(byAdding: .day, value: i, to: start)! }

    func raw() -> RawData {
        var raw = RawData(from: start, to: now)
        for i in 0..<days {
            let d = day(i)
            // The night that ends on day i started on the evening of day i - 1.
            var asleep: Range<Date>?
            if let hours = sleepHours(i) {
                let bed = d.addingTimeInterval((bedHour(i) - 24) * 3600)
                asleep = bed..<bed.addingTimeInterval(hours * 3600)
                raw.sleep.append(SleepSegment(start: bed, end: bed.addingTimeInterval(hours * 3600), stage: .core))
            }
            let next: Range<Date>? = sleepHours(i + 1).map {
                let bed = day(i + 1).addingTimeInterval((bedHour(i + 1) - 24) * 3600)
                return bed..<bed.addingTimeInterval($0 * 3600)
            }
            let gym = workout(i)
            if let gym {
                raw.workouts.append(WorkoutSpan(start: d.addingTimeInterval(gym.lowerBound * 3600), end: d.addingTimeInterval(gym.upperBound * 3600)))
            }
            for b in 0..<288 {
                let t = d.addingTimeInterval(Double(b) * 300), mid = t.addingTimeInterval(150)
                let hour = Double(b) / 12
                let sleeping = (asleep?.contains(mid) ?? false) || (next?.contains(mid) ?? false)
                let inGym = gym.map { $0.contains(hour) } ?? false
                let hr = sleeping ? 52.0 : inGym ? 140.0 : awakeHR(i, hour)
                raw.hr.append(HRBucket(start: t, avg: hr, min: hr - 2, max: hr + 2))
                if inGym { raw.energy.append(QtyBucket(start: t, value: 40)) }
            }
        }
        return raw
    }

    /// The scenarios sleep 7.5 hours, so the tests pin the goal there instead of following the app's default.
    static var tuning: Tuning {
        var t = Tuning()
        t.sleepGoalHours = 7.5
        return t
    }

    func run(_ tuning: Tuning = Scenario.tuning) -> EngineOutput {
        Engine.run(raw: raw(), tuning: tuning, now: now, calendar: cal)
    }
}

@Suite struct StressTests {
    let base = Baselines(sleepHR: 52, stillHR: 66, hrv: 45)
    let t = Tuning()

    @Test func usualStillHeartRateScoresTheAnchor() {
        #expect(Engine.stress(hr: 66, hrv: nil, base: base, t: t) == t.stressAtStill)
    }

    @Test func sleepingHeartRateScoresZero() {
        #expect(Engine.stress(hr: 52, hrv: nil, base: base, t: t) == 0)
    }

    @Test func wellAboveStillScoresFull() {
        #expect(Engine.stress(hr: 66 + t.stressSpan, hrv: nil, base: base, t: t) == 100)
    }

    @Test func hrvSharesTheScoreWithHeartRate() {
        var known = base
        known.dayHRV = 44
        let plain = Engine.stress(hr: 72, hrv: nil, base: known, t: t)
        #expect(Engine.stress(hr: 72, hrv: 25, base: known, t: t) > plain)
        #expect(Engine.stress(hr: 72, hrv: 70, base: known, t: t) < plain)
        // At your usual waking HRV and your usual still heart rate, both sides say the same.
        #expect(Engine.stress(hr: 66, hrv: 44, base: known, t: t) == t.stressAtStill)
        // HRV at half your usual reads 80 on its own; with heart rate at 30 and a 40% share, 50.
        #expect(Engine.stress(hr: 66, hrv: 22, base: known, t: t) == 50)
        // A reading that has half faded counts for half as much.
        #expect(Engine.stress(hr: 66, hrv: 22, freshness: 0.5, base: known, t: t) == 40)
        // Before a waking usual is known, heart rate decides alone.
        #expect(Engine.stress(hr: 72, hrv: 22, base: base, t: t) == Engine.stress(hr: 72, hrv: nil, base: base, t: t))
        // With the share set to nothing, it is the old heart-rate score.
        var off = t
        off.hrvShare = 0
        #expect(Engine.stress(hr: 72, hrv: 22, base: known, t: off) == plain)
    }

    @Test func aLowHRVReadingLiftsItsBlockAndFadesOverTheNextFew() {
        let s = Scenario()
        var raw = s.raw()
        // A waking usual of 44 ms from a reading every half hour on the earlier days, then one low reading at 2 PM on the last day.
        for i in 0..<(s.days - 1) {
            for half in 20..<40 { raw.hrv.append(PointSample(date: s.day(i).addingTimeInterval(Double(half) * 1800 + 60), value: 44)) }
        }
        raw.hrv.append(PointSample(date: s.day(s.days - 1).addingTimeInterval(14 * 3600 + 60), value: 22))
        var plain = Tuning()
        plain.smoothing = 1
        let out = Engine.run(raw: raw, tuning: plain, now: s.now, calendar: s.cal)
        #expect(out.baselines.dayHRV == 44)
        let blocks = out.days.last!.blocks
        let at = 14 * 12
        // The block with the reading is lifted most, the following ones less, and after the reading has faded it is heart rate alone again.
        let before = blocks[at - 1].stress!, hit = blocks[at].stress!, later = blocks[at + 3].stress!, gone = blocks[at + 8].stress!
        #expect(hit > before + 15)
        #expect(later > before && later < hit)
        #expect(abs(gone - before) < 0.001)
    }

    @Test func tenBeatsAboveYourUsualWhileStillIsHigh() {
        // The scale was too flat to reach high while sitting: usual rest sits at the top of low, and ten beats over it is high.
        #expect(t.zone(Engine.stress(hr: 66, hrv: nil, base: base, t: t)) == .low)
        #expect(t.zone(Engine.stress(hr: 76, hrv: nil, base: base, t: t)) == .high)
    }

    @Test func morningsAndEveningsAreScoredAgainstTheirOwnUsual() {
        var s = Scenario()
        s.awakeHR = { _, hour in hour < 14 ? 62 : 70 }
        let out = s.run()
        #expect(out.baselines.stillMorning == 62 && out.baselines.stillEvening == 70)
        // The same person at their usual level reads the same at 10 AM and 6 PM, where one all-day figure
        // called the morning calm and the evening tense.
        let blocks = out.days[8].blocks
        let morning = blocks[10 * 12].stress!, evening = blocks[18 * 12].stress!
        #expect(abs(morning - evening) < 0.5 && abs(evening - Tuning().stressAtStill) < 0.5)
    }

    @Test func oneOddHRVReadingAmongUsualOnesChangesNothing() {
        let s = Scenario()
        var raw = s.raw()
        for i in 0..<s.days {
            for half in 20..<40 {
                let odd = i == s.days - 1 && half == 28
                raw.hrv.append(PointSample(date: s.day(i).addingTimeInterval(Double(half) * 1800 + 60), value: odd ? 15 : 44))
            }
        }
        var plain = Tuning()
        plain.smoothing = 1
        let blocks = Engine.run(raw: raw, tuning: plain, now: s.now, calendar: s.cal).days.last!.blocks
        // The middle of the last three readings is still 44, so the odd one at 2 PM moves nothing.
        #expect(abs(blocks[14 * 12].stress! - blocks[13 * 12].stress!) < 0.001)
    }

    @Test func theBlocksAfterMovingAreLeftToSettle() {
        let s = Scenario()
        var raw = s.raw()
        let at = 15 * 12
        raw.steps.append(QtyBucket(start: s.day(8).addingTimeInterval(Double(at) * 300), value: 400))
        let blocks = Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal).days[8].blocks
        #expect(blocks[at].kind == .activity && blocks[at].stress == nil)
        // Two blocks to settle, then stress is scored again.
        #expect(blocks[at + 1].stress == nil && blocks[at + 2].stress == nil && blocks[at + 3].stress != nil)
    }

    @Test func theCooldownAfterAWorkoutCostsWhatSittingCosts() {
        var s = Scenario()
        s.workout = { $0 == 8 ? 17.0...17.95 : nil }
        let blocks = s.run().days[8].blocks
        func drop(_ i: Int) -> Double { blocks[i - 1].battery - blocks[i].battery }
        // 5:30 PM is in the workout; 6:05 PM is in its cooldown: unscored, and drained like sitting, not like exercise.
        #expect(blocks[18 * 12 + 1].stress == nil)
        #expect(drop(18 * 12 + 1) < drop(17 * 12 + 6) / 3)
    }

    @Test func workoutsAreNotScoredAsStress() {
        var s = Scenario()
        s.workout = { $0 == 10 ? 17.0...18.0 : nil }
        let day = s.run().days[10]
        let gym = day.blocks.filter { $0.hr == 140 }
        #expect(!gym.isEmpty)
        #expect(gym.allSatisfy { $0.kind == .activity && $0.stress == nil })
    }
}

@Suite struct BatteryTests {
    @Test func staysWithinBoundsAndCarriesOver() {
        let out = Scenario().run()
        for (a, b) in zip(out.days, out.days.dropFirst()) {
            #expect(b.batteryStart == a.batteryNow)
        }
        #expect(out.days.flatMap(\.blocks).allSatisfy { $0.battery >= 1 && $0.battery <= 100 })
    }

    @Test func aNormalDayEndsLowerThanItWoke() throws {
        let day = Scenario().run().days[10]
        let wake = try #require(day.wakeLevel)
        #expect(wake > day.batteryNow + 20)
        #expect(wake > 60)
    }

    @Test func aCalmRestRechargesWithoutBeingLogged() {
        let plain = Scenario()
        var rested = Scenario()
        // Thirty minutes at close to sleeping heart rate, mid-afternoon, with no workout or session recorded.
        rested.awakeHR = { day, hour in day == 10 && hour >= 15 && hour < 15.5 ? 53 : 66 }
        let a = plain.run().days[10], b = rested.run().days[10]
        #expect(b.chargedRest > a.chargedRest)
        #expect(b.batteryNow > a.batteryNow)
        // Worth noticing: half an hour of real rest charges several points, not a fraction of one. The first 15
        // minutes make it a rest; from then on each block charges. (By evening some of the gap has gone again,
        // because a fuller battery drains at the full rate for longer.)
        #expect(b.chargedRest > 4 && b.restMin == 20)
        #expect(b.restMin >= 15)
    }

    /// The rest is found as a stretch and named in the battery reading, so it is noticed.
    @Test func aRestIsNamedInTheReading() throws {
        var rested = Scenario()
        rested.awakeHR = { day, hour in day == 10 && hour >= 15 && hour < 15.5 ? 53 : 66 }
        let out = rested.run()
        let day = out.days[10]
        let rest = try #require(day.restStretches.first)
        #expect(day.restStretches.count == 1 && rest.minutes == 20 && rest.gained > 4)
        let words = try #require(Reading.rested(day, calendar: rested.cal))
        #expect(words == "A 20-minute rest at 3:10\u{202F}PM put \(Reading.whole(rest.gained)) back.", "\(words)")
        #expect(Reading.battery(day, baselines: out.baselines, tuning: Scenario.tuning).contains(words))
        #expect(Reading.rested(Scenario().run().days[10], calendar: rested.cal) == nil)
    }

    /// A calm block or two inside an ordinary day is not a rest: the run has to last `restBlocks` (15 minutes).
    @Test func aCalmMomentIsNotARest() {
        var blip = Scenario()
        blip.awakeHR = { day, hour in day == 10 && hour >= 15 && hour < 15 + 10.0 / 60 ? 53 : 66 }
        let b = blip.run().days[10]
        #expect(b.restMin == 0 && b.chargedRest < 0.5)
    }

    @Test func aStressfulAfternoonDrainsMore() {
        let plain = Scenario()
        var tense = Scenario()
        tense.awakeHR = { day, hour in day == 10 && hour >= 13 && hour < 17 ? 88 : 66 }
        let a = plain.run().days[10], b = tense.run().days[10]
        #expect(b.drainedStress > a.drainedStress)
        #expect(b.batteryNow < a.batteryNow)
        #expect(b.highMin > 0)
    }

    @Test func aWorkoutDrainsMoreThanSittingStill() {
        let plain = Scenario()
        var gym = Scenario()
        gym.workout = { $0 == 10 ? 17.0...18.0 : nil }
        #expect(gym.run().days[10].batteryNow < plain.run().days[10].batteryNow)
    }

    @Test func aNightWithNoDataUsesTheTypicalNight() throws {
        var s = Scenario()
        s.sleepHours = { $0 == 9 ? nil : 7.5 }
        let out = s.run()
        let missing = out.days[9]
        #expect(missing.nightEstimated)
        #expect(missing.sleep == nil)
        // The battery still recharged overnight, close to a normal morning.
        let normalWake = try #require(out.days[8].wakeLevel)
        let estimatedWake = try #require(missing.wakeLevel)
        #expect(abs(estimatedWake - normalWake) < 12)
        // And the day after is not dragged down by the gap.
        let after = try #require(out.days[10].wakeLevel)
        #expect(abs(after - normalWake) < 8)
    }

    @Test func aRunOfShortNightsLowersTheMorningLevel() throws {
        var short = Scenario()
        short.sleepHours = { $0 >= 6 ? 5 : 7.5 }
        let normal = try #require(Scenario().run().days[10].wakeLevel)
        let tired = try #require(short.run().days[10].wakeLevel)
        #expect(tired < normal - 5)
    }

    @Test func todayGetsAForecastThatKeepsDraining() throws {
        let s = Scenario()
        let noon = s.day(10).addingTimeInterval(12 * 3600)
        let today = try #require(Engine.run(raw: s.raw(), tuning: Tuning(), now: noon, calendar: s.cal).days.last)
        #expect(today.isToday)
        let ahead = today.blocks.filter { $0.kind == .future }
        #expect(!ahead.isEmpty)
        // The forecast starts from the current level and falls through the afternoon.
        let afternoon = try #require(ahead.first { $0.start >= s.day(10).addingTimeInterval(18 * 3600) })
        #expect(afternoon.battery < today.batteryNow)
        let bedtime = try #require(today.forecastBedtime)
        #expect(bedtime < today.batteryNow && bedtime >= 1)
        // A finished day has no forecast.
        #expect(Scenario().run().days[9].forecastBedtime == nil)
    }

    @Test func estimatedNightsAreMarkedAsMissing() {
        var s = Scenario()
        s.sleepHours = { $0 == 9 ? nil : 7.5 }
        let day = s.run().days[9]
        let filled = day.blocks.filter(\.estimated)
        #expect(!filled.isEmpty)
        #expect(filled.allSatisfy { $0.kind == .sleep && $0.isMissing })
    }

    @Test func aTypicalDayDrainsAboutTheTarget() {
        let out = Scenario().run()
        let drain = out.days[10].totalDrain
        #expect(drain > 40 && drain < 80)
    }
}

@Suite struct SleepScoreTests {
    @Test func aFullOnTimeUnbrokenNightKeepsEveryTimingPoint() throws {
        let sleep = try #require(Scenario().run().days[10].sleep)
        #expect(sleep.durationPts == 40)
        #expect(sleep.bedtimePts == 25)
        #expect(sleep.interruptionPts == 15)
        #expect(sleep.score == 80 + sleep.restorePts)
    }

    /// Restoration: ten points for deep sleep, five for overnight HRV, five for sleeping heart rate, each against
    /// your usual. A night with half the usual share of deep sleep and HRV a little low loses about half.
    @Test func aLessRestoringNightScoresAndChargesLess() {
        var base = Baselines()
        (base.deepShare, base.nightHRV, base.sleepHR) = (0.12, 50, 55)
        #expect(Engine.restorePoints(deepShare: 0.12, hrv: 50, sleepingHR: 55, base: base) == 20)
        let poor = Engine.restorePoints(deepShare: 0.06, hrv: 44, sleepingHR: 55, base: base)
        #expect(poor > 9 && poor < 10)
        // Nothing to judge by gives half of each part.
        #expect(Engine.restorePoints(deepShare: nil, hrv: nil, sleepingHR: nil, base: nil) == 10)
        // A raised sleeping heart rate costs the heart-rate part; eight above usual costs all of it.
        #expect(Engine.restorePoints(deepShare: 0.12, hrv: 50, sleepingHR: 63, base: base) == 15)
        let full = SleepResult(bedtime: .now, wake: .now, asleepMin: 480, awakeMin: 0, remMin: 0, coreMin: 0, deepMin: 0,
                               wakeCount: 0, durationPts: 40, bedtimePts: 25, interruptionPts: 15, restorePts: 20, segments: [])
        var weak = full
        weak.restorePts = 0
        #expect(full.chargeFactor == 1 && weak.chargeFactor == 0.7)
    }

    @Test func aShortNightLosesDurationPoints() throws {
        var s = Scenario()
        s.sleepHours = { $0 == 10 ? 5 : 7.5 }
        let sleep = try #require(s.run().days[10].sleep)
        // Under six hours the points fall away faster than in proportion: 19 of 40, where a straight line gave 27.
        #expect(sleep.durationPts == 19)
        #expect(sleep.bedtimePts == 25)
    }

    @Test func aVeryShortNightEarnsAlmostNothingForDuration() {
        var t = Tuning()
        t.sleepGoalHours = 8
        #expect(Engine.durationPoints(asleepMin: 480, t: t) == 40)
        #expect(Engine.durationPoints(asleepMin: 360, t: t) == 30)
        // Four hours once earned half the duration points.
        #expect(abs(Engine.durationPoints(asleepMin: 240, t: t) - 6) < 0.001)
        #expect(Engine.durationPoints(asleepMin: 200, t: t) == 0)
    }

    @Test func aLongWakeIsAnInterruptionNotTheEndOfTheNight() throws {
        let s = Scenario()
        var raw = s.raw()
        // Day 10's night, 11:30 PM to 7 AM, becomes two pieces with two hours awake from 2:30 to 4:30.
        let bed = s.day(10).addingTimeInterval(-0.5 * 3600)
        raw.sleep.removeAll { $0.start == bed }
        raw.sleep.append(SleepSegment(start: bed, end: bed.addingTimeInterval(3 * 3600), stage: .core))
        raw.sleep.append(SleepSegment(start: bed.addingTimeInterval(5 * 3600), end: bed.addingTimeInterval(7.5 * 3600), stage: .core))
        let sleep = try #require(Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal).days[10].sleep)
        // One night: both pieces asleep, the two hours between them awake. It used to keep only the longer piece.
        #expect(sleep.asleepMin == 330 && sleep.awakeMin == 120 && sleep.wakeCount == 1)
        #expect(sleep.interruptionPts == 5)
    }

    @Test func aNightBrokenManyTimesLosesPointsForIt() throws {
        let s = Scenario()
        var raw = s.raw()
        let bed = s.day(10).addingTimeInterval(-0.5 * 3600)
        raw.sleep.removeAll { $0.start == bed }
        // Six stretches with five two-minute wakes: ten minutes awake in all.
        for piece in 0..<6 {
            let start = bed.addingTimeInterval(Double(piece) * 75 * 60)
            raw.sleep.append(SleepSegment(start: start, end: start.addingTimeInterval(73 * 60), stage: .core))
        }
        let sleep = try #require(Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal).days[10].sleep)
        #expect(sleep.wakeCount == 5)
        // 10.5 x (1 - 10/75) for the time awake, and 4.5 x (1 - 3/4) for three wake-ups beyond the two that are free.
        #expect(sleep.interruptionPts == 10)
    }

    @Test func aNamedStageIsNotOverwrittenByPlainAsleep() {
        let s = Scenario()
        var raw = RawData(from: s.start, to: s.now)
        let bed = s.day(3).addingTimeInterval(3600)
        raw.sleep = [SleepSegment(start: bed, end: bed.addingTimeInterval(3600), stage: .deep),
                     SleepSegment(start: bed, end: bed.addingTimeInterval(3600), stage: .unspecified)]
        let idx = RawIndex(raw, tuning: Tuning(), calendar: s.cal)
        #expect(idx.stage[RawIndex.key(bed.addingTimeInterval(1800))] == .deep)
    }

    @Test func savedTuningMovesToTheNewDefaultsButKeepsWhatWasTuned() throws {
        // A copy saved before formula version 2: three old defaults and one value the user had changed.
        let old = #"{"stressAtStill":25,"stressSpan":30,"smoothing":0.6,"lowMax":40,"activityDrain":0.35,"kcalDrain":0.03}"#
        let t = try JSONDecoder().decode(Tuning.self, from: Data(old.utf8))
        #expect(t.stressAtStill == 30 && t.stressSpan == 22 && t.smoothing == 0.75 && t.activityDrain == 0.1)
        #expect(t.lowMax == 40)
        // Saved again, it is not moved a second time.
        var tuned = Tuning()
        tuned.stressSpan = 30
        let again = try JSONDecoder().decode(Tuning.self, from: JSONEncoder().encode(tuned))
        #expect(again.stressSpan == 30)
    }

    @Test func aLateBedtimeLosesBedtimePoints() throws {
        var s = Scenario()
        s.bedHour = { $0 == 10 ? 25.5 : 23.5 }   // 1:30 AM against a usual 11:30 PM
        let sleep = try #require(s.run().days[10].sleep)
        #expect(sleep.bedtimePts < 10)
    }
}

@Suite struct PressureTests {
    @Test func readingsAreSplitIntoAwakeAndAsleep() {
        let s = Scenario()
        var raw = s.raw()
        // Sleep in the scenario runs 11:30 PM to 7:00 AM, so 3 AM is asleep and 3 PM is awake.
        raw.pressure = [
            PressureReading(date: s.day(10).addingTimeInterval(3 * 3600), systolic: 110, diastolic: 66),
            PressureReading(date: s.day(10).addingTimeInterval(15 * 3600), systolic: 124, diastolic: 78),
            PressureReading(date: s.day(9).addingTimeInterval(15 * 3600), systolic: 140, diastolic: 90),
        ]
        let day = Engine.run(raw: raw, tuning: Tuning(), now: s.now, calendar: s.cal).days[10]
        #expect(day.pressure.count == 2)
        #expect(day.pressureAsleep.map(\.systolic) == [110])
        #expect(day.pressureAwake.map(\.systolic) == [124])
        #expect(day.pressure.average?.text == "117/72")
    }

    @Test func highestAndLowestFollowTheTopNumber() {
        let at = Date(timeIntervalSinceReferenceDate: 0)
        let readings = [PressureReading(date: at, systolic: 118, diastolic: 76), PressureReading(date: at, systolic: 131, diastolic: 70),
                        PressureReading(date: at, systolic: 131, diastolic: 84), PressureReading(date: at, systolic: 109, diastolic: 79)]
        #expect(readings.highest?.text == "131/84")
        #expect(readings.lowest?.text == "109/79")
        #expect(readings.shareBelowReference == 0.5)
        #expect([PressureReading]().shareBelowReference == nil)
    }

    @Test func belowReferenceNeedsBothNumbers() {
        #expect(PressureReading(date: .now, systolic: 118, diastolic: 76).isBelowReference)
        #expect(!PressureReading(date: .now, systolic: 118, diastolic: 82).isBelowReference)
        #expect(!PressureReading(date: .now, systolic: 124, diastolic: 76).isBelowReference)
    }
}

@Suite struct BaselineTests {
    @Test func learnsSleepingAndStillHeartRate() {
        let base = Scenario().run().baselines
        #expect(base.sleepHR == 52)
        #expect(base.stillHR == 66)
        #expect(base.nights >= 10)
    }
}

@Suite struct VitalsTests {
    /// A night with a sleeping heart rate of 52 and two HRV, breathing and oxygen readings.
    private func night() -> SleepResult {
        let bed = Date(timeIntervalSinceReferenceDate: 0), wake = bed.addingTimeInterval(8 * 3600)
        var s = SleepResult(bedtime: bed, wake: wake, asleepMin: 480, awakeMin: 0, remMin: 0, coreMin: 480, deepMin: 0,
                            wakeCount: 0, durationPts: 50, bedtimePts: 30, interruptionPts: 20, segments: [],
                            sleepingHR: 52, lowestHR: 48, resp: 14, hrv: 40)
        s.spo2Points = [PointSample(date: bed, value: 96), PointSample(date: wake, value: 98)]
        return s
    }

    @Test func applesRestingHeartRateIsUsedWhenItExists() {
        let v = Engine.vitals(sleep: night(), appleRHR: 58, wristTemp: nil)
        #expect(v.restingHR == 58)
        #expect(!v.restingIsEstimate)
    }

    @Test func sleepingHeartRateStandsInUntilAppleWritesOne() {
        let v = Engine.vitals(sleep: night(), appleRHR: nil, wristTemp: nil)
        #expect(v.restingHR == 52)
        #expect(v.restingIsEstimate)
    }

    @Test func overnightAveragesComeFromTheNight() {
        let v = Engine.vitals(sleep: night(), appleRHR: nil, wristTemp: 96.9)
        #expect(v.resp == 14)
        #expect(v.hrv == 40)
        #expect(v.spo2 == 97)
        #expect(v.wristTemp == 96.9)
    }

    @Test func aNightWithNothingRecordedIsEmpty() {
        #expect(Engine.vitals(sleep: nil, appleRHR: nil, wristTemp: nil).isEmpty)
    }

    @Test func aValueIsPlacedAgainstTheUsualRange() {
        let usual = UsualRange(lo: 13, hi: 15)
        #expect(usual.position(of: 12.9) == .below)
        #expect(usual.position(of: 13) == .within)
        #expect(usual.position(of: 15.1) == .above)
    }

    @Test func aDayWithoutApplesFigureStillShowsARestingHeartRate() throws {
        // The scenario records sleep and heart rate but no resting heart rate samples, like an early morning.
        let day = try #require(Scenario().run().days.dropLast().last)
        #expect(day.rhr == nil)
        #expect(day.vitals.restingHR == 52)
        #expect(day.vitals.restingIsEstimate)
    }
}

@Suite struct ExportTests {
    private func weightExport(_ scenario: Scenario, _ entries: [PointSample], includeWeightHistory: Bool = false) throws -> ExportFile {
        var raw = scenario.raw()
        raw.weight = entries
        let out = Engine.run(raw: raw, tuning: Scenario.tuning, now: scenario.now, calendar: scenario.cal)
        let file = ExportFile(raw: raw, days: out.days, baselines: out.baselines, tuning: Scenario.tuning,
                              isDemo: true, version: "1", now: scenario.now, timeZone: scenario.cal.timeZone,
                              includeWeightHistory: includeWeightHistory)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ExportFile.self, from: file.json())
    }

    @Test func theShortExportCannotCarryInAnOlderWeight() throws {
        var s = Scenario()
        s.days = 62
        let old = PointSample(date: s.day(-120), value: 123)
        let recent = PointSample(date: s.day(3), value: 125)
        let short = try weightExport(s, [old, recent])
        #expect(short.readings.weight.rows == [[recent.date.timeIntervalSince1970, 125]])
        #expect(short.days.prefix(3).allSatisfy { $0.weight == nil })
        #expect(short.days.dropFirst(3).allSatisfy { $0.weight == 125 })

        let wide = try weightExport(s, [old, recent], includeWeightHistory: true)
        #expect(wide.readings.weight.rows.count == 2)
        #expect(wide.days.first?.weight == 123)
    }

    @Test func weightsRespectBothEndsOfTheExportAndLocalMidnight() throws {
        let s = Scenario()
        // The first day has 25 hours. The last minute still belongs to it.
        let entries = [PointSample(date: s.start.addingTimeInterval(-1), value: 110),
                       PointSample(date: s.start, value: 111),
                       PointSample(date: s.day(1).addingTimeInterval(-60), value: 112),
                       PointSample(date: s.day(1), value: 113),
                       PointSample(date: s.now, value: 114),
                       PointSample(date: s.now.addingTimeInterval(1), value: 115)]
        let short = try weightExport(s, entries)
        #expect(short.readings.weight.rows.map { $0[1] } == [111, 112, 113, 114])
        #expect(short.days.first?.weight == 112)
        #expect(short.days.dropFirst().first?.weight == 113)
        #expect(short.days.last?.weight == 114)
        let empty = try weightExport(s, [entries[0]])
        #expect(empty.readings.weight.rows.isEmpty)
        #expect(empty.days.allSatisfy { $0.weight == nil })
    }

    @Test func theFileHoldsReadingsAndResultsAndReadsBack() throws {
        let scenario = Scenario()
        let raw = scenario.raw(), out = scenario.run()
        let file = ExportFile(raw: raw, days: out.days, baselines: out.baselines, tuning: Scenario.tuning, isDemo: true, version: "0.1.0",
                              now: scenario.now, timeZone: scenario.cal.timeZone)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(ExportFile.self, from: file.json())
        #expect(back.days.count == out.days.count)
        #expect(back.readings.heartRate.rows.count == raw.hr.count)
        #expect(back.readings.heartRate.rows.first == [raw.hr[0].start.timeIntervalSince1970, 52, 50, 54])
        #expect(back.readings.sleep.count == raw.sleep.count)
        #expect(back.days.last?.sleep?.score == out.days.last?.sleep?.score)
        #expect(back.isDemoData)
        #expect(file.fileName == "battery-export-2026-11-12.json")
    }
}

@Suite struct AuditTests {
    @Test func demoDataMadeDuringAnInventedNightFinishes() {
        let s = Scenario()
        // 3 AM falls inside a demo night; generating then used to loop for ever.
        let raw = DemoData.make(days: 10, now: s.day(10).addingTimeInterval(3 * 3600), calendar: s.cal)
        #expect(!raw.hr.isEmpty)
        #expect(raw.sleep.allSatisfy { $0.end > $0.start })
    }

    @Test func smallTuningValuesSurviveTheExport() throws {
        let s = Scenario()
        let out = s.run()
        let file = ExportFile(raw: s.raw(), days: out.days, baselines: out.baselines, tuning: Tuning(), isDemo: true, version: "1")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(ExportFile.self, from: file.json())
        #expect(back.tuning.restRate == 0.025)
        #expect(back.tuning.sleepRate == 0.019)
    }

    @Test func tuningSavedBeforeAConstantExistedKeepsItsOtherValues() throws {
        let old = Data(#"{"stressSpan": 41, "sleepGoalHours": 7}"#.utf8)
        let t = try JSONDecoder().decode(Tuning.self, from: old)
        #expect(t.stressSpan == 41)
        #expect(t.sleepGoalHours == 7)
        #expect(t.carryBlocks == Tuning().carryBlocks)
        #expect(t.idleDrain == Tuning().idleDrain)
    }

    @Test func clockChangeDaysHaveTheRightLengthAndHours() throws {
        // Scenario starts on 2026-11-01, the 25-hour day in New York.
        let s = Scenario()
        let fall = s.run().days[0]
        #expect(fall.blocks.count == 300)
        #expect(fall.blocks.allSatisfy { $0.battery >= 1 && $0.battery <= 100 })
        var spring = Scenario()
        spring.days = 3
        let march = spring.cal.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let raw = RawData(from: march, to: march.addingTimeInterval(40 * 3600))
        let day = try #require(Engine.run(raw: raw, tuning: Tuning(), now: raw.to, calendar: spring.cal).days.first)
        #expect(day.blocks.count == 276)
    }

    @Test func aDayWithNoHeartRateHasNoStressAndStillABattery() {
        let s = Scenario()
        var raw = s.raw()
        raw.hr.removeAll { $0.start >= s.day(9) && $0.start < s.day(10) }
        let day = Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal).days[9]
        #expect(day.stressAvg == nil)
        #expect(day.scoredMin == 0)
        #expect(day.batteryNow >= 1 && day.batteryNow <= 100)
        #expect(day.sleep != nil)
    }

    @Test func minutesAfterWakingNothingIsScoredYet() throws {
        // Sleep in the scenario ends at 7:00 AM. At 7:02 the only blocks of the day so far are sleep.
        let s = Scenario()
        let early = s.day(10).addingTimeInterval(7 * 3600 + 120)
        var raw = s.raw()
        raw.hr.removeAll { $0.start >= s.day(10).addingTimeInterval(7 * 3600) }
        let today = try #require(Engine.run(raw: raw, tuning: Scenario.tuning, now: early, calendar: s.cal).days.last)
        #expect(today.isToday)
        #expect(today.scoredMin == 0)
        #expect(today.stressNow == nil)
    }

    @Test func aStillReadingIsCarriedOverOneEmptyBlock() {
        let s = Scenario()
        var raw = s.raw()
        // A watch at rest: every other awake block of day 10 has no reading.
        let from = s.day(10).addingTimeInterval(9 * 3600), to = s.day(10).addingTimeInterval(21 * 3600)
        raw.hr = raw.hr.enumerated().compactMap { i, b in b.start >= from && b.start < to && i % 2 == 0 ? nil : b }
        let carried = Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal).days[10]
        var off = Scenario.tuning
        off.carryBlocks = 0
        let dropped = Engine.run(raw: raw, tuning: off, now: s.now, calendar: s.cal).days[10]
        let whole = s.run().days[10]
        #expect(carried.scoredMin == whole.scoredMin)
        #expect(dropped.scoredMin == whole.scoredMin - 360)
    }

    @Test func aReadingIsNotCarriedAcrossAWorkout() {
        var s = Scenario()
        s.workout = { $0 == 10 ? 17.0...18.0 : nil }
        let day = s.run().days[10]
        // The settling block after the workout stays unscored.
        #expect(day.blocks.filter { $0.hr == 140 }.allSatisfy { $0.stress == nil })
    }

    @Test func workingOutTodayAloneMatchesTheFullPass() throws {
        let s = Scenario()
        let noon = s.day(10).addingTimeInterval(12 * 3600), later = s.day(10).addingTimeInterval(15 * 3600)
        func raw(until end: Date) -> RawData {
            var r = s.raw()
            r.to = end
            r.hr.removeAll { $0.start >= end }
            return r
        }
        let atNoon = Engine.run(raw: raw(until: noon), tuning: Scenario.tuning, now: noon, calendar: s.cal)
        // The frequent refresh: today's readings are read again and swapped in, and only today is worked out.
        var spliced = raw(until: noon)
        var fresh = RawData(from: s.day(10), to: later)
        fresh.hr = raw(until: later).hr.filter { $0.start >= s.day(10) }
        fresh.sleep = s.raw().sleep.filter { $0.end > s.day(10) }
        spliced.replace(from: s.day(10), with: fresh)
        #expect(spliced.hr.count == raw(until: later).hr.count)
        let quick = try #require(Engine.updateToday(raw: spliced, tuning: Scenario.tuning, now: later, calendar: s.cal, previous: atNoon))
        let full = Engine.run(raw: raw(until: later), tuning: Scenario.tuning, now: later, calendar: s.cal)
        let a = try #require(quick.days.last), b = try #require(full.days.last)
        #expect(quick.days.count == full.days.count)
        #expect(abs(a.batteryNow - b.batteryNow) < 0.5)
        #expect(a.stressNow == b.stressNow)
        #expect(a.scoredMin == b.scoredMin)
        #expect(a.sleep?.score == b.sleep?.score)
        // A new day needs the full pass.
        #expect(Engine.updateToday(raw: spliced, tuning: Scenario.tuning, now: s.day(11).addingTimeInterval(60), calendar: s.cal, previous: atNoon) == nil)
    }

    @Test func aFreshReadReplacesTodayAndKeepsEarlierDays() {
        let s = Scenario()
        var raw = s.raw()
        let before = raw.hr.filter { $0.start < s.day(10) }.count
        var fresh = RawData(from: s.day(10), to: s.now)
        fresh.hr = [HRBucket(start: s.day(10), avg: 70, min: 70, max: 70)]
        // A night that began before midnight comes back whole in the fresh read and must not be doubled.
        fresh.sleep = raw.sleep.filter { $0.end > s.day(10) }
        let nights = raw.sleep.count
        raw.replace(from: s.day(10), with: fresh)
        #expect(raw.hr.count == before + 1)
        #expect(raw.sleep.count == nights)
        #expect(raw.to == s.now)
    }
}

/// Naps, nights nobody recorded and several apps writing sleep: which of it is the night, and when it ended.
@Suite struct NapAndSourceTests {
    private let s = Scenario()
    /// A stretch on day 10, in hours from its midnight.
    private func seg(_ from: Double, _ to: Double, _ stage: SleepStage = .core) -> SleepSegment {
        SleepSegment(start: s.day(10).addingTimeInterval(from * 3600), end: s.day(10).addingTimeInterval(to * 3600), stage: stage)
    }
    private func run(_ sleep: [SleepSegment], now: Date? = nil, in s: Scenario? = nil) -> DayResult {
        let s = s ?? self.s
        var raw = s.raw()
        raw.sleep = raw.sleep.filter { RawIndex.wakeDay(for: $0.start, calendar: s.cal) != s.day(10) } + sleep
        raw.sleep.sort { $0.start < $1.start }
        return Engine.run(raw: raw, tuning: Scenario.tuning, now: now ?? s.now, calendar: s.cal).days[10]
    }
    private func merged(_ watch: [SleepSegment], _ others: [SleepSegment]) -> [SleepSegment] {
        SleepSources.merged(watch: watch, others: others, calendar: s.cal)
    }
    private func hours(_ segments: [SleepSegment]) -> [[Double]] {
        segments.map { [$0.start.timeIntervalSince(s.day(10)) / 3600, $0.end.timeIntervalSince(s.day(10)) / 3600] }
    }

    @Test func aNapDoesNotChangeWhenYouWoke() throws {
        let night = seg(-0.5, 7)
        let plain = run([night]), napped = run([night, seg(13, 13.5)])
        let woke = try #require(plain.wakeLevel)
        // Not to the last decimal: a day with a nap drains a little less, and the usual drain is learned from every day.
        let level = try #require(napped.wakeLevel)
        #expect(abs(level - woke) < 0.5)
        #expect(napped.wokeAt == s.day(10).addingTimeInterval(7 * 3600 - 300))
        // The nap still charges the battery.
        #expect(napped.chargedSleep > plain.chargedSleep)
        // The mark on the chart stays on the half hour the number came from.
        let mark = try #require(napped.wakingHalf(in: napped.halfHours))
        #expect(mark.start == s.day(10).addingTimeInterval(6.5 * 3600) && mark.battery == level)
        #expect(plain.wakingHalf(in: plain.halfHours)?.start == mark.start)
    }

    @Test func timeRecordedAsAwakeDoesNotJoinANapToTheNight() throws {
        // Some trackers go on writing "awake" for hours after the night.
        for (awake, nap) in [(seg(7, 13, .awake), seg(13, 13.5)), (seg(7, 9.6, .awake), seg(10.5, 11))] {
            #expect(run([seg(-0.5, 7), awake, nap]).wokeAt == s.day(10).addingTimeInterval(7 * 3600 - 300))
        }
    }

    @Test func aSleepThatRunsPastNoonIsFollowedOnTheLongDayToo() throws {
        // The day the clocks go back has 25 hours, and sleep sets the waking level for seven twelfths of it.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let day = try #require(cal.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        var raw = RawData(from: day, to: day.addingTimeInterval(25 * 3600))
        raw.sleep = [(9.0, 14.1), (14.1, 15.5)].map {
            SleepSegment(start: day.addingTimeInterval($0 * 3600), end: day.addingTimeInterval($1 * 3600), stage: .core)
        }
        raw.hr = (0..<300).map { HRBucket(start: day.addingTimeInterval(Double($0) * 300), avg: 60, min: 58, max: 62) }
        let out = try #require(Engine.run(raw: raw, tuning: Scenario.tuning, now: day.addingTimeInterval(25 * 3600 - 60), calendar: cal).days.first)
        #expect(out.wokeAt == day.addingTimeInterval(14.5 * 3600))
    }

    @Test func aSleepThatRunsPastNoonIsFollowedToItsEnd() throws {
        // Only what began before noon is the night, but the sleep carries on until 1:30 PM.
        let day = run([seg(9, 11.9), seg(11.9, 12.1, .awake), seg(12.1, 13.5)])
        #expect(day.wokeAt == s.day(10).addingTimeInterval(13.5 * 3600 - 300))
        // Some trackers leave a hole in the record where others write "awake".
        let holed = run([seg(9, 12.5), seg(12.75, 13.5)])
        #expect(holed.wokeAt == day.wokeAt)
    }

    @Test func aNightInTwoPartsEndsWithTheSecond() throws {
        // Up for hours in between, then asleep again before the usual morning, or long enough after it.
        for second in [seg(6, 9), seg(6.5, 7.5), seg(6.75, 9.25), seg(7.25, 9.75), seg(7.5, 10), seg(9, 12.5)] {
            #expect(run([seg(-1, 2.5), second]).wokeAt == second.end.addingTimeInterval(-300))
        }
        #expect(run([seg(-1, 4), seg(7.25, 9.75)]).wokeAt == s.day(10).addingTimeInterval(9.75 * 3600 - 300))
        // An hour and a half in the late morning is a nap, even after a short night.
        #expect(run([seg(2, 6), seg(11, 12.5)]).wokeAt == s.day(10).addingTimeInterval(6 * 3600 - 300))
        // So are two hours after a full one, and half an hour after five.
        #expect(run([seg(-0.5, 7), seg(10.5, 12.5)]).wokeAt == s.day(10).addingTimeInterval(7 * 3600 - 300))
        #expect(run([seg(0, 5), seg(11, 11.5)]).wokeAt == s.day(10).addingTimeInterval(5 * 3600 - 300))
        // Someone who sleeps like this every night, whose longest stretch ends at 2 AM.
        var raw = s.raw()
        raw.sleep = (0..<s.days).flatMap { i in
            [(-1.5, 2.0), (5.5, 8.5)].map { from, to in
                SleepSegment(start: s.day(i).addingTimeInterval(from * 3600), end: s.day(i).addingTimeInterval(to * 3600), stage: .core)
            }
        }
        let out = Engine.run(raw: raw, tuning: Scenario.tuning, now: s.now, calendar: s.cal)
        #expect(out.baselines.wakeRelMin == 120)
        #expect(out.days[10].wokeAt == s.day(10).addingTimeInterval(8.5 * 3600 - 300))
    }

    @Test func aNightThatEndedBeforeMidnightKeepsAWakingLevel() throws {
        // The longest sleep was over by 11 PM; the level comes from the sleep after midnight.
        let day = run([seg(-5.5, -1), seg(3, 6)])
        #expect(day.sleep?.wake == s.day(10).addingTimeInterval(-3600))
        #expect(day.wokeAt == s.day(10).addingTimeInterval(6 * 3600 - 300))
    }

    @Test(arguments: [12.5, 13, 14]) func anAfternoonNapDoesNotStandInForAMissingNight(_ hour: Double) throws {
        let missing = run([]), napped = run([seg(hour, hour + 0.5)])
        #expect(missing.nightEstimated && napped.nightEstimated)
        #expect(napped.sleep == nil)
        let level = try #require(napped.wakeLevel), usual = try #require(missing.wakeLevel)
        #expect(abs(level - usual) < 0.5)
        let eight = 8 * 12
        #expect(abs(napped.blocks[eight].battery - missing.blocks[eight].battery) < 0.5)
        // The guessed night is when you woke, for the number and for the mark on the chart.
        let woke = try #require(napped.wokeAt), mark = try #require(napped.wakingHalf(in: napped.halfHours))
        #expect(woke == missing.wokeAt && woke == s.day(10).addingTimeInterval(7 * 3600 - 300))
        #expect(mark.start == s.day(10).addingTimeInterval(6.5 * 3600))
    }

    @Test func sleepingThroughTheDayIsNotAMissingNight() {
        // To bed after noon: too late to be scored as that day's night, and far too long to be a nap.
        for slept in [run([seg(13, 21)]), run([seg(12.5, 18.5)])] {
            #expect(slept.sleep == nil && !slept.nightEstimated)
        }
        // The same when a watch writes it in stages, which carry on after 6 PM.
        for from in [13.0, 15.5, 17] {
            let staged = (0..<12).map { seg(from + Double($0) / 2, from + Double($0) / 2 + 0.4) }
            let slept = run(staged)
            #expect(slept.sleep == nil && !slept.nightEstimated)
        }
        // A nap that ends well before bedtime stays a nap, however long the night after it.
        #expect(run([seg(16, 16.5), seg(22, 30)]).nightEstimated)
        // Someone who always sleeps from 11:30 AM to 7 PM, on a day it began later and was an hour shorter.
        var byDay = Scenario()
        byDay.bedHour = { _ in 35.5 }
        let shorter = run([seg(12.25, 18.75)], in: byDay)
        #expect(shorter.sleep == nil && !shorter.nightEstimated)
    }

    @Test(arguments: [("America/New_York", 11, 1), ("America/New_York", 3, 14), ("Asia/Tokyo", 11, 1)])
    func aSegmentMakesANightExactlyWhenTheDayGetsASleepScore(_ zone: String, _ month: Int, _ dayOfMonth: Int) throws {
        // Every start through the day, on a day the clocks go back, one they go forward, and a plain one.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: zone))
        let day = try #require(cal.date(from: DateComponents(year: 2026, month: month, day: dayOfMonth)))
        for quarter in -32..<104 {
            let start = day.addingTimeInterval(Double(quarter) * 900)
            for stage in [SleepStage.core, .awake, .inBed] {
                let one = SleepSegment(start: start, end: start.addingTimeInterval(1800), stage: stage)
                var raw = RawData(from: day, to: day)
                raw.sleep = [one]
                let idx = RawIndex(raw, tuning: Tuning(), calendar: cal)
                let scored = Engine.computeSleep(day: day, idx: idx, t: Tuning(), priorBeds: []) != nil
                #expect(scored == (RawIndex.nightDay(of: one, calendar: cal) == day))
                #expect(scored == idx.nightsWithData.contains(day))
            }
        }
    }

    @Test func aWatchNapDoesNotEraseTheNightAnotherSourceRecorded() {
        let ring = seg(-0.5, 7, .unspecified)
        // At 2 PM, and at 11 AM, which is early enough to be a night by itself.
        #expect(hours(merged([seg(14, 14.5)], [ring])) == [[-0.5, 7], [14, 14.5]])
        #expect(hours(merged([seg(11, 11.5)], [ring])) == [[-0.5, 7], [11, 11.5]])
        #expect(run(merged([seg(11, 11.5)], [ring])).sleep?.asleepMin == 450)
        // One in the evening and one in the morning, either side of the night.
        #expect(hours(merged([seg(-5, -4.5), seg(10, 10.5)], [ring])) == [[-5, -4.5], [-0.5, 7], [10, 10.5]])
        // The night comes through with its score, whichever nap the watch saw.
        #expect(run(merged([seg(14, 14.5)], [ring])).sleep?.score == run([ring]).sleep?.score)
    }

    @Test func aWatchNapInsideASleepThatRunsPastNoonLeavesItWhole() {
        // The ring has 10 AM to 5 PM as one stretch, and the watch was worn for half an hour of it after noon.
        let ring = seg(10, 17, .unspecified)
        let day = run(merged([seg(12.5, 13)], [ring]))
        #expect(day.sleep?.asleepMin == 420 && !day.nightEstimated)
        #expect(day.sleep?.score == run([ring]).sleep?.score)
    }

    @Test func aNightTheWatchRecordedIsTheWatchesAlone() {
        let watch = [seg(-0.4, 3), seg(3, 3.5, .awake), seg(3.5, 6.9, .deep)]
        // A ring's longer version of the night, its nap that afternoon and one at 10 AM.
        let ring = [seg(-0.6, 7.2, .unspecified), seg(10, 10.5, .unspecified), seg(14, 14.5, .unspecified)]
        #expect(hours(merged(watch, ring)) == hours(watch))
        // A long time awake the watch saw is not sleep it missed.
        let restless = [seg(-0.5, 1), seg(1, 5.5, .awake), seg(5.5, 7)]
        #expect(hours(merged(restless, [seg(-0.5, 7, .unspecified)])) == hours(restless))
    }

    @Test func sleepingByDayWithTwoSourcesIsTheWatchesToo() {
        let watch = [seg(12.6, 15), seg(15, 15.5, .awake), seg(15.5, 19.8)]
        #expect(hours(merged(watch, [seg(12.5, 20, .unspecified)])) == hours(watch))
        // The other source has it beginning just before noon, the watch just after.
        #expect(hours(merged([seg(12.1, 19)], [seg(11.9, 19, .unspecified)])) == [[12.1, 19]])
    }

    @Test func timeInBedOrAwakeAloneIsNotANightOnTheWatch() {
        let ring = seg(-0.5, 7, .unspecified)
        let kept = merged([seg(-1, 7.5, .inBed), seg(2, 2.1, .awake)], [ring])
        #expect(run(kept).sleep?.asleepMin == 450)
    }

    @Test func aNapTwoSourcesSawIsCountedOnce() {
        let ring = [seg(-0.5, 7, .unspecified), seg(14, 15, .unspecified)]
        #expect(hours(merged([seg(14, 15)], ring)) == [[-0.5, 7], [14, 15]])
        // Where they differ, the other source only adds the time the watch did not cover.
        #expect(hours(merged([seg(14.25, 14.75)], ring)) == [[-0.5, 7], [14, 14.25], [14.25, 14.75], [14.75, 15]])
        // A watch put on in the small hours: the rest of the night comes from the ring.
        #expect(hours(merged([seg(5, 7)], [ring[0]])) == [[-0.5, 5], [5, 7]])
    }

    @Test func nightsWithoutAWatchAreLeftAsTheyAre() {
        let others = [seg(-0.5, 7, .inBed), seg(-0.4, 6.9, .unspecified), seg(-0.3, 6, .core), seg(14, 14.5)]
        #expect(hours(merged([], others)) == hours(others))
        // The watch's night on one day says nothing about the next.
        let nextNight = seg(23, 30, .unspecified)
        #expect(hours(merged([seg(-0.5, 7)], [nextNight])) == [[-0.5, 7], [23, 30]])
    }

    @Test func theQuickReadSwapsInTheWholeNight() {
        // The full read chose the ring for a night that began before midnight; then the watch hands its own over.
        var raw = s.raw()
        raw.sleep = [seg(-24.5, -17), seg(-0.5, -0.1, .unspecified), seg(0.1, 7, .unspecified)]
        var part = RawData(from: s.day(10), to: s.day(10).addingTimeInterval(9 * 3600))
        part.sleep = [seg(-0.6, -0.2), seg(0, 6.9)]
        raw.replace(from: s.day(10), with: part)
        #expect(hours(raw.sleep) == [[-24.5, -17], [-0.6, -0.2], [0, 6.9]])
    }

    @Test func theSameDaysScoreTheSameInAnyTimeZone() throws {
        func days(_ zone: String) throws -> [DayResult] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try #require(TimeZone(identifier: zone))
            // Four weeks with no clock change in either place.
            let now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 15, minute: 30)))
            return Engine.run(raw: DemoData.make(days: 28, now: now, calendar: cal), tuning: Tuning(), now: now, calendar: cal).days
        }
        let here = try days("America/New_York"), there = try days("Asia/Tokyo")
        #expect(here.count == 28 && there.count == 28)
        for (a, b) in zip(here, there) {
            #expect(a.day != b.day)
            #expect(abs(a.batteryNow - b.batteryNow) < 0.001 && abs((a.wakeLevel ?? -1) - (b.wakeLevel ?? -1)) < 0.001)
            #expect(a.sleep?.score == b.sleep?.score && a.stressAvg == b.stressAvg)
        }
    }
}

@Suite struct HistoryTests {
    private let cal = Calendar(identifier: .gregorian)
    private func day(_ n: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: n))! }

    @Test func rollingAverageWaitsForThreeNights() {
        let points = (1...5).map { DayValue(day: day($0), value: Double($0 * 10)) }
        let line = History.rolling(points)
        #expect(line.map(\.day) == [day(3), day(4), day(5)])
        #expect(line.last?.value == 30)
    }

    @Test func rollingAverageDropsNightsOlderThanAWeek() {
        let points = [1, 2, 3, 20, 21, 22].map { DayValue(day: day($0), value: $0 < 10 ? 100 : 40) }
        #expect(History.rolling(points).last?.value == 40)
    }

    @Test func streakCountsOnlyTheLatestRun() {
        let points = [0.5, 0.1, 0.6, 0.9].enumerated().map { DayValue(day: day($0 + 1), value: $1) }
        #expect(History.streak(points, above: 0.3) == 2)
        #expect(History.streak(points, above: 1) == 0)
    }

    @Test func weekdayAveragesFollowTheCalendarOrder() {
        var monday = cal
        monday.firstWeekday = 2
        // 7 and 14 December 2026 are Mondays; the 13th is a Sunday.
        let points = [DayValue(day: day(7), value: 10), DayValue(day: day(14), value: 30), DayValue(day: day(13), value: 5)]
        let week = History.byWeekday(points, calendar: monday)
        #expect(week[0] == 20)
        #expect(week[6] == 5)
        #expect(week[1] == nil)
        #expect(History.weekdayLetters(monday).first == "M")
    }

    @Test func scorePartsReadAsWords() {
        #expect(Engine.partLabel(points: 50, max: 50) == "Excellent")
        #expect(Engine.partLabel(points: 40, max: 50) == "Good")
        #expect(Engine.partLabel(points: 16, max: 30) == "Fair")
        #expect(Engine.partLabel(points: 9, max: 20) == "Poor")
        #expect(Engine.partLabel(points: 0, max: 0) == "Poor")
    }

    @Test func stepsByNowCountsWholeHoursAndPartOfThisOne() {
        var d = DayResult(day: day(1), isToday: false, blocks: [], lastIndex: 0, batteryStart: 50, batteryNow: 50, batteryLow: 50)
        d.stepsHourly[8] = 1000
        d.stepsHourly[9] = 600
        #expect(History.steps(d, by: 9, share: 0.5) == 1300)
        #expect(History.steps(d, by: 8, share: 0) == 0)
        #expect(History.usualSteps([d, d], by: 9, share: 0.5) == nil)
        #expect(History.usualSteps([d, d, d], by: 10, share: 0) == 1600)
    }

    @Test func aReadingIsHighAt130Or80() {
        #expect(PressureReading(date: day(1), systolic: 129.4, diastolic: 79.4).isHigh == false)
        #expect(PressureReading(date: day(1), systolic: 130, diastolic: 70).isHigh)
        #expect(PressureReading(date: day(1), systolic: 118, diastolic: 80).isHigh)
    }

    @Test func usualRangeNeedsFiveValues() {
        #expect(Engine.usualRange([1, 2, 3, 4]) == nil)
        #expect(Engine.usualRange([1, 2, 3, 4, 5]) == UsualRange(lo: 2, hi: 4))
    }
}

@Suite struct ReadingTests {
    private let cal = Calendar(identifier: .gregorian)
    private var morning: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 19))! }

    private func night(asleep: Double, late: Double) -> SleepResult {
        var s = SleepResult(bedtime: morning, wake: morning, asleepMin: asleep, awakeMin: 10, remMin: 0, coreMin: asleep, deepMin: 0,
                            wakeCount: 1, durationPts: 40, bedtimePts: 20, interruptionPts: 16, segments: [])
        s.bedRelMin = late
        s.usualBedRelMin = 0
        return s
    }

    private func base() -> Baselines {
        var b = Baselines()
        b.usualWake = UsualRange(lo: 83, hi: 89)
        b.usualStress = UsualRange(lo: 16, hi: 30)
        b.usualRHR = UsualRange(lo: 54, hi: 57)
        b.usualHRV = UsualRange(lo: 55, hi: 60)
        return b
    }

    @Test func batterySaysTheStartAndTheDrain() {
        var d = DayResult(day: morning, isToday: true, blocks: [], lastIndex: 0, batteryStart: 50, batteryNow: 75, batteryLow: 75)
        d.wakeLevel = 82
        d.sleep = night(asleep: 386, late: 69)
        d.drainedIdle = 4
        d.drainedStress = 2
        d.stressAvg = 27
        d.vitals.restingHR = 54
        d.vitals.hrv = 57
        #expect(Reading.battery(d, baselines: base(), tuning: Tuning()) ==
            "You woke at 82, below your usual, after a short night of 6h 26m. Since then it has dropped 7, mostly from being awake.")
    }

    @Test func batteryNamesTheBiggestDrain() {
        var d = DayResult(day: morning, isToday: true, blocks: [], lastIndex: 0, batteryStart: 50, batteryNow: 24, batteryLow: 24)
        d.wakeLevel = 85
        d.sleep = night(asleep: 490, late: 5)
        d.drainedStress = 30
        d.drainedActivity = 20
        d.stressAvg = 44
        d.vitals.restingHR = 55
        d.vitals.hrv = 41
        #expect(Reading.battery(d, baselines: base(), tuning: Tuning()) ==
            "You woke at 85, about your usual, after 8h 10m of sleep. Since then it has dropped 61, mostly from stress.")
    }

    @Test func weightSaysTheLastStepAndTheTrend() {
        let entries = [(40.0, 172.0), (20, 171.2), (0, 170.6)].map { PointSample(date: morning.addingTimeInterval(-$0.0 * 86400), value: $0.1) }
        #expect(Reading.weight(entries, days: 30, now: morning) == "Down 0.6 lb from the entry before, and down 0.6 lb over the last 30 days.")
        #expect(Reading.weight(entries, days: 365, now: morning) == "Down 0.6 lb from the entry before, and down 1.4 lb over the last year. Across 3 entries you ranged from 170.6 to 172.0 lb.")
        #expect(Reading.weight([], days: 30, now: morning) == "No weight entries yet.")
        let more = entries + [PointSample(date: morning.addingTimeInterval(3600), value: 171.0)]
        #expect(Reading.weight(more, days: 30, now: morning.addingTimeInterval(7200)) ==
            "Up 0.4 lb from the entry before, and down 0.2 lb over the last 30 days. Across 3 entries you ranged from 170.6 to 171.2 lb.")
    }

    @Test func periodsAreSummedUpInTwoSentences() {
        #expect(Reading.sleepHistory(hours: [8.2, 5.5, 7], goal: 8) ==
            "You met your goal of 8h 00m on 1 of 3 nights and slept under 6 hours on 1. Your longest night was 8h 12m and your shortest 5h 30m.")
        #expect(Reading.stressHistory(averages: [20, 40], high: [10, 75]) ==
            "Daily stress ran from 20 to 40. 1 of 2 days had an hour or more in the high zone.")
        #expect(Reading.batteryHistory(wake: [80, 90], low: [20, 30]) ==
            "You woke between 80 and 90. Days bottomed out at 25 on average, 20 at the lowest.")
        let wake = Array(repeating: 80.0, count: 7) + Array(repeating: 86.0, count: 7)
        #expect(Reading.batteryHistory(wake: wake, low: []) == "You woke between 80 and 86. The last 7 mornings averaged 86, higher than before.")
    }

    @Test func batteryTodaySaysWhereItIsHeading() {
        var d = DayResult(day: morning, isToday: true, blocks: [], lastIndex: 0, batteryStart: 50, batteryNow: 70, batteryLow: 70)
        d.forecastBedtime = 41
        #expect(Reading.battery(d, baselines: Baselines(), tuning: Tuning()).hasSuffix("On pace for 41 by bedtime."))
    }

    @Test func aDayWithNoSleepSaysSo() {
        let d = DayResult(day: morning, isToday: false, blocks: [], lastIndex: 0, batteryStart: 60, batteryNow: 41, batteryLow: 30)
        #expect(Reading.battery(d, baselines: Baselines(), tuning: Tuning()) ==
            "No sleep was recorded for this night, so the day started from the level before it. It ended the day at 41. Its lowest point was 30.")
    }
}

@Suite struct SummaryTests {
    private let morning = Date(timeIntervalSince1970: 1_797_000_000)

    private func day(today: Bool, now: Double, low: Double = 20) -> DayResult {
        DayResult(day: morning, isToday: today, blocks: [], lastIndex: 0, batteryStart: 50, batteryNow: now, batteryLow: low)
    }

    /// From two hours before the usual wake time, a today with no night is waiting for it, until the engine
    /// gives up and uses a typical night.
    @Test func aMorningWithNoNightYetIsWaitingForIt() {
        var base = Baselines()
        (base.nights, base.wakeRelMin) = (5, 415)
        var d = day(today: true, now: 30)
        d.lastIndex = 96   // 8:00 AM
        #expect(Summary.waitingForNight(d, baselines: base))
        d.lastIndex = 40   // 3:20 AM: still the night itself
        #expect(!Summary.waitingForNight(d, baselines: base))
        d.lastIndex = 96
        d.nightEstimated = true
        #expect(!Summary.waitingForNight(d, baselines: base))
        d.nightEstimated = false
        base.nights = 2    // too few nights to know when this person wakes
        #expect(!Summary.waitingForNight(d, baselines: base))
        base.nights = 5
        #expect(!Summary.waitingForNight(day(today: false, now: 30), baselines: base))
        d.batteryKnown = false   // no wearable, or a watch left off: nothing is on its way
        #expect(!Summary.waitingForNight(d, baselines: base))
    }

    @Test func whileWaitingThePageSaysSoAndJudgesNeitherBatteryNorSleep() {
        var base = Baselines()
        (base.nights, base.wakeRelMin) = (5, 415)
        var d = day(today: true, now: 18)   // low, carried over from yesterday
        d.lastIndex = 96
        let tiles = Summary.tiles(d, baselines: base, tuning: Tuning(), usualStepsByNow: nil, weights: [], calendar: .current)
        let words = Summary.words(d, tiles: tiles, tuning: Tuning())
        #expect(words.headline == "Waiting for last night's sleep.")
        #expect(words.line == "This may take a few minutes.")
        for kind in [Summary.Kind.battery, .sleep] {
            let tile = tiles.first { $0.kind == kind }
            #expect(tile?.word == "Waiting" && tile?.tone == .plain && tile?.flag == nil)
        }
        #expect(tiles.first { $0.kind == .battery }?.detail == "Last night not counted yet")
        #expect(Reading.battery(d, baselines: base, tuning: Tuning()) ==
            "Waiting for last night's sleep. Until it arrives, this is yesterday's level carried forward.")
    }

    /// The demo person whose watch has not synced: the whole path, from readings to the words on the page.
    @Test func theNightPendingPersonaIsWaiting() {
        let cal = Calendar.current
        let raw = DemoData.make(days: 62, now: .now, calendar: cal, persona: .nightPending)
        let out = Engine.run(raw: raw, tuning: Tuning(), now: raw.to, calendar: cal)
        guard let today = out.days.last else { Issue.record("no days"); return }
        #expect(today.sleep == nil && Summary.waitingForNight(today, baselines: out.baselines))
    }

    @Test func batteryTileSaysWhereTodayIsHeading() {
        var d = day(today: true, now: 55)
        d.wakeLevel = 86
        d.forecastBedtime = 16
        let tile = Summary.battery(d)
        #expect(tile.word == "Draining" && tile.tone == .fair)
        #expect(tile.detail == "Woke at 86 · 16 by bedtime")
        #expect(tile.flag == "Your battery is on pace for 16 by bedtime.")
        d.forecastBedtime = 45
        #expect(Summary.battery(d).word == "Steady" && Summary.battery(d).flag == nil)
    }

    @Test func anHourInTheHighZoneMakesAHighStressDay() {
        var d = day(today: false, now: 20, low: 15)
        d.stressAvg = 38
        d.highMin = 110
        let tile = Summary.stress(d, baselines: Baselines(), tuning: Tuning())
        #expect(tile.word == "High" && tile.tone == .poor && tile.detail == "1h 50m in the high zone")
        d.drainedStress = 40
        #expect(Summary.battery(d).flag == "Your battery ended at 20, drained mostly by stress.")
    }

    @Test func theHeadlineNamesTheStateAndItsCause() {
        var d = day(today: true, now: 55)
        d.forecastBedtime = 16
        let sleep = Summary.Tile(kind: .sleep, title: "Sleep", value: "61", word: "Fair", tone: .fair, share: 0.6, detail: "", flag: "Sleep was 1h 35m short of your goal.")
        let tiles = [Summary.battery(d), sleep]
        #expect(Summary.headline(d, tiles: tiles, tuning: Tuning()) == "Draining fast.")
        #expect(Summary.line(tiles) == "Your battery is on pace for 16 by bedtime. Sleep is also fair.")
        #expect(Summary.line(tiles, today: false).hasSuffix("Sleep was also fair."))
        let calm = day(today: true, now: 60)
        #expect(Summary.headline(calm, tiles: [Summary.battery(calm)], tuning: Tuning()) == "A steady day so far.")
        #expect(Summary.line([Summary.battery(calm)]) == "Everything is in your usual range or better.")
    }

    @Test func weightUsesTheEntriesUpToThatDay() {
        let cal = Calendar.current, d = day(today: false, now: 50)
        let entries = [(20.0, 172.0), (3, 171.0), (-2, 169.0)].map { PointSample(date: morning.addingTimeInterval(-$0.0 * 86400), value: $0.1) }
        let tile = Summary.weight(d, entries: entries, calendar: cal)
        #expect(tile.value == "171.0" && tile.word == "Down" && tile.detail == "−1.0 lb in 30 days")
        #expect(Summary.weight(d, entries: [], calendar: cal).word == "No entries")
    }

    /// The whole page on the invented history, today and yesterday: no empty word, value or detail.
    @Test func everyTileReadsCleanlyOnDemoData() {
        let cal = Calendar.current, now = Date.now
        let raw = DemoData.make(days: 62, now: now, calendar: cal)
        let out = Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal)
        for d in out.days.suffix(2) {
            let tiles = Summary.tiles(d, baselines: out.baselines, tuning: Tuning(), usualStepsByNow: 4000, weights: raw.weight, calendar: cal)
            let words = Summary.words(d, tiles: tiles, tuning: Tuning())
            #expect(tiles.count == 6 && words.headline.hasSuffix(".") && words.line.hasSuffix("."))
            for tile in tiles {
                #expect(!tile.word.isEmpty && !tile.value.isEmpty && !tile.detail.isEmpty && (0...1).contains(tile.share), "\(tile.title)")
            }
        }
    }
}

@Suite struct NudgeTests {
    private let cal = Calendar.current
    /// 8:30 on a fixed morning, local time.
    private var morning: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 8, minute: 30)) ?? .now }

    private func today(wakeAgoMin: Double = 60) -> DayResult {
        var d = DayResult(day: cal.startOfDay(for: morning), isToday: true, blocks: [], lastIndex: 0, batteryStart: 40, batteryNow: 78, batteryLow: 40)
        d.wakeLevel = 86
        let wake = morning.addingTimeInterval(-wakeAgoMin * 60)
        d.sleep = SleepResult(bedtime: wake.addingTimeInterval(-7 * 3600), wake: wake, asleepMin: 385, awakeMin: 13, remMin: 80, coreMin: 220, deepMin: 85,
                              wakeCount: 2, durationPts: 40, bedtimePts: 22, interruptionPts: 14, segments: [], bedRelMin: 0, wakeRelMin: 420)
        return d
    }

    @Test func theMorningOneSaysTheNightAndTheStart() {
        var base = Baselines()
        base.usualWake = UsualRange(lo: 88, hi: 93)
        let message = Nudge.morning(today(), baselines: base, tuning: Tuning())
        #expect(message == Nudge.Message(title: "Slept 6h 25m · sleep score 76", body: "Your battery starts at 86, below your usual, after a short night. Worth taking it easy today."))
        // A high start after a full night suggests a workout; a short night or a raised resting heart rate holds that back.
        var rested = today()
        rested.wakeLevel = 95
        rested.sleep?.asleepMin = 470
        #expect(Nudge.morning(rested, baselines: base, tuning: Tuning())?.body == "Your battery starts at 95, above your usual. A good day for a hard workout.")
        base.usualRHR = UsualRange(lo: 54, hi: 57)
        rested.vitals.restingHR = 61
        #expect(Nudge.morning(rested, baselines: base, tuning: Tuning())?.body == "Your battery starts at 95, above your usual.")
        // An ordinary start says only the facts.
        var plain = today()
        plain.wakeLevel = 90
        plain.sleep?.asleepMin = 470
        #expect(Nudge.morning(plain, baselines: base, tuning: Tuning())?.body == "Your battery starts at 90, about your usual.")
    }

    @Test func theMorningOneGoesOnceAndOnlyAfterTheNightIsOver() {
        #expect(Nudge.morningIsDue(today(), now: morning, lastSent: nil, calendar: cal))
        // Already sent today.
        #expect(!Nudge.morningIsDue(today(), now: morning, lastSent: morning.addingTimeInterval(-600), calendar: cal))
        // Yesterday's does not block today's.
        #expect(Nudge.morningIsDue(today(), now: morning, lastSent: morning.addingTimeInterval(-86400), calendar: cal))
        // The night ended three minutes ago: wait for the next read.
        #expect(!Nudge.morningIsDue(today(wakeAgoMin: 3), now: morning, lastSent: nil, calendar: cal))
        // No sleep yet.
        var none = today()
        none.sleep = nil
        #expect(!Nudge.morningIsDue(none, now: morning, lastSent: nil, calendar: cal))
    }

    @Test func theWidgetThatChangesWithTheDayHasThreeSentences() {
        var d = today()
        #expect(WidgetWords.morning(d) == "Slept 6h 25m. Your battery starts at 86.")
        d.batteryNow = 56
        d.forecastBedtime = 12
        #expect(WidgetWords.now(d) == "Your battery is at 56, on pace for 12 by bedtime.")
        // Running out: the evening suggests an early night, in the notification's words.
        #expect(WidgetWords.evening(d, baselines: Baselines(), tuning: Tuning()).hasSuffix("An early night would suit your battery."))
        // Plenty left after a full night: room to use it. After a short night it only says the number.
        d.forecastBedtime = 40
        d.batteryNow = 64
        #expect(WidgetWords.evening(d, baselines: Baselines(), tuning: Tuning()).hasSuffix("Your battery is at 64."))
        d.sleep?.asleepMin = 470
        #expect(WidgetWords.evening(d, baselines: Baselines(), tuning: Tuning()).hasSuffix("Room for a walk or a workout this evening."))
        // No sleep: no morning face.
        d.sleep = nil
        #expect(WidgetWords.morning(d) == nil)
    }

    @Test func theNightBecomesARowOfStages() {
        var d = today()
        let bed = d.sleep!.bedtime
        d.sleep?.segments = [SleepSegment(start: bed, end: bed.addingTimeInterval(3.5 * 3600), stage: .deep),
                             SleepSegment(start: bed.addingTimeInterval(3.5 * 3600), end: bed.addingTimeInterval(7 * 3600), stage: .rem)]
        #expect(WidgetWords.stages(d.sleep!, count: 4) == [3, 3, 1, 1])
    }

    @Test func theChangingWidgetPicksItsFaceByTheHour() {
        var s = WidgetSnapshot.placeholder
        let day = cal.startOfDay(for: morning)
        s.updated = day.addingTimeInterval(8 * 3600)
        #expect(WidgetPart.at(day.addingTimeInterval(8 * 3600), s, calendar: cal) == .morning)
        #expect(WidgetPart.at(day.addingTimeInterval(14 * 3600), s, calendar: cal) == .day)
        #expect(WidgetPart.at(day.addingTimeInterval(20 * 3600), s, calendar: cal) == .evening)
        // Numbers from another day never show as this morning's or this evening's.
        #expect(WidgetPart.at(day.addingTimeInterval(32 * 3600), s, calendar: cal) == .day)
        s.morningText = nil
        #expect(WidgetPart.at(day.addingTimeInterval(8 * 3600), s, calendar: cal) == .day)
    }

    @Test func theEveningOneSumsUpTheDay() {
        var d = today()
        d.batteryNow = 32
        d.stressAvg = 30
        d.highMin = 110
        #expect(Nudge.evening(d, baselines: Baselines(), tuning: Tuning()) ==
            Nudge.Message(title: "A tiring day with high stress", body: "Your battery is at 32, down 54 since waking. Your stress averaged 30, with 1h 50m in the high zone."))
    }

    @Test func theEveningOneIsLeftWaitingOnlyWhenItIsDue() throws {
        let day = today(), tuning = Tuning(), base = Baselines()
        // Half past seven in the evening.
        let now = cal.startOfDay(for: morning).addingTimeInterval(19.5 * 3600)
        func plan(_ day: DayResult?, on: Bool = true, allowed: Bool = true, at hour: Int = 21) -> (message: Nudge.Message, at: Date)? {
            Nudge.eveningToSchedule(day, isOn: on, isAllowed: allowed, minutes: hour * 60, now: now, baselines: base, tuning: tuning, calendar: cal)
        }
        let due = try #require(plan(day))
        #expect(due.message == Nudge.evening(day, baselines: base, tuning: tuning))
        #expect(cal.dateComponents([.day, .hour, .minute], from: due.at) == DateComponents(day: 19, hour: 21, minute: 0))
        // Moved to an hour that has passed, the one set for later must not stay.
        #expect(plan(day, at: 19) == nil)
        #expect(plan(day, on: false) == nil)
        #expect(plan(day, allowed: false) == nil)
        #expect(plan(nil) == nil)
        var yesterday = day
        yesterday.isToday = false
        #expect(plan(yesterday) == nil)
        var unknown = day
        unknown.batteryKnown = false
        #expect(plan(unknown) == nil)
    }

    @Test func highStressNeedsHalfAnHourAndRespectsTheGap() {
        var d = today()
        let now = morning.addingTimeInterval(4 * 3600)
        // Eight high blocks in the last hour is 40 minutes.
        d.blocks = (0..<12).map { i in
            var b = Block(start: now.addingTimeInterval(Double(i - 12) * 300), kind: .still, battery: 60)
            b.stress = i < 8 ? 75 : 40
            return b
        }
        d.stressNow = 40
        d.stressNowAt = now.addingTimeInterval(-300)
        #expect(Nudge.highMinutesLastHour(d, now: now, tuning: Tuning()) == 40)
        #expect(Nudge.highStress(d, now: now, tuning: Tuning()) == Nudge.Message(title: "Your stress has been high", body: "40m of the last hour were in the high zone. A good moment for a break."))
        #expect(Nudge.highStressIsDue(d, now: now, lastSent: nil, tuning: Tuning()))
        #expect(!Nudge.highStressIsDue(d, now: now, lastSent: now.addingTimeInterval(-3600), tuning: Tuning()))
        // A stale read says nothing about now.
        d.stressNowAt = now.addingTimeInterval(-3600)
        #expect(!Nudge.highStressIsDue(d, now: now, lastSent: nil, tuning: Tuning()))
        // Four high blocks is only 20 minutes.
        for i in 4..<8 { d.blocks[i].stress = 40 }
        #expect(Nudge.highStress(d, now: now, tuning: Tuning()) == nil)
    }
}

@Suite struct NudgeTipTests {
    private let cal = Calendar.current
    private func at(_ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: hour, minute: 30)) ?? .now }
    private func day(battery: Double, forecast: Double?) -> DayResult {
        var d = DayResult(day: cal.startOfDay(for: at(12)), isToday: true, blocks: [], lastIndex: 0, batteryStart: 40, batteryNow: battery, batteryLow: 40)
        d.forecastBedtime = forecast
        d.hasReadings = true
        return d
    }

    @Test func plentyLeftInTheEveningSuggestsUsingIt() {
        let d = day(battery: 68, forecast: 45)
        #expect(Nudge.batteryTip(d, now: at(18), baselines: Baselines(), tuning: Tuning(), lastSent: nil, calendar: cal) ==
            Nudge.Message(title: "Your battery is still at 68", body: "Room for a walk or a workout this evening."))
        // Not before 5 PM, not after 9 PM, and only once a day.
        #expect(Nudge.batteryTip(d, now: at(16), baselines: Baselines(), tuning: Tuning(), lastSent: nil, calendar: cal) == nil)
        #expect(Nudge.batteryTip(d, now: at(21), baselines: Baselines(), tuning: Tuning(), lastSent: nil, calendar: cal) == nil)
        #expect(Nudge.batteryTip(d, now: at(18), baselines: Baselines(), tuning: Tuning(), lastSent: at(17), calendar: cal) == nil)
    }

    @Test func runningOutSuggestsAnEarlyNight() {
        let d = day(battery: 31, forecast: 10)
        #expect(Nudge.batteryTip(d, now: at(16), baselines: Baselines(), tuning: Tuning(), lastSent: nil, calendar: cal) ==
            Nudge.Message(title: "Your battery is running out", body: "It is at 31, on pace for 10 by bedtime. An early night would suit it."))
        // In between there is nothing to say.
        #expect(Nudge.batteryTip(day(battery: 45, forecast: 30), now: at(18), baselines: Baselines(), tuning: Tuning(), lastSent: nil, calendar: cal) == nil)
    }

    @Test func stressEasingIsSaidOnceAfterAHighOne() {
        let now = at(15)
        var d = day(battery: 50, forecast: 30)
        d.stressNow = 24
        d.stressNowAt = now.addingTimeInterval(-300)
        let high = now.addingTimeInterval(-3600)
        #expect(Nudge.eased(d, now: now, tuning: Tuning(), highSentAt: high, easedFor: nil) ==
            Nudge.Message(title: "Your stress has eased", body: "It is 24 now, back in the low zone."))
        // Already said for that one, or no high one was sent, or stress is still up.
        #expect(Nudge.eased(d, now: now, tuning: Tuning(), highSentAt: high, easedFor: high) == nil)
        #expect(Nudge.eased(d, now: now, tuning: Tuning(), highSentAt: nil, easedFor: nil) == nil)
        d.stressNow = 55
        #expect(Nudge.eased(d, now: now, tuning: Tuning(), highSentAt: high, easedFor: nil) == nil)
    }
}

@Suite struct WidgetConfigurationTests {
    @Test func theAppAndEmbeddedWidgetUseTheSameGroup() throws {
        let app = Bundle.main
        let plugins = try #require(app.builtInPlugInsURL)
        let widget = try #require(Bundle(url: plugins.appendingPathComponent("BatteryWidget.appex")))
        let group = try #require(app.object(forInfoDictionaryKey: "BatteryAppGroup") as? String)
        #expect(group.hasPrefix("group.") && !group.contains("$("))
        #expect(widget.object(forInfoDictionaryKey: "BatteryAppGroup") as? String == group)
        #expect(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil)
    }
}

@Suite struct HealthArchiveTests {
    /// The wider export carries Battery's own file whole, names itself so the cleanup finds it, and reads back.
    @Test func theWiderExportHoldsBatterysOwnAndReadsBack() throws {
        let cal = Calendar.current, now = Date.now
        let raw = DemoData.make(days: 10, now: now, calendar: cal)
        let out = Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal)
        var archive = HealthArchive(exportedAt: now, appVersion: "1", timeZone: cal.timeZone.identifier, range: .year, from: now.addingTimeInterval(-365 * 86400), to: now,
                                    battery: ExportFile(raw: raw, days: out.days, baselines: out.baselines, tuning: Tuning(), isDemo: true, version: "1"))
        archive.daily["StepCount"] = HealthArchive.Series(unit: "count", kind: "sum", columns: ["day", "sum"], rows: [[1_797_000_000, 8123]])
        archive.events["AppleStandHour"] = HealthArchive.Series(unit: "count, min", kind: "events", columns: ["day", "count", "minutes"], rows: [[1_797_000_000, 12, 720]])
        #expect(archive.fileName.hasPrefix("battery-export-health-year-") && archive.fileName.hasSuffix(".json"))
        #expect(HealthArchive.name("HKQuantityTypeIdentifierStepCount") == "StepCount")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(HealthArchive.self, from: archive.json())
        #expect(back.battery.days.count == out.days.count && back.daily["StepCount"]?.rows.first?[1] == 8123 && back.range == .year)
        // "Everything" has no first day.
        archive.from = nil
        archive.range = .everything
        #expect(try decoder.decode(HealthArchive.self, from: archive.json()).from == nil)
    }
}

@Suite struct PersonaTests {
    private let morning = Date(timeIntervalSince1970: 1_797_000_000)

    @Test func overlappingSleepSourcesAreCountedOnce() {
        func seg(_ from: Double, _ to: Double, _ stage: SleepStage) -> SleepSegment {
            SleepSegment(start: morning.addingTimeInterval(from * 60), end: morning.addingTimeInterval(to * 60), stage: stage)
        }
        // A watch's stages, and a second source that calls the whole night "asleep" and runs 20 minutes longer.
        let both = [seg(0, 60, .core), seg(60, 90, .deep), seg(90, 100, .awake), seg(100, 200, .rem), seg(0, 220, .unspecified)]
        let one = Engine.resolved(both)
        #expect(one.filter(\.stage.isAsleep).reduce(0) { $0 + $1.minutes } == 220)
        #expect(one.map(\.stage) == [.core, .deep, .unspecified, .rem, .unspecified])
        // Nothing overlapping comes back untouched.
        let alone = Array(both.dropLast())
        #expect(Engine.resolved(alone).map(\.minutes) == alone.map(\.minutes))
    }

    /// Every persona through the formulas and every page's words: nothing empty, no "nan", no number out of range.
    @Test(arguments: DemoData.Persona.allCases) func everyPageReadsCleanly(_ persona: DemoData.Persona) {
        let cal = Calendar.current, now = Date.now
        let raw = DemoData.make(days: 62, now: now, calendar: cal, persona: persona)
        let out = Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal)
        guard let today = out.days.last, out.days.count > 31 else { Issue.record("no days"); return }
        let month = Array(out.days.suffix(30))
        for d in out.days.suffix(3) {
            #expect((1...100).contains(d.batteryNow) && (1...100).contains(d.batteryLow), "\(persona) battery")
            // A battery at the floor is only believable when there were readings behind it.
            if d.batteryKnown { #expect(d.batteryNow > 3, "\(persona) battery \(d.batteryNow)") }
            if let s = d.sleep { #expect(s.asleepMin > 0 && s.asleepMin <= 16 * 60 && (0...100).contains(s.score), "\(persona) sleep \(s.asleepMin)") }
            let tiles = Summary.tiles(d, baselines: out.baselines, tuning: Tuning(), usualStepsByNow: 4000, weights: raw.weight, calendar: cal)
            let words = Summary.words(d, tiles: tiles, tuning: Tuning())
            var texts = [words.headline, words.line, Reading.battery(d, baselines: out.baselines, tuning: Tuning()),
                         Reading.stress(d, baselines: out.baselines), Reading.sleep(d, baselines: out.baselines, tuning: Tuning()),
                         Reading.pressure(d, month: month)]
            texts += tiles.flatMap { [$0.word, $0.value, $0.detail] }
            for text in texts {
                #expect(!text.isEmpty && !text.contains("  ") && !text.lowercased().contains("nan") && !text.contains("inf"), "\(persona): \(text)")
            }
            if d.isToday {
            }
        }
        _ = today
    }

    @Test func emptyDaysLeaveTheBatteryWhereItWas() {
        let cal = Calendar.current, now = Date.now
        // A new watch: only the last four days have readings.
        let week = Engine.run(raw: DemoData.make(days: 62, now: now, calendar: cal, persona: .firstWeek), tuning: Tuning(), now: now, calendar: cal)
        let empty = week.days.filter { !$0.hasReadings }
        #expect(empty.count >= 50 && empty.allSatisfy { $0.batteryNow == 60 && !$0.batteryKnown })
        // Their curve is level too, with nothing counted as drained.
        #expect(empty.allSatisfy { day in day.totalDrain == 0 && day.blocks.filter { $0.kind != .future }.allSatisfy { $0.battery == 60 } })
        if let first = week.days.first(where: \.hasReadings) { #expect(first.batteryStart == 60 && first.batteryKnown) }
        // Four days in, the new watch reads about what the same person's long history reads. The drain scale is
        // learned from only a few days, and with stress weighing more the gap grows late in the day, so 15 points.
        let full = Engine.run(raw: DemoData.make(days: 62, now: now, calendar: cal, persona: .watch), tuning: Tuning(), now: now, calendar: cal)
        if let new = week.days.last?.batteryNow, let old = full.days.last?.batteryNow { #expect(abs(new - old) <= 15, "\(new) against \(old)") }
        // No wearable at all: battery is never known, and the words say why.
        let phone = Engine.run(raw: DemoData.make(days: 62, now: now, calendar: cal, persona: .phoneOnly), tuning: Tuning(), now: now, calendar: cal)
        guard let today = phone.days.last else { Issue.record("no days"); return }
        #expect(!today.batteryKnown)
        #expect(Summary.battery(today).value == "–" && Summary.battery(today).flag == nil)
        #expect(Reading.battery(today, baselines: phone.baselines, tuning: Tuning()) ==
            "Battery is worked out from heart rate and sleep, and none reached Apple Health today.")
        // No step pace is given: against one, a morning run of this test reads "behind" and changes the line.
        let tiles = Summary.tiles(today, baselines: phone.baselines, tuning: Tuning(), usualStepsByNow: nil, weights: [], calendar: cal)
        #expect(Summary.words(today, tiles: tiles, tuning: Tuning()) ==
            Summary.Words(headline: "Not much to go on today.", line: "Battery, stress and sleep need heart rate and sleep from a wearable."))
    }

    @Test func bloodPressureReadsTheSameWithOrWithoutAReadingToday() {
        let cal = Calendar.current, now = Date.now
        let out = Engine.run(raw: DemoData.make(days: 62, now: now, calendar: cal, persona: .dailyPressure), tuning: Tuning(), now: now, calendar: cal)
        guard let today = out.days.last, let latest = out.days.dropLast().last?.pressure.last else { Issue.record("no readings"); return }
        #expect(today.pressure.isEmpty)
        let text = Reading.pressure(today, month: Array(out.days.suffix(30)), latest: latest, latestWhen: "yesterday")
        #expect(text.hasPrefix("The latest reading, yesterday, was \(latest.text), "))
        #expect(text.contains("in the last 30 averaged 130/80 or above.") && text.contains(" The last 7 averaged "))
        // Three sentences, and short enough for the hero's four lines.
        #expect(text.count <= 170, "\(text.count): \(text)")
    }

    @Test func aSecondSleepSourceDoesNotLengthenTheNight() {
        let cal = Calendar.current, now = Date.now
        func nights(_ persona: DemoData.Persona) -> [Double] {
            let raw = DemoData.make(days: 30, now: now, calendar: cal, persona: persona)
            return Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal).days.dropLast().compactMap { $0.sleep?.asleepMin }
        }
        let one = nights(.watch), two = nights(.twoSleepSources)
        #expect(one.count == two.count && !one.isEmpty)
        // The second source adds its 15 minutes of margin and fills the short wakes, never a second night.
        for (a, b) in zip(one, two) { #expect(b >= a && b - a <= 45, "\(a) against \(b)") }
    }
}

@Suite struct ReadingDemoTests {
    /// Every page's reading on the invented history: none may be empty, and none may carry a stray gap or "nan".
    @Test func everyPageReadsCleanlyOnDemoData() {
        let cal = Calendar.current, now = Date.now
        let raw = DemoData.make(days: 62, now: now, calendar: cal)
        let out = Engine.run(raw: raw, tuning: Tuning(), now: now, calendar: cal)
        guard let today = out.days.last, out.days.count > 31 else { Issue.record("no demo days"); return }
        let yesterday = out.days[out.days.count - 2], month = Array(out.days.suffix(30))
        let texts: [(String, String)] = [
            ("battery", Reading.battery(today, baselines: out.baselines, tuning: Tuning())),
            ("battery, yesterday", Reading.battery(yesterday, baselines: out.baselines, tuning: Tuning())),
            ("stress", Reading.stress(today, baselines: out.baselines)),
            ("stress, yesterday", Reading.stress(yesterday, baselines: out.baselines)),
            ("sleep", Reading.sleep(today, baselines: out.baselines, tuning: Tuning())),
            ("weight", Reading.weight(raw.weight, days: 30, now: now)),
            ("pressure", Reading.pressure(today, month: month)),
            ("sleep history", Reading.sleepHistory(hours: month.compactMap { $0.sleep.map { $0.asleepMin / 60 } }, goal: 8)),
            ("battery history", Reading.batteryHistory(wake: month.compactMap(\.wakeLevel), low: month.dropLast().map(\.batteryLow))),
            ("stress history", Reading.stressHistory(averages: month.compactMap { $0.stressAvg.map(Double.init) }, high: month.map(\.highMin))),
        ]
        for (page, text) in texts {
            #expect(!text.isEmpty && !text.contains("  ") && !text.lowercased().contains("nan") && text.hasSuffix("."), "\(page): \(text)")
        }
    }
}

@Suite struct TimeFrameTitleTests {
    let cal = Calendar(identifier: .gregorian)

    @Test func namesTheStretchOnShow() {
        let today = cal.startOfDay(for: .now)
        let back = cal.date(byAdding: .day, value: -20, to: today)!
        let first = cal.date(byAdding: .day, value: -6, to: back)!
        #expect(Fmt.stretchTitle(first: first, last: today, days: 7, today: today, calendar: cal) == "Last 7 days")
        #expect(Fmt.stretchTitle(first: first, last: today, days: 364, today: today, calendar: cal) == "Last year")
        #expect(Fmt.stretchTitle(first: first, last: back, days: 7, today: today, calendar: cal).contains("–"))
        #expect(Fmt.stretchTitle(first: today, last: today, days: 1, today: today, calendar: cal).hasPrefix("Today"))
    }

    @Test func anEarlierStretchIsNotTheLast() {
        let now = Date.now
        let entries = (0..<5).map { PointSample(date: now.addingTimeInterval(-Double($0) * 4 * 86400), value: 170 + Double($0)) }.reversed()
        let text = Reading.weight(Array(entries), days: 30, now: now, recent: false)
        #expect(text.contains("those 30 days"))
        #expect(!text.contains("the last 30 days"))
    }
}
