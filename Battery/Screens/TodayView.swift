import SwiftUI

/// The summary page: the first page in the bar and the one the app opens on. A headline, one line and six tiles,
/// for a ten-second look at today, or a record of an earlier day. Each tile opens its page.
/// The words and tiles come from `Summary`; this file only draws them.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.pager) private var pager
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Roughly what two lines of headline and three lines of text take, with their padding.
    private static let headerHeight: CGFloat = 180
    /// The page's own height, measured, so the tiles can share what is left.
    @State private var pageHeight: CGFloat = 0

    private var tileHeight: CGFloat {
        let taken = (pager?.top ?? 0) + (pager?.bottom ?? 0) + Self.headerHeight + 16 + (model.isDemo ? 34 : 0) + (model.isWaitingForNight ? 44 : 0)
        return min(200, max(126, (pageHeight - taken) / 3))
    }

    var body: some View {
        if let day = model.day {
            let tiles = Summary.tiles(day, baselines: model.baselines, tuning: model.tuning, usualStepsByNow: model.usualStepsByNow(day),
                                      weights: model.weightEntries, calendar: model.calendar)
            let words = Summary.words(day, tiles: tiles, tuning: model.tuning)
            GlowScreen(hue: Glow.batteryHue(day.batteryNow), calm: true) {
                header(day, words)
                // Two columns, or one at the accessibility text sizes, where a tile needs the full width to say anything.
                LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(tiles) { tile in
                        RowLink(route: Self.route(tile.kind)) {
                            SummaryTile(tile: tile)
                                // The three rows share whatever height the screen has left under the words, so the
                                // page fills the phone instead of leaving a blank band at the bottom.
                                .frame(height: typeSize.isAccessibilitySize ? nil : tileHeight)
                        }
                    }
                }
                .padding(.horizontal, 14)
                // While last night's sleep is missing, say when Apple Health was last read and offer another read.
                if model.isWaitingForNight { RefreshLine() }
                if model.isDemo {
                    Text("Showing demo data").font(.footnote).foregroundStyle(Glow.mute).padding(.top, 8)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        }
    }

    private func header(_ day: DayResult, _ words: Summary.Words) -> some View {
        // No eyebrow: the date is already in the top bar. The headline and its line get room to breathe.
        VStack(spacing: 14) {
            Text(words.headline)
                .font(Glow.heading(30))
                .foregroundStyle(Glow.ink)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(words.line)
                .font(.subheadline)
                .foregroundStyle(Glow.ink.opacity(0.78))
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 310)
        }
        // One fixed block with the words centred in it. A short day (one line and one line) then sits together
        // in the middle instead of leaving a blank line after each, and the tiles never move between days.
        // At the accessibility sizes the block grows with its words instead.
        .frame(height: typeSize.isAccessibilitySize ? nil : 148)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }

    static func route(_ kind: Summary.Kind) -> Route {
        switch kind {
        case .battery: .battery
        case .stress: .stress
        case .sleep: .sleep
        case .steps: .steps
        case .heart: .heart
        case .weight: .weight
        }
    }

    static func color(_ tone: Summary.Tone) -> Color {
        switch tone {
        case .great: Glow.gradeColor("Excellent")
        case .good: Glow.gradeColor("Good")
        case .fair: Glow.gradeColor("Fair")
        case .poor: Glow.gradeColor("Poor")
        case .plain: Glow.mute
        }
    }
}

/// One measure on the summary page: its name and word, the number, a strip and one line.
struct SummaryTile: View {
    var tile: Summary.Tile
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let color = TodayView.color(tile.tone)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(tile.title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .kerning(1)
                    .foregroundStyle(Glow.mute)
                Spacer(minLength: 4)
                Text(tile.word).font(.caption.weight(.semibold)).foregroundStyle(color)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(tile.value).font(Glow.serif(40)).foregroundStyle(Glow.ink)
                if let unit = tile.unit { Text(unit).font(.caption.weight(.medium)).foregroundStyle(Glow.mute) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.top, 2)
            Spacer(minLength: 6)
            DotStrip(columns: 17, rows: 1, fill: tile.share, tint: tile.tone == .plain ? Glow.ink.opacity(0.4) : color,
                     trackTint: Glow.ink.opacity(0.08), pillHeight: 9)
            Text(tile.detail)
                .font(.caption)
                .foregroundStyle(Glow.mute)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                .padding(.top, 7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.9), in: .rect(cornerRadius: 8))
        .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.05), radius: 7, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tile.title), \(tile.value)\(tile.unit.map { " " + $0 } ?? ""), \(tile.word). \(tile.detail)")
    }
}
