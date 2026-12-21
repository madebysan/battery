import Foundation

/// Every constant the formulas use. These are untested starting points, adjustable on the
/// Tuning screen so the numbers can be compared with another app's and adjusted without a rebuild.
nonisolated struct Tuning: Codable, Equatable, Sendable {
    // Activity gate
    var activitySteps: Double = 50      // steps in 5 minutes that count as moving
    var activityKcal: Double = 12       // active kcal in 5 minutes that count as moving
    var cooldownMin: Double = 12        // minutes after a workout left unscored
    var settleBlocks: Double = 2        // blocks after ordinary movement left unscored while heart rate settles

    // Stress
    var stressAtStill: Double = 30      // score when heart rate equals your usual still level
    var stressSpan: Double = 22         // bpm above the still level that scores 100
    var hrvShare: Double = 0.4          // share of the score that comes from HRV when a reading is fresh (0 = heart rate only)
    var hrvHalving: Double = 50         // points added when HRV is half your usual waking level
    var hrvMinutes: Double = 30         // minutes an HRV reading keeps counting, fading as it ages
    var smoothing: Double = 0.75        // 1 = no smoothing between blocks
    var carryBlocks: Double = 1         // blocks a still reading stands in for when the next ones have none (0 = off)
    var lowMax: Double = 35
    var medMax: Double = 60

    // Battery: charging
    var sleepRate: Double = 0.019       // share of the remaining headroom gained per sleep block
    var deepWeight: Double = 1.4
    var remWeight: Double = 1.2
    var coreWeight: Double = 0.9
    var restRate: Double = 0.025        // same, for calm rest while awake: about +5 for 20 minutes at a level of 50
    var restBelow: Double = 25          // stress under this counts as calm: heart rate settled near or below your usual still level
    var restBlocks: Double = 3          // calm still blocks in a row before rest starts recharging (3 = 15 minutes)

    // Battery: draining (points per 5-minute block)
    var idleDrain: Double = 0.12
    var stressDrain: Double = 0.8       // multiplied by stress / 100
    var activityDrain: Double = 0.1     // flat part for a moving block; most of the cost is the energy burned
    var kcalDrain: Double = 0.04        // per active kcal in the block
    var slowBelow: Double = 25          // draining slows under this level
    var targetDailyDrain: Double = 70   // what a typical day should take off

    // Sleep score
    // 8 hours came closer to Apple's own sleep score than 7.5 did.
    var sleepGoalHours: Double = 8
    var shortNightHours: Double = 6     // under this, duration points fall away faster
    var sleepFloorHours: Double = 3.5   // a night this short or shorter earns no duration points
    var nightGapMin: Double = 180       // minutes awake that end a night; anything shorter is an interruption
    var wakeUpsFree: Double = 2         // wake-ups in a night that cost nothing

    /// Which set of defaults a saved copy was made under. See `init(from:)`.
    var formulaVersion: Double = 3
    var bedtimeToleranceMin: Double = 120
    var interruptionFullMin: Double = 75

    static let key = "tuning.v1"

    static func load() -> Tuning {
        guard let data = UserDefaults.standard.data(forKey: key),
              let t = try? JSONDecoder().decode(Tuning.self, from: data) else { return Tuning() }
        return t
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Tuning.key) }
    }

    func zone(_ stress: Double) -> StressZone {
        stress < lowMax ? .low : stress < medMax ? .medium : .high
    }
}

/// Reads saved values field by field, so a constant added later keeps its default
/// instead of throwing away everything that was tuned.
nonisolated extension Tuning {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Tuning()
        func value(_ key: CodingKeys, _ fallback: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? fallback }
        self = d
        activitySteps = value(.activitySteps, d.activitySteps)
        activityKcal = value(.activityKcal, d.activityKcal)
        cooldownMin = value(.cooldownMin, d.cooldownMin)
        settleBlocks = value(.settleBlocks, d.settleBlocks)
        stressAtStill = value(.stressAtStill, d.stressAtStill)
        stressSpan = value(.stressSpan, d.stressSpan)
        hrvShare = value(.hrvShare, d.hrvShare)
        hrvHalving = value(.hrvHalving, d.hrvHalving)
        hrvMinutes = value(.hrvMinutes, d.hrvMinutes)
        smoothing = value(.smoothing, d.smoothing)
        carryBlocks = value(.carryBlocks, d.carryBlocks)
        lowMax = value(.lowMax, d.lowMax)
        medMax = value(.medMax, d.medMax)
        sleepRate = value(.sleepRate, d.sleepRate)
        deepWeight = value(.deepWeight, d.deepWeight)
        remWeight = value(.remWeight, d.remWeight)
        coreWeight = value(.coreWeight, d.coreWeight)
        restRate = value(.restRate, d.restRate)
        restBelow = value(.restBelow, d.restBelow)
        restBlocks = value(.restBlocks, d.restBlocks)
        idleDrain = value(.idleDrain, d.idleDrain)
        stressDrain = value(.stressDrain, d.stressDrain)
        activityDrain = value(.activityDrain, d.activityDrain)
        kcalDrain = value(.kcalDrain, d.kcalDrain)
        slowBelow = value(.slowBelow, d.slowBelow)
        targetDailyDrain = value(.targetDailyDrain, d.targetDailyDrain)
        sleepGoalHours = value(.sleepGoalHours, d.sleepGoalHours)
        bedtimeToleranceMin = value(.bedtimeToleranceMin, d.bedtimeToleranceMin)
        interruptionFullMin = value(.interruptionFullMin, d.interruptionFullMin)
        shortNightHours = value(.shortNightHours, d.shortNightHours)
        sleepFloorHours = value(.sleepFloorHours, d.sleepFloorHours)
        nightGapMin = value(.nightGapMin, d.nightGapMin)
        wakeUpsFree = value(.wakeUpsFree, d.wakeUpsFree)
        // The defaults changed with formula version 2. A copy saved before then holds the old
        // defaults for anything that was never touched; those move to the new ones, and a value that was tuned stays.
        if value(.formulaVersion, 1) < 2 {
            func moved(_ current: inout Double, from old: Double, to new: Double) { if current == old { current = new } }
            moved(&stressAtStill, from: 25, to: d.stressAtStill)
            moved(&stressSpan, from: 30, to: d.stressSpan)
            moved(&smoothing, from: 0.6, to: d.smoothing)
            moved(&lowMax, from: 30, to: d.lowMax)
            moved(&activityDrain, from: 0.35, to: d.activityDrain)
            moved(&kcalDrain, from: 0.03, to: d.kcalDrain)
        }
        // Version 3: a typical day drains 70, not 60, and calm rest recharges at a rate you can notice.
        if value(.formulaVersion, 1) < 3 {
            if targetDailyDrain == 60 { targetDailyDrain = d.targetDailyDrain }
            // Calm rest recharges for real: a 20-minute rest is worth about 5 points, not a fraction of one.
            if restRate == 0.002 { restRate = d.restRate }
            if restBelow == 20 { restBelow = d.restBelow }
            // Stress weighs more, so a stressful day falls faster than a calm one.
            if stressDrain == 0.5 { stressDrain = d.stressDrain }
        }
    }
}
