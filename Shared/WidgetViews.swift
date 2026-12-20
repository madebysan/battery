import SwiftUI
import WidgetKit

// The widgets. They live in Shared so the app can preview them in Settings.
// Each one is a piece of the app as it is now: the summary's headline and tiles, a coloured word,
// a labelled strip, the battery's curve.

enum WidgetDesign: String, CaseIterable, Identifiable, Sendable {
    case headline, tiles, forecast, pair, moment, lock, lockStress
    var id: String { rawValue }

    /// The tiles keep the first widget's kind, so a large or medium widget already on the Home Screen survives.
    var kind: String { self == .tiles ? WidgetSnapshot.kind : "\(WidgetSnapshot.kind).\(rawValue)" }

    var name: String {
        switch self {
        case .headline: "Headline"
        case .tiles: "Six tiles"
        case .forecast: "Where it is heading"
        case .pair: "Battery and stress"
        case .moment: "Through the day"
        case .lock: "Lock Screen"
        case .lockStress: "Lock Screen stress"
        }
    }

    var summary: String {
        switch self {
        case .headline: "The day in one line, with your battery."
        case .tiles: "The Today page: six measures, each with its word."
        case .forecast: "Your battery's curve today and where it is on pace to end."
        case .pair: "Battery and stress, each with its strip."
        case .moment: "Last night in the morning, your battery through the day, the day in the evening."
        case .lock: "Your battery above the clock, as a ring, or with its strip."
        case .lockStress: "Stress as a ring."
        }
    }

    var families: [WidgetFamily] {
        switch self {
        case .headline, .forecast: [.systemSmall, .systemMedium]
        case .tiles: [.systemLarge, .systemMedium]
        case .pair, .moment: [.systemMedium]
        case .lock: [.accessoryInline, .accessoryCircular, .accessoryRectangular]
        case .lockStress: [.accessoryCircular]
        }
    }

    var onLockScreen: Bool { self == .lock || self == .lockStress }
}

/// Which face the widget that changes with the day shows.
enum WidgetPart: Sendable {
    case morning, day, evening

    /// The morning face ends at 11 and the evening one starts at 6.
    static let morningEnds = 11, eveningStarts = 18
    /// An hour inside each face, for the preview in Settings.
    static let previewHours = [8, 14, 20]

    /// Morning until 11, evening from 6, and only from numbers written that same day.
    static func at(_ date: Date, _ s: WidgetSnapshot?, calendar: Calendar = .current) -> WidgetPart {
        guard let s, calendar.isDate(s.updated, inSameDayAs: date) else { return .day }
        let hour = calendar.component(.hour, from: date)
        if hour < morningEnds, s.morningText != nil { return .morning }
        if hour >= eveningStarts, s.eveningText != nil { return .evening }
        return .day
    }

    /// The moments in the next day when the face changes, for the widget's timeline.
    static func changes(after date: Date, calendar: Calendar = .current) -> [Date] {
        [0, morningEnds, eveningStarts].compactMap {
            calendar.nextDate(after: date, matching: DateComponents(hour: $0, minute: 0), matchingPolicy: .nextTime)
        }.sorted()
    }
}

/// Warm paper with a soft glow, as on the app's pages.
struct WidgetBackground: View {
    var hue: Double
    var soft = false

    /// The ground a widget sits on: softer behind the tiles, which carry their own white cards.
    init(_ design: WidgetDesign, _ snapshot: WidgetSnapshot?, at date: Date = .now) {
        hue = Self.hue(design, snapshot, at: date)
        soft = design == .tiles
    }

    var body: some View {
        ZStack {
            WidgetPalette.paper
            RadialGradient(colors: [WidgetPalette.hsl(hue, 0.9, 0.62, opacity: soft ? 0.42 : 0.62),
                                    WidgetPalette.hsl(hue + 24, 0.9, 0.68, opacity: soft ? 0.16 : 0.26), .clear],
                           center: UnitPoint(x: 0.28, y: 0.08), startRadius: 0, endRadius: 250)
        }
    }

    /// The glow each widget sits on: the battery's colour, mint for the pair, and the hour's own colour for the one that changes.
    static func hue(_ design: WidgetDesign, _ s: WidgetSnapshot?, at date: Date = .now) -> Double {
        let battery = WidgetPalette.batteryHue(s?.battery ?? 60)
        switch design {
        case .pair: return 150
        case .moment:
            switch WidgetPart.at(date, s) {
            case .morning: return 232
            case .day: return battery
            case .evening: return 30
            }
        default: return battery
        }
    }
}

struct WidgetFace: View {
    var snapshot: WidgetSnapshot?
    var design: WidgetDesign = .tiles
    var family: WidgetFamily = .systemLarge
    var date: Date = .now

    var body: some View {
        if let s = snapshot {
            Group {
                switch design {
                case .headline: if family == .systemSmall { headlineSmall(s) } else { headlineMedium(s) }
                case .tiles: if family == .systemMedium { tilesMedium(s) } else { tilesLarge(s) }
                case .forecast: if family == .systemSmall { forecastSmall(s) } else { forecastMedium(s) }
                case .pair: pair(s)
                case .moment: moment(s)
                case .lock:
                    switch family {
                    case .accessoryInline: lockInline(s)
                    case .accessoryCircular: lockRing(value: s.battery, text: whole(s.battery), symbol: "bolt.fill", label: "Battery")
                    default: lockWide(s)
                    }
                case .lockStress:
                    lockRing(value: Double(s.stress ?? 0), text: s.stress.map(String.init) ?? "–", symbol: "waveform.path.ecg", label: "Stress")
                }
            }
            .foregroundStyle(design.onLockScreen ? AnyShapeStyle(.primary) : AnyShapeStyle(WidgetPalette.ink))
            // On the Lock Screen the numbers are hidden until the phone is unlocked.
            .privacySensitive(design.onLockScreen)
        } else if design.onLockScreen {
            Text("Open Battery").font(.caption)
        } else {
            VStack(spacing: 6) {
                Text("Battery").font(.system(size: 28, design: .serif))
                Text("Open the app once to load your data.").font(.footnote).foregroundStyle(WidgetPalette.mute).multilineTextAlignment(.center)
            }
            .foregroundStyle(WidgetPalette.ink)
        }
    }

    // MARK: - Shared pieces

    private func serif(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
    private func whole(_ v: Double) -> String { "\(Int(v.rounded()))" }
    private func battery(_ s: WidgetSnapshot) -> WidgetSnapshot.Tile? { s.tile("battery") }
    private func batteryText(_ s: WidgetSnapshot) -> String { battery(s)?.value ?? whole(s.battery) }
    private func headline(_ s: WidgetSnapshot) -> String { s.headline ?? s.batteryLabel }

    /// The small capital label with the coloured word across from it. When the numbers are not today's,
    /// the label says when they are from, so yesterday's are not read as today's.
    private func label(_ s: WidgetSnapshot, _ title: String, word: String? = nil, tone: Int? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(stale(s) ?? title.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(1.2).opacity(0.68).lineLimit(1)
            Spacer(minLength: 2)
            if let word, !word.isEmpty {
                Text(word).font(.system(size: 12, weight: .semibold)).foregroundStyle(WidgetPalette.tone(tone)).lineLimit(1)
            }
        }
    }

    /// The label most widgets open with: the battery tile's own word, in its colour.
    private func batteryLabel(_ s: WidgetSnapshot, _ title: String = "Battery") -> some View {
        label(s, title, word: battery(s)?.word, tone: battery(s)?.tone)
    }

    private func stale(_ s: WidgetSnapshot) -> String? {
        if Calendar.current.isDate(s.updated, inSameDayAs: date) { return nil }
        if Calendar.current.isDateInYesterday(s.updated) { return "YESTERDAY" }
        return s.updated.formatted(.dateTime.month(.abbreviated).day()).uppercased()
    }

    private func ends(_ low: String, _ high: String, middle: String? = nil) -> some View {
        HStack {
            Text(low)
            if let middle { Spacer(); Text(middle) }
            Spacer()
            Text(high)
        }
        .font(.system(size: 9.5, weight: .medium))
        .opacity(0.7)
        .lineLimit(1)
    }

    private func batteryStrip(_ s: WidgetSnapshot, columns: Int, height: CGFloat = 10) -> some View {
        WidgetStrip(columns: columns, fill: battery(s)?.isEmpty == true ? nil : s.battery / 100, tint: WidgetPalette.batteryDeep(s.battery), height: height)
    }

    /// Where the battery is on pace to end the day, as a whole number. Nil when there is no battery to forecast.
    private func bedtime(_ s: WidgetSnapshot) -> String? {
        guard battery(s)?.isEmpty != true, let ahead = s.forecastBedtime else { return nil }
        return whole(ahead)
    }

    private func bedtimeText(_ s: WidgetSnapshot) -> String? { bedtime(s).map { "\($0) by bedtime" } }

    // MARK: - 1 · Headline

    private func headlineSmall(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            batteryLabel(s)
            Text(batteryText(s)).font(serif(58)).minimumScaleFactor(0.6).lineLimit(1)
            Spacer(minLength: 2)
            Text(headline(s)).font(serif(16)).lineSpacing(-1).lineLimit(3).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func headlineMedium(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            batteryLabel(s, "Today")
            Text(headline(s)).font(serif(23)).lineLimit(2).minimumScaleFactor(0.75).padding(.top, 6)
            Spacer(minLength: 4)
            HStack(alignment: .bottom, spacing: 14) {
                Text(batteryText(s)).font(serif(44)).lineLimit(1).fixedSize()
                VStack(spacing: 3) {
                    batteryStrip(s, columns: 26, height: 13)
                    ends("Empty", "Full", middle: bedtimeText(s))
                }
                .padding(.bottom, 7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 2 · Six tiles

    private func tilesLarge(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(stale(s).map { "\($0.capitalized): \(headline(s))" } ?? headline(s))
                .font(serif(20)).lineLimit(2).minimumScaleFactor(0.75).padding(.horizontal, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let tiles = s.tiles, !tiles.isEmpty {
                // Rows share the height left under the headline, so the tiles reach the bottom at every size.
                VStack(spacing: 6) {
                    ForEach(Array(stride(from: 0, to: tiles.count, by: 2)), id: \.self) { i in
                        HStack(spacing: 6) {
                            ForEach(tiles[i..<min(i + 2, tiles.count)]) { tile($0) }
                        }
                    }
                }
            } else {
                Text("Open Battery once to fill this in.").font(.footnote).foregroundStyle(WidgetPalette.mute)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(-2)
    }

    private func tile(_ t: WidgetSnapshot.Tile) -> some View {
        let color = WidgetPalette.tone(t.tone)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(t.title.uppercased()).font(.system(size: 9, weight: .semibold)).kerning(1).opacity(0.68).lineLimit(1)
                Spacer(minLength: 2)
                Text(t.word).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(t.value).font(serif(32)).lineLimit(1).minimumScaleFactor(0.7)
                if let unit = t.unit { Text(unit).font(.system(size: 10, weight: .medium)).foregroundStyle(WidgetPalette.mute) }
            }
            tileStrip(t, columns: 15).padding(.top, 3)
            Spacer(minLength: 4)
            Text(t.detail).font(.system(size: 10.5)).foregroundStyle(WidgetPalette.mute).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.88), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(t.title) \(t.value)\(t.unit.map { " " + $0 } ?? ""), \(t.word). \(t.detail)")
    }

    /// A tile's small strip: its word's colour, or grey when there is nothing to judge, on a neutral track.
    private func tileStrip(_ t: WidgetSnapshot.Tile, columns: Int) -> some View {
        WidgetStrip(columns: columns, fill: t.isEmpty ? nil : t.share,
                    tint: t.isPlain ? WidgetPalette.ink.opacity(0.4) : WidgetPalette.tone(t.tone),
                    track: WidgetPalette.ink.opacity(0.08), height: 6)
    }

    private func tilesMedium(_ s: WidgetSnapshot) -> some View {
        HStack(spacing: 6) {
            ForEach((s.tiles ?? []).prefix(4)) { t in
                let color = WidgetPalette.tone(t.tone)
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title.uppercased()).font(.system(size: 8.5, weight: .semibold)).kerning(0.8).opacity(0.68).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(t.value).font(serif(t.value.count > 3 ? 22 : 30)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(t.word).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
                    tileStrip(t, columns: 8).padding(.top, 8)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(.white.opacity(0.88), in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(t.title) \(t.value), \(t.word)")
            }
        }
        .padding(-4)
    }

    // MARK: - 3 · Where it is heading

    private func outlook(_ s: WidgetSnapshot) -> String {
        guard battery(s)?.isEmpty != true else { return battery(s)?.detail ?? "" }
        var parts: [String] = []
        if let wake = s.wakeLevel { parts.append("Woke at \(whole(wake))") }
        if let ahead = s.forecastBedtime { parts.append("on pace for \(whole(ahead)) by bedtime") }
        return parts.isEmpty ? s.batteryLabel : parts.joined(separator: " · ")
    }

    private func forecastMedium(_ s: WidgetSnapshot) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                batteryLabel(s)
                Text(batteryText(s)).font(serif(70)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 2)
                Text(outlook(s)).font(.system(size: 12.5)).opacity(0.8).lineLimit(2).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            VStack(spacing: 4) {
                WidgetCurve(snapshot: s)
                WidgetHours()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func forecastSmall(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            batteryLabel(s)
            Text(batteryText(s)).font(serif(54)).lineLimit(1).minimumScaleFactor(0.6)
            WidgetCurve(snapshot: s, grid: false).frame(maxHeight: 40)
            Spacer(minLength: 4)
            Text(bedtimeText(s) ?? s.batteryLabel).font(.system(size: 11.5)).opacity(0.8).lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 4 · Battery and stress

    private func pair(_ s: WidgetSnapshot) -> some View {
        let stress = s.tile("stress")
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                batteryLabel(s)
                Text(batteryText(s)).font(serif(60)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 2)
                batteryStrip(s, columns: 17)
                ends("Empty", "Full").padding(.top, 3)
            }
            .accessibilityElement(children: .combine)
            Rectangle().fill(WidgetPalette.ink.opacity(0.1)).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                label(s, "Stress", word: stress?.word ?? s.stressZone, tone: stress?.tone)
                Text(s.stress.map(String.init) ?? "–").font(serif(60)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 2)
                WidgetStrip(columns: 17, fill: s.stress.map { Double($0) / 100 }, tint: WidgetPalette.stressDeep(s.stressZone))
                ends("Calm", "High").padding(.top, 3)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - 5 · Through the day

    @ViewBuilder private func moment(_ s: WidgetSnapshot) -> some View {
        switch WidgetPart.at(date, s) {
        case .morning:
            let sleep = s.tile("sleep")
            momentFace(s, title: "This morning", word: sleep?.word, tone: sleep?.tone, text: s.morningText ?? "") {
                WidgetStrip(colors: (s.sleepStages ?? []).map(WidgetPalette.stage), height: 13)
                ends(s.sleepBed.map { "Bed \($0.formatted(date: .omitted, time: .shortened))" } ?? "Bed",
                     s.sleepWake.map { "Woke \($0.formatted(date: .omitted, time: .shortened))" } ?? "Woke")
            }
        case .day:
            momentFace(s, title: "Right now", word: battery(s)?.word, tone: battery(s)?.tone, text: s.nowText ?? headline(s)) { wideBattery(s) }
        case .evening:
            momentFace(s, title: "This evening", word: s.eveningWord, tone: s.eveningTone, text: s.eveningText ?? headline(s)) { wideBattery(s) }
        }
    }

    @ViewBuilder private func wideBattery(_ s: WidgetSnapshot) -> some View {
        batteryStrip(s, columns: 34, height: 13)
        ends("Empty", "Full")
    }

    private func momentFace(_ s: WidgetSnapshot, title: String, word: String?, tone: Int?, text: String,
                            @ViewBuilder strip: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label(s, title, word: word, tone: tone)
            Text(text).font(serif(21)).lineLimit(3).minimumScaleFactor(0.7).padding(.top, 6)
            Spacer(minLength: 4)
            VStack(spacing: 3) { strip() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 6 · Lock Screen

    private func lockInline(_ s: WidgetSnapshot) -> some View {
        Text(["Battery \(batteryText(s))", bedtime(s).map { "on pace for \($0)" }].compactMap { $0 }.joined(separator: " · "))
    }

    private func lockRing(value: Double, text: String, symbol: String, label: String) -> some View {
        Gauge(value: min(100, max(0, value)), in: 0...100) {
            Image(systemName: symbol)
        } currentValueLabel: {
            Text(text).font(.system(size: 22, design: .serif))
        }
        .gaugeStyle(.accessoryCircular)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }

    private func lockWide(_ s: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Battery \(batteryText(s))").font(.headline).lineLimit(1).widgetAccentable()
            Text([battery(s)?.word, bedtimeText(s)].compactMap { $0 }.joined(separator: " · ")).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
            WidgetStrip(columns: 22, fill: s.battery / 100, tint: .primary, track: .primary.opacity(0.25), height: 7).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One row of pills, as under the app's heroes: lit to `fill` in a deep tone, the rest a wash of the same colour,
/// with at least one pill lit when there is a value. Or, given `colors`, a pill of each colour: the night's stages.
struct WidgetStrip: View {
    var colors: [Color]
    var height: CGFloat

    init(columns: Int = 34, fill: Double?, tint: Color, track: Color? = nil, height: CGFloat = 10) {
        let lit = fill.map { max(1, Int((min(1, max(0, $0)) * Double(columns)).rounded())) } ?? 0
        colors = (0..<columns).map { $0 < lit ? tint : track ?? tint.opacity(0.16) }
        self.height = height
    }

    init(colors: [Color], height: CGFloat = 10) {
        self.colors = colors
        self.height = height
    }

    var body: some View {
        Canvas { ctx, size in
            guard !colors.isEmpty else { return }
            let gap: CGFloat = 2
            let w = (size.width - gap * CGFloat(colors.count - 1)) / CGFloat(colors.count)
            for (col, color) in colors.enumerated() {
                let rect = CGRect(x: CGFloat(col) * (w + gap), y: 0, width: w, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(w, size.height) / 2), with: .color(color))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Today's battery across the full day: an ink line over a soft fill, a dot at now, a dashed forecast to bedtime.
struct WidgetCurve: View {
    var snapshot: WidgetSnapshot
    var grid = true
    private let slots = 48.0   // half hours in a day

    var body: some View {
        Canvas { ctx, size in
            let values = snapshot.curve
            guard values.count >= 2 else { return }
            func point(_ i: Double, _ v: Double) -> CGPoint {
                CGPoint(x: size.width * i / slots, y: 4 + (size.height - 8) * (1 - CGFloat(min(100, max(0, v))) / 100))
            }
            if grid {
                for level in [0.0, 50, 100] {
                    var line = Path()
                    line.move(to: point(0, level))
                    line.addLine(to: point(slots, level))
                    ctx.stroke(line, with: .color(WidgetPalette.ink.opacity(0.10)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                }
            }
            var line = Path()
            for (i, v) in values.enumerated() {
                let p = point(Double(i), v)
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            let last = point(Double(values.count - 1), values[values.count - 1])
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            let hue = WidgetPalette.batteryHue(snapshot.battery)
            ctx.fill(area, with: .linearGradient(Gradient(colors: [WidgetPalette.hsl(hue, 0.88, 0.45, opacity: 0.30), WidgetPalette.hsl(hue, 0.88, 0.45, opacity: 0.03)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if let ahead = snapshot.forecastBedtime {
                var forecast = Path()
                forecast.move(to: last)
                forecast.addLine(to: point(slots, ahead))
                ctx.stroke(forecast, with: .color(WidgetPalette.mute.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
            }
            ctx.stroke(line, with: .color(WidgetPalette.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8)), with: .color(WidgetPalette.hsl(hue, 0.88, 0.42)))
        }
        .frame(minHeight: 30)
        .accessibilityLabel("Battery through the day")
    }
}

/// Hour labels under a day chart.
struct WidgetHours: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(["12 AM", "6 AM", "12 PM", "6 PM"], id: \.self) { label in
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 9, weight: .medium))
        .foregroundStyle(WidgetPalette.mute)
        .accessibilityHidden(true)
    }
}
