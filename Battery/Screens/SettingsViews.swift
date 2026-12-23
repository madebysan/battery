import SwiftUI
import UIKit
import WidgetKit

/// Settings, drawn with the app's own paper, cards, rows and type so it belongs with the export page and the
/// rest of the app, not with the system's grey lists.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GlowScreen(hue: 40, calm: true, strength: 0.6) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings").font(Glow.heading(30)).foregroundStyle(Glow.ink).accessibilityAddTraits(.isHeader)
                Text(model.isDemo ? "Showing invented sample data." : "Reading from Apple Health on this iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(Glow.ink.opacity(0.72))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 8)

            Card(title: "Data") {
                Rows {
                    Toggle(isOn: Binding(get: { model.isDemo }, set: { model.setDemo($0) })) {
                        SettingText(title: "Demo data", detail: "An invented history, for looking around")
                    }
                    .tint(Glow.ink)
                    SettingRow(title: "Last updated", value: model.lastRefresh.map { Fmt.time($0) } ?? "Never")
                    SettingRow(title: "History loaded", value: "\(model.days.count) days")
                    if !model.isDemo {
                        Button { Task { await model.refresh() } } label: {
                            SettingRow(title: model.isRefreshing ? "Updating…" : "Update now", detail: "Reads Apple Health again", value: "")
                        }
                        .buttonStyle(RowPressStyle())
                        .disabled(model.isRefreshing)
                    }
                }
            }

            Card(title: "Notifications") {
                // One row; the switches and their settings live on their own screen.
                NavigationLink { NotificationsView() } label: {
                    SettingRow(title: "Notifications", detail: "Morning, evening, battery tips and stress",
                               value: model.notifyCount == 0 ? "Off" : "\(model.notifyCount) on", opens: true)
                }
                .buttonStyle(RowPressStyle())
            }

            Card(title: "Export") {
                // One row; the choices and the button live on their own screen.
                NavigationLink { ExportView() } label: {
                    SettingRow(title: "Export your data", detail: "One file to keep or send. Battery keeps no copy", value: "", opens: true)
                }
                .buttonStyle(RowPressStyle())
                .disabled(model.days.isEmpty)
            }

            Card(title: "Import") {
                NavigationLink { PressureImportView() } label: {
                    SettingRow(title: "Import blood pressure", detail: "Averages from a CSV file, into Apple Health", value: "", opens: true)
                }
                .buttonStyle(RowPressStyle())
            }

            Card(title: "Tools") {
                Rows {
                    NavigationLink { WidgetPreviewView() } label: {
                        SettingRow(title: "Widget preview", detail: "The Home Screen widget with today's numbers", value: "", opens: true)
                    }
                    NavigationLink { DiagnosticsView() } label: {
                        SettingRow(title: "Diagnostics", detail: "What your watch delivered, block by block", value: "", opens: true)
                    }
                    NavigationLink { TuningView() } label: {
                        SettingRow(title: "Tuning", detail: "The constants the formulas use", value: "", opens: true)
                    }
                }
                .buttonStyle(RowPressStyle())
                Note("Stress, battery and sleep score are Battery's own formulas and are not validated.")
            }

            Card(title: "About") {
                SettingRow(title: "Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                Note("Battery is a personal wellness tool. It is not a medical device and does not diagnose or treat anything.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        // The page says "Settings" itself, in the app's own type.
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
    }
}

/// Everything about notifications in one place: one switch over all of them, a switch for each
/// kind with what it would say, when the evening one comes, how much stress counts as high, and what the system allows.
struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model
        SettingsPage(title: "Notifications", lede: "Made on this iPhone from your own numbers, and sent nowhere.") {
            if model.notifyBlocked {
                Card(title: "Switched off for Battery") {
                    Note("iPhone Settings has notifications turned off for Battery, so none of these can be shown.")
                    Button {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    } label: {
                        SettingRow(title: "Open iPhone Settings", detail: "Allow notifications for Battery there", value: "", opens: true)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }

            Card {
                Toggle(isOn: $model.notifyAll) {
                    SettingText(title: "Send notifications", detail: "Off stops all of them without losing your choices below")
                }
                .tint(Glow.ink)
            }

            Card(title: "Which ones") {
                Rows {
                    Toggle(isOn: $model.notifyMorning) {
                        SettingText(title: "Morning", detail: "Your night, where your battery starts, and what kind of day it suits")
                    }
                    Toggle(isOn: $model.notifyEvening) {
                        SettingText(title: "Evening", detail: "The day in a line, with your battery and stress")
                    }
                    Toggle(isOn: $model.notifyTips) {
                        SettingText(title: "Battery tips", detail: "Late afternoon: when there is plenty left to use, or it is running out")
                    }
                    Toggle(isOn: $model.notifyStress) {
                        SettingText(title: "High stress", detail: "When your stress has been high for a while, and when it eases")
                    }
                }
                .tint(Glow.ink)
            }
            .opacity(model.notifyAll ? 1 : 0.45)
            .disabled(!model.notifyAll)

            Card(title: "When") {
                Rows {
                    DatePicker(selection: Binding(
                        get: { Calendar.current.date(bySettingHour: model.notifyEveningAt / 60, minute: model.notifyEveningAt % 60, second: 0, of: .now) ?? .now },
                        set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); model.notifyEveningAt = (c.hour ?? 21) * 60 + (c.minute ?? 0) }),
                               displayedComponents: .hourAndMinute) {
                        SettingText(title: "Evening at", detail: "It carries the latest numbers Battery had by then")
                    }
                    .tint(Glow.ink)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            SettingText(title: "High stress after", detail: "Minutes of the last hour in the high zone")
                            Spacer()
                            Text("\(Int(model.notifyStressMinutes))m").font(.body).monospacedDigit().foregroundStyle(Glow.mute)
                        }
                        Slider(value: $model.notifyStressMinutes, in: 15...50, step: 5) { Text("Minutes of high stress") }
                            .tint(Glow.ink)
                    }
                }
                Note("The morning one has no time: it comes once your night has reached Apple Health. iPhone wakes Battery about once an hour, so the stress and battery ones can be up to an hour late. Apart from the morning one, they are kept at least two hours apart.")
            }
            .opacity(model.notifyAll ? 1 : 0.45)
            .disabled(!model.notifyAll)

            Card {
                Button { Task { await model.previewNotifications() } } label: {
                    SettingRow(title: "Show me examples", detail: "Sends one of each in a few seconds. Lock the phone to see them", value: "")
                }
                .buttonStyle(RowPressStyle())
            }
        }
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
        .task { await model.checkNotifyPermission() }
    }
}

/// A page behind Settings: the same paper, quiet glow and serif heading with one line under it, then its cards.
struct SettingsPage<Content: View>: View {
    var title: String
    var lede: String
    @ViewBuilder var content: Content

    var body: some View {
        GlowScreen(hue: 40, calm: true, strength: 0.6) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Glow.heading(30)).foregroundStyle(Glow.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(lede).font(.subheadline).foregroundStyle(Glow.ink.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 8)
            content
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
}

/// A row's words: a title and, under it, a quieter line.
struct SettingText: View {
    var title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body.weight(.semibold)).foregroundStyle(Glow.ink)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Glow.mute) }
        }
    }
}

/// One line of Settings: words on the left and a plain value on the right, or a small arrow when it opens a page.
/// Settings mixes rows that open something with rows that only tell you something, so here the arrow earns its place.
struct SettingRow: View {
    var title: String
    var detail: String?
    var value: String
    var opens = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingText(title: title, detail: detail)
            Spacer(minLength: 8)
            if !value.isEmpty {
                Text(value).font(.body).foregroundStyle(Glow.mute).multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.8)
            }
            if opens { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Glow.ink.opacity(0.28)) }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A file waiting in the share sheet.
struct ExportedFile: Identifiable {
    var url: URL
    var id: URL { url }
}

/// The system share sheet for one file.
struct ShareSheet: UIViewControllerRepresentable {
    var url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Widget preview

/// Every widget as it will look with the current numbers, in each of its sizes.
struct WidgetPreviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snapshot = WidgetSnapshot.load() ?? .placeholder
        SettingsPage(title: "Widget preview", lede: "Each widget with your current numbers. To add one: touch and hold the Home Screen, tap Edit, then Add Widget, and choose Battery. The last two go on the Lock Screen: touch and hold it, then tap Customize.") {
            ForEach(WidgetDesign.allCases) { design in
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(design.name).font(.body.weight(.semibold)).foregroundStyle(Glow.ink)
                        Text(design.summary).font(.footnote).foregroundStyle(Glow.mute)
                    }
                    if design == .moment {
                        // Its three faces, at the hours each one shows.
                        ForEach(WidgetPart.previewHours, id: \.self) { hour in
                            WidgetCard(snapshot: snapshot, design: design, family: .systemMedium, date: Self.today(at: hour))
                        }
                    } else if design.onLockScreen {
                        HStack(spacing: 12) {
                            ForEach(design.families, id: \.self) { WidgetCard(snapshot: snapshot, design: design, family: $0) }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WidgetCard.lockScreen, in: .rect(cornerRadius: 22, style: .continuous))
                    } else {
                        ForEach(design.families, id: \.self) { WidgetCard(snapshot: snapshot, design: design, family: $0) }
                    }
                }
                .frame(maxWidth: WidgetCard.size(.systemMedium).width, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 14)
            }
        }
        // The page says its own name, in the app's type.
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
    }

    static func today(at hour: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
    }
}

/// One widget drawn at the size the Home Screen or Lock Screen uses on a large iPhone.
struct WidgetCard: View {
    var snapshot: WidgetSnapshot
    var design: WidgetDesign
    var family: WidgetFamily
    var date: Date = .now
    var shadow = true

    /// The dark ground the Lock Screen widgets are shown on.
    static let lockScreen = Color(red: 0.11, green: 0.15, blue: 0.24)

    static func size(_ family: WidgetFamily) -> CGSize {
        switch family {
        case .systemSmall: CGSize(width: 170, height: 170)
        case .systemMedium: CGSize(width: 364, height: 170)
        case .accessoryCircular: CGSize(width: 66, height: 66)
        case .accessoryRectangular: CGSize(width: 160, height: 66)
        case .accessoryInline: CGSize(width: 234, height: 22)
        default: CGSize(width: 364, height: 382)
        }
    }

    var body: some View {
        let size = Self.size(family)
        if design.onLockScreen {
            WidgetFace(snapshot: snapshot, design: design, family: family, date: date)
                .frame(width: family == .accessoryInline ? nil : size.width, height: size.height)
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .tint(.white)
        } else {
            WidgetFace(snapshot: snapshot, design: design, family: family, date: date)
                .padding(16)
                .frame(width: size.width, height: size.height)
                .background { WidgetBackground(design, snapshot, at: date) }
                .clipShape(.rect(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(shadow ? 0.12 : 0), radius: 14, y: 8)
                .frame(maxWidth: shadow ? .infinity : nil, alignment: family == .systemSmall ? .leading : .center)
        }
    }
}

#if DEBUG
/// Launch with `-ExportWidgets` to write every widget as a PNG into the app's Documents/widgets folder,
/// so they can be reviewed side by side without adding each to a Home Screen.
enum WidgetExport {
    static func run() {
        guard ProcessInfo.processInfo.arguments.contains("-ExportWidgets"),
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let folder = docs.appendingPathComponent("widgets")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let snapshot = WidgetSnapshot.load() ?? .placeholder
        for (index, design) in WidgetDesign.allCases.enumerated() {
            for family in design.families {
                let hours = design == .moment ? WidgetPart.previewHours : [14]
                for hour in hours {
                    let card = WidgetCard(snapshot: snapshot, design: design, family: family, date: WidgetPreviewView.today(at: hour), shadow: false)
                    let view = design.onLockScreen
                        ? AnyView(card.padding(10).background(WidgetCard.lockScreen))
                        : AnyView(card.environment(\.colorScheme, .light))
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let suffix = switch family {
                    case .systemLarge: "large"
                    case .systemMedium: "medium"
                    case .systemSmall: "small"
                    case .accessoryCircular: "ring"
                    case .accessoryRectangular: "wide"
                    default: "inline"
                    }
                    let name = String(format: "%02d-%@-%@%@.png", index + 1, design.rawValue, suffix, hours.count > 1 ? "-\(hour)h" : "")
                    if let data = renderer.uiImage?.pngData() { try? data.write(to: folder.appendingPathComponent(name)) }
                }
            }
        }
    }
}
#endif

// MARK: - Diagnostics

struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsPage(title: "Diagnostics", lede: "What Battery received for the day on show, and how it labelled it.") {
            if let day = model.day {
                let past = day.blocks.prefix(max(0, day.lastIndex + 1))
                let awake = past.filter { $0.kind != .sleep }
                Card(title: "Heart rate · \(Fmt.dayTitle(day.day, calendar: model.calendar))") {
                  Rows {
                    SettingRow(title: "Blocks so far", value: "\(past.count) of \(day.blocks.count)")
                    SettingRow(title: "Blocks with heart rate", value: "\(past.filter { $0.hr != nil }.count)")
                    SettingRow(title: "Awake blocks without a reading", value: "\(awake.filter { $0.kind == .noData }.count) of \(awake.count)")
                    SettingRow(title: "Longest awake gap", value: Fmt.duration(Double(longestGap(Array(past))) * 5))
                    SettingRow(title: "Latest heart rate", value: day.hrLatest.map { "\(Fmt.whole($0.value)) bpm at \(Fmt.time($0.date))" } ?? "None")
                  }
                    Note("A block is 5 minutes. Stress can only be scored in awake, still blocks that have a reading.")
                }
                Card(title: "How the day was labelled") {
                  Rows {
                    SettingRow(title: "Asleep", value: Fmt.duration(Double(past.filter { $0.kind == .sleep }.count) * 5))
                    SettingRow(title: "Still and scored", value: Fmt.duration(day.scoredMin))
                    SettingRow(title: "Activity", value: Fmt.duration(day.activityMin))
                    SettingRow(title: "No reading", value: Fmt.duration(Double(awake.filter { $0.kind == .noData }.count) * 5))
                    SettingRow(title: "Night estimated", value: day.nightEstimated ? "Yes, typical night used" : "No")
                    if day.isToday {
                        SettingRow(title: "Last night first read", value: model.nightFirstRead.map(Fmt.time) ?? (day.sleep == nil ? "Not yet" : "Before today's first read"))
                    }
                  }
                }
                Card(title: "Other readings this day") {
                    let hrv = model.raw?.hrv.filter { $0.date >= day.day && $0.date < day.dayEnd } ?? []
                  Rows {
                    SettingRow(title: "HRV readings", value: "\(hrv.count)")
                    SettingRow(title: "Latest HRV", value: hrv.last.map { "\(Fmt.whole($0.value)) ms at \(Fmt.time($0.date))" } ?? "None")
                    SettingRow(title: "Sleep segments", value: "\(day.sleep?.segments.count ?? 0)")
                    SettingRow(title: "Steps", value: Fmt.whole(day.steps))
                    SettingRow(title: "Resting heart rate", value: day.rhr.map { "\(Fmt.whole($0)) bpm" } ?? "None")
                    SettingRow(title: "Blood pressure readings", value: "\(day.pressure.count)")
                  }
                }
                Card(title: "This day as text") {
                    ShareLink(item: export(day)) {
                        SettingRow(title: "Export this day", detail: "One line per 5-minute block", value: "", opens: true)
                    }
                    .buttonStyle(RowPressStyle())
                    Note("Time, label, heart rate, stress and battery for each block. This contains your health readings; share it only where you mean to.")
                }
            }
            Card(title: "Your baselines") {
                let b = model.baselines
              Rows {
                SettingRow(title: "Sleeping heart rate", value: "\(Fmt.one(b.sleepHR)) bpm")
                SettingRow(title: "Still heart rate", value: "\(Fmt.one(b.stillHR)) bpm")
                SettingRow(title: "Still blocks measured", value: "\(b.stillBlocks)")
                SettingRow(title: "HRV", value: "\(Fmt.one(b.hrv)) ms")
                SettingRow(title: "Nights with sleep", value: "\(b.nights)")
                SettingRow(title: "Typical bedtime", value: clock(b.bedRelMin))
                SettingRow(title: "Typical wake", value: clock(b.wakeRelMin))
                SettingRow(title: "Drain scale", value: b.drainScale.formatted(.number.precision(.fractionLength(2))))
              }
                Note("Worked out from the \(model.days.count) days loaded. Drain scale is how much the standard drain is stretched so a typical day takes off about \(Fmt.whole(model.tuning.targetDailyDrain)) points.")
            }
            if let raw = model.raw {
                Card(title: "Loaded from \(model.isDemo ? "demo data" : "Apple Health")") {
                  Rows {
                    SettingRow(title: "Heart rate blocks", value: raw.hr.count.formatted())
                    SettingRow(title: "Step blocks", value: raw.steps.count.formatted())
                    SettingRow(title: "HRV readings", value: raw.hrv.count.formatted())
                    SettingRow(title: "Sleep segments", value: raw.sleep.count.formatted())
                    SettingRow(title: "Workouts", value: raw.workouts.count.formatted())
                    SettingRow(title: "Weight entries", value: raw.weight.count.formatted())
                    SettingRow(title: "Blood pressure readings", value: raw.pressure.count.formatted())
                  }
                }
            }
        }
        .toolbar { ToolbarItem(placement: .principal) { DaySwitcher(periods: false) } }
    }

    private func longestGap(_ blocks: [Block]) -> Int {
        var best = 0, run = 0
        for b in blocks {
            run = b.kind == .noData ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    private func clock(_ relMin: Double) -> String {
        let midnight = model.calendar.startOfDay(for: .now)
        return Fmt.time(midnight.addingTimeInterval(relMin * 60))
    }

    private func export(_ day: DayResult) -> String {
        var lines = ["Battery export, \(Fmt.daySubtitle(day.day))", "time\tlabel\theart rate\tstress\tbattery"]
        for b in day.blocks where b.kind != .future {
            let label = switch b.kind {
            case .sleep: "sleep"
            case .activity: "activity"
            case .still: "still"
            case .noData: "no reading"
            case .future: ""
            }
            lines.append([Fmt.time(b.start), label, b.hr.map(Fmt.whole) ?? "", b.stress.map(Fmt.whole) ?? "", Fmt.one(b.battery)].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Tuning

struct TuningView: View {
    @Environment(AppModel.self) private var model
    @State private var draft = Tuning()
    @State private var loaded = false

    var body: some View {
        SettingsPage(title: "Tuning", lede: "The constants the formulas use. Change one and today's numbers follow a moment later.") {
            Card(title: "Today with these values") {
                if let today = model.today {
                    Rows {
                        SettingRow(title: "Battery", value: Fmt.whole(today.batteryNow))
                        SettingRow(title: "Woke at", value: today.wakeLevel.map(Fmt.whole) ?? "–")
                        SettingRow(title: "Stress now · average", value: "\(today.stressNow.map(String.init) ?? "–") · \(today.stressAvg.map(String.init) ?? "–")")
                        SettingRow(title: "Sleep score", value: today.sleep.map { "\($0.score)" } ?? "–")
                    }
                }
                Note("Compare with another app's reading of the same day and adjust.")
            }

            Card(title: "Stress") {
                VStack(spacing: 16) {
                row("Score at your still heart rate", $draft.stressAtStill, 5...50, 1)
                row("Beats above still that score 100", $draft.stressSpan, 10...60, 1)
                row("Share of the score from HRV", $draft.hrvShare, 0...1, 0.05, digits: 2)
                row("Points added when HRV halves", $draft.hrvHalving, 10...90, 1)
                row("Minutes an HRV reading counts", $draft.hrvMinutes, 5...120, 5)
                row("Smoothing (1 = none)", $draft.smoothing, 0.2...1, 0.05, digits: 2)
                row("Blocks a reading is carried over a gap", $draft.carryBlocks, 0...3, 1)
                row("Low ends at", $draft.lowMax, 10...50, 1)
                row("Medium ends at", $draft.medMax, 40...85, 1)
                }
            }
            Card(title: "What counts as activity") {
                VStack(spacing: 16) {
                row("Steps in 5 minutes", $draft.activitySteps, 10...200, 5)
                row("Active kcal in 5 minutes", $draft.activityKcal, 2...40, 1)
                row("Minutes left out after a workout", $draft.cooldownMin, 0...30, 1)
                row("Blocks left out after moving", $draft.settleBlocks, 0...6, 1)
                }
            }
            Card(title: "Battery charging") {
                VStack(spacing: 16) {
                row("Sleep charge rate", $draft.sleepRate, 0.005...0.04, 0.001, digits: 3)
                row("Deep sleep weight", $draft.deepWeight, 0.5...2, 0.05, digits: 2)
                row("REM weight", $draft.remWeight, 0.5...2, 0.05, digits: 2)
                row("Core weight", $draft.coreWeight, 0.5...2, 0.05, digits: 2)
                row("Calm rest charge rate", $draft.restRate, 0...0.05, 0.0025, digits: 4)
                row("Stress under this recharges", $draft.restBelow, 0...40, 1)
                row("Calm blocks before rest counts", $draft.restBlocks, 1...12, 1)
                }
            }
            Card(title: "Battery draining") {
                VStack(spacing: 16) {
                row("Typical day should drain", $draft.targetDailyDrain, 30...90, 1)
                row("Just being awake", $draft.idleDrain, 0...0.4, 0.01, digits: 2)
                row("Stress", $draft.stressDrain, 0...1.5, 0.05, digits: 2)
                row("Activity", $draft.activityDrain, 0...1, 0.05, digits: 2)
                row("Per active kcal", $draft.kcalDrain, 0...0.1, 0.005, digits: 3)
                row("Slow down under", $draft.slowBelow, 5...50, 1)
                }
            }
            Card(title: "Sleep score") {
                VStack(spacing: 16) {
                row("Sleep goal, hours", $draft.sleepGoalHours, 6...9.5, 0.25, digits: 2)
                row("Bedtime tolerance, minutes", $draft.bedtimeToleranceMin, 30...240, 5)
                row("Awake minutes that score zero", $draft.interruptionFullMin, 30...150, 5)
                row("Short night, hours", $draft.shortNightHours, 4.5...7, 0.25, digits: 2)
                row("Hours that score no duration", $draft.sleepFloorHours, 2...4.5, 0.25, digits: 2)
                row("Awake minutes that end a night", $draft.nightGapMin, 60...300, 15)
                row("Wake-ups that cost nothing", $draft.wakeUpsFree, 0...6, 1)
                }
            }
            Button { draft = Tuning() } label: {
                Text("Reset to defaults")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Glow.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Glow.ink.opacity(0.07), in: Capsule())
                    .contentShape(.capsule)
            }
            .buttonStyle(RowPressStyle())
            .padding(.horizontal, 14)
            .padding(.top, 4)
        }
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
        .onAppear {
            draft = model.tuning
            loaded = true
        }
        // Worked out a moment after the slider stops, not on every step of a drag: each change runs all 62 days.
        .task(id: draft) {
            guard loaded else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { model.setTuning(draft) }
        }
    }

    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, digits: Int = 0) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Glow.ink)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(digits))))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Glow.mute)
            }
            Slider(value: value, in: range, step: step) { Text(title) }
                .tint(Glow.ink)
        }
    }
}
