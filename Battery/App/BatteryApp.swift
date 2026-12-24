import SwiftUI

@main
struct BatteryApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The model is made here and handed to SwiftUI, so the object that watches Apple Health is
        // certainly the one the screens show.
        let model = AppModel()
        _model = State(initialValue: model)
        // Registered here, not in a view, so it also runs when Apple Health wakes the app in the background.
        // Before access has been asked for it does nothing; connecting registers instead.
        if !AppModel.demoRequested { Task { await model.watchForNewReadings() } }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .tint(Glow.ink)
                .task {
                    await model.start()
                    #if DEBUG
                    WidgetExport.run()
                    await model.importHandedFile()
                    #endif
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return model.leftScreen() }
                    Task {
                        await model.cameOnScreen()
                        #if DEBUG
                        await model.importHandedFile()
                        #endif
                    }
                }
                // While the app is on screen, today is read again every minute (every 20 seconds on the heart rate page), so a page left open
                // does not go stale. The loop ends when the app leaves the screen.
                .task(id: "\(scenePhase) \(model.liveRefreshSeconds)") {
                    guard scenePhase == .active else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(model.liveRefreshSeconds))
                        if !Task.isCancelled, model.phase == .ready { await model.refresh(.today) }
                    }
                }
        }
    }
}

/// Today, battery, stress, sleep, steps, heart and weight are the pager's pages. Everything else is pushed over it:
/// pressure, settings, and the history pages (the night vitals and one each for sleep, battery and stress).
enum Route: String, Hashable {
    case today, battery, stress, sleep, steps, heart, pressure, weight, settings
    case vitals, sleepingHR, restingHR, hrv, breathing, oxygen, wristTemp
    case sleepHistory, batteryHistory, stressHistory, pressureImport

    /// Pages that open over the pager.
    static let pushed: Set<Route> = Set(allPushed)
    private static let allPushed: [Route] = [.pressure, .settings, .vitals, .sleepingHR, .restingHR, .hrv, .breathing, .oxygen,
                                             .wristTemp, .sleepHistory, .batteryHistory, .stressHistory, .pressureImport]
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    /// `-Route pressure` opens straight onto a pushed page, for screenshots and UI checks. The pager's own pages use `-Section`.
    @State private var path: [Route] = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-Route"), i + 1 < args.count, let route = Route(rawValue: args[i + 1]),
              Route.pushed.contains(route) else { return [] }
        return [route]
    }()

    var body: some View {
        switch model.phase {
        case .launching, .loading:
            LoadingView()
        // `-Loading` holds the way in on screen, for looking at it.
        case _ where ProcessInfo.processInfo.arguments.contains("-Loading"):
            LoadingView()
        case .welcome:
            WelcomeView()
        case .failed(let message):
            FailedView(message: message)
        case .ready:
            NavigationStack(path: $path) {
                PagerView()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .settings: SettingsView()
                        case .pressure: PressureView()
                        case .vitals: NightVitalsView()
                        case .sleepingHR, .restingHR, .hrv, .breathing, .oxygen, .wristTemp:
                            if let measure = NightMeasure(rawValue: route.rawValue) { NightMeasureView(measure: measure) }
                        case .sleepHistory: SleepHistoryView()
                        case .batteryHistory: BatteryHistoryView()
                        case .stressHistory: StressHistoryView()
                        case .pressureImport: PressureImportView()
                        case .today, .battery, .stress, .sleep, .steps, .heart, .weight: EmptyView()
                        }
                    }
            }
        }
    }
}

/// The way in: the app's own pieces and nothing else. The glow drifts through the pages' colours while a short
/// run of light travels along a strip of pills, the same strip every hero ends in. No spinner and no words
///; VoiceOver still says what is happening. With Reduce Motion the strip breathes in place.
struct LoadingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Battery, stress, sleep, steps, heart, blood pressure, weight.
    private static let hues: [Double] = [95, 164, 236, 146, 352, 286, 34]
    @State private var step = 0

    var body: some View {
        let hue = Self.hues[step % Self.hues.count]
        ZStack {
            Glow.paper.ignoresSafeArea()
            GlowAura(hue: hue, calm: true).offset(y: -150)
            TimelineView(.animation(paused: false)) { context in
                LoaderStrip(time: context.date.timeIntervalSinceReferenceDate, tint: Glow.hsl(hue, 0.55, 0.3), still: reduceMotion)
            }
            .frame(width: 216, height: 18)
            .animation(Motion.glow, value: step)
        }
        .accessibilityElement()
        .accessibilityLabel("Reading Apple Health")
        .task {
            // One colour after another, each easing into the next, for as long as the first read takes.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Motion.loaderBeat))
                step += 1
            }
        }
    }
}

/// The loader's pills. A band of light a few pills wide runs left to right and comes round again; the rest stay
/// as the faint wash a hero strip's unlit pills have.
private struct LoaderStrip: View {
    var time: TimeInterval
    var tint: Color
    var still: Bool
    private let columns = 18

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 2.4
            let w = (size.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
            // The band's centre, running a little past both ends so it leaves and arrives softly.
            let travel = Double(columns) + 8
            let head = (time / Motion.loaderBeat).truncatingRemainder(dividingBy: 1) * travel - 4
            let breath = 0.5 + 0.5 * sin(time * 2 * .pi / (Motion.loaderBeat * 2))
            for col in 0..<columns {
                let rect = CGRect(x: CGFloat(col) * (w + gap), y: 0, width: w, height: size.height)
                let near = max(0, 1 - abs(Double(col) - head) / 4)
                // Eased, so the band has a bright middle and soft ends.
                let lit = still ? breath * 0.5 : near * near * (3 - 2 * near)
                ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(tint.opacity(0.14 + 0.86 * lit)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct FailedView: View {
    @Environment(AppModel.self) private var model
    var message: String

    var body: some View {
        ContentUnavailableView {
            Label("Battery couldn't read Apple Health", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try again") { Task { await model.readOrWelcome() } }
                .buttonStyle(.borderedProminent)
            Button("Use demo data") { model.setDemo(true) }
        }
    }
}
