import Foundation
import Testing
@testable import battery

/// Apple Health as a test needs it: what it holds is set by hand, and a read can be held up while something else happens.
private final class StubHealth: HealthStore {
    /// The permission sheet has been answered.
    var asked = false
    /// What the system answers when asked whether the sheet still has to be shown. Nil follows `asked`.
    var needsAnswer: Bool?
    var weight: [PointSample] = []
    var pressure: [PressureReading] = []
    /// One entry a read, true for a full one.
    private(set) var reads: [Bool] = []
    private(set) var finished = 0
    var isHeld = false
    private(set) var registrations = 0
    private(set) var notice: (@MainActor @Sendable (Bool) async -> Void)?

    nonisolated override init() { super.init() }

    override func accessRequested() async -> Bool { asked }
    override func needsAccessRequest() async -> Bool { needsAnswer ?? !asked }
    override func requestAccess() async throws { asked = true }
    override func observeNewReadings(_ onChange: @escaping @MainActor @Sendable (Bool) async -> Void) {
        registrations += 1
        notice = onChange
    }

    override func load(from: Date, to: Date, calendar: Calendar, pastYear: Bool = true) async throws -> RawData {
        reads.append(pastYear)
        guard asked else { throw CocoaError(.userCancelled) }
        var raw = RawData(from: from, to: to)
        // A plain night and a still heart rate for the last three days.
        for back in 0..<3 {
            let day = calendar.startOfDay(for: to).addingTimeInterval(Double(-back) * 86400)
            let night = SleepSegment(start: day.addingTimeInterval(-3600), end: day.addingTimeInterval(6 * 3600), stage: .core)
            if night.end < to { raw.sleep.insert(night, at: 0) }
        }
        (raw.weight, raw.pressure) = (weight, pressure)
        while isHeld { try await Task.sleep(for: .milliseconds(2)) }
        finished += 1
        return raw
    }

    override func saveWeight(pounds: Double, date: Date) async throws { weight.append(PointSample(date: date, value: pounds)) }
    override func savePressure(systolic: Double, diastolic: Double, date: Date) async throws {
        pressure.append(PressureReading(date: date, systolic: systolic, diastolic: diastolic))
    }
    override func removeImported() async throws { pressure.removeAll { $0.averageOf != nil } }
}

/// Connecting, demo data, and what happens to anything that changes while Apple Health is being read.
@Suite(.serialized) final class ReadingFlowTests {
    private let health = StubHealth()
    private lazy var model = AppModel(health: health)

    init() { forget() }
    isolated deinit { forget() }

    private func forget() {
        for key in ["useDemoData", "watchesHealth"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<2000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Connected, read once, and ready.
    private func connected() async {
        health.asked = true
        await model.refresh()
        #expect(model.phase == .ready && health.reads == [true])
    }

    // MARK: - Access

    @Test func leavingDemoDataBeforeConnectingShowsTheWelcomePage() async {
        model.setDemo(true)
        #expect(model.phase == .ready && model.isDemo)
        model.setDemo(false)
        await until { model.phase == .welcome || model.phase != .loading && model.phase != .ready }
        #expect(model.phase == .welcome && !model.isDemo)
        #expect(health.reads.isEmpty)
    }

    @Test func leavingDemoDataOnceConnectedReads() async {
        health.asked = true
        model.setDemo(true)
        model.setDemo(false)
        await until { model.phase == .ready && !model.days.isEmpty }
        #expect(model.phase == .ready && health.reads == [true])
    }

    @Test func aFailureBeforeConnectingLeadsBackToTheWelcomePage() async {
        model.phase = .failed("")
        await model.readOrWelcome()
        #expect(model.phase == .welcome)
        model.phase = .failed("")
        await model.cameOnScreen()
        #expect(model.phase == .welcome && health.reads.isEmpty)
    }

    @Test func aFailureOnceConnectedReadsAgainWhateverTheSystemSays() async {
        health.asked = true
        // What is assumed when the system fails to say whether the sheet still has to be shown.
        health.needsAnswer = true
        model.phase = .failed("")
        await model.cameOnScreen()
        #expect(model.phase == .ready && health.reads == [true])
        model.phase = .failed("")
        await model.readOrWelcome()
        #expect(model.phase == .ready && health.reads.count == 2)
    }

    @Test func connectingNeverReturnsToTheWelcomePage() async {
        model.phase = .welcome
        // Even if the system still says the sheet is needed, for example because the question itself failed.
        health.needsAnswer = true
        await model.connect()
        await until { model.phase == .ready }
        #expect(model.phase == .ready)
    }

    @Test func newReadingsAreWatchedOnlyOnceAccessWasAsked() async {
        await model.watchForNewReadings()
        #expect(health.registrations == 0)
        await model.connect()
        #expect(health.registrations > 0)
        // Someone connected before is registered at launch, before anything is read.
        let earlier = StubHealth()
        earlier.asked = true
        await AppModel(health: earlier).watchForNewReadings()
        #expect(earlier.registrations == 1 && earlier.reads.isEmpty)
        // Once connected that is remembered, so a launch in a pocket does not depend on Apple Health answering.
        let locked = StubHealth()
        await AppModel(health: locked).watchForNewReadings()
        #expect(locked.registrations == 1)
    }

    @Test func aNoticeReplacesTheWelcomePageOnlyForSomeoneConnected() async {
        // Never asked: the page stays, and nothing is read.
        health.asked = true
        await model.watchForNewReadings()
        model.phase = .welcome
        health.asked = false
        await health.notice?(true)
        #expect(model.phase == .welcome && health.reads.isEmpty)
        // A new version of iOS brings new types, so the system wants the sheet shown again. What was allowed before still reads.
        health.asked = true
        health.needsAnswer = true
        await health.notice?(true)
        #expect(model.phase == .ready && health.reads == [true])
    }

    // MARK: - Changes during a read

    @Test func whatIsAskedForDuringAReadRunsOnceAfterwards() async {
        await connected()
        health.isHeld = true
        let first = Task { await model.refresh(.today) }
        await until { health.reads.count == 2 }
        var returned: [Int] = []
        let later = [AppModel.RefreshKind.today, .full, .today].map { kind in
            Task { await model.refresh(kind); returned.append(health.finished) }
        }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(health.reads.count == 2 && returned.isEmpty && model.isRefreshing)
        health.isHeld = false
        await first.value
        for task in later { await task.value }
        // The quick read, then one full read for all three; none of them returned before it was done.
        #expect(health.reads == [true, false, true])
        #expect(returned == [3, 3, 3])
        #expect(!model.isRefreshing)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(health.reads.count == 3)
        // And the next one starts as usual.
        await model.refresh(.today)
        #expect(health.reads.count == 4)
    }

    @Test func aNoticeInTheBackgroundWaitsForTheReadThatCoversIt() async {
        await connected()
        health.isHeld = true
        let first = Task { await model.refresh(.today) }
        await until { health.reads.count == 2 }
        var done = false
        let notice = Task { await health.notice?(true); done = true }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!done)
        health.isHeld = false
        await first.value
        await notice.value
        #expect(health.reads == [true, false, true] && health.finished == 3)
    }

    @Test func aFailedReadStillLetsTheNextOneRun() async {
        await model.refresh()
        #expect(model.phase == .failed("Could not read Apple Health: \(CocoaError(.userCancelled).localizedDescription)"))
        #expect(!model.isRefreshing)
        health.asked = true
        await model.refresh()
        #expect(model.phase == .ready)
    }

    @Test(arguments: [AppModel.RefreshKind.full, .today]) func aTuningValueMovedDuringAReadCountsForEveryDay(_ kind: AppModel.RefreshKind) async {
        let before = Tuning.load()
        defer { before.save() }
        await connected()
        health.isHeld = true
        let read = Task { await model.refresh(kind) }
        await until { health.reads.count == 2 }
        var moved = model.tuning
        moved.sleepRate *= 0.5
        model.setTuning(moved)
        health.isHeld = false
        await read.value
        let raw = model.raw ?? RawData(from: .now, to: .now)
        let expected = Engine.run(raw: raw, tuning: moved, now: raw.to, calendar: model.calendar).days
        #expect(model.days.map(\.chargedSleep) == expected.map(\.chargedSleep))
        #expect(model.days.contains { $0.chargedSleep > 0 })
    }

    @Test(arguments: [AppModel.RefreshKind.full, .today]) func whatIsEnteredDuringAReadStaysAndIsNotDoubled(_ kind: AppModel.RefreshKind) async {
        await connected()
        health.isHeld = true
        let read = Task { await model.refresh(kind) }
        await until { health.reads.count == 2 }
        #expect(await model.saveWeight(170))
        #expect(await model.savePressure(systolic: 118, diastolic: 76))
        health.isHeld = false
        await read.value
        #expect(model.weightEntries.map(\.value) == [170])
        #expect(model.raw?.pressure.map(\.systolic) == [118] && model.today?.pressure.count == 1)
        // Apple Health returns both from now on.
        await model.refresh(kind)
        #expect(model.weightEntries.count == 1 && model.raw?.pressure.count == 1)
        // Deleted in the Health app, they are gone here too.
        (health.weight, health.pressure) = ([], [])
        await model.refresh(kind)
        #expect(model.weightEntries.isEmpty && model.raw?.pressure.isEmpty == true)
    }

    @Test func importedPressureRemovedDuringAReadStaysRemoved() async throws {
        health.pressure = [PressureReading(date: .now.addingTimeInterval(-600), systolic: 121, diastolic: 77, averageOf: 4)]
        await connected()
        #expect(model.raw?.pressure.count == 1)
        health.isHeld = true
        // This read has already fetched the entries that are about to go.
        let read = Task { await model.refresh() }
        await until { health.reads.count == 2 }
        let removal = Task { try await model.removeImportedPressure() }
        await until { health.pressure.isEmpty }
        health.isHeld = false
        await read.value
        try await removal.value
        #expect(model.raw?.pressure.isEmpty == true)
        #expect(health.reads.count == 3)
    }

    @Test func demoDataSwitchedOnDuringAReadWins() async {
        await connected()
        health.isHeld = true
        let read = Task { await model.refresh() }
        let next = Task { await model.refresh() }
        await until { health.reads.count == 2 }
        model.setDemo(true)
        let shown = model.days.map(\.batteryNow)
        health.isHeld = false
        await read.value
        await next.value
        #expect(model.isDemo && model.phase == .ready && !model.isRefreshing)
        #expect(model.days.map(\.batteryNow) == shown && health.reads.count == 2)
    }

    // MARK: - Files

    @Test func theDailyResultsFileOfEarlierVersionsIsRemoved() throws {
        let folder = URL.applicationSupportDirectory, file = folder.appending(path: "battery-summary.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        AppModel.removeOldSummary()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Nothing to remove is not a problem.
        AppModel.removeOldSummary()
    }
}
