import SwiftUI

// The small pieces pages are built from: cards, rows, notes, buttons and sheets.

// MARK: - Cards and rows

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title.uppercased()).font(.footnote.weight(.semibold)).kerning(1.2)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let trailing { Text(trailing).font(.footnote) }
                }
                .foregroundStyle(Glow.mute)
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: Glow.cardRadius, style: .continuous))
        .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.07), radius: 15, y: 12)
        .padding(.horizontal, 16)
    }
}

/// A row inside a card: title and detail on the left, serif value on the right.
struct StatRow: View {
    var title: String
    var detail: String?
    var value: String
    var unit: String?

    var body: some View {
        // The value is centred against the title and detail together, so it does not ride high on two-line rows.
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                if let detail { Text(detail).font(.footnote).foregroundStyle(Glow.mute) }
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(Glow.serif(28))
                if let unit { Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Glow.mute) }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row for an overnight vital: its name and where it sits against your usual range, and the value.
struct VitalRow: View {
    var title: String
    var value: Double?
    var digits = 0
    var unit: String
    var usual: UsualRange?
    /// Replaces the usual-range sentence, for example to say the value is an estimate.
    var note: String?

    private var text: String { value.map { digits == 0 ? Fmt.whole($0) : Fmt.one($0) } ?? "–" }

    private func rounded(_ v: Double) -> Double {
        let scale = digits == 0 ? 1.0 : 10.0
        return (v * scale).rounded() / scale
    }

    private var detail: String {
        guard let value else { return "No reading last night" }
        guard let usual, let range = Fmt.range(usual, digits: digits) else { return note ?? "Usual range needs a few more nights" }
        // Compared as shown, so a value never reads "below 55–61" while showing 55.
        let shown = UsualRange(lo: rounded(usual.lo), hi: rounded(usual.hi))
        let place = switch shown.position(of: rounded(value)) {
        case .below: "Below your usual"
        case .within: "Within your usual"
        case .above: "Above your usual"
        }
        return [note, "\(place) \(range)"].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        StatRow(title: title, detail: detail, value: text, unit: unit)
    }
}

/// Rows separated by hairlines.
struct Rows<Content: View>: View {
    /// Space above and below each hairline. Rows that carry their own padding pass 0.
    var gap: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { view in
                    view
                    if view.id != subviews.last?.id {
                        Rectangle().fill(Glow.hairline).frame(height: 1).padding(.vertical, gap)
                    }
                }
            }
        }
    }
}

/// Name, strip, share and time: one line of a breakdown.
struct ZoneRow: View {
    var name: String
    var color: Color
    var share: Double
    var detail: String

    var body: some View {
        HStack(spacing: 12) {
            Text(name).font(.subheadline.weight(.semibold)).frame(width: 70, alignment: .leading)
            DotStrip(columns: 24, rows: 1, fill: share, tint: color, trackTint: Glow.track)
            HStack(spacing: 6) {
                Text("\(Int((share * 100).rounded()))%").font(.footnote.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Glow.mute)
            }
            .monospacedDigit()
            .frame(minWidth: 92, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Points earned out of a maximum, as plain numbers.
struct PointsRow: View {
    var name: String
    var points: Int
    var max: Int
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name).font(.subheadline.weight(.semibold))
                Spacer()
                // A word, not "16 of 30": the points only mean something against a maximum that differs per row.
                Text(Engine.partLabel(points: points, max: max))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Glow.gradeColor(Engine.partLabel(points: points, max: max)))
            }
            Text(detail).font(.footnote).foregroundStyle(Glow.mute)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(points) of \(max) points")
    }
}

/// How one of Battery's own numbers is worked out, in plain words: a short list of named points at the foot of the
/// page. The figures in it come from the live baselines and tuning, so it never drifts from the formula.
struct HowCard: View {
    var title: String
    var points: [(String, String)]
    var footer: String

    var body: some View {
        Card(title: title) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(points, id: \.0) { point in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(point.0).font(.subheadline.weight(.semibold)).foregroundStyle(Glow.ink)
                        Text(point.1).font(.footnote).foregroundStyle(Glow.mute).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Note(footer)
        }
    }
}

/// The way to add a reading, in the page itself and not the top bar: a quiet full-width capsule under the hero
///. Weight and blood pressure use it.
struct AddButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Glow.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Glow.ink.opacity(0.07), in: Capsule())
            .contentShape(.capsule)
        }
        .buttonStyle(RowPressStyle())
        .padding(.horizontal, 14)
    }
}

/// System glass in a capsule, applied only when asked.
private struct OwnGlass: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        if on { content.glassEffect(.regular.interactive(), in: .capsule) } else { content }
    }
}

/// A glass capsule with a word and a small chevron, used for the menus in the top bar.
struct TitlePill: View {
    var text: String
    var color: Color = Glow.ink
    var ownGlass = true

    var body: some View {
        HStack(spacing: 5) {
            Text(text).font(.subheadline.weight(.semibold))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.5)
        }
        .foregroundStyle(color)
        .padding(.horizontal, ownGlass ? 14 : 6)
        .frame(height: ownGlass ? 44 : 36)
        .modifier(OwnGlass(on: ownGlass))
        .contentShape(.capsule)
    }
}

/// A small line of explanation under a chart.
struct Note: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Glow.mute).fixedSize(horizontal: false, vertical: true)
    }
}

struct LegendKey: View {
    var items: [(String, Color)]

    var body: some View {
        // Side by side when it fits; one under another at the large text sizes, where a row would be cut to "L… Me…".
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { entries }
            VStack(alignment: .leading, spacing: 2) { entries }
        }
        .font(.caption)
        .foregroundStyle(Glow.mute)
        .accessibilityHidden(true)
    }

    private var entries: some View {
        ForEach(items, id: \.0) { item in
            HStack(spacing: 5) {
                Circle().fill(item.1).frame(width: 8, height: 8)
                Text(item.0).fixedSize()
            }
        }
    }
}

// MARK: - Sheets

/// Makes a sheet exactly as tall as what is in it, plus a little air under the last control, so a short form
/// does not sit in a tall empty sheet. It follows the content, so larger text sizes get a taller sheet.
private struct FittedSheet: ViewModifier {
    @State private var height: CGFloat = 320

    func body(content: Content) -> some View {
        content
            .padding(.bottom, 20)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
    }
}

extension View {
    func fittedSheet() -> some View { modifier(FittedSheet()) }
}

// MARK: - Freshness

/// When Apple Health was last read, and a way to read it again now.
struct RefreshLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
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
