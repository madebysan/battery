import SwiftUI

/// Settings › Export: choose what the file should hold, then one button. While Apple Health is being read the choices dim, a strip fills,
/// and the button becomes Cancel. The file goes to the share sheet and is removed when the sheet closes.
struct ExportView: View {
    @Environment(AppModel.self) private var model

    enum Choice: String, CaseIterable, Identifiable {
        case battery, year, everything
        var id: String { rawValue }
        var range: HealthArchive.Range? { self == .battery ? nil : self == .year ? .year : .everything }
    }

    @State private var choice: Choice = .battery
    @State private var running: Task<Void, Never>?
    @State private var exported: ExportedFile?
    @State private var exportURL: URL?
    @State private var failed = false

    private var busy: Bool { running != nil }

    var body: some View {
        GlowScreen(hue: 40, calm: true, strength: 0.6) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What should the file hold?")
                    .font(Glow.heading(30))
                    .accessibilityAddTraits(.isHeader)
                    .foregroundStyle(Glow.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("One file, built now and handed to the share sheet. Battery keeps no copy.")
                    .font(.subheadline)
                    .foregroundStyle(Glow.ink.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 8)

            Card {
                Rows(gap: 0) {
                    ForEach(Choice.allCases) { item in
                        Button { choice = item } label: { row(item) }
                            .buttonStyle(RowPressStyle())
                            .accessibilityAddTraits(item == choice ? .isSelected : [])
                    }
                }
            }
            .opacity(busy ? 0.45 : 1)
            .disabled(busy)

            if busy {
                progress
            } else {
                Card(title: "In this file") {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(contents(choice), id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Circle().fill(Glow.ink.opacity(0.35)).frame(width: 5, height: 5).offset(y: -2)
                                Text(line).font(.subheadline).foregroundStyle(Glow.ink.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if failed { Note("The export could not be written. Try again.") }
                }
            }

            Button { busy ? cancel() : start() } label: {
                Text(busy ? "Cancel" : "Export")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(busy ? Glow.ink : .white)
                    .background(busy ? Glow.ink.opacity(0.08) : Glow.ink, in: Capsule())
                    .contentShape(.capsule)
            }
            .buttonStyle(RowPressStyle())
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .disabled(model.days.isEmpty)

            Text("It holds your health readings. It goes only where you send it.")
                .font(.footnote)
                .foregroundStyle(Glow.mute)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 4)
        }
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: choice)
        // The file is removed when the sheet itself closes, however it closes.
        .sheet(item: $exported, onDismiss: removeExport) { file in ShareSheet(url: file.url) }
        .onDisappear { running?.cancel() }
    }

    private func row(_ item: Choice) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .strokeBorder(item == choice ? Glow.ink : Glow.ink.opacity(0.22), lineWidth: item == choice ? 7 : 1.5)
                .frame(width: 22, height: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(item)).font(.body.weight(.semibold)).foregroundStyle(Glow.ink)
                Text(detail(item)).font(.footnote).foregroundStyle(Glow.mute)
            }
            Spacer(minLength: 8)
            Text(span(item)).font(.footnote.weight(.medium)).foregroundStyle(Glow.mute).padding(.top, 2)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    private var progress: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.exportFraction == nil ? "Writing the file" : "Reading Apple Health").font(Glow.heading(22)).foregroundStyle(Glow.ink)
                Text(model.exportProgress ?? "Preparing…").font(.footnote).foregroundStyle(Glow.mute).lineLimit(1)
                DotStrip(columns: 26, rows: 1, fill: model.exportFraction ?? 1, tint: Glow.ink, trackTint: Glow.ink.opacity(0.1), pillHeight: 14)
                    .padding(.top, 6)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ item: Choice) -> String {
        switch item {
        case .battery: "Battery's data"
        case .year: "Apple Health, a year"
        case .everything: "Apple Health, everything"
        }
    }

    private func detail(_ item: Choice) -> String {
        switch item {
        case .battery: "The last \(model.days.count) days, in full detail"
        case .year: "Plus a figure a day for everything else"
        case .everything: "As far back as Apple Health goes"
        }
    }

    private func span(_ item: Choice) -> String {
        switch item {
        case .battery: "\(model.days.count) days"
        case .year: "1 year"
        case .everything: "All of it"
        }
    }

    private func contents(_ item: Choice) -> [String] {
        let own = ["Battery, stress and sleep scores for \(model.days.count) days",
                   "Heart rate, HRV and the rest in 5-minute detail for those days"]
        switch item {
        case .battery: return own + ["Your baselines and the formula's settings"]
        case .year: return own + ["Every measure Apple Health holds, one figure a day for a year", "Every night's sleep and every workout in that year"]
        case .everything: return own + ["Every measure Apple Health holds, one figure a day, for every year it has", "Every night's sleep and every workout. This can take a minute"]
        }
    }

    private func start() {
        failed = false
        let range = choice.range
        running = Task {
            do {
                let url = if let range { try await model.writeHealthExport(range) } else { try await model.writeExport() }
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: url)
                } else {
                    exportURL = url
                    exported = ExportedFile(url: url)
                }
            } catch is CancellationError {
            } catch {
                failed = true
            }
            running = nil
        }
    }

    private func cancel() {
        running?.cancel()
    }

    private func removeExport() {
        if let exportURL { try? FileManager.default.removeItem(at: exportURL) }
        exportURL = nil
    }
}
