import SwiftData
import SwiftUI

/// Shift Times: entries moved earlier or later by hours and minutes, or to another day at the
/// same time on the clock.
@Observable
@MainActor
final class ShiftTimesModel {
    nonisolated enum Kind: Hashable, Sendable {
        case by
        case toDay
    }

    let store: JournalToolsStore
    let picker = JournalSelectionModel(allowsAll: true)
    var kind = Kind.by
    var isLater = true
    var hours = 1
    var minutes = 0
    var targetDay = Date.now
    var movesNotes = true
    var unticked: Set<UUID> = []
    var isApplying = false
    var result: JournalToolResult?

    private(set) var plan = JournalTimeShift.Plan()
    private(set) var rows: [JournalChangeRow] = []
    private(set) var collisions = 0

    init(store: JournalToolsStore) {
        self.store = store
    }

    var mode: JournalTimeShift.Mode {
        switch kind {
        case .by: .by(seconds: Double(hours * 3600 + minutes * 60) * (isLater ? 1 : -1))
        case .toDay: .toDay(targetDay)
        }
    }

    nonisolated struct Inputs: Equatable {
        let generation: Int
        let selection: JournalSelection
        let mode: JournalTimeShift.Mode
    }

    var inputs: Inputs {
        Inputs(generation: store.generation, selection: picker.selection, mode: mode)
    }

    func refresh() {
        guard let snapshot = store.snapshot else { return }
        plan = JournalTimeShift.plan(picker.selection.filter(snapshot.doses), mode: mode, sessionSizes: snapshot.sessionSizes)
        rows = plan.changes.map { change in
            let after = change.timestamp.formatted(date: .abbreviated, time: .shortened)
            return JournalChangeRow(id: change.id, title: change.dose.title, detail: "\(change.dose.amountText) · \(change.dose.timeText) → \(after)")
        }
        var keys: [UUID: String] = [:]
        for change in plan.changes {
            keys[change.id] = DataExportImport.doseDedupKey(
                substance: change.dose.substance, timestamp: change.timestamp,
                amount: change.dose.isUnknownDose ? nil : change.dose.amount, unit: change.dose.unit, route: change.dose.route,
            )
        }
        collisions = JournalCollisions.count(newKeys: keys, among: snapshot.doses)
        unticked.formIntersection(rows.map(\.id))
    }

    /// The plan with the unticked entries left out.
    var ticked: JournalTimeShift.Plan {
        var ticked = plan
        ticked.changes = plan.changes.filter { !unticked.contains($0.id) }
        ticked.wholeSessions = JournalTimeShift.wholeSessions(of: ticked.changes, sessionSizes: store.snapshot?.sessionSizes ?? [:])
        return ticked
    }

    func apply(in context: ModelContext) async {
        let applied = ticked
        let shift = self.mode
        let movingNotes = movesNotes
        isApplying = true
        result = await JournalToolApply.run(store: store, context: context) {
            JournalToolsWriter.shiftTimes(applied, mode: shift, movingNotes: movingNotes, in: context)
        }
        isApplying = false
    }
}

struct ShiftTimesView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model: ShiftTimesModel

    init(store: JournalToolsStore) {
        _model = State(initialValue: ShiftTimesModel(store: store))
    }

    var body: some View {
        JournalToolPage(title: "Shift Times", isLoaded: model.store.snapshot != nil) {
            JournalSelectionSection(picker: model.picker, substances: model.store.snapshot?.substances ?? [])
            ShiftTimesModeSection(model: model)
            Section {
                JournalChangeList(rows: model.rows, unticked: $model.unticked)
                if model.plan.notEditable > 0 {
                    JournalCountRow(title: "Can't Change Here", count: model.plan.notEditable)
                }
                if model.plan.outOfRange > 0 {
                    JournalCountRow(title: "Before 1970 or After 2100", count: model.plan.outOfRange, isWarning: true)
                }
                if model.plan.intoFuture > 0 {
                    JournalCountRow(title: "More Than an Hour Ahead", count: model.plan.intoFuture, isWarning: true)
                }
                if model.collisions > 0 {
                    JournalCountRow(title: "Will Match Another Entry", count: model.collisions, isWarning: true)
                }
            } header: {
                Text("Entries to Change")
            } footer: {
                if model.plan.outOfRange > 0 {
                    Text("Entries can't move before 1970 or after 2100. Choose fewer entries or a smaller shift.")
                        .wrappingFooter()
                } else {
                    Text("Entries stay in their sessions.")
                        .wrappingFooter()
                }
            }
            .listRowBackground(CardBackground())
            JournalApplySection(
                isEnabled: model.plan.outOfRange == 0 && !model.ticked.changes.isEmpty,
                isApplying: model.isApplying,
                action: { Task(name: "Shift times") { await model.apply(in: modelContext) } },
            ) {
                Text("Change ^[\(model.ticked.changes.count) Entry](inflect: true)")
            }
        }
        .onChange(of: model.inputs, initial: true) { model.refresh() }
        .journalToolResultAlert($model.result)
    }
}

private struct ShiftTimesModeSection: View {
    @Bindable var model: ShiftTimesModel

    var body: some View {
        Section {
            Picker("Mode", selection: $model.kind) {
                Text("Shift By").tag(ShiftTimesModel.Kind.by)
                Text("Move to Date").tag(ShiftTimesModel.Kind.toDay)
            }
            .pickerStyle(.segmented)
            switch model.kind {
            case .by:
                Picker("Direction", selection: $model.isLater) {
                    Text("Later").tag(true)
                    Text("Earlier").tag(false)
                }
                .pickerStyle(.segmented)
                Stepper(value: $model.hours, in: 0 ... 24 * 366) {
                    HStack {
                        Text("Hours")
                        Spacer()
                        Text(model.hours, format: .number)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
                Stepper(value: $model.minutes, in: 0 ... 59) {
                    HStack {
                        Text("Minutes")
                        Spacer()
                        Text(model.minutes, format: .number)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
            case .toDay:
                DatePicker("Date", selection: $model.targetDay, displayedComponents: .date)
            }
            if !model.plan.wholeSessions.isEmpty {
                Toggle("Move Session Notes Too", isOn: $model.movesNotes)
                    .tint(Theme.accent)
            }
        } footer: {
            if model.kind == .toDay {
                Text("The earliest entry moves to this day and the rest keep their distance from it, each at the same time on the clock.")
                    .wrappingFooter()
            }
        }
        .listRowBackground(CardBackground())
    }
}
