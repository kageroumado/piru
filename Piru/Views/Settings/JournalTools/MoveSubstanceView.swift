import SwiftData
import SwiftUI

/// Move to Another Substance: entries logged under one name rewritten as entries of another, the
/// way Quick Log writes that substance.
@Observable
@MainActor
final class MoveSubstanceModel {
    let store: JournalToolsStore
    let picker = JournalSelectionModel(allowsAll: false)
    /// What the person typed for the substance to move to. Typing past a chosen substance lets
    /// go of it.
    var query = "" {
        didSet { if query != target?.title { target = nil } }
    }

    private(set) var target: JournalToolsWriter.MoveTarget?
    private(set) var suggestions: [JournalToolsWriter.MoveTarget] = []
    var movesFavorites = false
    var movesMeds = false
    var movesInventory = false
    var unticked: Set<UUID> = []
    var isApplying = false
    var result: JournalToolResult?

    private(set) var rows: [JournalChangeRow] = []
    private(set) var notEditable = 0
    private(set) var collisions = 0

    init(store: JournalToolsStore) {
        self.store = store
    }

    nonisolated struct Inputs: Equatable {
        let generation: Int
        let selection: JournalSelection
        let target: JournalToolsWriter.MoveTarget?
    }

    var inputs: Inputs {
        Inputs(generation: store.generation, selection: picker.selection, target: target)
    }

    /// Whether the journal on screen lets favorites, meds and stock move with the entries.
    var offersExtras: Bool {
        !JournalEditor.of().isLinked
    }

    var extras: JournalToolsWriter.MoveExtras {
        var extras: JournalToolsWriter.MoveExtras = []
        if movesFavorites { extras.insert(.favorites) }
        if movesMeds { extras.insert(.meds) }
        if movesInventory { extras.insert(.inventory) }
        return extras
    }

    func choose(_ target: JournalToolsWriter.MoveTarget) {
        self.target = target
        query = target.title
    }

    /// Library and custom substances matching the query, and the query itself as a name of its own.
    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != target?.title else {
            suggestions = []
            return
        }
        let matches = await SubstanceLibrary.searchMatchesAsync(text, limit: 6)
        guard !Task.isCancelled else { return }
        var found = matches.map { match in
            JournalToolsWriter.MoveTarget(name: match.substance.name, substanceUID: match.substance.substanceUID, title: match.substance.displayTitle)
        }
        if !found.contains(where: { $0.title.caseInsensitiveCompare(text) == .orderedSame }),
           let typed = JournalToolsWriter.MoveTarget.resolve(text), !found.contains(typed) {
            found.append(typed)
        }
        suggestions = found
    }

    func refresh() {
        guard let snapshot = store.snapshot, picker.isReady else {
            rows = []
            notEditable = 0
            collisions = 0
            return
        }
        let selected = picker.selection.filter(snapshot.doses).filter { $0.substance != target?.name }
        let editable = selected.filter(\.isEditable)
        rows = editable.map(\.changeRow)
        notEditable = selected.count - editable.count
        if let target {
            var keys: [UUID: String] = [:]
            for dose in editable {
                keys[dose.id] = DataExportImport.doseDedupKey(
                    substance: target.name, timestamp: dose.timestamp, amount: dose.isUnknownDose ? nil : dose.amount,
                    unit: dose.unit, route: dose.route,
                )
            }
            collisions = JournalCollisions.count(newKeys: keys, among: snapshot.doses)
        } else {
            collisions = 0
        }
        unticked.formIntersection(rows.map(\.id))
    }

    var moves: Set<UUID> {
        Set(rows.map(\.id)).subtracting(unticked)
    }

    func apply(in context: ModelContext) async {
        guard let target, let fromKey = picker.substanceKey else { return }
        let moves = self.moves
        let chosen = offersExtras ? self.extras : []
        isApplying = true
        result = await JournalToolApply.run(store: store, context: context) {
            JournalToolsWriter.moveSubstance(moves, from: fromKey, to: target, extras: chosen, in: context)
        }
        isApplying = false
    }
}

struct MoveSubstanceView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model: MoveSubstanceModel

    init(store: JournalToolsStore) {
        _model = State(initialValue: MoveSubstanceModel(store: store))
    }

    var body: some View {
        JournalToolPage(title: "Move to Another Substance", isLoaded: model.store.snapshot != nil) {
            JournalSelectionSection(picker: model.picker, substances: model.store.snapshot?.substances ?? [])
            MoveTargetSection(model: model)
            if model.offersExtras {
                MoveExtrasSection(model: model)
            }
            Section {
                JournalChangeList(rows: model.rows, unticked: $model.unticked)
                if model.notEditable > 0 {
                    JournalCountRow(title: "Can't Change Here", count: model.notEditable)
                }
                if model.collisions > 0 {
                    JournalCountRow(title: "Will Match Another Entry", count: model.collisions, isWarning: true)
                }
            } header: {
                Text("Entries to Move")
            }
            .listRowBackground(CardBackground())
            JournalApplySection(
                isEnabled: model.target != nil && !model.moves.isEmpty,
                isApplying: model.isApplying,
                action: { Task(name: "Move entries") { await model.apply(in: modelContext) } },
            ) {
                Text("Move ^[\(model.moves.count) Entry](inflect: true)")
            }
        }
        .onChange(of: model.inputs, initial: true) { model.refresh() }
        .task(id: model.query) { await model.search() }
        .journalToolResultAlert($model.result)
    }
}

/// The substance the entries move to: typed, or picked from what the library and the person's
/// custom substances hold.
private struct MoveTargetSection: View {
    @Bindable var model: MoveSubstanceModel

    var body: some View {
        Section {
            TextField("Substance name", text: $model.query)
                .neverAutocapitalize()
                .autocorrectionDisabled()
            if let target = model.target {
                Label {
                    Text(verbatim: target.title)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
            }
            ForEach(model.suggestions, id: \.name) { suggestion in
                Button {
                    model.choose(suggestion)
                } label: {
                    Text(verbatim: suggestion.title)
                        .foregroundStyle(.primary)
                }
            }
        } header: {
            Text("Move To")
        }
        .listRowBackground(CardBackground())
    }
}

private struct MoveExtrasSection: View {
    @Bindable var model: MoveSubstanceModel

    var body: some View {
        Section {
            Toggle("Favorites and Quick Log Doses", isOn: $model.movesFavorites)
            Toggle("My Meds", isOn: $model.movesMeds)
            Toggle("Inventory", isOn: $model.movesInventory)
        } header: {
            Text("Also Move")
        } footer: {
            Text("Every favorite, med and inventory item of the substance moves, whatever dates you chose.")
                .wrappingFooter()
        }
        .tint(Theme.accent)
        .listRowBackground(CardBackground())
    }
}
