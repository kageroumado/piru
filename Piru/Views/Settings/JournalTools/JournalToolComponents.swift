import SwiftData
import SwiftUI

/// The entries a tool works on: substance, unit and days. Its choices come from the journal's
/// substances; a unit picker shows only for a substance logged in more than one unit.
struct JournalSelectionSection: View {
    @Bindable var picker: JournalSelectionModel
    let substances: [JournalSubstance]

    var body: some View {
        Section {
            Picker("Substance", selection: $picker.substanceKey) {
                if picker.allowsAll {
                    Text("All").tag(String?.none)
                } else {
                    Text("Choose").tag(String?.none)
                }
                ForEach(substances) { substance in
                    Text(verbatim: substance.title).tag(String?.some(substance.id))
                }
            }
            if let substance = substances.first(where: { $0.id == picker.substanceKey }), substance.units.count > 1 {
                Picker("Unit", selection: $picker.unit) {
                    Text("Any").tag(String?.none)
                    ForEach(substance.units, id: \.unit) { unit in
                        Text(verbatim: "\(unit.unit) (\(unit.count.formatted()))").tag(String?.some(unit.unit))
                    }
                }
            }
            Toggle("Only Some Dates", isOn: $picker.limitsDays)
                .tint(Theme.accent)
            if picker.limitsDays {
                DatePicker("From", selection: $picker.fromDay, displayedComponents: .date)
                DatePicker("To", selection: $picker.toDay, displayedComponents: .date)
            }
        } header: {
            Text("Entries")
        }
        .listRowBackground(CardBackground())
    }
}

/// The entries a tool will change, collapsed under their count, each one ticked; unticking one
/// leaves it as it is.
struct JournalChangeList: View {
    let rows: [JournalChangeRow]
    @Binding var unticked: Set<UUID>

    var body: some View {
        DisclosureGroup {
            ForEach(rows) { row in
                Toggle(isOn: ticked(row.id)) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(verbatim: row.title)
                        Text(verbatim: row.detail)
                            .captionSecondary()
                    }
                }
                .tint(Theme.accent)
            }
        } label: {
            Text("^[\(rows.count) entry](inflect: true)")
        }
    }

    private func ticked(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { !unticked.contains(id) },
            set: { isOn in
                if isOn { unticked.remove(id) } else { unticked.insert(id) }
            },
        )
    }
}

/// A count beside its label, the number in digits.
struct JournalCountRow: View {
    let title: LocalizedStringKey
    let count: Int
    var isWarning = false

    var body: some View {
        LabeledContent {
            Text(count, format: .number)
                .foregroundStyle(isWarning ? Color.cautionText : Theme.secondaryLabel)
        } label: {
            Text(title)
        }
    }
}

/// The button that applies a tool, naming what it does and how many entries, and the promise of
/// the copy saved first.
struct JournalApplySection<Label: View>: View {
    let isEnabled: Bool
    let isApplying: Bool
    var role: ButtonRole?
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Section {
            Button(role: role, action: action) {
                HStack {
                    Spacer()
                    if isApplying {
                        ProgressView()
                    } else {
                        label()
                    }
                    Spacer()
                }
            }
            .disabled(!isEnabled || isApplying)
        } footer: {
            Text("Before any change, Piru saves a copy of your journal to Saved Copies.")
                .wrappingFooter()
        }
        .listRowBackground(CardBackground())
    }
}

extension View {
    /// The alert a tool shows once it applied, or found it could not.
    func journalToolResultAlert(_ result: Binding<JournalToolResult?>) -> some View {
        modifier(JournalToolResultAlert(result: result))
    }
}

private struct JournalToolResultAlert: ViewModifier {
    @Binding var result: JournalToolResult?

    func body(content: Content) -> some View {
        content.alert(title, isPresented: isPresented, presenting: result) { _ in
            Button("OK", role: .cancel) {}
        } message: { result in
            switch result {
            case .done:
                if ProfileScope.isOwner {
                    Text("A copy of your journal from before is in Saved Copies.")
                } else {
                    Text("A copy of this journal from before was saved on this device.")
                }
            case .copyFailed:
                Text("Piru couldn't save a copy of your journal first, so nothing changed.")
            }
        }
    }

    private var title: LocalizedStringKey {
        switch result {
        case .copyFailed: "Nothing Changed"
        case .done, nil: "Done"
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { result != nil }, set: { if !$0 { result = nil } })
    }
}

/// A tool's screen around its sections: the page chrome, the wait for the journal's first read,
/// and the plan refreshed whenever its inputs or the journal change.
struct JournalToolPage<Content: View>: View {
    let title: LocalizedStringKey
    let isLoaded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if isLoaded {
                List {
                    content()
                }
                .insetGroupedListStyle()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .themedPage()
        .navigationTitle(title)
        .inlineNavigationTitle()
    }
}
