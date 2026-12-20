import Foundation

/// The wider export: Battery's own file, plus everything else Apple Health holds for a year or for all time,
/// as one figure a day per measure. Built at the moment of export and handed to the share
/// sheet like the smaller one; the app keeps no copy and never reads it back.
///
/// It is daily on purpose. Apple's own export writes every raw sample, which is why that file runs to hundreds
/// of megabytes; a figure a day keeps years of history in a file that opens anywhere. The fine detail (5-minute
/// heart rate and the rest) is still here for the days Battery has loaded, inside `battery`.
nonisolated struct HealthArchive: Codable, Sendable {
    /// One measure, a row a day. `kind` says what the figures are: "sum" has one value column,
    /// "average" has average, lowest and highest. Days are seconds since 1970 (UTC) at the start of the local day.
    struct Series: Codable, Sendable {
        var unit: String
        var kind: String
        var columns: [String]
        var rows: [[Double]]
    }

    enum Range: String, Codable, Sendable {
        case year, everything
    }

    var about = "Exported from Battery. 'daily' and 'events' come from Apple Health, one row a day for each measure it holds. 'battery' is Battery's own export: its results from untested formulas, and the detailed readings for the days it has loaded."
    var exportedAt: Date
    var appVersion: String
    var timeZone: String
    var range: Range
    /// The first day asked for. Nil means everything Apple Health has.
    var from: Date?
    var to: Date
    /// Quantities: steps, heart rate, weight and every other number Apple Health stores, by day.
    var daily: [String: Series] = [:]
    /// Things that happen rather than measure: stand hours, mindful sessions, symptoms. A count and the minutes they lasted, by day.
    var events: [String: Series] = [:]
    /// Every sleep segment as a row: start, end, and a stage number (see `sleepStages`). As rows of numbers and not
    /// objects with written-out dates, because years of sleep from several apps is by far the largest part of the file.
    var sleep = Series(unit: "", kind: "segments", columns: ["start", "end", "stage"], rows: [])
    var sleepStages = "0 in bed, 1 awake, 2 core, 3 deep, 4 REM, 5 asleep with no stage"

    static func stageNumber(_ stage: SleepStage) -> Double {
        switch stage {
        case .inBed: 0
        case .awake: 1
        case .core: 2
        case .deep: 3
        case .rem: 4
        case .unspecified: 5
        }
    }
    /// Start, end, Apple's activity type number, and minutes.
    var workouts = Series(unit: "", kind: "list", columns: ["start", "end", "activityType", "minutes"], rows: [])
    /// Measures Apple Health would not hand over, by name, so a gap is not mistaken for no data.
    var skipped: [String] = []
    var battery: ExportFile

    var fileName: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: exportedAt)
        // The same beginning as the smaller export, so one sweep of the temporary folder clears both.
        return String(format: "battery-export-health-\(range.rawValue)-%04d-%02d-%02d.json", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// How many measures and rows it holds, for a line under the button.
    var size: (measures: Int, rows: Int) {
        (daily.count + events.count, (Array(daily.values) + Array(events.values)).reduce(0) { $0 + $1.rows.count })
    }

    func json() throws -> Data { try ExportFile.compactJSON(self) }

    /// "HKQuantityTypeIdentifierStepCount" → "StepCount".
    static func name(_ identifier: String) -> String {
        for prefix in ["HKQuantityTypeIdentifier", "HKCategoryTypeIdentifier"] where identifier.hasPrefix(prefix) {
            return String(identifier.dropFirst(prefix.count))
        }
        return identifier
    }
}
