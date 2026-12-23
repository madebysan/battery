import SwiftUI

struct WeightView: View {
    @Environment(AppModel.self) private var model
    /// Week, Month or Year, from the row under the hero; the arrows in the top bar step through them.
    private var span: PressureSpan { model.weightSpan }
    @State private var logging = false

    var body: some View {
        let window = WeightWindow(model)
        // Entries up to the last day on show, and the ones inside the stretch.
        let upTo = model.weightEntries.filter { $0.date < window.end }
        let shown = upTo.filter { $0.date >= window.start }
        // The hero sits above the time frame row, so the row never changes it: its words and strip always cover
        // the 30 days up to the last day on show.
        let heroFrom = model.calendar.date(byAdding: .day, value: -29, to: window.lastDay) ?? window.start
        let month = upTo.filter { $0.date >= heroFrom }
        GlowScreen(hue: 34, calm: true) {
            if let latest = upTo.last?.value {
                // A plain number, like every other hero: no count-up.
                // The strip: where the latest entry sits between the 30 days' lowest and highest.
                let values = month.map(\.value)
                let place = values.min().flatMap { lo in values.max().flatMap { HeroGauge.share(latest, from: lo, to: $0) } }
                // With one entry, or all the same, there is no range to place it in, so there is no strip.
                Hero(label: "Weight", value: Fmt.one(latest), unit: "lb", verdict: "", sentence: Reading.weight(upTo, days: 30, now: window.end, recent: window.lastDay >= window.today),
                     accessory: place == nil ? nil : AnyView(HeroGauge(fill: place, tint: Glow.hsl(34, 0.45, 0.3),
                                                  low: values.min().map { "Lowest \(Fmt.one($0))" } ?? "Lowest", high: values.max().map { "Highest \(Fmt.one($0))" } ?? "Highest")))
            } else {
                Hero(label: "Weight", value: "–", verdict: "No entries yet", sentence: "Log your first weight below.")
            }
            TimeFramePicker(selection: Bindable(model).weightSpan, options: [.week, .month, .year], name: \.name)
            AddButton(title: "Log weight") { logging = true }

            Card(title: "Trend") {
                if shown.count >= 2 {
                    WeightChart(entries: shown)
                } else {
                    Note(shown.isEmpty ? "No entries in this period." : "One entry in this period. A trend needs at least two.")
                }
                Note("Your weight entries from Apple Health, including the ones you log here. The line averages each entry with its neighbours, so it shows the direction and not every wobble.")
            }
            if !upTo.isEmpty {
                // Every entry in the period on show, newest first; at least the last eight, so a quiet month is not empty.
                let listed = Array(upTo.suffix(max(8, min(60, shown.count))))
                Card(title: "Entries", trailing: listed.count == 1 ? "1 entry" : "\(listed.count) entries") {
                    Rows {
                        let recent = Array(listed.reversed())
                        ForEach(Array(recent.enumerated()), id: \.element.id) { i, entry in
                            let before = i + 1 < recent.count ? recent[i + 1].value : nil
                            StatRow(title: entry.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                                    detail: before.map { delta(entry.value - $0) },
                                    value: Fmt.one(entry.value), unit: "lb")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $logging) { WeightEntrySheet() }
        // A new time frame starts again from today, as on the other pages' first look.
        .onChange(of: model.weightSpan) { model.weightEnding = nil }
    }

    private func delta(_ d: Double) -> String {
        abs(d) < 0.05 ? "Same as the entry before" : "\(d < 0 ? "−" : "+")\(Fmt.one(abs(d))) lb from the entry before"
    }
}

/// The stretch of days the weight page shows: from `start` up to (not including) `end`, the day after the last one.
struct WeightWindow {
    var lastDay: Date, firstDay: Date, start: Date, end: Date, today: Date

    init(_ model: AppModel) {
        let cal = model.calendar
        today = cal.startOfDay(for: .now)
        lastDay = min(model.weightEnding ?? today, today)
        firstDay = cal.date(byAdding: .day, value: -(model.weightSpan.days - 1), to: lastDay) ?? lastDay
        start = firstDay
        end = cal.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
    }
}

/// Weight's title in the top bar: the stretch on show between two arrows that step a week, month or year at a time.
struct WeightStepper: View {
    @Environment(AppModel.self) private var model
    var color: Color = Glow.ink

    var body: some View {
        let window = WeightWindow(model)
        let earliest = model.weightEntries.first?.date
        PeriodStepper(title: Fmt.stretchTitle(first: window.firstDay, last: window.lastDay, days: model.weightSpan.days, today: window.today, calendar: model.calendar),
                      noun: model.weightSpan.rawValue,
                      canGoBack: earliest.map { $0 < window.start } ?? false,
                      canGoForward: window.lastDay < window.today, color: color) { by in
            let to = model.calendar.date(byAdding: .day, value: by * model.weightSpan.days, to: window.lastDay) ?? window.today
            model.weightEnding = to >= window.today ? nil : to
        }
    }
}

// MARK: - Entry

struct WeightEntrySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Tenths of a pound.
    @State private var tick: Int?
    @State private var start = 1700
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        let value = Double(tick ?? start) / 10
        let diff = Double((tick ?? start) - start) / 10
        VStack(spacing: 0) {
            Text("Weight · Today").font(.subheadline.weight(.semibold)).foregroundStyle(Glow.mute).padding(.top, 22)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Fmt.one(value)).font(Glow.serif(68)).contentTransition(.numericText(value: value))
                Text("lb").font(.title3.weight(.medium)).foregroundStyle(Glow.mute)
            }
            .padding(.top, 10)
            Text(model.weightEntries.isEmpty ? "First entry" : diff == 0 ? "Same as last entry" : "\(diff < 0 ? "−" : "+")\(Fmt.one(abs(diff))) lb from last entry")
                .font(.footnote)
                .foregroundStyle(Glow.mute)

            Ruler(tick: $tick, range: (start - 200)...(start + 200))
                .padding(.top, 18)

            Button {
                saving = true
                Task {
                    let ok = await model.saveWeight(value)
                    saving = false
                    if ok { dismiss() } else { failed = true }
                }
            } label: {
                Text(saving ? "Saving…" : "Save")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(.white)
                    .background(Glow.ink, in: Capsule())
            }
            .disabled(saving)
            .padding(.horizontal, 24)
            .padding(.top, 12)
        }
        .foregroundStyle(Glow.ink)
        .onAppear {
            start = Int(((model.weightEntries.last?.value ?? 170) * 10).rounded())
            tick = start
        }
        .sensoryFeedback(.selection, trigger: tick)
        .alert("Could not save to Apple Health", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check that Battery is allowed to write Weight in Settings › Health › Data Access & Devices.")
        }
        .fittedSheet()
        .presentationDragIndicator(.visible)
        .presentationBackground(Glow.paper)
    }
}

/// A horizontal ruler in tenths. Drag it under the fixed marker; it settles on a tick.
struct Ruler: View {
    @Binding var tick: Int?
    var range: ClosedRange<Int>
    /// Ticks per labelled unit: 10 for a ruler in tenths, 1 for whole numbers.
    var divisor = 10
    var name = "Weight"
    var unit = "pounds"
    private let spacing: CGFloat = 10

    private func spoken(_ t: Int) -> String {
        divisor == 1 ? "\(t) \(unit)" : "\(Fmt.one(Double(t) / Double(divisor))) \(unit)"
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(range), id: \.self) { t in
                        VStack(spacing: 8) {
                            Capsule()
                                .fill(Glow.ink.opacity(t % 10 == 0 ? 0.75 : t % 5 == 0 ? 0.4 : 0.26))
                                .frame(width: 1.5, height: t % 10 == 0 ? 36 : t % 5 == 0 ? 26 : 18)
                                .frame(height: 36, alignment: .top)
                            Text(t % 10 == 0 ? "\(t / divisor)" : " ")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Glow.mute)
                                .fixedSize()
                        }
                        .frame(width: spacing)
                        .id(t)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $tick, anchor: .center)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, max(0, geo.size.width / 2 - spacing / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .overlay(alignment: .top) {
                Capsule().fill(Glow.ink).frame(width: 2.5, height: 48).allowsHitTesting(false)
            }
        }
        .frame(height: 76)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(spoken(tick ?? range.lowerBound))
        .accessibilityAdjustableAction { direction in
            guard let current = tick else { return }
            switch direction {
            case .increment: tick = min(range.upperBound, current + 1)
            case .decrement: tick = max(range.lowerBound, current - 1)
            @unknown default: break
            }
        }
    }
}
