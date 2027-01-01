import SwiftData
import SwiftUI

// The med editor's own sections (``MedDetailView``): the header, the dose,
// and the quiet tier. Each binds straight to the med.

/// The med's color and title, with a local brand under the name.
struct MedDetailHeader: View {
    let substance: String
    let productName: String?

    @Query private var substanceColors: [SubstanceColor]

    var body: some View {
        let title = productName ?? CustomSubstanceStore.shared.displayName(for: substance)
        let brandSubtitle = DoseTitle.localBrandSubtitle(forSubstance: substance, displayedTitle: title)
        Section {
            HStack(spacing: Spacing.xl) {
                Circle()
                    .fill(SubstancePalette.color(for: substance, colorMap: substanceColors.colorMap))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .substanceTitle()
                    if let brandSubtitle {
                        Text(verbatim: brandSubtitle)
                            .captionSecondary()
                    }
                }
            }
        }
        .listRowBackground(CardBackground())
    }
}

/// Amount, unit, route and ester, plus the reconstitution calculator for a
/// peptide supplied as powder.
struct MedDosageSection: View {
    @Bindable var item: DailyDoseItem
    /// The ester chosen in the editor, written to the med on ✓.
    @Binding var saltForm: String?
    let onShowReconstitution: () -> Void

    private static let defaultUnits = ["mg", "g", "µg", "mL", "IU", "drops", "puffs"]

    var body: some View {
        Section {
            HStack {
                TextField("Amount", value: $item.amount, format: .number)
                    .accessibilityLabel(Text("Amount"))
                    .decimalKeyboard()
                Picker("Unit", selection: $item.unit) {
                    ForEach(unitOptions, id: \.self) { Text($0.unitChoiceLabel) }
                }
                .labelsHidden()
            }
            Picker("Route", selection: $item.route) {
                ForEach(availableRoutes) { route in
                    Text(route.localizedName).tag(route)
                }
            }
            .onChange(of: item.route) {
                // Only an ester follows the route; an imported mineral salt stays.
                if SubstanceStore.shared.isEster(saltForm, forParentUID: substanceUID) {
                    EsterPicker.revalidate(&saltForm, against: esterForms)
                }
            }
            EsterPicker(forms: esterForms, selection: $saltForm, style: .formRow)
            if offersReconstitutionCalculator {
                Button(action: onShowReconstitution) {
                    Label("Reconstitution Calculator", systemImage: "syringe")
                }
                .accessibilityIdentifier("medDetail.reconstitutionCalculator")
            }
        } header: {
            Text("Dosage")
        } footer: {
            Text("Auto-checked when you log a dose with the same substance and route.")
        }
        .listRowBackground(CardBackground())
    }

    /// The substance's catalog entry, when its name resolves — supplies the
    /// route + unit options. `nil` for a hand-typed custom med. Batch-projection
    /// dict hit, guarded to an exact canonical-name match (an alias match stays
    /// `nil`).
    static func catalogSubstance(for item: DailyDoseItem) -> Substance? {
        guard let substance = SubstanceLibrary.lookup(item.substance),
              substance.name.lowercased() == item.substance.lowercased() else { return nil }
        return substance
    }

    private var resolvedSubstance: Substance? {
        Self.catalogSubstance(for: item)
    }

    private var offersReconstitutionCalculator: Bool {
        ReconstitutionDefaults.appliesToMedication(
            unit: item.unit,
            route: item.route,
            suppliedForm: resolvedSubstance?.peptideProfile?.suppliedForm,
        )
    }

    /// The esters offered for this med's substance on its current route
    /// (Estradiol → Cypionate / Valerate / Enanthate); empty elsewhere.
    private var esterForms: [String] {
        EsterPicker.forms(
            forSubstanceName: item.substance,
            uid: substanceUID,
            route: item.route,
        )
    }

    private var substanceUID: String? {
        item.substanceUID ?? resolvedSubstance?.substanceUID
    }

    private var availableRoutes: [RouteOfAdministration] {
        resolvedSubstance?.orderedRoutes ?? RouteOfAdministration.allCases
    }

    private var unitOptions: [String] {
        let aliases = CustomUnitStore.shared
            .mergedAliases(for: resolvedSubstance, named: item.substance)
            .map(\.label)
        var ordered: [String] = []
        if let sub = resolvedSubstance {
            ordered.append(MedDefaultUnit.unit(for: sub, route: item.route))
        }
        let current = MedDefaultUnit.normalized(item.unit)
        if !current.isEmpty, !ordered.contains(current) {
            ordered.append(current)
        }
        for label in aliases where !ordered.contains(label) {
            ordered.append(label)
        }
        let routeUnits = resolvedSubstance?.routes.map { MedDefaultUnit.normalized($0.unit) } ?? []
        for unit in routeUnits + Self.defaultUnits where !ordered.contains(unit) {
            ordered.append(unit)
        }
        return ordered
    }
}

/// The Quiet Med switch, which also folds the med into sessions as a
/// background med.
struct MedQuietSection: View {
    @Bindable var item: DailyDoseItem

    var body: some View {
        Section {
            ReliableToggle("Quiet Med", isOn: $item.isQuiet, accessibilityID: "medDetail.quiet")
                .tint(Theme.accent)
                .onChange(of: item.isQuiet) {
                    // Quiet meds are also background meds (session folding).
                    item.isBackgroundMed = item.isQuiet
                }
        } footer: {
            Text("Lists under Supplements, hides from timeline graphs, and groups reminders by time of day.")
        }
        .listRowBackground(CardBackground())
    }
}
