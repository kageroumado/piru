import SwiftData
import SwiftUI

/// Fix Units: convert a substance's entries between µg, mg, g and mL, or write another unit with
/// an optional factor.
@Observable
@MainActor
final class FixUnitsModel {
    nonisolated enum Kind: Hashable, Sendable {
        case convert
        case relabel
    }

    let store: JournalToolsStore
    let picker = JournalSelectionModel(allowsAll: false)
    var kind = Kind.convert
    var convertUnit = "mg"
    var relabelUnit = ""
    var factor: Double = 1
    var unticked: Set<UUID> = []
    var isApplying = false
    var result: JournalToolResult?

    private(set) var plan = JournalUnitFix.Plan()
    private(set) var rows: [JournalChangeRow] = []
    private(set) var collisions = 0

    init(store: JournalToolsStore) {
        self.store = store
    }

    var mode: JournalUnitFix.Mode {
        switch kind {
        case .convert: .convert(to: convertUnit)
        case .relabel: .relabel(to: relabelUnit, factor: factor)
        }
    }

    nonisolated struct Inputs: Equatable {
        let generation: Int
        let selection: JournalSelection
        let mode: JournalUnitFix.Mode
    }

    var inputs: Inputs {
        Inputs(generation: store.generation, selection: picker.selection, mode: mode)
    }

    func refresh() {
        guard let snapshot = store.snapshot, picker.isReady else {
            plan = JournalUnitFix.Plan()
            rows = []
            collisions = 0
            return
        }
        plan = JournalUnitFix.plan(picker.selection.filter(snapshot.doses), mode: mode)
        rows = plan.changes.map { change in
            let after = "\(change.dose.isUnknownDose ? "?" : change.amount.doseFormatted) \(change.unit)"
            return JournalChangeRow(id: change.id, title: change.dose.title, detail: "\(change.dose.amountText) → \(after) · \(change.dose.timeText)")
        }
        var keys: [UUID: String] = [:]
        for change in plan.changes {
            keys[change.id] = DataExportImport.doseDedupKey(
                substance: change.dose.substance, timestamp: change.dose.timestamp,
                amount: change.dose.isUnknownDose ? nil : change.amount, unit: change.unit, route: change.dose.route,
            )
        }
        collisions = JournalCollisions.count(newKeys: keys, among: snapshot.doses)
        unticked.formIntersection(rows.map(\.id))
    }

    var changes: [JournalUnitFix.Change] {
        plan.changes.filter { !unticked.contains($0.id) }
    }

    func apply(in context: ModelContext) async {
        let changes = self.changes
        isApplying = true
        result = await JournalToolApply.run(store: store, context: context) {
            JournalToolsWriter.fixUnits(changes, in: context)
        }
        isApplying = false
    }
}

struct FixUnitsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model: FixUnitsModel

    init(store: JournalToolsStore) {
        _model = State(initialValue: FixUnitsModel(store: store))
    }

    var body: some View {
        JournalToolPage(title: "Fix Units", isLoaded: model.store.snapshot != nil) {
            JournalSelectionSection(picker: model.picker, substances: model.store.snapshot?.substances ?? [])
            FixUnitsModeSection(model: model)
            Section {
                JournalChangeList(rows: model.rows, unticked: $model.unticked)
                if model.plan.skipped + model.plan.unchanged > 0 {
                    JournalCountRow(title: "Left As They Are", count: model.plan.skipped + model.plan.unchanged)
                }
                if model.collisions > 0 {
                    JournalCountRow(title: "Will Match Another Entry", count: model.collisions, isWarning: true)
                }
            } header: {
                Text("Entries to Change")
            } footer: {
                Text("Entries already in that unit, units that don't convert, unknown doses, doses logged by volume and entries this device can't change stay as they are.")
                    .wrappingFooter()
            }
            .listRowBackground(CardBackground())
            JournalApplySection(
                isEnabled: !model.changes.isEmpty,
                isApplying: model.isApplying,
                action: { Task(name: "Fix units") { await model.apply(in: modelContext) } },
            ) {
                Text("Change ^[\(model.changes.count) Entry](inflect: true)")
            }
        }
        .onChange(of: model.inputs, initial: true) { model.refresh() }
        .journalToolResultAlert($model.result)
    }
}

private struct FixUnitsModeSection: View {
    @Bindable var model: FixUnitsModel

    var body: some View {
        Section {
            Picker("Mode", selection: $model.kind) {
                Text("Convert").tag(FixUnitsModel.Kind.convert)
                Text("Rename Unit").tag(FixUnitsModel.Kind.relabel)
            }
            .pickerStyle(.segmented)
            switch model.kind {
            case .convert:
                Picker("To", selection: $model.convertUnit) {
                    ForEach(JournalUnitFix.convertUnits, id: \.self) { unit in
                        Text(verbatim: unit).tag(unit)
                    }
                }
            case .relabel:
                TextField("New Unit", text: $model.relabelUnit)
                    .neverAutocapitalize()
                    .autocorrectionDisabled()
                LabeledContent("Multiply By") {
                    TextField("Multiply By", value: $model.factor, format: .number)
                        .decimalKeyboard()
                        .multilineTextAlignment(.trailing)
                }
            }
        } footer: {
            switch model.kind {
            case .convert:
                Text("Converts within one kind of unit: µg, mg and g, or mL.")
                    .wrappingFooter()
            case .relabel:
                Text("Writes the new unit and multiplies each amount, 1 leaving it as it is.")
                    .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
    }
}
