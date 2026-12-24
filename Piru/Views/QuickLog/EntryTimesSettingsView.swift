import SwiftUI

/// Settings › Journal › Entry Times: customizes the quick offsets and over-time
/// duration shortcuts shown in the quick-log "When" menu. Uses the exact same
/// shared app-group defaults as ``QuickLogEditSheet``.
struct EntryTimesSettingsView: View {
    @AppStorage(DoseTimeDefaults.choicesKey, store: UserDefaults(suiteName: DoseTimeDefaults.suite))
    private var doseTimeChoicesRaw = DoseTimeDefaults.defaultRaw
    @AppStorage(DoseTimeDefaults.durationChoicesKey, store: UserDefaults(suiteName: DoseTimeDefaults.suite))
    private var doseTimeDurationsRaw = DoseTimeDefaults.defaultDurationRaw

    @State private var doseTimeChoices: [Int] = []
    @State private var doseTimeDurations: [DoseTimeDefaults.DurationChoice] = []
    @State private var addKind: DoseTimeAddKind?

    var body: some View {
        List {
            EntryTimesOffsetSection(
                choices: doseTimeChoices,
                onDelete: deleteOffsets,
                onMove: moveOffsets,
                onAddTap: { addKind = .offset },
            )
            .listRowBackground(CardBackground())

            EntryTimesDurationSection(
                choices: doseTimeDurations,
                onDelete: deleteDurations,
                onMove: moveDurations,
                onAddTap: { addKind = .duration },
            )
            .listRowBackground(CardBackground())
        }
        .permanentEditMode()
        .themedPage()
        .navigationTitle("Entry Times")
        .inlineNavigationTitle()
        .sheet(item: $addKind) { kind in
            switch kind {
            case .offset:
                DoseTimeAddSheet(kind: .offset(existing: doseTimeChoices) { minutes in
                    doseTimeChoices.append(minutes)
                    doseTimeChoicesRaw = DoseTimeDefaults.format(doseTimeChoices)
                })
            case .duration:
                DoseTimeAddSheet(kind: .duration(existing: doseTimeDurations) { choice in
                    doseTimeDurations.append(choice)
                    doseTimeDurationsRaw = DoseTimeDefaults.formatDurations(doseTimeDurations)
                })
            }
        }
        .onAppear { reload() }
        .onChange(of: doseTimeChoicesRaw) { _, raw in
            let parsed = DoseTimeDefaults.parse(raw)
            if parsed != doseTimeChoices { doseTimeChoices = parsed }
        }
        .onChange(of: doseTimeDurationsRaw) { _, raw in
            let parsed = DoseTimeDefaults.parseDurations(raw)
            if parsed != doseTimeDurations { doseTimeDurations = parsed }
        }
    }

    private func reload() {
        doseTimeChoices = DoseTimeDefaults.parse(doseTimeChoicesRaw)
        doseTimeDurations = DoseTimeDefaults.parseDurations(doseTimeDurationsRaw)
    }

    private func deleteOffsets(at offsets: IndexSet) {
        guard doseTimeChoices.count - offsets.count >= 1 else { return }
        doseTimeChoices.remove(inRangeOffsets: offsets)
        doseTimeChoicesRaw = DoseTimeDefaults.format(doseTimeChoices)
    }

    private func moveOffsets(from source: IndexSet, to destination: Int) {
        doseTimeChoices.move(fromOffsets: source, toOffset: destination)
        doseTimeChoicesRaw = DoseTimeDefaults.format(doseTimeChoices)
    }

    private func deleteDurations(at offsets: IndexSet) {
        doseTimeDurations.remove(inRangeOffsets: offsets)
        doseTimeDurationsRaw = DoseTimeDefaults.formatDurations(doseTimeDurations)
    }

    private func moveDurations(from source: IndexSet, to destination: Int) {
        doseTimeDurations.move(fromOffsets: source, toOffset: destination)
        doseTimeDurationsRaw = DoseTimeDefaults.formatDurations(doseTimeDurations)
    }
}

/// Identifies which preset editor sheet is currently presented, keeping one
/// `.sheet(item:)` modifier per container (required across SwiftUI and SkipUI).
enum DoseTimeAddKind: String, Identifiable {
    case offset
    case duration

    var id: String { rawValue }
}

/// Editable section for the quick backdated offsets (`15 min ago`, `30 min ago`, …).
struct EntryTimesOffsetSection: View {
    let choices: [Int]
    let onDelete: (IndexSet) -> Void
    let onMove: (IndexSet, Int) -> Void
    let onAddTap: () -> Void

    var body: some View {
        Section {
            ForEach(choices, id: \.self) { minutes in
                Label(TrayTime.offsetLabel(minutes: minutes), systemImage: "clock.arrow.circlepath")
            }
            .onDelete(perform: onDelete)
            .onMove(perform: onMove)

            if choices.count < DoseTimeDefaults.maxCount {
                Button(action: onAddTap) {
                    Label("Add Preset…", systemImage: "plus.circle")
                }
            }
        } header: {
            Text("Entry Times")
                .textCase(nil)
        } footer: {
            Text("The quick time options in the “Now” menu when recording an entry.")
        }
    }
}

/// Editable section for over-time duration presets (`Over 30 min`, `Last 1h`, …).
struct EntryTimesDurationSection: View {
    let choices: [DoseTimeDefaults.DurationChoice]
    let onDelete: (IndexSet) -> Void
    let onMove: (IndexSet, Int) -> Void
    let onAddTap: () -> Void

    var body: some View {
        Section {
            ForEach(choices) { choice in
                Label(choice.label, systemImage: "timer")
            }
            .onDelete(perform: onDelete)
            .onMove(perform: onMove)

            if choices.count < DoseTimeDefaults.maxCount {
                Button(action: onAddTap) {
                    Label("Add Duration…", systemImage: "plus.circle")
                }
            }
        } header: {
            Text("Over-Time Durations")
                .textCase(nil)
        } footer: {
            Text("Quick duration presets in the “Over time” section of the “Now” menu.")
        }
    }
}
