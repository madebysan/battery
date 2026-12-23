import Foundation

/// One row of an imported file: the average blood pressure over a stretch of time, not a single reading.
nonisolated struct PressureBlock: Sendable, Equatable, Identifiable {
    var start: Date
    var end: Date
    var systolic: Double
    var diastolic: Double
    /// How many measurements the average covers, when the file says.
    var measurements: Int?

    /// The same stretch of time always has the same name, so importing a file twice cannot add it twice.
    var id: String { "\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))" }
    /// Where the average is placed in time. The middle also keeps it clear of a daily value stamped at noon.
    var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

    func matches(_ other: PressureBlock) -> Bool {
        systolic == other.systolic && diastolic == other.diastolic && measurements == other.measurements
    }
}

/// Reads a CSV of blood pressure averages and works out what is new. No HealthKit, no UI.
nonisolated enum PressureImport {
    struct File: Sendable, Equatable {
        var blocks: [PressureBlock] = []
        /// Rows whose times carry no time zone, so the moment they belong to is unknown.
        var withoutZone = 0
        /// Rows with missing or impossible numbers, or times that have not happened yet.
        var unusable = 0
    }

    enum Problem: Error, Equatable {
        case notText, missingColumns([String]), noRows, notAllowed
    }

    /// What saving a file would do, compared with what an earlier import already put in Apple Health.
    struct Plan: Sendable, Equatable {
        var new: [PressureBlock] = []
        /// Already there with other numbers: a block exported before it was complete, for example.
        var changed: [PressureBlock] = []
        var same = 0
        var withoutZone = 0
        var unusable = 0

        var toSave: [PressureBlock] { (new + changed).sorted { $0.start < $1.start } }
        var leftOut: Int { withoutZone + unusable }
    }

    static let columns = ["start", "end", "systolic_avg", "diastolic_avg"]

    static func read(_ data: Data, now: Date) throws(Problem) -> File {
        guard let text = String(data: data, encoding: .utf8) else { throw .notText }
        // Splitting on any newline character also handles files saved on Windows.
        var lines = text.split(whereSeparator: \.isNewline).map { fields(String($0)) }
        guard !lines.isEmpty else { throw .noRows }
        let header = lines.removeFirst().map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF} ")).lowercased() }
        let missing = columns.filter { !header.contains($0) }
        guard missing.isEmpty else { throw .missingColumns(missing) }
        let place = Dictionary(header.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let clock = Clock()

        var file = File()
        var seen: Set<String> = []
        for line in lines {
            func value(_ name: String) -> String? {
                guard let i = place[name], i < line.count else { return nil }
                let v = line[i].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }
            guard let from = value("start"), let to = value("end") else { file.unusable += 1; continue }
            guard let start = clock.date(from), let end = clock.date(to) else {
                if clock.lacksZone(from) || clock.lacksZone(to) { file.withoutZone += 1 } else { file.unusable += 1 }
                continue
            }
            guard let sys = value("systolic_avg").flatMap(Double.init), let dia = value("diastolic_avg").flatMap(Double.init),
                  (60...260).contains(sys), (30...160).contains(dia), sys > dia,
                  end > start, end.timeIntervalSince(start) <= 24 * 3600, end <= now else { file.unusable += 1; continue }
            let block = PressureBlock(start: start, end: end, systolic: sys, diastolic: dia,
                                      measurements: value("measurements").flatMap(Int.init))
            if seen.insert(block.id).inserted { file.blocks.append(block) } else { file.unusable += 1 }
        }
        guard !file.blocks.isEmpty || file.withoutZone + file.unusable > 0 else { throw .noRows }
        file.blocks.sort { $0.start < $1.start }
        return file
    }

    static func plan(_ file: File, existing: [PressureBlock]) -> Plan {
        let known = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var plan = Plan(withoutZone: file.withoutZone, unusable: file.unusable)
        for block in file.blocks {
            switch known[block.id] {
            case nil: plan.new.append(block)
            case let old? where old.matches(block): plan.same += 1
            default: plan.changed.append(block)
            }
        }
        return plan
    }

    /// A reading as Apple Health holds it, with what is needed to tell a detailed import from a band's daily value.
    struct Stored: Sendable {
        var reading: PressureReading
        var imported: Bool
        var source: String
        /// Hilo gives Apple Health one average a day and nothing else.
        var isDailyValue: Bool { !imported && source.localizedCaseInsensitiveContains("hilo") }
    }

    /// Leaves out a band's daily value on days that have the detail it averages, so those hours are not counted twice.
    static func withoutDoubles(_ stored: [Stored], calendar: Calendar) -> [PressureReading] {
        let detailed = Set(stored.filter(\.imported).map { calendar.startOfDay(for: $0.reading.date) })
        return stored.filter { !($0.isDailyValue && detailed.contains(calendar.startOfDay(for: $0.reading.date))) }.map(\.reading)
    }

    /// One line of a CSV as its fields. Quoted fields may hold commas; a doubled quote is a quote.
    private static func fields(_ line: String) -> [String] {
        var out: [String] = [], field = "", quoted = false
        var rest = line[...]
        while let c = rest.popFirst() {
            if c == "\"" {
                if quoted, rest.first == "\"" { field.append(c); rest.removeFirst() } else { quoted.toggle() }
            } else if c == ",", !quoted {
                out.append(field)
                field = ""
            } else {
                field.append(c)
            }
        }
        return out + [field]
    }

    /// Reads times such as 2026-01-31T22:00-05:00, with or without seconds. The offset is required.
    private struct Clock {
        private let zoned = ["yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX"].map(Self.formatter)
        private let bare = ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"].map(Self.formatter)

        func date(_ s: String) -> Date? { zoned.lazy.compactMap { $0.date(from: s) }.first }
        func lacksZone(_ s: String) -> Bool { bare.contains { $0.date(from: s) != nil } }

        private static func formatter(_ format: String) -> DateFormatter {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = .gmt
            f.isLenient = false
            f.dateFormat = format
            return f
        }
    }
}
