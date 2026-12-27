import SwiftUI

// Peptide-specific detail components. Peptides differ fundamentally from the
// psychoactive small molecules the rest of the detail view is built for: they
// are injected (reconstituted from lyophilized powder), dosed on clinical
// protocols rather than a trip-intensity ladder, cold-chain sensitive, and
// identified by an amino-acid sequence. These views surface that information in
// place of the dose ladder / trip timeline / comedown guide.

// MARK: - Protocol Dosing Card

/// Renders a clinical-protocol dosing schedule (amount · frequency · titration ·
/// course) — the replacement for the threshold→heavy ladder for peptides/PEDs.
struct ProtocolDosingCard: View {
    let unit: String
    let protocolDosing: ProtocolDosing

    private var amountText: String? {
        switch (protocolDosing.lowAmount, protocolDosing.highAmount) {
        case let (lo?, hi?) where lo != hi: "\(lo.doseFormatted)–\(hi.doseFormatted) \(unit)"
        case let (lo?, _): "\(lo.doseFormatted) \(unit)"
        case let (_, hi?): "\(hi.doseFormatted) \(unit)"
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)
                Text("Typical protocol")
                    .sectionLabel()
                    .accessibilityAddTraits(.isHeader)
            }

            if let amountText {
                LabeledContent {
                    Text(amountText).fontWeight(.medium)
                } label: {
                    Text("Dose")
                }
                .font(.subheadline)
            }

            LabeledContent {
                Text(verbatim: ReferenceProse.localized(protocolDosing.frequency)).fontWeight(.medium)
            } label: {
                Text("Frequency")
            }
            .font(.subheadline)

            if let course = protocolDosing.courseDuration {
                LabeledContent { Text(verbatim: ReferenceProse.localized(course)) } label: { Text("Course") }
                    .font(.subheadline)
            }

            if let titration = protocolDosing.titration, !titration.isEmpty {
                Divider()
                Text("Titration")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(titration.enumerated()), id: \.offset) { _, step in
                    HStack {
                        Text(verbatim: ReferenceProse.localized(step.label))
                            .captionSecondary()
                        Spacer()
                        Text("\(step.amount.doseFormatted) \(unit)")
                            .font(.caption.weight(.medium))
                    }
                }
            }

            if let notes = protocolDosing.notes, !notes.isEmpty {
                Text(verbatim: ReferenceProse.localized(notes))
                    .captionSecondary()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}

// MARK: - Peptide Handling Card

/// Sequence, molar mass, supplied form, and storage / cold-chain — the reference
/// data a peptide user actually needs.
struct PeptideHandlingCard: View {
    let profile: PeptideProfile
    let molarMass: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            if let sequence = profile.sequence {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Sequence")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryLabel)
                    Text(sequence)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let molarMass {
                LabeledContent("Molar mass") {
                    Text("\(molarMass.doseFormatted) g/mol")
                }
                .font(.subheadline)
            }

            if let form = profile.suppliedForm {
                LabeledContent("Supplied as") {
                    Text(form.displayName)
                }
                .font(.subheadline)
            }

            if let storage = profile.storage {
                Divider()
                HStack(spacing: Spacing.md) {
                    Image(systemName: storage.temperature.icon)
                        .foregroundStyle(.cyan)
                        .accessibilityHidden(true)
                    Text(storage.temperature.displayName)
                        .font(.subheadline.weight(.medium))
                }
                if storage.lightSensitive {
                    Label("Protect from light", systemImage: "light.min")
                        .captionSecondary()
                }
                if let days = storage.reconstitutedStabilityDays {
                    Label(
                        "Stable ~\(days.doseFormatted) days once reconstituted",
                        systemImage: "drop.fill",
                    )
                    .captionSecondary()
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }
}

// MARK: - Reconstitution Calculator

/// Pure arithmetic for vial reconstitution: vial mass, diluent volume, and target
/// dose → solution concentration, draw volume in mL, and U-100 insulin-syringe units.
nonisolated struct ReconstitutionCalculation: Equatable, Sendable {
    enum DoseUnitChoice: String, CaseIterable, Identifiable, Sendable {
        case mcg
        case mg
        var id: String {
            rawValue
        }
        var label: String {
            rawValue
        }
        /// Multiplier to milligrams.
        var toMg: Double {
            self == .mcg ? 0.001 : 1
        }

        static func from(unit: String) -> DoseUnitChoice? {
            switch unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "mcg", "µg", "ug": .mcg
            case "mg": .mg
            default: nil
            }
        }
    }

    let vialMg: Double
    let waterML: Double
    let doseAmount: Double
    let doseUnit: DoseUnitChoice

    /// Concentration in mg/mL. `nil` when inputs are non-positive.
    var concentrationMgPerML: Double? {
        guard vialMg > 0, waterML > 0 else { return nil }
        return vialMg / waterML
    }

    /// Volume to draw for the target dose, in mL.
    var drawVolumeML: Double? {
        guard let c = concentrationMgPerML, c > 0, doseAmount > 0 else { return nil }
        let doseMg = doseAmount * doseUnit.toMg
        return doseMg / c
    }

    /// U-100 insulin-syringe units (100 units = 1 mL).
    var insulinUnits: Double? {
        drawVolumeML.map { $0 * 100 }
    }
}

/// Initial inputs seeded into ``ReconstitutionCalculatorView`` from a substance
/// page or a My Meds liquid/injectable item.
nonisolated struct ReconstitutionDefaults: Equatable, Sendable {
    let vialMg: Double
    let waterML: Double
    let doseAmount: Double
    let doseUnit: ReconstitutionCalculation.DoseUnitChoice
    let subtitle: String?

    /// A 5 mg vial in 2 mL with a 250 mcg target is a sensible general default.
    static let standard = ReconstitutionDefaults(
        vialMg: 5,
        waterML: 2,
        doseAmount: 250,
        doseUnit: .mcg,
        subtitle: nil,
    )

    static func forVialMg(_ vialMg: Double?) -> ReconstitutionDefaults {
        ReconstitutionDefaults(
            vialMg: vialMg ?? standard.vialMg,
            waterML: standard.waterML,
            doseAmount: standard.doseAmount,
            doseUnit: standard.doseUnit,
            subtitle: nil,
        )
    }

    /// Seeds vial mass and target dose from a substance page when mg/mcg dose
    /// data is available, falling back to ``standard``.
    @MainActor
    static func forSubstance(_ substance: Substance, route: SubstanceRoute? = nil) -> ReconstitutionDefaults {
        let activeRoute = route ?? substance.routes.first { $0.route == substance.defaultRoute } ?? substance.routes.first
        let vialMg = substance.peptideProfile?.typicalVialMg ?? standard.vialMg
        let parsedUnit = activeRoute.flatMap { ReconstitutionCalculation.DoseUnitChoice.from(unit: $0.unit) }
        let seededDose: Double? = if let protocolDose = activeRoute?.protocolDosing?.lowAmount, protocolDose > 0 {
            protocolDose
        } else if let commonLow = activeRoute?.doses.common?.lowerBound, commonLow > 0 {
            commonLow
        } else {
            nil
        }

        let doseUnit = parsedUnit ?? standard.doseUnit
        let doseAmount: Double = if let seededDose, parsedUnit != nil {
            seededDose
        } else if doseUnit == .mg {
            5
        } else {
            standard.doseAmount
        }

        return ReconstitutionDefaults(
            vialMg: vialMg,
            waterML: standard.waterML,
            doseAmount: doseAmount,
            doseUnit: doseUnit,
            subtitle: substance.displayTitle,
        )
    }

    /// Liquid, volumetric, or injectable units/routes where a My Meds entry can
    /// benefit from the reconstitution calculator.
    static func appliesToMedication(
        unit: String,
        route: RouteOfAdministration,
        suppliedForm: SuppliedForm?,
    ) -> Bool {
        if suppliedForm == .lyophilizedVial || suppliedForm == .solution {
            return true
        }
        switch route {
        case .subcutaneous, .intramuscular, .intravenous:
            return true
        default:
            break
        }
        let normalizedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let liquidUnits: Set = [
            "ml", "iu", "drops", "drop", "µl", "ul", "units", "unit",
            "mg/ml", "mcg/ml", "µg/ml",
        ]
        return liquidUnits.contains(normalizedUnit)
    }

    /// Seeds reconstitution defaults from a My Meds item, preferring its entered
    /// mg/mcg dose when present, else the resolved substance's defaults.
    @MainActor
    static func forMedication(
        name: String,
        amount: Double,
        unit: String,
        substance: Substance?,
    ) -> ReconstitutionDefaults {
        let base = substance.map { forSubstance($0) } ?? standard
        if amount > 0, let unitChoice = ReconstitutionCalculation.DoseUnitChoice.from(unit: unit) {
            return ReconstitutionDefaults(
                vialMg: base.vialMg,
                waterML: base.waterML,
                doseAmount: amount,
                doseUnit: unitChoice,
                subtitle: name,
            )
        }
        return ReconstitutionDefaults(
            vialMg: base.vialMg,
            waterML: base.waterML,
            doseAmount: base.doseAmount,
            doseUnit: base.doseUnit,
            subtitle: name,
        )
    }
}

/// Computes injection draw volume from vial strength, diluent volume, and target
/// dose. Pure arithmetic, no persistence.
struct ReconstitutionCalculatorView: View {
    typealias DoseUnitChoice = ReconstitutionCalculation.DoseUnitChoice

    @State private var vialMg: Double
    @State private var waterML: Double
    @State private var doseAmount: Double
    @State private var doseUnit: DoseUnitChoice

    init(defaultVialMg: Double?) {
        self.init(defaults: .forVialMg(defaultVialMg))
    }

    init(defaults: ReconstitutionDefaults) {
        _vialMg = State(initialValue: defaults.vialMg)
        _waterML = State(initialValue: defaults.waterML)
        _doseAmount = State(initialValue: defaults.doseAmount)
        _doseUnit = State(initialValue: defaults.doseUnit)
    }

    private var calculation: ReconstitutionCalculation {
        ReconstitutionCalculation(
            vialMg: vialMg,
            waterML: waterML,
            doseAmount: doseAmount,
            doseUnit: doseUnit,
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            inputRow(label: "Vial amount", value: $vialMg, unit: "mg")
            inputRow(label: "Diluent volume", value: $waterML, unit: "mL")

            HStack {
                Text("Target dose")
                    .font(.subheadline)
                Spacer()
                TextField("Dose", value: $doseAmount, format: .number)
                    .decimalKeyboard()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 70)
                    .accessibilityLabel(Text("Target dose"))
                Picker("Unit", selection: $doseUnit) {
                    ForEach(DoseUnitChoice.allCases) { u in
                        Text(u.label).tag(u)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }

            Divider()

            if let c = calculation.concentrationMgPerML,
               let mL = calculation.drawVolumeML,
               let units = calculation.insulinUnits {
                resultRow(label: "Concentration", value: "\(c.doseFormatted) mg/mL")
                resultRow(label: "Draw", value: "\(mL.doseFormatted) mL", emphasized: true)
                resultRow(label: "On a U-100 syringe", value: "\(units.doseFormatted) units", emphasized: true)
            } else {
                Text("Enter a vial amount, diluent volume, and target dose.")
                    .captionSecondary()
            }

            Text("Estimates only. Verify against your product and a clinician.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .padding(.vertical, Spacing.xs)
    }

    private func inputRow(label: LocalizedStringResource, value: Binding<Double>, unit: String) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            TextField("", value: value, format: .number)
                .decimalKeyboard()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 80)
                .accessibilityLabel(Text(label))
            Text(unit)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private func resultRow(label: LocalizedStringResource, value: String, emphasized: Bool = false) -> some View {
        LabeledContent {
            Text(value)
                .font(emphasized ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(emphasized ? Theme.accent : .primary)
        } label: {
            Text(label).font(.subheadline)
        }
    }
}

/// Modal host for ``ReconstitutionCalculatorView`` when launched from any
/// substance page or a My Meds liquid entry.
struct ReconstitutionCalculatorSheet: View {
    let defaults: ReconstitutionDefaults

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ReconstitutionCalculatorView(defaults: defaults)
                } header: {
                    if let subtitle = defaults.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                    }
                }
                .listRowBackground(CardBackground())
            }
            .themedPage()
            .navigationTitle("Reconstitution Calculator")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                }
            }
        }
    }
}
