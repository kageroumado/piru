import SwiftData
import SwiftUI
import WidgetKit

// MARK: - Host

/// Resolves the item id and hosts the Edit screen as a navigator sheet.
struct InventoryItemEditHost: View {
    let itemID: UUID

    @Environment(\.modelContext) private var modelContext
    @Environment(\.appNavigator) private var navigator

    var body: some View {
        if let item = SharedInventory.shared.item(id: itemID, in: modelContext) {
            // A shared-in item is edited in its owner's store.
            InventoryItemEditView(item: item)
                .environment(\.modelContext, item.modelContext ?? modelContext)
        } else {
            // Item vanished (deleted elsewhere) — close rather than show a blank.
            Color.clear.onAppear { navigator.dismiss() }
        }
    }
}

// MARK: - Edit screen

/// Edit an item's exact amount, full supply, single-dose size, and low-stock
/// threshold, titled with the item's name. On hand and Full supply are
/// independent fields (a recount vs. the "full" reference). `0` disables full
/// supply, one dose, and the threshold.
///
/// Uses ✕ / ✓ nav icons with the ✓ as the commit — no bottom button.
struct InventoryItemEditView: View {
    @Bindable var item: InventoryItem

    @Environment(\.appNavigator) private var navigator
    @Environment(\.modelContext) private var modelContext
    @Environment(\.profileDirectory) private var directory

    @State private var unit: String
    @State private var onHand: Double
    @State private var baseline: Double
    @State private var doseSize: Double
    @State private var threshold: Double
    @State private var packSize: Double
    @State private var unitStrengthMG: Double
    /// Why On hand was corrected, kept with the correction in the item's history.
    @State private var correctionNote = ""
    @State private var sharedWith: Set<UUID>
    @State private var stepperColumn = StepperColumn()

    private static let unitOptions = ["µg", "mg", "g", "mL", "IU", "caps", "tabs", "drops", "pumps", "pens"]

    /// Always include the substance's custom unit aliases and the item's
    /// current unit so a custom or peptide/IU unit never renders a blank picker.
    private var unitChoices: [String] {
        var options = Self.unitOptions
        let aliases = InventoryMath.unitAliases(for: item.substance).map(\.label)
        for label in aliases.reversed() where !options.contains(label) {
            options.insert(label, at: 0)
        }
        let current = unit.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty, !options.contains(current) {
            options.insert(current, at: 0)
        }
        return options
    }

    /// Dose-anchored stepper increment for this substance + the unit being edited.
    private var stepBasis: Double? {
        InventoryMath.referenceDose(substance: item.substance, saltForm: item.saltForm, unit: unit)
    }

    init(item: InventoryItem) {
        self.item = item
        _unit = State(initialValue: item.unit)
        _onHand = State(initialValue: item.currentQuantity)
        _baseline = State(initialValue: item.baselineQuantity ?? 0)
        _doseSize = State(initialValue: item.doseSize ?? 0)
        _threshold = State(initialValue: item.lowStockThreshold ?? 0)
        _packSize = State(initialValue: item.packSize ?? 0)
        _unitStrengthMG = State(initialValue: item.unitStrengthMG ?? 0)
        _sharedWith = State(initialValue: Set(item.sharedWith))
    }

    private var strengthUnitLabel: String {
        DoseQuantity.volumeUnit(unit) != nil ? "mg/mL" : "mg"
    }

    /// Whether saving logs a correction: On hand was moved.
    private var correctsOnHand: Bool {
        abs(onHand - item.currentQuantity) > 0.0001
    }

    /// The profiles the owner can share this item with: everyone else, once
    /// there is anyone. Empty for a shared-in item, whose sharing is its
    /// owner's to change.
    private var shareCandidates: [PiruProfile] {
        guard directory.hasMultipleProfiles, SharedInventory.shared.owner(of: item) == nil else { return [] }
        return directory.profiles.filter { $0.id != directory.activeProfileID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    InventoryStepperRow(
                        value: $onHand,
                        unit: unit,
                        label: "On hand",
                        stepBasis: stepBasis,
                        unitChoices: unitChoices,
                        onUnitChange: { unit = $0 },
                        showsLabel: true,
                        column: stepperColumn,
                        accessibilityIDPrefix: "inventory.edit.onHand",
                    )
                    InventoryStepperRow(
                        value: $baseline, unit: unit, label: "Full supply", stepBasis: stepBasis, showsLabel: true,
                        column: stepperColumn,
                        accessibilityIDPrefix: "inventory.edit.fullSupply",
                    )
                    InventoryStepperRow(
                        value: $doseSize, unit: unit, label: "Single dose", stepBasis: stepBasis, showsLabel: true,
                        column: stepperColumn,
                        accessibilityIDPrefix: "inventory.edit.singleDose",
                    )
                    InventoryStepperRow(
                        value: $threshold, unit: unit, label: "Alert below", stepBasis: stepBasis, showsLabel: true,
                        column: stepperColumn,
                        accessibilityIDPrefix: "inventory.edit.alertBelow",
                    )
                    InventoryStepperRow(
                        value: $packSize, unit: unit, label: "Pack size", stepBasis: stepBasis, showsLabel: true,
                        column: stepperColumn,
                        accessibilityIDPrefix: "inventory.edit.packSize",
                    )
                    if InventoryMath.supportsStrength(unit) {
                        InventoryStepperRow(
                            value: $unitStrengthMG,
                            unit: strengthUnitLabel,
                            label: "Strength",
                            stepBasis: InventoryMath.referenceDose(substance: item.substance, saltForm: item.saltForm, unit: "mg"),
                            showsLabel: true,
                            column: stepperColumn,
                            accessibilityIDPrefix: "inventory.edit.strength",
                        )
                    }
                } footer: {
                    Text("Changing On hand logs a correction. Setting Full supply, Single dose, Alert below, Pack size, or Strength to 0 disables it.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(CardBackground())

                if correctsOnHand {
                    Section {
                        TextField("Note", text: $correctionNote, axis: .vertical)
                            .accessibilityLabel(Text("Note"))
                            .accessibilityIdentifier("inventory.edit.note")
                    } footer: {
                        Text("Shown with this correction in the item's history.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .listRowBackground(CardBackground())
                }

                let candidates = shareCandidates
                if !candidates.isEmpty {
                    InventorySharingSection(others: candidates, selection: $sharedWith)
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .scrollDismissesKeyboard(.interactively)
            .themedPage()
            .navigationTitle(item.displayTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { navigator.dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { commit() } label: { Image(systemName: "checkmark") }
                        .accessibilityLabel("Save")
                }
            }
        }
    }

    // MARK: - Commit

    private func commit() {
        SharedInventory.write(to: item) {
            // Unit first: converts manual events + any stored derived fields so the
            // replay stays consistent. The user's typed scalar values below are
            // already expressed in the (new) unit shown on screen, so they overwrite.
            if unit != item.unit {
                InventoryService.changeUnit(item, to: unit, in: modelContext)
            }

            // Only log a correction when the on-hand figure actually moved.
            let current = InventoryMath.quantity(for: item, in: modelContext)
            let note = correctionNote.trimmingCharacters(in: .whitespacesAndNewlines)
            if abs(onHand - current) > 0.0001 {
                InventoryService.correctTo(item, exact: onHand, note: note.isEmpty ? nil : note, in: modelContext)
            }

            InventoryService.setBaseline(item, value: baseline, in: modelContext)
            InventoryService.setDoseSize(item, value: doseSize)
            InventoryService.setPackSize(item, value: packSize)
            InventoryService.setUnitStrengthMG(item, value: unitStrengthMG)
            item.lowStockThreshold = threshold > 0 ? threshold : nil

            InventoryService.recompute(item, in: modelContext)
        }
        if !shareCandidates.isEmpty, sharedWith != Set(item.sharedWith) {
            let item = item, sharedWith = Array(sharedWith)
            Task(name: "Share inventory item") {
                await SharedInventory.shared.setSharing(item, with: sharedWith)
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
        navigator.dismiss()
    }
}
