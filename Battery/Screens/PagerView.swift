import SwiftUI

/// The app's front: Today, then battery, stress, sleep, steps, heart rate and weight side by side. Swiping left or right
/// carries the whole page across, so sleep is one swipe away instead of a tap and a back.
struct PagerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The page that is actually on screen. It is only ever set from what the row of pages reports,
    /// so the bar cannot point at one page while another is showing.
    @State private var section: Route = PagerView.first

    /// The app opens on Today, the first page in the row and the first icon in the bar.
    static let first: Route = .today

    /// `-Section sleep` opens on that page, for screenshots and checks. It is applied once the row of pages
    /// has been laid out; asking for it any earlier can land on the neighbouring page.
    private static let requested: Route? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-Section"), i + 1 < args.count, let route = Route(rawValue: args[i + 1]),
              sections.contains(route) else { return nil }
        return route
    }()

    /// Seven pages, each with a place in the speed dial. Today comes first and gives the day in one look; battery
    /// is the battery page and nothing else. Blood pressure is not one of them: it opens over them, from its card
    /// on the heart page or from the dial.
    static let sections: [Route] = [.today, .battery, .stress, .sleep, .steps, .heart, .weight]
    /// What the speed dial lists: those pages, and blood pressure beside heart.
    static let dial: [Route] = [.today, .battery, .stress, .sleep, .steps, .heart, .pressure, .weight]

    /// True while the list of pages is open above the navigation button.
    @State private var menuOpen = false

    private var current: Route { section }

    /// How far past an end the row was pulled in the current drag (negative at the start), and whether a drag is on.
    @State private var pulledPast: CGFloat = 0
    @State private var dragging = false
    /// Points of pull past an end that count as asking to loop round.
    private static let loopPull: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            // The extra at the bottom keeps the last card clear of the bottom bar.
            let room = PagerContext(top: geo.safeAreaInsets.top, bottom: geo.safeAreaInsets.bottom + 62, width: geo.size.width)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(Self.sections, id: \.self) { item in
                            page(item)
                                .containerRelativeFrame([.horizontal, .vertical])
                                .environment(\.pager, room)
                                .environment(\.pageShowing, item == section)
                                .id(item)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .onScrollTargetVisibilityChange(idType: Route.self, threshold: 0.6) { visible in
                    if let page = visible.first, page != section { section = page }
                }
                // Pulling past either end and letting go loops round to the other end.
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    let x = geometry.contentOffset.x, end = geometry.contentSize.width - geometry.containerSize.width
                    return x < 0 ? x : x > end ? x - end : 0
                } action: { _, beyond in
                    if abs(beyond) > abs(pulledPast) || beyond == 0 && !dragging { pulledPast = beyond }
                }
                .onScrollPhaseChange { old, new in
                    dragging = new == .interacting
                    if old == .interacting, abs(pulledPast) > Self.loopPull, let target = pulledPast < 0 ? Self.sections.last : Self.sections.first {
                        go(target, proxy)
                    }
                    if new == .interacting || new == .idle { pulledPast = 0 }
                }
                .scrollIndicators(.hidden)
                // The sideways row of pages must not get an edge treatment of its own. On a phone the system
                // drew a solid band with a hard line behind the top bar for it; only the pages inside, which
                // scroll up and down, get the soft effect.
                .scrollEdgeEffectHidden(true, for: .all)
                // Edge to edge, so each page's glow carries on behind the status and navigation bars.
                .ignoresSafeArea()
                // Once a page has scrolled, its cards pass under the clock. A short fade to paper keeps the status
                // bar readable; at rest it is absent, so the glow runs to the top edge untouched.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Glow.paper, Glow.paper.opacity(0.9), Glow.paper.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: geo.safeAreaInsets.top + 34)
                        .ignoresSafeArea()
                        .opacity(model.pageScrolled ? 1 : 0)
                        .animation(reduceMotion ? nil : Motion.fade, value: model.pageScrolled)
                        .allowsHitTesting(false)
                }
                // The foot of the page fades to paper under the navigation button, so a row passing there dissolves
                // instead of showing half a value beside the button.
                .overlay(alignment: .bottom) {
                    LinearGradient(stops: [.init(color: Glow.paper.opacity(0), location: 0), .init(color: Glow.paper.opacity(0.9), location: 0.34),
                                           .init(color: Glow.paper, location: 0.6)], startPoint: .top, endPoint: .bottom)
                        .frame(height: geo.safeAreaInsets.bottom + 104)
                        // Pushed down by the safe area so its solid end reaches the very bottom of the screen.
                        .offset(y: geo.safeAreaInsets.bottom)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                // With the dial open, VoiceOver stays in the dial: the page behind it is out of reach.
                .accessibilityHidden(menuOpen)
                .overlay { bar { go($0, proxy) } }
                .environment(\.openSection, SectionOpener { go($0, proxy) })
                .task {
                    // `-Section sleep`: applied once the row of pages has been laid out.
                    guard let requested = Self.requested, requested != Self.first else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(requested, anchor: .leading)
                }
            }
        }
        .background(Glow.paper)
        .navigationBarTitleDisplayMode(.inline)
        // No backing behind the top bar at all: the page's glow runs up behind the buttons.
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar {
            // One control in the middle of the top bar on every page: the date (or, on weight, its range).
            // Settings moved into the list of pages, so nothing sits at the top left.
            ToolbarItem(placement: .principal) {
                Group {
                    if current == .weight {
                        WeightPeriodMenu(color: Glow.ink.opacity(0.72), systemGlass: true)
                    } else {
                        // Today is always one day, so its sheet has no 7 or 30 days.
                        DaySwitcher(periods: current != .today, color: Glow.ink.opacity(0.72), systemGlass: true)
                    }
                }
                // The date belongs to the page, so it steps back with it while the dial is open.
                // It also steps back once the page has scrolled, since plain text has nothing behind it to sit on.
                .opacity(menuOpen || model.pageScrolled ? 0 : 1)
                .allowsHitTesting(!menuOpen && !model.pageScrolled)
                .animation(reduceMotion ? nil : Motion.fade, value: model.pageScrolled)
            }
        }
        .sensoryFeedback(.selection, trigger: section)
        .onChange(of: section, initial: true) {
            if menuOpen { setMenu(false) }
            model.liveRefreshSeconds = section == .heart ? 20 : 60
            if section == .heart { Task { await model.refresh(.today) } }
        }
        // A page pushed over the pager (blood pressure, Settings) is not the heart rate page, so the fast cycle stops.
        .onDisappear { model.liveRefreshSeconds = 60; menuOpen = false }
        .onAppear { model.liveRefreshSeconds = section == .heart ? 20 : 60 }
    }

    /// Slides to a page. The bar's highlight follows when the page arrives, not when this is called.
    private func go(_ route: Route, _ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : Motion.enter) { proxy.scrollTo(route, anchor: .leading) }
    }

    @ViewBuilder
    private func page(_ item: Route) -> some View {
        switch item {
        case .today: TodayView()
        case .stress: StressView()
        case .sleep: SleepView()
        case .heart: HeartView()
        case .steps: StepsView()
        case .weight: WeightView()
        default: BatteryView()
        }
    }

    /// The bottom navigation: one round glass button showing the page in view, in that page's colour. Tapping it
    /// opens a speed dial: the page behind blurs, and the other pages rise above the button, each a round button in
    /// its own colour with its name beside it, Settings at the top. Choosing one, tapping anywhere
    /// else, or swiping to another page closes it. Swiping still moves between pages.
    private func bar(_ open: @escaping (Route) -> Void) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if menuOpen {
                // The page falls back behind a soft blur, and a tap anywhere on it closes the dial.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Glow.paper.opacity(0.35))
                    .ignoresSafeArea()
                    .onTapGesture { setMenu(false) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            VStack(alignment: .trailing, spacing: 12) {
                if menuOpen {
                    let pages = Self.dial.filter { $0 != current }
                    VStack(alignment: .trailing, spacing: 12) {
                        NavigationLink(value: Route.settings) {
                            DialRow(name: "Settings", symbol: "gearshape", color: Glow.ink.opacity(0.6), order: pages.count)
                        }
                        .buttonStyle(RowPressStyle())
                        .simultaneousGesture(TapGesture().onEnded { menuOpen = false })
                        ForEach(Array(pages.enumerated()), id: \.element) { index, item in
                            let row = DialRow(name: Self.title(item), symbol: Self.icon(item), color: tint(item), order: pages.count - 1 - index)
                            if Self.sections.contains(item) {
                                Button {
                                    setMenu(false)
                                    open(item)
                                } label: { row }
                                .buttonStyle(RowPressStyle())
                            } else {
                                // Not one of the pager's pages, so it opens over them, as Settings does.
                                NavigationLink(value: item) { row }
                                    .buttonStyle(RowPressStyle())
                                    .simultaneousGesture(TapGesture().onEnded { menuOpen = false })
                            }
                        }
                    }
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityLabel("Pages")
                }
                Button {
                    setMenu(!menuOpen)
                } label: {
                    Image(systemName: menuOpen ? "xmark" : Self.icon(current))
                        .font(.system(size: 21, weight: .medium))
                        .symbolVariant(menuOpen ? .none : .fill)
                        .foregroundStyle(menuOpen ? Glow.ink.opacity(0.7) : tint(current))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 58, height: 58)
                        .contentShape(.circle)
                }
                .buttonStyle(RowPressStyle())
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(menuOpen ? "Close the list of pages" : "\(Self.title(current)), pages")
                .accessibilityHint(menuOpen ? "" : "Opens the list of pages")
            }
            .padding(.trailing, 18)
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        // Read after the page's own content, not before it.
        .accessibilitySortPriority(-1)
        .sensoryFeedback(.selection, trigger: menuOpen)
    }

    private func setMenu(_ open: Bool) {
        // Reduce Motion gets the app's short fade, not a snap.
        withAnimation(reduceMotion ? Motion.fade : open ? Motion.menuOpen : Motion.menuClose) { menuOpen = open }
    }

    static func icon(_ item: Route) -> String {
        switch item {
        // The first page is Today, with a sun.
        case .today: "sun.max"
        case .stress: "waveform.path.ecg"
        case .sleep: "moon"
        case .heart: "heart"
        case .steps: "figure.walk"
        case .weight: "scalemass"
        case .pressure: "heart.text.square"
        // A battery, since the page is led by it. It has no filled form, so colour alone marks it as the page in view.
        default: "battery.75percent"
        }
    }

    /// The icon of the page in view takes that page's own colour, deep enough to read on the frosted bar:
    /// battery and stress follow their state, the rest are the measure's colour.
    private func tint(_ item: Route) -> Color {
        // Seven icons, seven colours that do not sit next to each other (three used to read as brown
        // and two as green). Today is the sun's own yellow; battery keeps its state but bright enough to read as
        // orange or green, not brown; calm stress is teal, clear of the steps green; weight is a cool slate.
        switch item {
        case .today: return Glow.hsl(46, 1.0, 0.46)
        case .stress:
            guard let stress = StressView.shown(model.day) else { return Glow.ink }
            let zone = model.tuning.zone(Double(stress))
            return Glow.hsl(zone == .low ? 182 : Glow.stressHue(zone), 0.78, zone == .low ? 0.36 : 0.42)
        case .sleep: return Glow.sleep
        case .heart: return Glow.heart
        case .pressure: return Glow.pressure
        case .steps: return Glow.hsl(128, 0.52, 0.38)
        case .weight: return Glow.hsl(212, 0.30, 0.44)
        default: return Glow.hsl(Glow.batteryHue(model.day?.batteryNow ?? 60) - 8, 0.92, 0.44)
        }
    }

    /// A page's name as shown: its raw value, which is also its `-Section` launch argument, with a capital.
    static func title(_ item: Route) -> String {
        item == .pressure ? "Blood pressure" : item.rawValue.prefix(1).uppercased() + item.rawValue.dropFirst()
    }
}

/// One choice in the navigation's speed dial: its name, then a round button with its icon. Rows rise into place
/// one after another, the one nearest the thumb first.
private struct DialRow: View {
    var name: String
    var symbol: String
    var color: Color
    /// 0 for the row nearest the navigation button.
    var order: Int

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            Text(name)
                .font(.body.weight(.semibold))
                .foregroundStyle(Glow.ink)
            // The same size as the navigation button under them, so the column reads as one set.
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 58, height: 58)
                .background(.white, in: .circle)
                .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.12), radius: 8, y: 4)
        }
        .contentShape(.rect)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 14)
        .scaleEffect(shown || reduceMotion ? 1 : 0.9, anchor: .trailing)
        .onAppear {
            withAnimation(reduceMotion ? Motion.fade : Motion.menuOpen.delay(Double(order) * Motion.stagger * 0.6)) { shown = true }
        }
    }
}
