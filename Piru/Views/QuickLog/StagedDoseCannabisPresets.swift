import SwiftUI

// MARK: - Preset Menu

/// The Cannabis presets pill in the staged editor's pill row: the built-in
/// amounts and the person's own, each a numeric THC dose, plus the manager.
/// Built like the drink pill beside other substances: neutral until the dose
/// is one of the presets, then named after it.
struct CannabisPresetMenu: View {
    let amount: Double
    let unit: String
    /// Whether the dose carries a number, rather than a level or a piece count.
    let isMeasured: Bool
    let pillHeight: CGFloat
    let onSelect: (CannabisPreset) -> Void
    let onManage: () -> Void

    @State private var store = CustomUnitStore.shared

    var body: some View {
        let presets = CannabisPreset.all(store: store)
        let selected = CannabisPreset.matching(amount: amount, unit: unit, isMeasured: isMeasured, in: presets)
        Menu {
            ForEach(presets) { preset in
                // A Toggle, so the menu draws the selection in its own
                // checkmark column, with the amount as the subtitle.
                Toggle(isOn: Binding(
                    get: { preset.id == selected?.id },
                    set: { _ in onSelect(preset) },
                )) {
                    Text(verbatim: preset.name)
                    Text(verbatim: preset.detailLabel)
                }
            }
            Divider()
            Button(action: onManage) {
                Label("Edit Presets…", systemImage: "pencil")
            }
        } label: {
            HStack(spacing: 5) {
                Text(selected?.name ?? String(localized: "Presets"))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .frame(height: pillHeight)
            .background(
                selected != nil ? AnyShapeStyle(Theme.accent.opacity(Theme.Opacity.tint)) : AnyShapeStyle(Color.platformSecondarySystemFill),
                in: skinChipShape(),
            )
            .foregroundStyle(selected != nil ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel(selected.map { Text("Preset: \($0.name)") } ?? Text("Choose preset"))
        .accessibilityHint("Opens your presets")
    }
}

// MARK: - Preset Manager

/// The Cannabis presets as a sheet: the built-in amounts with where each
/// figure comes from, then the person's own, which edit, delete and add here.
/// A saved preset is a custom unit of Cannabis, so it also shows in Settings ▸
/// Custom Units and in the unit menu.
struct CannabisPresetManagerView: View {
    @State private var store = CustomUnitStore.shared
    @Environment(\.dismiss) private var dismiss

    private var saved: [CustomUnitPreset] {
        store.presets(forSubstanceNamed: CannabisPreset.substanceName)
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        ForEach(CannabisPreset.builtIns) { preset in
                            CannabisPresetRow(name: preset.name, detail: preset.detailLabel)
                        }
                    } header: {
                        Text("Built In")
                    } footer: {
                        Text("A standard joint is 7 mg, close to the median THC measured in joints people donated in Barcelona. A standard THC unit is 5 mg, a unit proposed for every product and way of taking it.")
                            .wrappingFooter()
                    }

                    Section {
                        ForEach(saved) { preset in
                            NavigationLink {
                                CustomUnitEditorView(presetFor: CannabisPreset.substanceName, editing: preset)
                            } label: {
                                CannabisPresetRow(
                                    name: preset.label,
                                    detail: CannabisPreset(saved: preset).detailLabel,
                                )
                            }
                        }
                        .onDelete { store.delete(at: $0, forSubstanceNamed: CannabisPreset.substanceName) }
                        NavigationLink {
                            CustomUnitEditorView(presetFor: CannabisPreset.substanceName)
                        } label: {
                            Label("Add Preset", systemImage: "plus")
                        }
                    } header: {
                        Text("Yours")
                    } footer: {
                        Text("Amounts are milligrams of THC, not the weight of the flower.")
                            .wrappingFooter()
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Presets")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .skinButtonStyle(.prominent)
                    .accessibilityLabel("Done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One preset in the manager: its name and its amount.
private struct CannabisPresetRow: View {
    let name: String
    let detail: String

    var body: some View {
        HStack {
            Text(verbatim: name)
            Spacer()
            Text(verbatim: detail)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .accessibilityElement(children: .combine)
    }
}
