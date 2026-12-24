import Foundation
import HealthKit

/// The only code that talks to Apple Health. It reads readings into plain `RawData`
/// and writes back weight and blood pressure: what the user typed in, or a file they chose to import.
class HealthStore {
    private let store = HKHealthStore()
    /// One running observer per type. One started before access was asked for is taken out, so it is started again after.
    private var observers: [HKSampleType: HKObserverQuery] = [:]
    /// Types Apple Health has been asked to wake the app for. One it refuses is taken out again, so it is asked next time.
    private var delivered: Set<HKSampleType> = []

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private let bpm = HKUnit.count().unitDivided(by: .minute())

    /// Everything Apple Health can share, asked for once, so a later feature never needs a new permission.
    /// The app reads only what its screens use; the rest is permission held in reserve.
    ///
    /// Left out because the system does not allow them in this request:
    /// - clinical records, which need their own entitlement and usage text;
    /// - vision prescriptions and medications, which are approved item by item;
    /// - correlations (blood pressure, food), which are covered by their component types.
    private let readTypes: Set<HKObjectType> = {
        var types: Set<HKObjectType> = []
        for id in AllHealthTypes.quantity {
            if let t = HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: id)) { types.insert(t) }
        }
        for id in AllHealthTypes.category {
            if let t = HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: id)) { types.insert(t) }
        }
        for id in AllHealthTypes.characteristic {
            if let t = HKObjectType.characteristicType(forIdentifier: HKCharacteristicTypeIdentifier(rawValue: id)) { types.insert(t) }
        }
        for id in AllHealthTypes.scoredAssessment {
            types.insert(HKScoredAssessmentType(HKScoredAssessmentTypeIdentifier(rawValue: id)))
        }
        types.insert(HKObjectType.workoutType())
        types.insert(HKObjectType.activitySummaryType())
        types.insert(HKObjectType.audiogramSampleType())
        types.insert(HKObjectType.electrocardiogramType())
        types.insert(HKObjectType.stateOfMindType())
        types.insert(HKSeriesType.workoutRoute())
        types.insert(HKSeriesType.heartbeat())
        return types
    }()

    /// The only things the app writes: a weight or a blood pressure reading the user typed in or imported.
    private var writeTypes: Set<HKSampleType> {
        [HKQuantityType(.bodyMass), HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
    }

    /// True when the system permission sheet has not been shown yet.
    func needsAccessRequest() async -> Bool {
        guard Self.isAvailable else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: writeTypes, read: readTypes)
        return status != .unnecessary
    }

    /// True once the person has answered the permission sheet, whatever they answered. Unlike `needsAccessRequest` it
    /// stays true when a later version asks for more. It asks about weight because the system only tells an app about
    /// types it writes, and all are asked for together. The system call waits for Apple Health to answer, which can
    /// take long just after an install, so it is never made on the main thread: the app would open to a blank screen.
    func accessRequested() async -> Bool {
        guard Self.isAvailable else { return false }
        return await Task.detached { [store] in store.authorizationStatus(for: HKQuantityType(.bodyMass)) != .notDetermined }.value
    }

    func requestAccess() async throws {
        try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
    }

    // MARK: - Reading

    /// `pastYear` reaches back a year for weight and blood pressure. The frequent today-only read passes false,
    /// and gets the whole of last night with it.
    func load(from: Date, to: Date, calendar: Calendar, pastYear: Bool = true) async throws -> RawData {
        var raw = RawData(from: from, to: to)
        let anchor = calendar.startOfDay(for: from)
        let range = HKQuery.predicateForSamples(withStart: from, end: to)

        // Heart rate per 5-minute block. Statistics keep this bounded even through workouts,
        // where the watch records a reading every few seconds.
        let hr = try await statistics(.heartRate, range, anchor, [.discreteAverage, .discreteMin, .discreteMax])
        raw.hr = hr.compactMap { s in
            guard let avg = s.averageQuantity()?.doubleValue(for: bpm) else { return nil }
            return HRBucket(start: s.startDate, avg: avg,
                            min: s.minimumQuantity()?.doubleValue(for: bpm) ?? avg,
                            max: s.maximumQuantity()?.doubleValue(for: bpm) ?? avg)
        }

        // Sums go through statistics too, so steps counted by both iPhone and Watch are not doubled.
        raw.steps = try await statistics(.stepCount, range, anchor, .cumulativeSum).compactMap { s in
            s.sumQuantity().map { QtyBucket(start: s.startDate, value: $0.doubleValue(for: .count())) }
        }
        raw.energy = try await statistics(.activeEnergyBurned, range, anchor, .cumulativeSum).compactMap { s in
            s.sumQuantity().map { QtyBucket(start: s.startDate, value: $0.doubleValue(for: .kilocalorie())) }
        }

        raw.hrv = try await samples(.heartRateVariabilitySDNN, range).map {
            PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: .secondUnit(with: .milli)))
        }
        raw.rhr = try await samples(.restingHeartRate, range).map {
            PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: bpm))
        }
        raw.resp = try await samples(.respiratoryRate, range).map {
            PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: bpm))
        }

        raw.spo2 = try await samples(.oxygenSaturation, range).map {
            PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: .percent()) * 100)
        }

        // One value per night from watches that measure it (Series 8 and later), dated when the night ended.
        raw.wristTemp = try await samples(.appleSleepingWristTemperature, range).map {
            PointSample(date: $0.endDate, value: $0.quantity.doubleValue(for: .degreeFahrenheit()))
        }

        // Weight and blood pressure are few enough to look back a full year.
        let yearFrom = pastYear ? calendar.date(byAdding: .year, value: -1, to: to) ?? from : from
        let year = HKQuery.predicateForSamples(withStart: yearFrom, end: to)
        raw.weight = try await samples(.bodyMass, year).map {
            PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: .pound()))
        }

        if pastYear {
            raw.sleep = try await sleep(range, calendar: calendar)
        } else {
            // The night in progress is chosen from the same samples the full read sees, back to the evening it began.
            // The day before that is read as well, because the sources of a sleep under way at 6 PM are chosen with that day.
            let evening = RawIndex.nightWindow(anchor).lowerBound
            let before = RawIndex.nightWindow(calendar.date(byAdding: .day, value: -1, to: anchor) ?? anchor).lowerBound
            raw.sleep = try await sleep(HKQuery.predicateForSamples(withStart: before, end: to), calendar: calendar).filter { $0.start >= evening }
        }

        // Blood pressure is stored as two readings taken at the same moment; pair them by time.
        let mmHg = HKUnit.millimeterOfMercury()
        let diastolic = try await samples(.bloodPressureDiastolic, year)
        let diastolicByTime = Dictionary(diastolic.map { ($0.startDate, $0.quantity.doubleValue(for: mmHg)) }, uniquingKeysWith: { a, _ in a })
        let pressure = try await samples(.bloodPressureSystolic, year).compactMap { s in
            diastolicByTime[s.startDate].map {
                PressureImport.Stored(reading: PressureReading(date: s.startDate, systolic: s.quantity.doubleValue(for: mmHg), diastolic: $0,
                                                               averageOf: s.metadata?[ImportKey.count] as? Int),
                                      imported: s.metadata?[ImportKey.id] != nil, source: s.sourceRevision.source.name)
            }
        }
        raw.pressure = PressureImport.withoutDoubles(pressure, calendar: calendar)

        let workouts = try await HKSampleQueryDescriptor(
            predicates: [.workout(range)], sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        raw.workouts = workouts.map { WorkoutSpan(start: $0.startDate, end: $0.endDate) }

        let latest = try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1
        ).result(for: store)
        raw.latestHR = latest.first.map { PointSample(date: $0.startDate, value: $0.quantity.doubleValue(for: bpm)) }
        return raw
    }

    private func statistics(_ id: HKQuantityTypeIdentifier, _ range: NSPredicate, _ anchor: Date,
                            _ options: HKStatisticsOptions) async throws -> [HKStatistics] {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: range),
            options: options, anchorDate: anchor, intervalComponents: DateComponents(minute: 5))
        return try await descriptor.result(for: store).statistics()
    }

    private func samples(_ id: HKQuantityTypeIdentifier, _ range: NSPredicate) async throws -> [HKQuantitySample] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
    }

    private func sleep(_ range: NSPredicate, calendar: Calendar) async throws -> [SleepSegment] {
        let all = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: range)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: store)
        var watch: [SleepSegment] = [], others: [SleepSegment] = []
        for s in all {
            let stage: SleepStage? = switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
            case .inBed: .inBed
            case .awake: .awake
            case .asleepCore: .core
            case .asleepDeep: .deep
            case .asleepREM: .rem
            case .asleepUnspecified: .unspecified
            default: nil
            }
            guard let stage else { continue }
            let segment = SleepSegment(start: s.startDate, end: s.endDate, stage: stage)
            if s.sourceRevision.productType?.hasPrefix("Watch") == true { watch.append(segment) } else { others.append(segment) }
        }
        return SleepSources.merged(watch: watch, others: others, calendar: calendar)
    }

    // MARK: - The wider export

    /// Everything Apple Health holds between two dates, as a figure a day per measure, into `archive`.
    /// `from` nil means all of it. A measure that cannot be read is named in `skipped` and the rest carry on.
    /// `progress` is told how many measures are done, of how many.
    func fill(_ archive: inout HealthArchive, calendar: Calendar, progress: @escaping @MainActor (Int, Int, String) -> Void) async {
        let range = HKQuery.predicateForSamples(withStart: archive.from, end: archive.to)
        let anchor = calendar.startOfDay(for: archive.to)
        let quantities = AllHealthTypes.quantity.compactMap { id in HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: id)).map { (id, $0) } }
        let categories = AllHealthTypes.category.compactMap { id in HKObjectType.categoryType(forIdentifier: HKCategoryTypeIdentifier(rawValue: id)).map { (id, $0) } }
            .filter { $0.1.identifier != HKCategoryTypeIdentifier.sleepAnalysis.rawValue }
        let total = quantities.count + categories.count + 2
        var done = 0
        func step(_ name: String) { done += 1; progress(done, total, name) }
        let units = (try? await store.preferredUnits(for: Set(quantities.map(\.1)))) ?? [:]

        for (id, type) in quantities {
            // Cancel stops between measures; what was read so far is dropped by the caller.
            if Task.isCancelled { return }
            let name = HealthArchive.name(id)
            defer { step(name) }
            guard let unit = units[type] else { archive.skipped.append(name); continue }
            let sum = type.aggregationStyle == .cumulative
            // Apple Health hands percentages over as fractions (0.97). The file says "%", so it holds 97.
            let scale: Double = unit == .percent() ? 100 : 1
            do {
                let stats = try await HKStatisticsCollectionQueryDescriptor(
                    predicate: .quantitySample(type: type, predicate: range),
                    options: sum ? .cumulativeSum : [.discreteAverage, .discreteMin, .discreteMax],
                    anchorDate: anchor, intervalComponents: DateComponents(day: 1)).result(for: store).statistics()
                let rows: [[Double]] = stats.compactMap { s in
                    let day = s.startDate.timeIntervalSince1970.rounded()
                    if sum { return s.sumQuantity().map { [day, $0.doubleValue(for: unit) * scale] } }
                    guard let average = s.averageQuantity()?.doubleValue(for: unit) else { return nil }
                    return [day, average * scale, (s.minimumQuantity()?.doubleValue(for: unit) ?? average) * scale,
                            (s.maximumQuantity()?.doubleValue(for: unit) ?? average) * scale]
                }
                guard !rows.isEmpty else { continue }
                archive.daily[name] = HealthArchive.Series(unit: unit.unitString, kind: sum ? "sum" : "average",
                                                           columns: sum ? ["day", "sum"] : ["day", "average", "lowest", "highest"], rows: rows)
            } catch {
                archive.skipped.append(name)
            }
        }

        for (id, type) in categories {
            if Task.isCancelled { return }
            let name = HealthArchive.name(id)
            defer { step(name) }
            do {
                let samples = try await HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: range)],
                                                                sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
                guard !samples.isEmpty else { continue }
                var byDay: [Date: (count: Double, minutes: Double)] = [:]
                for s in samples {
                    let day = calendar.startOfDay(for: s.startDate)
                    byDay[day, default: (0, 0)].count += 1
                    byDay[day, default: (0, 0)].minutes += s.endDate.timeIntervalSince(s.startDate) / 60
                }
                archive.events[name] = HealthArchive.Series(unit: "count, min", kind: "events", columns: ["day", "count", "minutes"],
                    rows: byDay.sorted { $0.key < $1.key }.map { [$0.key.timeIntervalSince1970.rounded(), $0.value.count, $0.value.minutes] })
            } catch {
                archive.skipped.append(name)
            }
        }

        if let segments = try? await sleep(range, calendar: calendar) {
            archive.sleep.rows = segments.map { [$0.start.timeIntervalSince1970.rounded(), $0.end.timeIntervalSince1970.rounded(), HealthArchive.stageNumber($0.stage)] }
        } else {
            archive.skipped.append("SleepAnalysis")
        }
        step("Sleep")
        if let workouts = try? await HKSampleQueryDescriptor(predicates: [.workout(range)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store) {
            archive.workouts.rows = workouts.map {
                [$0.startDate.timeIntervalSince1970.rounded(), $0.endDate.timeIntervalSince1970.rounded(),
                 Double($0.workoutActivityType.rawValue), $0.endDate.timeIntervalSince($0.startDate) / 60]
            }
        } else {
            archive.skipped.append("Workouts")
        }
        step("Workouts")
    }

    // MARK: - Writing

    func saveWeight(pounds: Double, date: Date) async throws {
        let sample = HKQuantitySample(type: HKQuantityType(.bodyMass),
                                      quantity: HKQuantity(unit: .pound(), doubleValue: pounds),
                                      start: date, end: date)
        try await store.save(sample)
    }

    /// Saved the way Apple Health expects: one blood pressure entry holding both numbers.
    func savePressure(systolic: Double, diastolic: Double, date: Date) async throws {
        let mmHg = HKUnit.millimeterOfMercury()
        let sys = HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic),
                                   quantity: HKQuantity(unit: mmHg, doubleValue: systolic), start: date, end: date)
        let dia = HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic),
                                   quantity: HKQuantity(unit: mmHg, doubleValue: diastolic), start: date, end: date)
        let reading = HKCorrelation(type: HKCorrelationType(.bloodPressure), start: date, end: date, objects: [sys, dia])
        try await store.save(reading)
    }

    // MARK: - Imported blood pressure

    /// Notes kept on each imported entry. They show in the Health app under the entry's details, and are how
    /// Battery finds its own imports again.
    private enum ImportKey {
        static let id = "BatteryImportID"
        static let count = "BatteryImportMeasurements"
        static let note = "Average, not a single reading"
        static let start = "BatteryImportStart"
        static let end = "BatteryImportEnd"
    }

    private var importedPredicate: NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [HKQuery.predicateForObjects(withMetadataKey: ImportKey.id),
                                                            HKQuery.predicateForObjects(from: .default())])
    }

    /// Every average an earlier import saved, read back from its notes.
    func importedPressure() async throws -> [PressureBlock] {
        let mmHg = HKUnit.millimeterOfMercury()
        let diastolic = Dictionary(try await samples(.bloodPressureDiastolic, importedPredicate).compactMap { s in
            (s.metadata?[ImportKey.id] as? String).map { ($0, s.quantity.doubleValue(for: mmHg)) }
        }, uniquingKeysWith: { a, _ in a })
        return try await samples(.bloodPressureSystolic, importedPredicate).compactMap { s in
            guard let m = s.metadata, let id = m[ImportKey.id] as? String, let dia = diastolic[id],
                  let start = m[ImportKey.start] as? Date, let end = m[ImportKey.end] as? Date else { return nil }
            return PressureBlock(start: start, end: end, systolic: s.quantity.doubleValue(for: mmHg), diastolic: dia,
                                 measurements: m[ImportKey.count] as? Int)
        }
    }

    /// Saves averages, all or none. `replacing` names ones already there with other numbers; the old entries go
    /// only after the new ones are in.
    func saveImported(_ blocks: [PressureBlock], replacing: Set<String>) async throws {
        guard store.authorizationStatus(for: HKQuantityType(.bloodPressureSystolic)) == .sharingAuthorized,
              store.authorizationStatus(for: HKQuantityType(.bloodPressureDiastolic)) == .sharingAuthorized else {
            throw PressureImport.Problem.notAllowed
        }
        let old = replacing.isEmpty ? [] : try await importedObjects().filter { replacing.contains($0.metadata?[ImportKey.id] as? String ?? "") }
        let mmHg = HKUnit.millimeterOfMercury()
        try await store.save(blocks.map { block in
            let when = block.middle
            var notes: [String: Any] = [ImportKey.id: block.id, ImportKey.start: block.start, ImportKey.end: block.end,
                                        ImportKey.note: "Yes", HKMetadataKeyWasUserEntered: false]
            if let n = block.measurements { notes[ImportKey.count] = n }
            let sys = HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic),
                                       quantity: HKQuantity(unit: mmHg, doubleValue: block.systolic), start: when, end: when, metadata: notes)
            let dia = HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic),
                                       quantity: HKQuantity(unit: mmHg, doubleValue: block.diastolic), start: when, end: when, metadata: notes)
            return HKCorrelation(type: HKCorrelationType(.bloodPressure), start: when, end: when, objects: [sys, dia], metadata: notes)
        })
        if !old.isEmpty { try await store.delete(old) }
    }

    func removeImported() async throws {
        let all = try await importedObjects()
        if !all.isEmpty { try await store.delete(all) }
    }

    /// The entries themselves and the two numbers inside each, which Apple Health stores as objects of their own.
    private func importedObjects() async throws -> [HKObject] {
        let entries = try await HKSampleQueryDescriptor(predicates: [.correlation(type: HKCorrelationType(.bloodPressure), predicate: importedPredicate)],
                                                        sortDescriptors: []).result(for: store)
        let numbers = try await samples(.bloodPressureSystolic, importedPredicate) + samples(.bloodPressureDiastolic, importedPredicate)
        return entries + numbers
    }

    // MARK: - Change notice

    /// Calls back on the main actor whenever the watch hands over new readings. Heart rate comes first;
    /// sleep, HRV, breathing, oxygen, resting heart rate and wrist temperature often land minutes later,
    /// so each is watched. With background delivery on, Apple Health also wakes the app, at most about hourly.
    /// The system is told the work is finished only after `onChange` returns.
    /// `onChange` is told whether it was sleep that arrived, since a night can reach back before today.
    /// Safe to call again: only what was started before access was asked for, or refused, is asked for again.
    func observeNewReadings(_ onChange: @escaping @MainActor @Sendable (_ sleep: Bool) async -> Void) {
        let types: [HKSampleType] = [
            HKQuantityType(.heartRate), HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.restingHeartRate),
            HKQuantityType(.respiratoryRate), HKQuantityType(.oxygenSaturation), HKQuantityType(.appleSleepingWristTemperature),
            HKCategoryType(.sleepAnalysis),
        ]
        // Steps and active energy reach the phone a few seconds after the app opens, as the watch syncs. They are
        // watched only while the app runs, never with background delivery: waking the app for every step would cost
        // battery for nothing the widget needs at once.
        let foregroundOnly: [HKSampleType] = [HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned)]
        for type in types + foregroundOnly where observers[type] == nil {
            let isSleep = type is HKCategoryType
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] query, completion, error in
                // An error is not a new reading. The system still has to hear that the notice was dealt with.
                guard error == nil else {
                    completion()
                    // A phone set up from a backup remembers being connected, but has not asked for access yet.
                    if (error as? HKError)?.code == .errorAuthorizationNotDetermined {
                        Task { @MainActor in self?.startedTooEarly(type, query) }
                    }
                    return
                }
                // HealthKit's completion handler is not marked Sendable, but it is documented as safe to call
                // from any thread and is called exactly once here, so handing it to the task is sound.
                nonisolated(unsafe) let finished = completion
                Task { @MainActor in
                    await onChange(isSleep)
                    finished()
                }
            }
            observers[type] = query
            store.execute(query)
        }
        for type in types where delivered.insert(type).inserted {
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { [weak self] done, _ in
                if !done { Task { @MainActor in self?.delivered.remove(type) } }
            }
        }
    }

    private func startedTooEarly(_ type: HKSampleType, _ query: HKObserverQuery) {
        store.stop(query)
        guard observers[type] === query else { return }
        observers[type] = nil
        delivered.remove(type)
    }
}
