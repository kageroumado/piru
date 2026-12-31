import SwiftData
import SwiftUI

/// Remove Duplicates: one copy of each group stays, the rest go, and sessions left with nothing
/// in them go too.
@Observable
@MainActor
final class RemoveDuplicatesModel {
    let store: JournalToolsStore
    let picker = JournalSelectionModel(allowsAll: true)
    var includesNear = false
    var removesEmptySessions = true
    var unticked: Set<UUID> = []
    var isApplying = false
    var result: JournalToolResult?

    private(set) var groups: [JournalDuplicates.Group] = []
    private(set) var rows: [JournalChangeRow] = []
    private(set) var notEditable = 0
    /// Sessions already empty, holding nothing else: removed too when the whole journal is chosen.
    private(set) var emptySessions: Set<UUID> = []

    init(store: JournalToolsStore) {
        self.store = store
    }

    nonisolated struct Inputs: Equatable {
        let generation: Int
        let selection: JournalSelection
        let includesNear: Bool
    }

    var inputs: Inputs {
        Inputs(generation: store.generation, selection: picker.selection, includesNear: includesNear)
    }

    func refresh() {
        guard let snapshot = store.snapshot else { return }
        let selection = picker.selection
        groups = JournalDuplicates.groups(selection.filter(snapshot.doses), includingNear: includesNear, sessionSizes: snapshot.sessionSizes)
        let copies = groups.flatMap(\.copies)
        rows = copies.filter(\.isEditable).map(\.changeRow)
        notEditable = copies.count - rows.count
        let wholeJournal = selection.substanceKey == nil && selection.days == nil
        emptySessions = wholeJournal
            ? Set(snapshot.sessions.values.filter { $0.doseCount == 0 && !$0.hasContent && $0.isEditable }.map(\.id))
            : []
        unticked.formIntersection(rows.map(\.id))
    }

    var removals: Set<UUID> {
        Set(rows.map(\.id)).subtracting(unticked)
    }

    func apply(in context: ModelContext) async {
        let removals = self.removals
        var kept: [UUID: UUID] = [:]
        var mergeInto: [UUID: UUID] = [:]
        for group in groups {
            for copy in group.copies where removals.contains(copy.id) {
                kept[copy.id] = group.keep.id
                if let from = copy.sessionID, let into = group.keep.sessionID, from != into, mergeInto[from] == nil {
                    mergeInto[from] = into
                }
            }
        }
        let emptied: JournalToolsWriter.EmptiedSessions = removesEmptySessions ? .remove(mergeInto: mergeInto) : .keep
        let alsoEmpty = removesEmptySessions ? emptySessions : []
        isApplying = true
        result = await JournalToolApply.run(store: store, context: context) {
            JournalToolsWriter.removeDoses(removals, relinking: kept, emptied: emptied, alsoRemovingEmpty: alsoEmpty, in: context)
        }
        isApplying = false
    }
}

struct RemoveDuplicatesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model: RemoveDuplicatesModel

    init(store: JournalToolsStore) {
        _model = State(initialValue: RemoveDuplicatesModel(store: store))
    }

    var body: some View {
        JournalToolPage(title: "Remove Duplicates", isLoaded: model.store.snapshot != nil) {
            JournalSelectionSection(picker: model.picker, substances: model.store.snapshot?.substances ?? [])
            RemoveDuplicatesOptionsSection(model: model)
            Section {
                JournalChangeList(rows: model.rows, unticked: $model.unticked)
                if model.notEditable > 0 {
                    JournalCountRow(title: "Can't Change Here", count: model.notEditable)
                }
                if model.removesEmptySessions, !model.emptySessions.isEmpty {
                    JournalCountRow(title: "Empty Sessions", count: model.emptySessions.count)
                }
            } header: {
                Text("Copies to Remove")
            } footer: {
                Text("The copy that stays is the one in the larger session, else the earliest.")
                    .wrappingFooter()
            }
            .listRowBackground(CardBackground())
            JournalApplySection(
                isEnabled: !model.removals.isEmpty || (model.removesEmptySessions && !model.emptySessions.isEmpty),
                isApplying: model.isApplying, role: .destructive,
                action: { Task(name: "Remove duplicates") { await model.apply(in: modelContext) } },
            ) {
                Text("Remove ^[\(model.removals.count) Entry](inflect: true)")
            }
        }
        .onChange(of: model.inputs, initial: true) { model.refresh() }
        .journalToolResultAlert($model.result)
    }
}

private struct RemoveDuplicatesOptionsSection: View {
    @Bindable var model: RemoveDuplicatesModel

    var body: some View {
        Section {
            Toggle(isOn: $model.includesNear) {
                CaptionedRowLabel(
                    title: "Include Near Duplicates",
                    caption: Text("The same dose within 60 seconds of another, µg and μg read as one."),
                )
            }
            .tint(Theme.accent)
            Toggle("Remove Empty Sessions", isOn: $model.removesEmptySessions)
                .tint(Theme.accent)
        }
        .listRowBackground(CardBackground())
    }
}
