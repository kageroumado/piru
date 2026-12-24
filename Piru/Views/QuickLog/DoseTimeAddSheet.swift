import SwiftUI

/// Picks a new "When" preset (relative offset or over-time duration) as hours +
/// minutes, rejecting duplicates and values outside ``DoseTimeDefaults/range``.
/// Presented by both ``QuickLogEditSheet`` and ``EntryTimesSettingsView``.
struct DoseTimeAddSheet: View {
    enum Kind {
        case offset(existing: [Int], onAdd: (Int) -> Void)
        case duration(
            existing: [DoseTimeDefaults.DurationChoice],
            onAdd: (DoseTimeDefaults.DurationChoice) -> Void,
        )
    }

    let kind: Kind

    @Environment(\.dismiss) private var dismiss
    @State private var hours = 0
    @State private var minutes = 45
    @State private var anchor: DoseTimeDefaults.DurationChoice.Anchor = .startingNow

    private var total: Int {
        hours * 60 + minutes
    }

    private var durationChoice: DoseTimeDefaults.DurationChoice {
        DoseTimeDefaults.DurationChoice(minutes: max(1, total), anchor: anchor)
    }

    private var isDuplicate: Bool {
        switch kind {
        case let .offset(existing, _):
            existing.contains(total)
        case let .duration(existing, _):
            existing.contains(DoseTimeDefaults.DurationChoice(minutes: total, anchor: anchor))
        }
    }

    private var isValid: Bool {
        DoseTimeDefaults.range.contains(total) && !isDuplicate
    }

    private var isDuration: Bool {
        if case .duration = kind { return true }
        return false
    }

    private var previewLabel: String {
        switch kind {
        case .offset:
            TrayTime.offsetLabel(minutes: total)
        case .duration:
            durationChoice.label
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if isDuration {
                    Section {
                        Picker("Anchor", selection: $anchor) {
                            Text("Starting now").tag(DoseTimeDefaults.DurationChoice.Anchor.startingNow)
                            Text("Ending now").tag(DoseTimeDefaults.DurationChoice.Anchor.endingNow)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    } header: {
                        Text("Timing")
                            .textCase(nil)
                    }
                }

                Section {
                    HStack(spacing: 0) {
                        Picker("Hours", selection: $hours) {
                            ForEach(0 ... 24, id: \.self) { Text("\($0) h").tag($0) }
                        }
                        .wheelPickerStyle()
                        // A full day is the longest preset, so 24 h holds no minutes.
                        Picker("Minutes", selection: $minutes) {
                            ForEach(0 ..< 60) { Text("\($0) min").tag($0) }
                        }
                        .wheelPickerStyle()
                        .disabled(hours == 24)
                    }
                    .labelsHidden()
                    .onChange(of: hours) { _, newHours in
                        if newHours == 24 { minutes = 0 }
                    }
                } footer: {
                    if isDuplicate {
                        Text("That preset already exists.")
                    } else if total < DoseTimeDefaults.range.lowerBound {
                        Text("Choose at least one minute.")
                    } else {
                        Text("Adds “\(previewLabel)”.")
                    }
                }
            }
            .themedPage()
            .navigationTitle(isDuration ? "Add Duration" : "Add Preset")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        switch kind {
                        case let .offset(_, onAdd):
                            onAdd(total)
                        case let .duration(_, onAdd):
                            onAdd(durationChoice)
                        }
                        dismiss()
                    }
                    .disabled(!isValid)
                }
            }
        }
    }
}
