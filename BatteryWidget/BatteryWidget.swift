import SwiftUI
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry {
        BatteryEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (BatteryEntry) -> Void) {
        completion(BatteryEntry(date: .now, snapshot: context.isPreview ? .placeholder : WidgetSnapshot.load() ?? .placeholder))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<BatteryEntry>) -> Void) {
        // The app reloads the widgets whenever it refreshes. This fallback re-reads the file every half hour.
        // The extra entries are the moments the day's face changes (11 AM, 6 PM, midnight), so the widget that
        // changes with the day does so on time even when the system is slow to reload it.
        let snapshot = WidgetSnapshot.load()
        let now = Date.now
        let entries = [BatteryEntry(date: now, snapshot: snapshot)]
            + WidgetPart.changes(after: now).map { BatteryEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
    }
}

// Each design is its own widget, so each has its own name in the gallery.
// A widget bundle lists concrete types, so each design gets a one-line tag.

protocol DesignTag {
    static var design: WidgetDesign { get }
}

enum HeadlineTag: DesignTag { static let design = WidgetDesign.headline }
enum TilesTag: DesignTag { static let design = WidgetDesign.tiles }
enum ForecastTag: DesignTag { static let design = WidgetDesign.forecast }
enum PairTag: DesignTag { static let design = WidgetDesign.pair }
enum MomentTag: DesignTag { static let design = WidgetDesign.moment }
enum LockTag: DesignTag { static let design = WidgetDesign.lock }
enum LockStressTag: DesignTag { static let design = WidgetDesign.lockStress }

struct DesignWidget<Tag: DesignTag>: Widget {
    var body: some WidgetConfiguration {
        let design = Tag.design
        // A plain String on purpose: WidgetKit stops the widget if this name is built with "\(…)" inline.
        let title = design.name
        return StaticConfiguration(kind: design.kind, provider: BatteryProvider()) { entry in
            DesignWidgetView(entry: entry, design: design)
                .containerBackground(for: .widget) {
                    if !design.onLockScreen { WidgetBackground(design, entry.snapshot, at: entry.date) }
                }
        }
        .configurationDisplayName(title)
        .description(design.summary)
        .supportedFamilies(design.families)
    }
}

struct DesignWidgetView: View {
    var entry: BatteryEntry
    var design: WidgetDesign
    @Environment(\.widgetFamily) private var family

    var body: some View {
        WidgetFace(snapshot: entry.snapshot, design: design, family: family, date: entry.date)
    }
}

@main
struct BatteryWidgetBundle: WidgetBundle {
    var body: some Widget {
        DesignWidget<HeadlineTag>()
        DesignWidget<TilesTag>()
        DesignWidget<ForecastTag>()
        DesignWidget<PairTag>()
        DesignWidget<MomentTag>()
        DesignWidget<LockTag>()
        DesignWidget<LockStressTag>()
    }
}
