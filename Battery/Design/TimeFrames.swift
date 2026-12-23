import SwiftUI

// The two controls every page with a time frame shares: the row of buttons under the hero that picks it,
// and the title between arrows in the top bar that says which stretch is on show and steps through them.

/// Day, Week, Month (and Year where a page reads that far back), as a row of buttons under the hero.
/// The same row on every page, so a time frame is always one tap away and always in the same place.
struct TimeFramePicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [Value]
    var name: (Value) -> String
    @Namespace private var chosen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { item in
                Button {
                    withAnimation(reduceMotion ? Motion.fade : Motion.select) { selection = item }
                } label: {
                    Text(name(item))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(selection == item ? .white : Glow.mute)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if selection == item { Capsule().fill(Glow.ink).matchedGeometryEffect(id: "chosen", in: chosen) }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Glow.ink.opacity(0.07), in: Capsule())
        .padding(.horizontal, 16)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time frame")
    }
}

extension Fmt {
    /// The top bar's words for a stretch of days: the day itself, "Last 7 days" when it ends today, or its dates further back.
    static func stretchTitle(first: Date, last: Date, days: Int, today: Date, calendar: Calendar) -> String {
        let short = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if days == 1 {
            if calendar.isDateInToday(last) || calendar.isDateInYesterday(last) { return "\(dayTitle(last, calendar: calendar)) · \(last.formatted(short))" }
            return last.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        if last >= today { return days >= 364 ? "Last year" : "Last \(days) days" }
        return "\(first.formatted(short)) – \(last.formatted(short))"
    }
}

/// The period in the top bar between two arrows, like the date on the main pages. Swiping across it steps too.
struct PeriodStepper: View {
    var title: String
    var noun: String
    var canGoBack: Bool
    var canGoForward: Bool
    var color: Color = Glow.ink
    var step: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous \(noun)", enabled: canGoBack, by: -1)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .contentTransition(.opacity)
                .frame(minWidth: 132, minHeight: 44)
                .accessibilityLabel("Showing \(title)")
                .accessibilityShowsLargeContentViewer { Text(title) }
            arrow("chevron.right", "Next \(noun)", enabled: canGoForward, by: 1)
        }
        .foregroundStyle(color)
        .contentShape(.rect)
        .highPriorityGesture(DragGesture(minimumDistance: 14).onEnded { drag in
            let x = drag.translation.width
            guard abs(x) > 28, abs(x) > abs(drag.translation.height) * 1.5, x > 0 ? canGoBack : canGoForward else { return }
            step(x > 0 ? -1 : 1)
        })
        .sensoryFeedback(.selection, trigger: title)
    }

    private func arrow(_ symbol: String, _ name: String, enabled: Bool, by: Int) -> some View {
        Button { step(by) } label: {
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
}
