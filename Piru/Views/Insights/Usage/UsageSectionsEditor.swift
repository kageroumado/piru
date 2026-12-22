import SwiftUI

/// Usage ▸ Edit Sections: the presets, then every section the screen can show,
/// by group, with a switch to show it and a grip to move it within its group.
///
/// A sheet over the screen and not rows dragged in place: the screen's cards
/// are charts with their own gestures, and a hidden section has no card to
/// bring back.
struct UsageSectionsEditor: View {
    /// Sections shown that the current range can't fill, which is why they
    /// are missing from the screen behind the sheet.
    let unfilled: Set<UsageSectionID>

    @Environment(\.dismiss) private var dismiss
    @State private var store = UsageLayoutStore.shared

    var body: some View {
        NavigationStack {
            List {
                UsageSectionsEditorPresets()
                ForEach(UsageSectionGroup.allCases) { group in
                    UsageSectionsEditorGroup(group: group, unfilled: unfilled)
                }
            }
            .insetGroupedListStyle()
            .themedPage()
            .permanentEditMode()
            .navigationTitle("Edit Sections")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { store.reset() }
                        .disabled(store.isDefault)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// The presets, with a checkmark on the one the shown sections match.
private struct UsageSectionsEditorPresets: View {
    @State private var store = UsageLayoutStore.shared

    var body: some View {
        let current = store.layout.preset
        Section {
            ForEach(UsagePreset.allCases) { preset in
                Button {
                    store.apply(preset)
                } label: {
                    HStack(spacing: Spacing.md) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(preset.title)
                                .font(.body)
                                .foregroundStyle(.primary)
                            Text(preset.summary)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryLabel)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if preset == current {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(preset == current ? .isSelected : [])
                .listRowBackground(CardBackground())
            }
        } header: {
            Text("Presets")
        }
    }
}

/// One group's rows. Its own view, so a switch flipped in one group
/// re-evaluates that group's rows and not the list.
private struct UsageSectionsEditorGroup: View {
    let group: UsageSectionGroup
    let unfilled: Set<UsageSectionID>

    @State private var store = UsageLayoutStore.shared

    var body: some View {
        let sections = store.layout.sections(in: group)
        Section {
            ForEach(sections) { section in
                UsageSectionsEditorRow(
                    section: section,
                    isShown: !store.layout.hidden.contains(section),
                    isUnfilled: unfilled.contains(section),
                    setShown: { store.setHidden(section, !$0) },
                )
                .listRowBackground(CardBackground())
                .moveDisabled(sections.count < 2)
            }
            .onMove { source, destination in
                store.move(in: group, fromOffsets: source, toOffset: destination)
            }
        } header: {
            Text(group.title)
        }
    }
}

private struct UsageSectionsEditorRow: View {
    let section: UsageSectionID
    let isShown: Bool
    /// Shown, with nothing in the range to draw.
    let isUnfilled: Bool
    let setShown: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { isShown }, set: { setShown($0) })) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(section.title)
                    .font(.body)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Theme.accent)
    }

    /// What the section answers; for one the range can't fill, what it needs.
    private var detail: LocalizedStringResource {
        if isShown, isUnfilled, let requirement = section.requirement { return requirement }
        return section.question
    }
}
