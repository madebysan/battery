import Foundation
import Observation
import WidgetKit

@Observable
final class AppModel {
    enum Phase: Equatable {
        case launching, welcome, loading, ready
        case failed(String)
    }

    /// How much a refresh reads. `.full` is the whole history; `.today` asks Apple Health only for today and
    /// works out today alone, which is what the frequent cycle uses. `.today` becomes `.full` by itself when
    /// the day has changed or the last full read is getting old.
    enum RefreshKind { case full, today }

    static let historyDays = 62
    /// How often Apple Health is read again while the app is on screen. The heart rate page asks for 20 seconds,
    /// which is as close to live as a phone app gets: the watch decides when a reading reaches the phone.
    var liveRefreshSeconds = 60.0
    /// True while the app's window is in front. Set by the app as the scene comes and goes.
    private(set) var isOnScreen = false
    private static let demoKey = "useDemoData"
    /// Set once Apple Health has been connected and watched for new readings.
    private static let watchesKey = "watchesHealth"

    var phase: Phase = .launching
    var isDemo = false
    private(set) var tuning = Tuning.load()
    private(set) var baselines = Baselines()
    private(set) var days: [DayResult] = []
    private(set) var raw: RawData?
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    /// The read of Apple Health under way, and the one that follows it. Whatever is asked for during a read goes into
    /// that one follow-up, because the read under way may already be past what has just changed.
    private var reading: Task<Void, Never>?
    private var followUp: (kind: RefreshKind, task: Task<Void, Never>)?
    private var starting: Task<Void, Never>?
    /// Weight and blood pressure entered since the last read began. Apple Health has them, but that read may not.
    private var justSaved: (weight: [PointSample], pressure: [PressureReading]) = ([], [])
    /// Seconds between automatic reads when notices arrive in a burst.
    private static let refreshGap: TimeInterval = 60
    /// On screen, readings that arrive just after a read are shown within seconds, not a minute later.
    private static let onScreenGap: TimeInterval = 8
    private var catchUpPending = false
    private var catchUpFull = false
    /// When the whole history was last read. Today-only reads lean on it, so it is not allowed to get old.
    private var lastFullLoad: Date?
    private static let fullLoadEvery: TimeInterval = 30 * 60
    /// What the widget was last given, and when, so an unchanged minute does not rewrite it.
    private var widgetKey = ""
    private var widgetWrittenAt = Date.distantPast
    var dayIndex = 0
    /// True once the page on show has scrolled its hero away. The date in the top bar is plain text with nothing
    /// behind it, so it fades out then instead of sitting on top of the cards.
    var pageScrolled = false
    /// What the measure pages show: one day, or the last 7 or 30. Chosen from the menu on the day title.
    var period: Period = .day
    /// The weight page's own range: `.day` is 30 days, `.week` 90 days, `.month` a year.
    /// Weight's time frame: Week, Month or Year (a day holds one entry at most), and the last day on show (nil is today).
    var weightSpan: PressureSpan = .month
    var weightEnding: Date?
    /// What the blood pressure page shows at once. `-PressureSpan year` opens on another one, for screenshots.
    var pressureSpan = UserDefaults.standard.string(forKey: "PressureSpan").flatMap(PressureSpan.init) ?? .week
    /// How many days the history pages show: 30 or 60. Everything they draw is already in `days`.
    var historySpan = 30

    let calendar = Calendar.current
    private let health: HealthStore

    init(health: HealthStore = HealthStore()) { self.health = health }

    var day: DayResult? { days.indices.contains(dayIndex) ? days[dayIndex] : nil }
    var today: DayResult? { days.last }
    /// Last night's sleep has not reached the phone yet (`Summary.waitingForNight`).
    var isWaitingForNight: Bool { today.map { Summary.waitingForNight($0, baselines: baselines) } ?? false }
    /// When today's night was first read from Apple Health, for Diagnostics: it tells a late hand-over from the
    /// watch apart from a slow read by the app.
    private(set) var nightFirstRead: Date? = {
        guard let at = UserDefaults.standard.object(forKey: "nightFirstRead") as? Date, Calendar.current.isDateInToday(at) else { return nil }
        return at
    }()
    var canGoBack: Bool { dayIndex > 0 }
    var canGoForward: Bool { dayIndex < days.count - 1 }
    var hasHeartData: Bool { !(raw?.hr.isEmpty ?? true) }

    /// Launch flag for the Simulator, screenshots and UI checks.
    static var demoRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-DemoData") || UserDefaults.standard.bool(forKey: demoKey)
    }

    // MARK: - Starting up

    func start() async {
        // The window and a notice from Apple Health can both ask; they share one start.
        if let starting { return await starting.value }
        guard phase == .launching else { return }
        let task = Task { await launch() }
        starting = task
        await task.value
        starting = nil
    }

    private func launch() async {
        Self.clearOldExports()
        Self.removeOldSummary()
        #if targetEnvironment(simulator)
        // The Simulator's Apple Health is empty, so it shows demo data unless a test asks for the real path.
        let simulator = !ProcessInfo.processInfo.arguments.contains("-RealHealth")
        #else
        let simulator = false
        #endif
        if Self.demoRequested || simulator || !HealthStore.isAvailable {
            loadDemo()
        } else if await health.needsAccessRequest() {
            phase = .welcome
        } else {
            await refresh()
        }
    }

    /// Reads Apple Health, or shows the welcome page if the app has never asked for access: that page is the only
    /// place that asks, and reading before asking can only fail.
    func readOrWelcome() async {
        guard !isDemo else { return }
        // Someone who has answered the sheet belongs on the reading, even if the system fails to say whether it must be shown.
        let ask = await health.accessRequested() ? false : await health.needsAccessRequest()
        // Demo data may have been switched on in the meantime.
        guard !isDemo else { return }
        if ask { phase = .welcome } else { await refresh() }
    }

    /// The window has come to the front. Whatever state a background wake-up left behind is put right here:
    /// Apple Health cannot be read while the phone is locked, so a wake-up in a pocket can end in "failed"
    /// (or on the welcome screen) with nobody looking.
    func cameOnScreen() async {
        isOnScreen = true
        switch phase {
        case .launching:
            await start()
        case .welcome:
            if !isDemo, !(await health.needsAccessRequest()) { await refresh() }
        case .failed:
            await readOrWelcome()
        case .ready:
            // Coming back seconds after the last read (Control Center, a system alert) is not worth another.
            if let last = lastRefresh, Date.now.timeIntervalSince(last) < 20 { return }
            await refresh(isWaitingForNight ? .full : .today)
            // The watch syncs as the phone wakes, so what it holds often lands a few seconds after this first read.
            // One more read shortly after catches it, in case Apple Health does not announce the new readings.
            try? await Task.sleep(for: .seconds(6))
            if isOnScreen, phase == .ready { await refresh(.today) }
        case .loading:
            break
        }
    }

    func leftScreen() { isOnScreen = false }

    func connect() async {
        do {
            try await health.requestAccess()
            leaveDemo()
            watch()
            // Access was asked for a moment ago, so this reads without checking again and cannot return to the welcome page.
            Task { await refresh() }
        } catch {
            phase = .failed("Apple Health did not open: \(error.localizedDescription)")
        }
    }

    func setDemo(_ on: Bool) {
        guard on else {
            leaveDemo()
            Task { await readOrWelcome() }
            return
        }
        UserDefaults.standard.set(true, forKey: Self.demoKey)
        days = []
        raw = nil
        justSaved = ([], [])
        loadDemo()
    }

    private func leaveDemo() {
        UserDefaults.standard.set(false, forKey: Self.demoKey)
        days = []
        raw = nil
        isDemo = false
        phase = .loading
    }

    private func loadDemo() {
        isDemo = true
        raw = DemoData.make(days: Self.historyDays, now: .now, calendar: calendar, persona: .requested)
        recompute()
        lastRefresh = .now
    }

    // MARK: - Reading and scoring

    /// Returns once a read that began after this call has finished.
    func refresh(_ wanted: RefreshKind = .full) async {
        guard !isDemo else { return }
        if let next = followUp {
            if wanted == .full { followUp?.kind = .full }
            await next.task.value
        } else if let current = reading {
            let task = Task {
                await current.value
                let kind = followUp?.kind ?? wanted
                reading = followUp?.task
                followUp = nil
                await read(kind)
                readingEnded()
            }
            followUp = (wanted, task)
            await task.value
        } else {
            isRefreshing = true
            if days.isEmpty { phase = .loading }
            // Its own task, so a page that goes away does not take down a read others are waiting for.
            let task = Task {
                await read(wanted)
                readingEnded()
            }
            reading = task
            await task.value
        }
    }

    private func readingEnded() {
        guard followUp == nil else { return }
        reading = nil
        isRefreshing = false
    }

    private func read(_ wanted: RefreshKind) async {
        guard !isDemo else { return }
        if days.isEmpty { phase = .loading }
        justSaved = ([], [])
        let now = Date.now, today = calendar.startOfDay(for: now)
        let calendar = calendar
        do {
            var done = false
            // While last night's sleep is still missing, the quick read is not enough: a night starts before
            // midnight, in yesterday's numbers, which the quick read leaves alone. A full read is made instead, two minutes apart at most.
            let nightDue = isWaitingForNight && (lastFullLoad.map { now.timeIntervalSince($0) > 120 } ?? true)
            if wanted == .today, !nightDue, raw != nil, days.last?.day == today,
               let full = lastFullLoad, now.timeIntervalSince(full) < Self.fullLoadEvery {
                // The frequent path: today's readings only, and today's numbers only.
                let part = try await health.load(from: today, to: now, calendar: calendar, pastYear: false)
                // Everything else is taken as it is now, not as it was before the wait: a tuning value may have changed.
                guard !isDemo else { return }
                if var data = raw {
                    data.replace(from: today, with: part)
                    let added = addJustSaved(to: &data)
                    let previous = EngineOutput(baselines: baselines, days: days)
                    if let out = Engine.updateToday(raw: data, tuning: tuning, now: added ? .now : now, calendar: calendar, previous: previous) {
                        raw = data
                        apply(out)
                        done = true
                    }
                }
            }
            if !done {
                let from = calendar.date(byAdding: .day, value: -(Self.historyDays - 1), to: today) ?? now
                var data = try await health.load(from: from, to: now, calendar: calendar)
                // Two passes over 62 days take about a tenth of a second, so they run off the main thread.
                let used = tuning
                let out = await Task.detached { [data] in Engine.run(raw: data, tuning: used, now: now, calendar: calendar) }.value
                guard !isDemo else { return }
                let added = addJustSaved(to: &data)
                raw = data
                lastFullLoad = now
                // A tuning value moved or a reading entered while this was being worked out is not in it yet.
                if added || tuning != used { recompute() } else { apply(out) }
            }
            lastRefresh = .now
            watch()
        } catch {
            if days.isEmpty, !isDemo { phase = .failed("Could not read Apple Health: \(error.localizedDescription)") }
        }
    }

    /// Puts back what was entered by hand while the read was under way, unless the read already returned it.
    /// Only those: anything older that Apple Health no longer has was removed there and stays removed.
    private func addJustSaved(to data: inout RawData) -> Bool {
        var added = false
        for entry in justSaved.weight where data.add(weight: entry) { added = true }
        for entry in justSaved.pressure where data.add(pressure: entry) { added = true }
        return added
    }

    /// Asks Apple Health to tell the app when new readings arrive, including while it is closed.
    /// Called at launch, because a background wake-up starts the app without its window.
    /// Before access has been asked for there is nothing to watch, and Apple Health would answer with errors.
    func watchForNewReadings() async {
        // Remembered from earlier, so a wake-up with the phone locked does not depend on Apple Health answering first.
        guard !isDemo else { return }
        if UserDefaults.standard.bool(forKey: Self.watchesKey) { return watch() }
        if await health.accessRequested() { watch() }
    }

    /// For when access is known to have been asked for: just after asking, and after every read that worked.
    private func watch() {
        guard !isDemo else { return }
        UserDefaults.standard.set(true, forKey: Self.watchesKey)
        health.observeNewReadings { [weak self] sleep in await self?.readingsArrived(sleep: sleep) }
    }

    /// New readings mean the watch has synced. Finishes before returning, so a background wake-up
    /// is not ended while the widget's numbers are still being worked out.
    private func readingsArrived(sleep: Bool) async {
        if phase == .launching {
            await start()
            return
        }
        // Nothing can be read before access has been asked for, and the welcome page must not be replaced by an error.
        // Someone connected can be on that page too, after an iOS update brought new types to ask for; the rest still reads.
        if phase == .welcome, !(await health.accessRequested()) { return }
        // A night can reach back before midnight, so sleep arriving means the whole history is read again.
        let kind: RefreshKind = sleep ? .full : .today
        let gap = isOnScreen ? Self.onScreenGap : Self.refreshGap
        let wait = lastRefresh.map { gap - Date.now.timeIntervalSince($0) } ?? 0
        // In the background a notice that comes during a read joins the follow-up at once: there is no later catch-up for it.
        if wait <= 0 || (isRefreshing && !isOnScreen) {
            await refresh(kind)
        } else if isOnScreen {
            // The watch hands types over one after another. A notice that lands just after a refresh
            // is not dropped: one more read is made once the gap has passed.
            catchUpFull = catchUpFull || sleep
            guard !catchUpPending else { return }
            catchUpPending = true
            try? await Task.sleep(for: .seconds(wait))
            catchUpPending = false
            let full = catchUpFull
            catchUpFull = false
            await refresh(full ? .full : .today)
        }
        // With no window on screen there is no waiting: Apple Health expects a prompt answer after waking
        // the app, and stops waking it after a few slow ones. The next read picks up what this one skipped.
    }

    /// Runs the formulas over everything loaded. Called when a tuning value changes or a reading is added by hand;
    /// a refresh does the same work off the main thread.
    func recompute() {
        guard let raw else { return }
        apply(Engine.run(raw: raw, tuning: tuning, now: isDemo ? raw.to : .now, calendar: calendar))
    }

    private func apply(_ out: EngineOutput) {
        let selected = day?.day
        let first = days.isEmpty
        let wasLatest = days.isEmpty || dayIndex == days.count - 1
        days = out.days
        baselines = out.baselines
        if !wasLatest, let selected, let i = days.firstIndex(where: { $0.day == selected }) {
            dayIndex = i
        } else {
            dayIndex = max(0, days.count - 1)
        }
        // `-DaysBack 3` opens on the day three days ago, for screenshots and checks.
        if first, let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-DaysBack"),
           i + 1 < ProcessInfo.processInfo.arguments.count, let back = Int(ProcessInfo.processInfo.arguments[i + 1]) {
            dayIndex = max(0, days.count - 1 - back)
        }
        if !isDemo, let t = today, t.isToday, t.sleep != nil, nightFirstRead.map({ !calendar.isDateInToday($0) }) ?? true {
            nightFirstRead = .now
            UserDefaults.standard.set(Date.now, forKey: "nightFirstRead")
        }
        phase = .ready
        writeWidgetSnapshot()
        updateNotifications()
    }

    /// The most recent day before this one that has a blood pressure reading.
    func latestPressureDay(before day: DayResult) -> DayResult? {
        days.last { $0.day < day.day && !$0.pressure.isEmpty }
    }

    /// How many steps the last two weeks had by this time of day. Only today has a pace.
    func usualStepsByNow(_ day: DayResult) -> Double? {
        guard day.isToday else { return nil }
        let now = Date.now
        let hour = calendar.component(.hour, from: now), share = Double(calendar.component(.minute, from: now)) / 60
        return History.usualSteps(Array(days.filter { !$0.isToday }.suffix(14)), by: hour, share: share)
    }

    /// Hands today's numbers to the home-screen widget and asks it to redraw.
    /// Skipped when the numbers the widget shows have not moved, unless ten minutes have passed.
    private func writeWidgetSnapshot() {
        guard let t = today else { return }
        let key = "\(isDemo) \(t.day) \(Int(t.batteryNow.rounded())) \(t.stressNow ?? -1) \(t.sleep?.score ?? -1) \(Int(t.steps)) \(t.hrLatest?.date ?? .distantPast) \(tuning.lowMax) \(tuning.medMax)"
            // What the tiles show beyond those: a weight or blood pressure just logged, and where the day is heading.
            + " \(weightEntries.count) \(weightEntries.last?.value ?? -1) \(t.pressure.count) \(Int((t.forecastBedtime ?? -1).rounded()))"
        guard key != widgetKey || Date.now.timeIntervalSince(widgetWrittenAt) > 600 else { return }
        let curve = t.blocks.enumerated().compactMap { i, b in b.kind != .future && i % 6 == 0 ? b.battery : nil }
        var snapshot = WidgetSnapshot(
            updated: .now, isDemo: isDemo,
            battery: t.batteryNow, batteryLabel: Engine.batteryLabel(t.batteryNow),
            wakeLevel: t.wakeLevel, forecastBedtime: t.forecastBedtime, curve: curve,
            stress: t.stressNow, stressZone: t.stressNow.map { tuning.zone(Double($0)).rawValue })
        let tiles = Summary.tiles(t, baselines: baselines, tuning: tuning, usualStepsByNow: usualStepsByNow(t), weights: weightEntries, calendar: calendar)
        snapshot.headline = Summary.headline(t, tiles: tiles, tuning: tuning)
        snapshot.tiles = tiles.map {
            WidgetSnapshot.Tile(kind: $0.kind.rawValue, title: $0.title, value: $0.value, unit: $0.unit, word: $0.word,
                                tone: $0.tone.rawValue, share: $0.share, detail: $0.detail)
        }
        snapshot.morningText = WidgetWords.morning(t)
        snapshot.nowText = WidgetWords.now(t)
        snapshot.eveningText = WidgetWords.evening(t, baselines: baselines, tuning: tuning)
        var done = t
        done.isToday = false
        let ended = Summary.battery(done)
        snapshot.eveningWord = ended.word
        snapshot.eveningTone = ended.tone.rawValue
        if let sleep = t.sleep {
            snapshot.sleepBed = sleep.bedtime
            snapshot.sleepWake = sleep.wake
            snapshot.sleepStages = WidgetWords.stages(sleep)
        }
        if snapshot.save() {
            widgetKey = key
            widgetWrittenAt = .now
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func setTuning(_ new: Tuning) {
        guard new != tuning else { return }
        tuning = new
        new.save()
        recompute()
    }

    // MARK: - Weight

    var weightEntries: [PointSample] { raw?.weight ?? [] }

    func saveWeight(_ pounds: Double) async -> Bool {
        let value = (pounds * 10).rounded() / 10
        let entry = PointSample(date: .now, value: value)
        if !isDemo {
            do { try await health.saveWeight(pounds: value, date: entry.date) } catch { return false }
            justSaved.weight.append(entry)
        }
        // An export made before the next refresh must include the reading just saved.
        if var data = raw {
            _ = data.add(weight: entry)
            raw = data
        }
        recompute()
        return true
    }

    // MARK: - Blood pressure

    func savePressure(systolic: Double, diastolic: Double) async -> Bool {
        let entry = PressureReading(date: .now, systolic: systolic.rounded(), diastolic: diastolic.rounded())
        if !isDemo {
            do {
                try await health.savePressure(systolic: entry.systolic, diastolic: entry.diastolic, date: entry.date)
            } catch { return false }
            justSaved.pressure.append(entry)
        }
        if var data = raw {
            _ = data.add(pressure: entry)
            // Demo data stops at the moment it was generated; move its end forward so the new reading counts.
            if isDemo { data.to = max(data.to, entry.date.addingTimeInterval(1)) }
            raw = data
        }
        recompute()
        return true
    }

    /// Reads an import file and compares it with what earlier imports saved. Nothing is written.
    func planPressureImport(_ data: Data) async throws -> PressureImport.Plan {
        try await PressureImport.plan(PressureImport.read(data, now: .now), existing: health.importedPressure())
    }

    func importPressure(_ plan: PressureImport.Plan) async throws {
        guard !isDemo else { return }
        try await health.saveImported(plan.toSave, replacing: Set(plan.changed.map(\.id)))
        await refreshAfterImport()
    }

    func removeImportedPressure() async throws {
        guard !isDemo else { return }
        try await health.removeImported()
        await refreshAfterImport()
    }

    /// A refresh already running may have read Apple Health before the change; this one always reads after it.
    private func refreshAfterImport() async {
        await refresh()
    }

    func importedPressureCount() async throws -> Int { try await health.importedPressure().count }

    #if DEBUG
    /// What `scripts/send-pressure.sh` reads back. Counts only, never a reading.
    private struct HandedResult: Encodable {
        var run: String
        var error: String?
        var new = 0, changed = 0, same = 0, withoutZone = 0, unusable = 0, stored = 0
    }

    private var isImportingHandedFile = false

    /// Imports a file `scripts/send-pressure.sh` left in the app's cache folder, the next time Battery is opened.
    /// Developer builds only. The file is removed once read; the counts are left for the Mac to collect.
    func importHandedFile() async {
        guard !isDemo, phase == .ready, !isImportingHandedFile else { return }
        isImportingHandedFile = true
        defer { isImportingHandedFile = false }
        let folder = URL.cachesDirectory
        let waiting = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "csv" && $0.lastPathComponent.hasPrefix(Self.handedPrefix) }
        for file in waiting {
            var result = HandedResult(run: String(file.deletingPathExtension().lastPathComponent.dropFirst(Self.handedPrefix.count)))
            do {
                let plan = try await planPressureImport(Data(contentsOf: file))
                if !plan.toSave.isEmpty { try await importPressure(plan) }
                result.new = plan.new.count
                result.changed = plan.changed.count
                result.same = plan.same
                result.withoutZone = plan.withoutZone
                result.unusable = plan.unusable
                result.stored = try await importedPressureCount()
            } catch {
                result.error = "\(error)"
            }
            try? FileManager.default.removeItem(at: file)
            try? JSONEncoder().encode(result).write(to: folder.appending(path: "pressure-import-result.json"))
        }
    }

    private static let handedPrefix = "pressure-import-"
    #endif

    // MARK: - Notifications

    /// One switch over all of them, then the three kinds, each off until switched on. Turning the first one on is
    /// what brings up the system's permission prompt.
    var notifyAll: Bool = UserDefaults.standard.object(forKey: "notifyAll") as? Bool ?? true { didSet { notifyChanged("notifyAll", notifyAll, asks: false) } }
    var notifyMorning: Bool = UserDefaults.standard.bool(forKey: "notifyMorning") { didSet { notifyChanged("notifyMorning", notifyMorning) } }
    var notifyEvening: Bool = UserDefaults.standard.bool(forKey: "notifyEvening") { didSet { notifyChanged("notifyEvening", notifyEvening) } }
    var notifyStress: Bool = UserDefaults.standard.bool(forKey: "notifyStress") { didSet { notifyChanged("notifyStress", notifyStress) } }
    var notifyTips: Bool = UserDefaults.standard.bool(forKey: "notifyTips") { didSet { notifyChanged("notifyTips", notifyTips) } }
    /// When the evening one is delivered, as minutes from midnight.
    var notifyEveningAt: Int = UserDefaults.standard.object(forKey: "notifyEveningAt") as? Int ?? Notifier.eveningDefault {
        didSet { UserDefaults.standard.set(notifyEveningAt, forKey: "notifyEveningAt"); updateNotifications() }
    }
    /// Minutes of the last hour that must have been high for the high-stress one.
    var notifyStressMinutes: Double = UserDefaults.standard.object(forKey: "notifyStressMinutes") as? Double ?? Nudge.highMinutes {
        didSet { UserDefaults.standard.set(notifyStressMinutes, forKey: "notifyStressMinutes") }
    }
    /// True when the system's own settings have notifications switched off for Battery.
    private(set) var notifyBlocked = false

    /// How many kinds are switched on, for the line in Settings.
    var notifyCount: Int { notifyAll ? [notifyMorning, notifyEvening, notifyStress, notifyTips].filter { $0 }.count : 0 }

    private func notifyChanged(_ key: String, _ on: Bool, asks: Bool = true) {
        UserDefaults.standard.set(on, forKey: key)
        Task {
            if on, asks { _ = await Notifier.shared.allow() }
            await checkNotifyPermission()
            updateNotifications()
        }
    }

    func checkNotifyPermission() async {
        notifyBlocked = await Notifier.shared.isDenied()
    }

    /// Sends or schedules whatever is due, from the day as just worked out. Never on demo data, where the only thing
    /// left to do is to take back an evening one, set from real readings, that has since been switched off.
    private func updateNotifications() {
        let on = notifyAll
        guard !isDemo || !(on && notifyEvening) else { return }
        let today = isDemo ? nil : today, baselines = baselines, tuning = tuning, calendar = calendar
        let (morning, evening, stress, tips) = (on && notifyMorning, on && notifyEvening, on && notifyStress, on && notifyTips)
        let (at, needed) = (notifyEveningAt, notifyStressMinutes)
        Task {
            await Notifier.shared.update(today: today, baselines: baselines, tuning: tuning, morning: morning, evening: evening, stress: stress, tips: tips,
                                         eveningAt: at, stressNeeded: needed, calendar: calendar)
        }
    }

    /// Shows the three notifications in a few seconds with the current numbers, to see how they read.
    func previewNotifications() async {
        guard let today else { return }
        _ = await Notifier.shared.allow()
        await checkNotifyPermission()
        await Notifier.shared.preview(today: today, baselines: baselines, tuning: tuning)
    }

    // MARK: - Export

    /// Writes everything loaded and worked out to one JSON file in the temporary folder and returns where it is.
    /// The caller hands it to the share sheet and removes it afterwards; the app keeps no copy.
    func writeExport() async throws -> URL {
        guard let raw else { throw CocoaError(.fileNoSuchFile) }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        let days = days, baselines = baselines, tuning = tuning, isDemo = isDemo
        return try await Task.detached(priority: .userInitiated) {
            let file = ExportFile(raw: raw, days: days, baselines: baselines, tuning: tuning, isDemo: isDemo, version: version)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.fileName)
            try file.json().write(to: url, options: [.atomic, .completeFileProtection])
            return url
        }.value
    }

    /// "StepCount · 34 of 180" while the wider export reads Apple Health, measure by measure.
    var exportProgress: String?
    /// How far through Apple Health the wider export is, 0 to 1. Nil when it is not reading.
    var exportFraction: Double?

    /// The wider export: Battery's own file plus a figure a day for everything else Apple Health holds, for the last
    /// year or for all of it. On demo data there is no Apple Health to read, so only Battery's part is filled.
    func writeHealthExport(_ range: HealthArchive.Range) async throws -> URL {
        guard let raw else { throw CocoaError(.fileNoSuchFile) }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        let now = Date.now
        var archive = HealthArchive(
            exportedAt: now, appVersion: version, timeZone: calendar.timeZone.identifier, range: range,
            from: range == .year ? calendar.date(byAdding: .year, value: -1, to: calendar.startOfDay(for: now)) : nil, to: now,
            battery: ExportFile(raw: raw, days: days, baselines: baselines, tuning: tuning, isDemo: isDemo, version: version,
                                includeWeightHistory: true))
        if !isDemo {
            exportProgress = "Starting…"
            exportFraction = 0
            await health.fill(&archive, calendar: calendar) { [weak self] done, total, name in
                self?.exportProgress = "\(Self.spaced(name)) · \(done) of \(total)"
                self?.exportFraction = Double(done) / Double(max(1, total))
            }
        }
        exportFraction = nil
        defer { exportProgress = nil }
        try Task.checkCancellation()
        exportProgress = "Almost done…"
        let file = archive
        return try await Task.detached(priority: .userInitiated) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.fileName)
            try file.json().write(to: url, options: [.atomic, .completeFileProtection])
            return url
        }.value
    }

    /// "WalkingStepLength" → "Walking step length".
    nonisolated static func spaced(_ name: String) -> String {
        var out = ""
        for (i, ch) in name.enumerated() {
            if ch.isUppercase, i > 0, let last = out.last, last.isLowercase || last.isNumber { out.append(" "); out.append(contentsOf: ch.lowercased()) }
            else { out.append(i == 0 ? ch : (ch.isUppercase && out.last?.isUppercase == true ? ch : Character(ch.lowercased()))) }
        }
        return out
    }

    /// Removes any export left in the temporary folder, for example when the app was closed with the share sheet open.
    nonisolated static func clearOldExports() {
        let folder = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix("battery-export-") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Earlier versions kept a file of daily results that nothing read. It is health data, so it is not left behind.
    nonisolated static func removeOldSummary() {
        try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "battery-summary.json"))
    }

    // MARK: - History for charts

    func history(_ span: Period, _ value: (DayResult) -> Double?) -> [HistoryPoint] {
        // The stretch ends on the day chosen, so stepping back a week shows the week before.
        let end = days.indices.contains(dayIndex) ? dayIndex : days.count - 1
        let selected = day?.day
        guard end >= 0 else { return [] }
        return days[max(0, end - span.days + 1)...end].map { HistoryPoint(day: $0.day, value: value($0), selected: $0.day == selected) }
    }
}
