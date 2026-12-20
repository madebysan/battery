import Foundation
import SwiftUI

/// What the home-screen widget shows. The app writes it after every refresh; the widget only reads it.
/// It holds computed results and the latest readings, never a history of raw samples.
struct WidgetSnapshot: Codable, Sendable {
    var updated: Date
    var isDemo: Bool

    var battery: Double
    var batteryLabel: String
    var wakeLevel: Double?
    var forecastBedtime: Double?
    /// Battery level every half hour so far today, for the small curve.
    var curve: [Double]

    var stress: Int?
    var stressZone: String?

    // Added for the widgets drawn from the summary page. Optional, as above.
    /// One tile of the summary page.
    struct Tile: Codable, Sendable, Identifiable {
        var kind: String
        var title: String
        var value: String
        var unit: String?
        var word: String
        /// 0 great, 1 good, 2 plain, 3 fair, 4 poor, as `Summary.Tone`.
        var tone: Int
        var share: Double
        var detail: String
        var id: String { kind }
        /// Nothing to show: no reading reached the app.
        var isEmpty: Bool { value == "–" }
        /// Grey, for a measure with nothing to judge.
        var isPlain: Bool { tone == 2 }
    }
    /// The summary page's headline.
    var headline: String?
    var tiles: [Tile]?
    /// Sentences for the widget that changes with the day, and the night it draws in the morning.
    var morningText: String?
    var nowText: String?
    var eveningText: String?
    var eveningWord: String?
    var eveningTone: Int?
    var sleepBed: Date?
    var sleepWake: Date?
    /// The night in equal pieces: 0 awake, 1 REM, 2 core, 3 deep.
    var sleepStages: [Int]?

    func tile(_ kind: String) -> Tile? { tiles?.first { $0.kind == kind } }

    static let kind = "BatteryWidget"

    private static var url: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "BatteryAppGroup") as? String,
              group.hasPrefix("group.") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("widget-snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Returns false when the shared container is not available, which means the app group is not set up.
    @discardableResult
    func save() -> Bool {
        guard var url = Self.url else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return false }
        guard (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return false }
        url.keepOutOfBackups()
        return true
    }

    /// Invented values for the widget gallery.
    static let placeholder: WidgetSnapshot = {
        var s = WidgetSnapshot(
            updated: .now, isDemo: true, battery: 56, batteryLabel: "Steady", wakeLevel: 86, forecastBedtime: 16,
            curve: [30, 38, 47, 55, 63, 70, 76, 81, 85, 86, 84, 82, 80, 77, 75, 72, 70, 68, 64, 60, 56],
            stress: 24, stressZone: "Low")
        s.headline = "Draining fast on a short night."
        s.tiles = [
            Tile(kind: "battery", title: "Battery", value: "56", word: "Draining", tone: 3, share: 0.56, detail: "Woke at 86 · 16 by bedtime"),
            Tile(kind: "stress", title: "Stress", value: "24", word: "Calm", tone: 0, share: 0.24, detail: "Below your usual"),
            Tile(kind: "sleep", title: "Sleep", value: "76", word: "Good", tone: 1, share: 0.76, detail: "6h 25m · bed 54m late"),
            Tile(kind: "steps", title: "Steps", value: "5,637", word: "Ahead", tone: 0, share: 0.5, detail: "Of a usual 11,245"),
            Tile(kind: "heart", title: "Heart rate", value: "64", unit: "bpm", word: "Usual", tone: 2, share: 0.16, detail: "Resting 57"),
            Tile(kind: "weight", title: "Weight", value: "170.6", unit: "lb", word: "Steady", tone: 2, share: 0.2, detail: "−0.9 lb in 30 days"),
        ]
        s.morningText = "Slept 6h 25m. Your battery starts at 86."
        s.nowText = "Your battery is at 56, on pace for 16 by bedtime."
        s.eveningText = "A tiring day. An early night would suit your battery."
        s.eveningWord = "Drained"
        s.eveningTone = 3
        s.sleepBed = Calendar.current.startOfDay(for: .now).addingTimeInterval(56 * 60)
        s.sleepWake = Calendar.current.startOfDay(for: .now).addingTimeInterval(7 * 3600 + 35 * 60)
        s.sleepStages = [2, 3, 3, 2, 1, 2, 3, 2, 1, 1, 2, 0, 2, 3, 2, 1, 1, 2, 2, 1, 3, 2, 1, 1, 2, 1, 2, 1, 1, 2, 1, 1, 2, 1]
        return s
    }()
}

/// The few colours the widget needs, matching the app's Glow palette.
enum WidgetPalette {
    static let paper = Color(red: 0.984, green: 0.973, blue: 0.957)
    static let ink = Color(red: 0.114, green: 0.102, blue: 0.090)
    static let mute = Color(red: 0.455, green: 0.420, blue: 0.384)

    static func hsl(_ h: Double, _ s: Double, _ l: Double, opacity: Double = 1) -> Color {
        let v = l + s * min(l, 1 - l)
        let sv = v == 0 ? 0 : 2 * (1 - l / v)
        let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        return Color(hue: hue, saturation: sv, brightness: v, opacity: opacity)
    }

    static func batteryHue(_ level: Double) -> Double { 10 + level * 0.95 }

    /// The deep tone the app's strips use for a battery level.
    static func batteryDeep(_ level: Double) -> Color { hsl(batteryHue(level), 0.85, 0.24) }

    static func stressDeep(_ zone: String?) -> Color {
        switch zone {
        case "Medium": hsl(40, 0.7, 0.26)
        case "High": hsl(14, 0.7, 0.26)
        default: hsl(164, 0.7, 0.26)
        }
    }

    /// The colour of a tile's word, as on the summary page.
    static func tone(_ tone: Int?) -> Color {
        switch tone {
        case 0: hsl(140, 0.55, 0.33)
        case 1: hsl(218, 0.62, 0.46)
        case 3: hsl(28, 0.85, 0.38)
        case 4: hsl(6, 0.68, 0.46)
        default: mute
        }
    }

    static func stage(_ stage: Int) -> Color {
        switch stage {
        case 1: Color(red: 0.561, green: 0.706, blue: 0.949)
        case 2: Color(red: 0.357, green: 0.498, blue: 0.878)
        case 3: Color(red: 0.227, green: 0.247, blue: 0.620)
        default: Color(red: 0.941, green: 0.659, blue: 0.420)
        }
    }
}

extension URL {
    /// Marks a file the app can rebuild so it is left out of iCloud and computer backups.
    /// An atomic write replaces the file, so this is set again after every save.
    nonisolated mutating func keepOutOfBackups() {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? setResourceValues(values)
    }
}
