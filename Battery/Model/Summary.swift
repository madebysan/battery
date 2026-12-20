import Foundation

/// The summary page: the day in one headline, one line, and six tiles, for a ten-second look.
/// Written by rules from numbers the app has already worked out, like `Reading`. No HealthKit, no UI.
nonisolated enum Summary {
    enum Kind: String, Sendable, CaseIterable { case battery, stress, sleep, steps, heart, weight }

    /// How a tile's word is coloured: green, blue, orange, red, or grey when there is nothing to judge.
    enum Tone: Int, Sendable { case great, good, plain, fair, poor }

    struct Tile: Sendable, Identifiable, Equatable {
        var kind: Kind
        var title: String
        var value: String
        var unit: String?
        /// One word for where it stands: "Calm", "Good", "Draining".
        var word: String
        var tone: Tone
        /// Share of the strip filled, 0 to 1.
        var share: Double
        var detail: String
        /// A whole sentence about this tile, set only when it is fair or poor. The worst one leads the line.
        var flag: String?
        var id: Kind { kind }
    }

    /// Everything the page shows that is not a tile.
    struct Words: Sendable, Equatable {
        var headline: String
        var line: String
    }

    // MARK: - Tiles

    /// `usualStepsByNow` is how many steps the last two weeks had by this time of day, for today's pace.
    /// `weights` is every weight entry, oldest first.
    static func tiles(_ day: DayResult, baselines: Baselines, tuning: Tuning, usualStepsByNow: Double?, weights: [PointSample],
                      calendar: Calendar) -> [Tile] {
        var tiles = [battery(day), stress(day, baselines: baselines, tuning: tuning), sleep(day, tuning: tuning),
                     steps(day, baselines: baselines, usualByNow: usualStepsByNow), heart(day, baselines: baselines),
                     weight(day, entries: weights, calendar: calendar)]
        if waitingForNight(day, baselines: baselines) {
            // The level on show has had no night added to it, so neither tile is judged.
            for i in tiles.indices where tiles[i].kind == .battery || tiles[i].kind == .sleep {
                (tiles[i].word, tiles[i].tone, tiles[i].flag) = (waiting, .plain, nil)
                tiles[i].detail = tiles[i].kind == .battery ? "Last night not counted yet" : "Not on your iPhone yet"
            }
        }
        return tiles
    }

    /// The word on the battery and sleep tiles while last night's sleep has not reached the phone.
    static let waiting = "Waiting"

    /// The morning after a night the phone has not been given yet. A watch hands the night over some time after
    /// you wake, and until then the battery is yesterday's level carried forward. It lasts from two hours before
    /// your usual wake time until the night arrives, or until the engine gives up and uses a typical night
    /// (three hours after your usual wake time). It needs readings from yesterday, so it never shows for someone
    /// with no wearable.
    static func waitingForNight(_ day: DayResult, baselines: Baselines) -> Bool {
        // `batteryKnown` rules out a phone with no wearable, or a watch left off for days: nothing is on its way there.
        guard day.isToday, day.sleep == nil, !day.nightEstimated, day.batteryKnown, baselines.nights >= 3 else { return false }
        return Double(day.lastIndex) * 5 >= baselines.wakeRelMin - 120
    }

    private static func isWaiting(_ tiles: [Tile]) -> Bool { tiles.first { $0.kind == .sleep }?.word == waiting }

    static func battery(_ day: DayResult) -> Tile {
        guard day.batteryKnown else {
            return Tile(kind: .battery, title: "Battery", value: "–", word: "No data", tone: .plain, share: 0, detail: "Needs heart rate or sleep")
        }
        let now = day.batteryNow, w = Reading.whole
        var tile = Tile(kind: .battery, title: "Battery", value: w(now), word: "Steady", tone: .good, share: now / 100, detail: "")
        let woke = day.wakeLevel.map { "Woke at \(w($0))" }
        if day.isToday {
            if now < 25 {
                (tile.word, tile.tone, tile.flag) = ("Low", .poor, "Your battery is down to \(w(now)).")
            } else if let forecast = day.forecastBedtime, forecast < 20 {
                (tile.word, tile.tone, tile.flag) = ("Draining", .fair, "Your battery is on pace for \(w(forecast)) by bedtime.")
            } else if now >= 70 {
                (tile.word, tile.tone) = ("Charged", .great)
            }
            tile.detail = [woke, day.forecastBedtime.map { "\(w($0)) by bedtime" }].compactMap { $0 }.joined(separator: " · ")
        } else {
            let biggest = [("stress", day.drainedStress), ("activity", day.drainedActivity), ("being awake", day.drainedIdle)].max { $0.1 < $1.1 }
            let cause = biggest.flatMap { $0.1 >= 1 ? ", drained mostly by \($0.0)" : nil } ?? ""
            if now < 25 {
                (tile.word, tile.tone, tile.flag) = ("Low", .poor, "Your battery ended at \(w(now))\(cause).")
            } else if now < 40 {
                (tile.word, tile.tone, tile.flag) = ("Drained", .fair, "Your battery ended at \(w(now))\(cause).")
            }
            tile.detail = [woke, "lowest \(w(day.batteryLow))"].compactMap { $0 }.joined(separator: " · ")
        }
        if tile.detail.isEmpty { tile.detail = "No sleep recorded" }
        return tile
    }

    static func stress(_ day: DayResult, baselines: Baselines, tuning: Tuning) -> Tile {
        guard let value = day.isToday ? day.stressNow ?? day.stressAvg : day.stressAvg else {
            return Tile(kind: .stress, title: "Stress", value: "–", word: "No reading", tone: .plain, share: 0, detail: "Read while awake and still")
        }
        var tile = Tile(kind: .stress, title: "Stress", value: String(value), word: "Calm", tone: .great, share: Double(value) / 100, detail: "")
        let high = day.highMin >= 60
        switch tuning.zone(Double(value)) {
        case .low: break
        case .medium: (tile.word, tile.tone) = ("Medium", .fair)
        case .high: (tile.word, tile.tone) = ("High", .poor)
        }
        // A day with an hour or more in the high zone is a high day, whatever it averaged.
        if high { (tile.word, tile.tone) = ("High", .poor) }
        if high {
            tile.detail = "\(Reading.duration(day.highMin)) in the high zone"
            tile.flag = "Stress \(day.isToday ? "has spent" : "spent") \(Reading.duration(day.highMin)) in the high zone."
        } else {
            if let average = day.stressAvg, let place = Reading.position(Double(average), in: baselines.usualStress) {
                tile.detail = switch place {
                case .below: "Below your usual"
                case .within: "Within your usual"
                case .above: "Above your usual"
                }
            } else {
                tile.detail = day.stressAvg.map { "Averaging \($0)" } ?? "Just now"
            }
            if tile.tone == .poor { tile.flag = day.isToday ? "Stress is high right now." : "Stress averaged \(value), in the high zone." }
            if tile.tone == .fair { tile.flag = day.isToday ? "Stress is in the medium zone." : "Stress averaged \(value), in the medium zone." }
        }
        return tile
    }

    static func sleep(_ day: DayResult, tuning: Tuning) -> Tile {
        guard let sleep = day.sleep else {
            return Tile(kind: .sleep, title: "Sleep", value: "–", word: "No sleep", tone: .plain, share: 0, detail: "Nothing reached Apple Health")
        }
        let word = Engine.partLabel(points: sleep.score, max: 100)
        let tone: Tone = switch word {
        case "Excellent": .great
        case "Good": .good
        case "Fair": .fair
        default: .poor
        }
        var bed = "bed on time"
        if let off = sleep.bedtimeOffMin, abs(off) >= 30 { bed = "bed \(Reading.duration(abs(off))) \(off > 0 ? "late" : "early")" }
        var tile = Tile(kind: .sleep, title: "Sleep", value: String(sleep.score), word: word, tone: tone, share: Double(sleep.score) / 100,
                        detail: "\(Reading.duration(sleep.asleepMin)) · \(bed)")
        if tone == .fair || tone == .poor {
            let short = tuning.sleepGoalHours * 60 - sleep.asleepMin
            tile.flag = short >= 45 ? "Sleep was \(Reading.duration(short)) short of your goal." : "Sleep scored \(sleep.score)."
        }
        return tile
    }

    static func steps(_ day: DayResult, baselines: Baselines, usualByNow: Double?) -> Tile {
        let goal = baselines.usualSteps?.hi ?? 10_000
        var tile = Tile(kind: .steps, title: "Steps", value: Int(day.steps.rounded()).formatted(), word: "", tone: .plain,
                        share: min(1, day.steps / max(1, goal)),
                        detail: "Of \(baselines.usualSteps == nil ? "a goal of" : "a usual") \(Int(goal.rounded()).formatted())")
        if day.isToday {
            guard let usual = usualByNow, usual >= 200 else { tile.word = "So far"; return tile }
            let ratio = day.steps / usual
            if ratio > 1.15 { (tile.word, tile.tone) = ("Ahead", .great) }
            else if ratio < 0.85 { (tile.word, tile.tone, tile.flag) = ("Behind", .fair, "Steps are behind your usual pace.") }
            else { (tile.word, tile.tone) = ("On pace", .good) }
        } else {
            guard let usual = baselines.usualSteps else { tile.word = "Total"; return tile }
            if day.steps > usual.hi { (tile.word, tile.tone) = ("Above", .great) }
            else if day.steps < usual.lo { (tile.word, tile.tone, tile.flag) = ("Below", .fair, "Steps were below your usual.") }
            else { (tile.word, tile.tone) = ("Usual", .good) }
        }
        return tile
    }

    static func heart(_ day: DayResult, baselines: Baselines) -> Tile {
        guard let latest = day.hrLatest?.value else {
            return Tile(kind: .heart, title: "Heart rate", value: "–", word: "No readings", tone: .plain, share: 0, detail: "Nothing from the watch")
        }
        var share = 0.0
        if let lo = day.hrMin, let hi = day.hrMax, hi > lo { share = ((latest - lo) / (hi - lo)).clamped(0, 1) }
        var tile = Tile(kind: .heart, title: "Heart rate", value: Reading.whole(latest), unit: "bpm", word: "Usual", tone: .plain, share: share, detail: "")
        var parts: [String] = []
        if let resting = day.vitals.restingHR {
            parts.append("Resting \(Reading.whole(resting))")
            switch Reading.position(resting, in: baselines.usualRHR) {
            case .above: (tile.word, tile.tone, tile.flag) = ("Raised", .fair, "Resting heart rate \(day.isToday ? "is" : "was") above your usual.")
            case .below: (tile.word, tile.tone) = ("Below usual", .good)
            case .within: break
            case nil: tile.word = "Resting"
            }
        } else {
            tile.word = day.isToday ? "Latest" : "Last"
        }
        if let lo = day.hrMin, let hi = day.hrMax, hi > lo { parts.append("\(Reading.whole(lo)) to \(Reading.whole(hi))") }
        tile.detail = parts.isEmpty ? "No resting figure yet" : parts.joined(separator: " · ")
        return tile
    }

    /// The latest entry up to the end of the day shown, against the 30 days before it. No judgement: the app has no goal for weight.
    static func weight(_ day: DayResult, entries: [PointSample], calendar: Calendar) -> Tile {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day.day)) ?? day.day
        let upTo = entries.filter { $0.date < end }
        guard let latest = upTo.last else {
            return Tile(kind: .weight, title: "Weight", value: "–", word: "No entries", tone: .plain, share: 0, detail: "Add one from the weight page")
        }
        let month = upTo.filter { $0.date >= end.addingTimeInterval(-30 * 86400) }
        var tile = Tile(kind: .weight, title: "Weight", value: Reading.one(latest.value), unit: "lb", word: "Steady", tone: .plain, share: 0, detail: "")
        if let lo = month.map(\.value).min(), let hi = month.map(\.value).max(), hi > lo { tile.share = ((latest.value - lo) / (hi - lo)).clamped(0, 1) }
        if let first = month.first, first.date < latest.date {
            let d = latest.value - first.value
            if abs(d) >= 0.5 { tile.word = d < 0 ? "Down" : "Up" }
            tile.detail = abs(d) < 0.05 ? "Level over 30 days" : "\(d < 0 ? "−" : "+")\(Reading.one(abs(d))) lb in 30 days"
        } else {
            tile.word = "Latest"
            tile.detail = calendar.isDate(latest.date, inSameDayAs: day.day) ? "Logged this day" : "No other entry in 30 days"
        }
        return tile
    }

    // MARK: - Words

    static func words(_ day: DayResult, tiles: [Tile], tuning: Tuning) -> Words {
        Words(headline: headline(day, tiles: tiles, tuning: tuning), line: line(tiles, today: day.isToday))
    }

    /// The state of the battery, and the one thing that best explains it.
    static func headline(_ day: DayResult, tiles: [Tile], tuning: Tuning) -> String {
        if isWaiting(tiles) { return "Waiting for last night's sleep." }
        let battery = tiles.first { $0.kind == .battery }?.word ?? "Steady"
        // With no battery there is no state to name, so the headline says what is missing.
        if battery == "No data" { return day.isToday ? "Not much to go on today." : "Not much was recorded." }
        let stressHigh = tiles.first { $0.kind == .stress }?.word == "High"
        let short = day.sleep.map { tuning.sleepGoalHours * 60 - $0.asleepMin >= 45 } ?? false
        let goodNight = day.sleep.map { $0.score >= 85 } ?? false
        let bad = battery == "Low" || battery == "Draining" || battery == "Drained"
        let state: String = if day.isToday {
            switch battery {
            case "Low": "Running low"
            case "Draining": "Draining fast"
            case "Charged": "Well charged"
            default: "A steady day"
            }
        } else {
            switch battery {
            case "Low": "A draining day"
            case "Drained": "A tiring day"
            default: "A steady day"
            }
        }
        let after = day.isToday && state != "A steady day" ? "on" : "after"
        let cause: String? = if bad && stressHigh { day.isToday && battery != "Low" ? "under high stress" : "with high stress" }
        else if short { "\(after) a short night" }
        else if stressHigh { "with high stress" }
        else if goodNight { "after a good night" }
        else { nil }
        if let cause { return "\(state) \(cause)." }
        return state == "A steady day" && day.isToday ? "A steady day so far." : state + "."
    }

    /// The worst tile's sentence, then how the rest stand.
    /// `today` picks the tense of what is said about the other measures.
    static func line(_ tiles: [Tile], today: Bool = true) -> String {
        if isWaiting(tiles) { return "This may take a few minutes." }
        let off = tiles.filter { $0.flag != nil }.sorted { $0.tone.rawValue > $1.tone.rawValue }
        guard let worst = off.first, let flag = worst.flag else {
            let missing = tiles.filter { $0.value == "–" }.map { $0.title.lowercased() }
            if missing.count >= 3 { return "Battery, stress and sleep need heart rate and sleep from a wearable." }
            return "Everything is in your usual range or better."
        }
        // The other measures that are off, each with its own word: "Stress is also high, and sleep is fair."
        let others = off.dropFirst().map { tile in
            let verb = tile.kind == .steps ? (today ? "are" : "were") : (today ? "is" : "was")
            return (tile.title.lowercased(), verb, tile.word.lowercased())
        }
        guard let first = others.first else { return flag + " Everything else is in your usual range or better." }
        var rest = "\(first.0.prefix(1).uppercased() + first.0.dropFirst()) \(first.1) also \(first.2)"
        for other in others.dropFirst() { rest += ", and \(other.0) \(other.1) \(other.2)" }
        return flag + " " + rest + "."
    }
}
