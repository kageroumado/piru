import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Split Out: chosen entries exported as a backup file of their own, then, once the file is
/// saved, removed from this journal if the person asks.
@Observable
@MainActor
final class SplitOutModel {
    let store: JournalToolsStore
    let picker = JournalSelectionModel(allowsAll: true)
    var includesCustomSubstances = true
    var unticked: Set<UUID> = [] {
        didSet { if unticked != oldValue { recount() } }
    }

    var isExporting = false
    var showsExporter = false
    var asksToRemove = false
    var isApplying = false
    var result: JournalToolResult?
    var showsExportError = false
    private(set) var exportError = ""

    private(set) var rows: [JournalChangeRow] = []
    /// Whole and partial sessions among the ticked entries.
    private(set) var wholeSessions = 0
    private(set) var partialSessions = 0
    private var matched: [JournalDose] = []
    private(set) var document: PiruDocument?
    private(set) var filename = ""
    /// The entries the saved file holds that this device may remove, once it is saved.
    private(set) var removable: Set<UUID> = []
    private var pending: Set<UUID> = []

    init(store: JournalToolsStore) {
        self.store = store
    }

    nonisolated struct Inputs: Equatable {
        let generation: Int
        let selection: JournalSelection
    }

    var inputs: Inputs {
        Inputs(generation: store.generation, selection: picker.selection)
    }

    func refresh() {
        guard let snapshot = store.snapshot else { return }
        matched = picker.selection.filter(snapshot.doses)
        rows = matched.map(\.changeRow)
        unticked.formIntersection(rows.map(\.id))
        removable = []
        recount()
    }

    private func recount() {
        guard let snapshot = store.snapshot else { return }
        var bySession: [UUID: Int] = [:]
        for dose in matched where !unticked.contains(dose.id) {
            if let sessionID = dose.sessionID { bySession[sessionID, default: 0] += 1 }
        }
        wholeSessions = bySession.filter { snapshot.sessions[$0.key]?.doseCount == $0.value }.count
        partialSessions = bySession.count - wholeSessions
    }

    var chosen: Set<UUID> {
        Set(rows.map(\.id)).subtracting(unticked)
    }

    func export(in context: ModelContext) async {
        let ids = chosen
        isExporting = true
        defer { isExporting = false }
        let built = JournalSplitOut.file(for: ids, includingCustomSubstances: includesCustomSubstances, in: context)
        do {
            let data = try await DataExportImport.encodeJSONOffMain(built.file)
            document = PiruDocument(data: data)
            filename = DataExportImport.exportFilename
            pending = ids
            showsExporter = true
        } catch {
            exportError = error.localizedDescription
            showsExportError = true
        }
    }

    func finishExport(_ outcome: Result<URL, any Error>) {
        document = nil
        switch outcome {
        case .success:
            let editable = Set(store.snapshot?.doses.filter { pending.contains($0.id) && $0.isEditable }.map(\.id) ?? [])
            removable = editable
        case let .failure(error):
            exportError = error.localizedDescription
            showsExportError = true
        }
        pending = []
    }

    func remove(in context: ModelContext) async {
        let ids = removable
        isApplying = true
        result = await JournalToolApply.run(store: store, context: context) {
            JournalToolsWriter.removeDoses(ids, emptied: .removeWithNotes, in: context)
        }
        removable = []
        isApplying = false
    }
}

struct SplitOutView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model: SplitOutModel

    init(store: JournalToolsStore) {
        _model = State(initialValue: SplitOutModel(store: store))
    }

    var body: some View {
        JournalToolPage(title: "Split Out", isLoaded: model.store.snapshot != nil) {
            JournalSelectionSection(picker: model.picker, substances: model.store.snapshot?.substances ?? [])
            SplitOutContentsSection(model: model)
            JournalApplySectionWithoutCopy(
                isEnabled: !model.chosen.isEmpty,
                isWorking: model.isExporting,
                action: { Task(name: "Split out entries") { await model.export(in: modelContext) } },
            ) {
                Text("Export ^[\(model.chosen.count) Entry](inflect: true)")
            }
            if !model.removable.isEmpty {
                JournalApplySection(
                    isEnabled: true, isApplying: model.isApplying, role: .destructive,
                    action: { model.asksToRemove = true },
                ) {
                    Text("Remove ^[\(model.removable.count) Entry](inflect: true) From This Journal")
                }
            }
        }
        .onChange(of: model.inputs, initial: true) { model.refresh() }
        .fileExporter(
            isPresented: $model.showsExporter,
            document: model.document,
            contentType: .json,
            defaultFilename: model.filename,
        ) { outcome in
            model.finishExport(outcome)
        }
        .confirmationDialog(
            "Remove ^[\(model.removable.count) Entry](inflect: true) From This Journal",
            isPresented: $model.asksToRemove,
            titleVisibility: .visible,
        ) {
            Button("Remove", role: .destructive) {
                Task(name: "Remove split-out entries") { await model.remove(in: modelContext) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They're in the file you saved. Sessions left empty are removed with them.")
        }
        .alert("Export Failed", isPresented: $model.showsExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: model.exportError)
        }
        .journalToolResultAlert($model.result)
    }
}

private struct SplitOutContentsSection: View {
    @Bindable var model: SplitOutModel

    var body: some View {
        Section {
            JournalChangeList(rows: model.rows, unticked: $model.unticked)
            JournalCountRow(title: "Whole Sessions", count: model.wholeSessions)
            JournalCountRow(title: "Partial Sessions", count: model.partialSessions)
            Toggle("Include Custom Substances", isOn: $model.includesCustomSubstances)
                .tint(Theme.accent)
        } header: {
            Text("In the File")
        } footer: {
            Text("A whole session keeps its title, notes and check-ins. A partial one carries only the chosen entries.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}

/// A button like ``JournalApplySection``'s for a step that changes nothing in the journal.
private struct JournalApplySectionWithoutCopy<Label: View>: View {
    let isEnabled: Bool
    let isWorking: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Section {
            Button(action: action) {
                HStack {
                    Spacer()
                    if isWorking {
                        ProgressView()
                    } else {
                        label()
                    }
                    Spacer()
                }
            }
            .disabled(!isEnabled || isWorking)
        }
        .listRowBackground(CardBackground())
    }
}
