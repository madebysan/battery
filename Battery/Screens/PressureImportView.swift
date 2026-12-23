import SwiftUI
import UniformTypeIdentifiers

/// Settings › Import: choose a CSV of blood pressure averages, see what it would add, then save it to Apple Health.
/// Everything saved here can be removed again in one go.
struct PressureImportView: View {
    @Environment(AppModel.self) private var model

    private enum Step: Equatable {
        case choose, reading, saving, removing
        case ready(PressureImport.Plan)
        case saved(Int)
        case removed
    }

    @State private var step: Step = .choose
    @State private var choosing = false
    @State private var confirmingRemoval = false
    @State private var problem: String?
    /// How many averages earlier imports left in Apple Health; nil until it has been read.
    @State private var stored: Int?

    private var busy: Bool { [.reading, .saving, .removing].contains(step) }

    var body: some View {
        SettingsPage(title: "Import blood pressure", lede: "From a CSV file of averages, such as a Hilo export. You see what is in it before anything is saved.") {
            if model.isDemo {
                Card { Note("Demo data is on. Switch it off in Settings to import into Apple Health.") }
            }

            switch step {
            case .choose, .reading, .removing: about
            case .ready(let plan): preview(plan)
            case .saving: Card(title: "Saving") { Note("Writing to Apple Health…") }
            case .saved(let n):
                Card(title: "Saved") { Note("\(averages(n)) saved to Apple Health. The blood pressure page shows up to a year; older ones are in the Health app.") }
            case .removed:
                Card(title: "Removed") { Note("The imported averages are gone from Apple Health. Readings from other apps, and ones you typed in, were left alone.") }
            }

            if let problem { Card(title: "That did not work") { Note(problem) } }

            if case .ready(let plan) = step, !plan.toSave.isEmpty {
                button("Save \(averages(plan.toSave.count)) to Apple Health") { save(plan) }
                button("Choose another file", quiet: true) { choosing = true }
            } else {
                button(step == .reading ? "Reading…" : "Choose a file") { choosing = true }
            }

            if let stored, stored > 0 {
                Card(title: "Imported so far") {
                    Rows {
                        SettingRow(title: "In Apple Health", detail: "Averages saved by Battery's import", value: "\(stored)")
                        Button { confirmingRemoval = true } label: {
                            SettingRow(title: step == .removing ? "Removing…" : "Remove them all", detail: "Leaves every other reading alone", value: "")
                        }
                        .buttonStyle(RowPressStyle())
                        .disabled(busy)
                        // On the row, so the question opens beside the thing it is about.
                        .confirmationDialog("Remove the imported averages?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                            Button("Remove \(averages(stored))", role: .destructive) { remove() }
                        } message: {
                            Text("They are deleted from Apple Health. You can import the file again later.")
                        }
                    }
                }
            }
        }
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
        // Counted again after each read of Apple Health, so a file sent from a Mac shows here too.
        .task(id: model.lastRefresh) { await count() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): read(url)
            case .failure: problem = "The file could not be opened. Try again."
            }
        }
    }

    private var about: some View {
        Card(title: "What it does") {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(["Saves each row as one entry, at the middle of the time it covers",
                         "Marks it as an average. Other apps may still show it as a single reading",
                         "Skips rows that an earlier import already saved",
                         "Lets you remove everything it added"], id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Circle().fill(Glow.ink.opacity(0.35)).frame(width: 5, height: 5).offset(y: -2)
                        Text(line).font(.subheadline).foregroundStyle(Glow.ink.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func preview(_ plan: PressureImport.Plan) -> some View {
        Card(title: "In this file") {
            Rows {
                if let first = plan.toSave.first, let last = plan.toSave.last {
                    SettingRow(title: "Dates", value: span(first.start, last.start))
                }
                SettingRow(title: "New", value: "\(plan.new.count)")
                if !plan.changed.isEmpty { SettingRow(title: "Updated", detail: "Saved before with other numbers", value: "\(plan.changed.count)") }
                if plan.same > 0 { SettingRow(title: "Already saved", detail: "Skipped", value: "\(plan.same)") }
                if plan.withoutZone > 0 { SettingRow(title: "No time zone", detail: "Left out, because the time is unclear", value: "\(plan.withoutZone)") }
                if plan.unusable > 0 { SettingRow(title: "Not usable", detail: "Left out: missing, repeated or impossible values", value: "\(plan.unusable)") }
            }
            if plan.toSave.isEmpty { Note("There is nothing new to save.") }
        }
    }

    private func button(_ title: String, quiet: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(quiet ? Glow.ink : .white)
                .background(quiet ? Glow.ink.opacity(0.08) : Glow.ink, in: Capsule())
                .contentShape(.capsule)
        }
        .buttonStyle(RowPressStyle())
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .opacity(busy || model.isDemo ? 0.45 : 1)
        .disabled(busy || model.isDemo)
    }

    private func averages(_ n: Int) -> String { n == 1 ? "1 average" : "\(n) averages" }

    private func span(_ from: Date, _ to: Date) -> String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let a = from.formatted(style), b = to.formatted(style)
        return a == b ? a : "\(a) to \(b)"
    }

    // MARK: - Actions

    private func count() async {
        guard !model.isDemo else { return }
        stored = try? await model.importedPressureCount()
    }

    private func read(_ url: URL) {
        problem = nil
        step = .reading
        Task {
            do {
                // A file outside the app's own folder opens only between these two calls.
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                step = .ready(try await model.planPressureImport(Data(contentsOf: url)))
            } catch {
                fail(error, "The file could not be read. Try again.")
            }
        }
    }

    private func save(_ plan: PressureImport.Plan) {
        problem = nil
        step = .saving
        Task {
            do {
                try await model.importPressure(plan)
                step = .saved(plan.toSave.count)
            } catch {
                fail(error, "Apple Health did not accept the readings. Choose the file again to see what is left to save.")
            }
            await count()
        }
    }

    private func remove() {
        problem = nil
        step = .removing
        Task {
            do {
                try await model.removeImportedPressure()
                step = .removed
            } catch {
                fail(error, "Apple Health did not remove everything. Try again.")
            }
            await count()
        }
    }

    private func fail(_ error: Error, _ otherwise: String) {
        step = .choose
        problem = switch error as? PressureImport.Problem {
        case .notText: "This is not a text file. Choose a CSV."
        case .missingColumns(let names): "The file has no \(names.formatted(.list(type: .and))) column, so Battery cannot read it."
        case .noRows: "The file is empty."
        case .notAllowed: "Battery is not allowed to write Blood Pressure. Allow it in Settings › Health › Data Access & Devices."
        case nil: otherwise
        }
    }
}

#Preview {
    NavigationStack { PressureImportView() }.environment(AppModel())
}
