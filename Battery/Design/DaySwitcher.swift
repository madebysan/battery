import SwiftUI

// The date control in the top bar and the sheet it opens.

// MARK: - Controls

/// Named Period because Swift has its own `Span` type.
enum Period: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
}

/// The pill in the top bar: at the right in the pager, in the middle on pushed pages. It reads "Today"
/// (or the day or period on show) and opens a menu: Today, Last 7 days, Last 30 days, and stepping back or forward a day.
struct DaySwitcher: View {
    @Environment(AppModel.self) private var model
    /// False on pages that only ever show one day (blood pressure, Diagnostics): the menu then only steps through days.
    var periods = true
    /// The pill's text colour. The pager passes the page's own colour; elsewhere it is ink.
    var color: Color = Glow.ink
    /// True where the system already puts the button on glass (the right of the top bar), so the pill adds none.
    var systemGlass = false
    @State private var picking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let single = model.period == .day || !periods
        let title = single ? dayName : model.period == .week ? "Last 7 days" : "Last 30 days"
        // The date between two arrows. Swipe across it, or tap an arrow, to move a day; tap the date for the sheet
        // with the ruler and the periods. It lives in the top bar, above the row of pages,
        // so its swipe never reaches the pager's.
        // Plain text between two small arrows, no pill, so it reads as part of the page.
        // Tap an arrow or swipe across it to move a day:
        // right for the day before, left for the day after. Tap it for the sheet with the ruler and the periods.
        // It lives in the top bar, above the row of pages, so its swipe never reaches the pager's.
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous day", enabled: model.canGoBack) { step(-1) }
            Button { picking = true } label: {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .frame(minWidth: 132, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Showing \(title)")
            // The top bar does not grow with text size, so a long press shows the date large.
            .accessibilityShowsLargeContentViewer { Text(title) }
            .accessibilityHint(periods ? "Opens a sheet to choose a day, 7 days or 30 days" : "Opens a sheet to choose a day")
            arrow("chevron.right", "Next day", enabled: model.canGoForward) { step(1) }
        }
        .contentShape(.rect)
        .highPriorityGesture(DragGesture(minimumDistance: 14).onEnded { drag in
            let x = drag.translation.width
            guard abs(x) > 28, abs(x) > abs(drag.translation.height) * 1.5 else { return }
            step(x > 0 ? -1 : 1)
        })
        .sheet(isPresented: $picking) { DayPickerSheet(periods: periods) }
        .sensoryFeedback(.selection, trigger: model.dayIndex)
        .sensoryFeedback(.selection, trigger: model.period)
        .animation(reduceMotion ? Motion.fade : Motion.press, value: title)
    }

    /// A small arrow beside the date, so it is clear the day can be changed there. It fades at either end.
    private func arrow(_ symbol: String, _ name: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(color.opacity(enabled ? 0.6 : 0.18))
                .frame(width: 36, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(name)
    }

    /// Moving a day always shows that one day.
    private func step(_ by: Int) {
        let index = model.dayIndex + by
        guard model.days.indices.contains(index) else { return }
        model.period = .day
        model.dayIndex = index
    }

    /// "Today", "Yesterday", or a short date for anything older.
    private var dayName: String {
        guard let day = model.day?.day else { return "Battery" }
        let date = day.formatted(.dateTime.month(.abbreviated).day())
        if model.calendar.isDateInToday(day) || model.calendar.isDateInYesterday(day) { return "\(Fmt.dayTitle(day, calendar: model.calendar)) · \(date)" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// The sheet behind the day pill: a ruler with one tick a day, today at the right end. The page behind follows
/// as the ruler moves. Where the page has periods, the same sheet switches to 7 or 30 days.
struct DayPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var periods = true
    @State private var tick: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        let index = (tick ?? model.dayIndex).clamped(0, max(0, model.days.count - 1))
        let day = model.days.indices.contains(index) ? model.days[index].day : Date.now
        let back = model.days.count - 1 - index
        VStack(spacing: 0) {
            // One small line for the day, so the sheet stays short and the page behind stays in view.
            Text(back == 0 ? "Today · \(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))"
                 : "\(day.formatted(.dateTime.weekday(.wide).month(.wide).day())) · \(back == 1 ? "Yesterday" : "\(back) days ago")")
                .font(.footnote)
                .foregroundStyle(Glow.mute)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .padding(.top, 26)
                .padding(.horizontal, 24)

            DayRuler(tick: $tick, days: model.days.map(\.day), calendar: model.calendar)
                .padding(.top, 18)

            if periods {
                Picker("Show", selection: $model.period) {
                    Text("One day").tag(Period.day)
                    Text("Last 7 days").tag(Period.week)
                    Text("Last 30 days").tag(Period.month)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 24)
                .padding(.top, 14)
            }

            HStack(spacing: 10) {
                if back > 0 {
                    Button { withAnimation(reduceMotion ? Motion.fade : Motion.select) { tick = model.days.count - 1 } } label: {
                        Text("Today")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .foregroundStyle(Glow.ink)
                            .background(Glow.ink.opacity(0.08), in: Capsule())
                    }
                }
                Button { dismiss() } label: {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(.white)
                        .background(Glow.ink, in: Capsule())
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
        }
        .foregroundStyle(Glow.ink)
        .onAppear { tick = model.dayIndex }
        .onChange(of: tick) { old, new in
            // Moving the ruler shows that one day; the first value is only the ruler taking its place.
            guard let new, old != nil, model.days.indices.contains(new), new != model.dayIndex else { return }
            model.period = .day
            model.dayIndex = new
        }
        .sensoryFeedback(.selection, trigger: tick)
        .fittedSheet()
        .presentationDragIndicator(.visible)
        .presentationBackground(Glow.paper)
    }

}

/// A ruler with one tick a day. Each week's first day is tall and carries its date.
struct DayRuler: View {
    @Binding var tick: Int?
    var days: [Date]
    var calendar: Calendar
    private let spacing: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(days.indices, id: \.self) { i in
                        let first = calendar.component(.weekday, from: days[i]) == calendar.firstWeekday
                        VStack(spacing: 8) {
                            Capsule()
                                .fill(Glow.ink.opacity(first ? 0.75 : 0.3))
                                .frame(width: 1.5, height: first ? 36 : 20)
                                .frame(height: 36, alignment: .top)
                            Text(first ? days[i].formatted(.dateTime.month(.abbreviated).day()) : " ")
                                .font(.caption)
                                .foregroundStyle(Glow.mute)
                                .fixedSize()
                        }
                        .frame(width: spacing)
                        .id(i)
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
        .accessibilityLabel("Day")
        .accessibilityValue(tick.flatMap { days.indices.contains($0) ? days[$0].formatted(date: .complete, time: .omitted) : nil } ?? "")
        .accessibilityAdjustableAction { direction in
            guard let current = tick else { return }
            switch direction {
            case .increment: tick = min(days.count - 1, current + 1)
            case .decrement: tick = max(0, current - 1)
            @unknown default: break
            }
        }
    }
}

/// The weight page's pill: its own ranges, since weight is a trend over months, not a day.
struct WeightPeriodMenu: View {
    @Environment(AppModel.self) private var model
    var color: Color = Glow.ink
    /// True where the system already puts the button on glass (the right of the top bar), so the pill adds none.
    var systemGlass = false

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Show", selection: $model.weightPeriod) {
                Text("Last 30 days").tag(Period.day)
                Text("Last 90 days").tag(Period.week)
                Text("Last year").tag(Period.month)
            }
        } label: {
            TitlePill(text: model.weightPeriod == .day ? "Last 30 days" : model.weightPeriod == .week ? "Last 90 days" : "Last year", color: color, ownGlass: !systemGlass)
        }
        .sensoryFeedback(.selection, trigger: model.weightPeriod)
        .accessibilityHint("Chooses 30 days, 90 days or a year")
    }
}
