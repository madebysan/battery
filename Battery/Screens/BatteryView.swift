import SwiftUI

extension DayResult {
    var stressShown: Int? { isToday ? stressNow : stressAvg }
}

struct BatteryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let day = model.day {
            // With nothing to work the battery out from, the page shows no level: a quiet glow, no chart of a guess.
            GlowScreen(hue: day.batteryKnown ? Glow.batteryHue(day.batteryNow) : 95, calm: !day.batteryKnown,
                       // The level is battery's own picture.
                       art: day.batteryKnown ? AnyView(BatteryLevelArt(level: day.batteryNow)) : nil,
                       artLift: BatteryLevelArt.lift, aura: !day.batteryKnown) {
                hero(day)

                if !model.hasHeartData {
                    Card(title: "No heart rate found") {
                        Note("Battery could not read any heart rate from Apple Health. Check Settings › Health › Data Access & Devices › Battery, or switch to demo data in Battery's settings.")
                    }
                }

                if day.batteryKnown { BatteryCards(day: day, span: model.period) }
                howCard

                if model.isDemo {
                    Text("Showing demo data").font(.footnote).foregroundStyle(Glow.mute).padding(.top, 8)
                } else {
                    freshness
                }
            }
        }
    }

    private func hero(_ day: DayResult) -> some View {
        // One row of tall pills, like a gauge: charge in a deep tone of the level's own colour, the rest frosted.
        // No marker for the waking level: one dark pill among the pale ones read as a fault.
        let deep = Glow.hsl(Glow.batteryHue(day.batteryNow), 0.85, 0.24)
        let gauge = DotStrip(columns: 34, rows: 1, fill: day.batteryKnown ? day.batteryNow / 100 : 0,
                             tint: deep, trackTint: Glow.track(deep), pillHeight: 18)
            .padding(.horizontal, 36)
            .stripEnds("Empty", "Full")
        return Hero(label: "Battery", value: day.batteryKnown ? Fmt.whole(day.batteryNow) : "–", verdict: "",
                    sentence: Reading.battery(day, baselines: model.baselines, tuning: model.tuning), accessory: AnyView(gauge))
            .contentShape(.rect)
    }

    /// How the battery is worked out, with the constants the formula is using right now.
    private var howCard: some View {
        let t = model.tuning, w = Fmt.whole
        return HowCard(title: "How battery is worked out", points: [
            ("A level from 0 to 100", "Battery's own estimate of how much energy you have left. It is recalculated for every 5 minutes of the day from your heart rate, sleep and movement."),
            ("What charges it", "Sleep, and it fills fastest when the level is low. Deep sleep counts most, then REM, then core sleep. Time awake and still with stress under \(w(t.restBelow)) adds a little too."),
            ("What drains it", "Every 5 minutes awake takes a little. Stress takes more the higher it is, and movement takes more the more active energy you burn. The \(w(t.settleBlocks * 5)) minutes after moving, and the \(w(t.cooldownMin)) after a workout, cost only what sitting costs. Draining slows once the level is under \(w(t.slowBelow))."),
            ("Fitted to you", "The drain is scaled so that a typical day of yours takes off about \(w(t.targetDailyDrain)) points. That is learned from the days Battery has loaded."),
            ("When data is missing", "A night with no sleep recorded uses your typical night. Time with no heart rate drains at a steady rate. A day with no readings at all leaves the level where it was."),
            ("The forecast", "The dashed line carries the rest of today forward at your typical pace, up to your usual bedtime."),
        ], footer: "This is Battery's own formula. It has not been tested against anything and is not a medical measure.")
    }

    /// When Apple Health was last read, and a way to read it again now.
    private var freshness: some View {
        Button {
            Task { await model.refresh() }
        } label: {
            HStack(spacing: 6) {
                if model.isRefreshing {
                    ProgressView().controlSize(.small)
                    Text("Reading Apple Health…")
                } else {
                    Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                    Text(model.lastRefresh.map { "Updated \(Fmt.time($0)) · Refresh" } ?? "Refresh")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Glow.mute)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .disabled(model.isRefreshing)
        .accessibilityHint("Reads Apple Health again")
    }
}

/// The pager's "go to this page" action. Every copy compares equal, so handing a fresh closure down
/// the environment does not redraw the pages.
struct SectionOpener: Equatable {
    var go: @MainActor (Route) -> Void
    nonisolated static func == (lhs: SectionOpener, rhs: SectionOpener) -> Bool { true }
    @MainActor func callAsFunction(_ route: Route) { go(route) }
}

extension EnvironmentValues {
    /// Set by the pager so a row on one page can slide it to another.
    @Entry var openSection: SectionOpener?
}
