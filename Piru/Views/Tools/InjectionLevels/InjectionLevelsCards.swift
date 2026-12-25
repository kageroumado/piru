import SwiftData
import SwiftUI

// MARK: - Lab calibration

/// The user's lab results for one analyte, the calibration chip, and the add button,
/// shared by the Injection Levels tool and the Hormone Levels insight. Each screen
/// supplies its own calibration controls below the divider.
struct LabCalibrationCard<Controls: View>: View {
    let analyte: Analyte
    let labs: [LabMeasurement]
    let onAdd: () -> Void
    let onToggleExclude: (LabMeasurement) -> Void
    let onDelete: (LabMeasurement) -> Void
    @ViewBuilder let controls: Controls

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack {
                Text("Lab calibration")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                calibrationChip
            }

            if labs.isEmpty {
                Text("Add a blood test to calibrate the curve to your results and narrow the estimate range.")
                    .captionSecondary()
            } else {
                ForEach(labs) { lab in
                    labRow(lab)
                }
            }

            Button(action: onAdd) {
                Label("Add lab result", systemImage: "plus.circle")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.small)

            Divider()
            controls
        }
        .padding()
        .themeCard()
    }

    private var calibrationChip: some View {
        let count = labs.filter { !$0.excludedFromCalibration }.count
        let label = count == 0
            ? String(localized: "Uncalibrated")
            : count == 1 ? String(localized: "1 result") : String(localized: "Calibrated · \(count) results")
        return Text(label)
            .font(.caption2.weight(.semibold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xxs)
            .background(
                (count == 0 ? Theme.secondaryLabel : Theme.accent).opacity(Theme.Opacity.tint),
                in: Capsule(),
            )
            .foregroundStyle(count == 0 ? Theme.secondaryLabel : Theme.accent)
    }

    private func labRow(_ lab: LabMeasurement) -> some View {
        LabResultRow(
            date: lab.date,
            value: analyte.fromCanonical(lab.value, to: lab.inputUnit),
            unit: lab.inputUnit,
            onDelete: { onDelete(lab) },
        ) {
            Button {
                onToggleExclude(lab)
            } label: {
                Image(systemName: lab.excludedFromCalibration ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(lab.excludedFromCalibration ? Theme.secondaryLabel : Theme.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lab.excludedFromCalibration ? Text("Excluded from calibration") : Text("Included in calibration"))
        }
    }
}

// MARK: - Lab result row

/// One lab result in a card: its date and value, an optional trailing control,
/// and Delete in its context menu. Every lab result Piru lists, calibration or
/// companion, is a row of this kind, so each one is removed the same way.
struct LabResultRow<Accessory: View>: View {
    let date: Date
    let value: Double
    let unit: String
    let onDelete: () -> Void
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(date, format: .dateTime.year().month(.abbreviated).day())
                    .font(.subheadline)
                Text("\(value.formatted(.number.precision(.fractionLength(1)))) \(unit)")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Spacer()
            accessory
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(.rect)
        // A context menu, never .swipeActions: these rows sit in a card's stack,
        // and a swipe action reaches only List rows, on every platform.
        .contextMenu {
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        }
    }
}

extension LabResultRow where Accessory == EmptyView {
    init(date: Date, value: Double, unit: String, onDelete: @escaping () -> Void) {
        self.init(date: date, value: value, unit: unit, onDelete: onDelete) { EmptyView() }
    }
}

// MARK: - Personal calibration control

/// The amplitude "run high / run low" knob and its lab-driven state. When the user
/// has labs and auto-calibration is on, the fit owns the amplitude and this shows it
/// read-only (plus a note when the shape — the terminal rate — was fitted too); with
/// no labs or auto off, it's a hand-set multiplier. Never a target: it scales the
/// estimate to the person, it doesn't recommend a level.
struct CalibrationControl<Model: DepotCalibrating>: View {
    @Bindable var model: Model

    private var multiplierText: String {
        "×\(model.effectiveMultiplier.formatted(.number.precision(.fractionLength(2))))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text("Personal calibration")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                Spacer()
                Text(multiplierText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(model.isLabDriven ? Theme.accent : Theme.secondaryLabel)
            }

            if model.hasLabs {
                Toggle(isOn: $model.autoCalibrateFromLabs) {
                    Text("Use my lab results")
                        .font(.subheadline)
                }
                .tint(Theme.accent)
            }

            if model.isLabDriven {
                if let cal = model.calibration, cal.didFitRate {
                    Text("Height and shape fit to your results. Terminal release \(ratePhrase(cal.k1Scale)).")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                } else {
                    Text("Height fit to your result. A second test on another day fits the shape too.")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                if model.calibrationMeasurementCount >= 2 {
                    Toggle(isOn: $model.fitRates) {
                        Text("Fit shape as well as height")
                            .font(.subheadline)
                    }
                    .tint(Theme.accent)
                }
            } else {
                Slider(value: $model.personalMultiplier, in: 0.3 ... 3.0, step: 0.05)
                    .tint(Theme.accent)
                    .accessibilityLabel(Text("Personal calibration"))
                    .accessibilityValue(Text(verbatim: multiplierText))
                Text("Adjust if your levels tend to be higher or lower than average. Adding a blood test replaces this manual adjustment.")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }

    /// A fully-formed comparative — "1.30× faster than average" — so it folds into
    /// "…Terminal release %@." as one localizable unit. A String (not Text) so it
    /// interpolates as a single `%@` catalog placeholder.
    private func ratePhrase(_ k1Scale: Double) -> String {
        // k1 larger → faster terminal release/decay; smaller → slower.
        let factor = (k1Scale >= 1 ? k1Scale : 1 / k1Scale).formatted(.number.precision(.fractionLength(2)))
        return k1Scale >= 1
            ? String(localized: "\(factor)× faster than average")
            : String(localized: "\(factor)× slower than average")
    }
}

// MARK: - Reference lines

struct ReferenceLinesEditor<Model: DepotCalibrating>: View {
    @Bindable var model: Model
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Reference lines")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
            HStack(spacing: Spacing.xl) {
                field(String(localized: "Low line"), value: $model.referenceLow)
                field(String(localized: "High line"), value: $model.referenceHigh)
            }
            Text("Your own lines. Piru sets no target.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private func field(_ label: String, value: Binding<Double?>) -> some View {
        HStack(spacing: 0) {
            TextField(label, value: value, format: .number)
                .decimalKeyboard()
                .padding(Spacing.md)
            Text(unit)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.trailing, Spacing.md)
        }
        .background(Theme.inputBackground, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.input))
    }
}

// MARK: - Provenance

/// The "Sources" card: where each ester's release parameters come from, the assay
/// caveat, and the analyte's own sources. Shared by the Injection Levels tool and the
/// Hormone Levels insight.
struct DepotProvenanceCard: View {
    /// How the esters are listed.
    enum Layout {
        /// One ester: its confidence in the header, its provenance unlabeled, and the
        /// route note for estradiol.
        case single
        /// Every logged ester, each under its own label.
        case perEster
    }

    let analyte: Analyte
    let esters: [EsterPKRecord]
    let layout: Layout

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text("Sources")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryLabel)
                if layout == .single, let ester = esters.first {
                    Spacer()
                    confidenceBadge(ester)
                }
            }
            switch layout {
            case .single:
                ForEach(esters) { ester in
                    Text(ester.provenance)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            case .perEster:
                ForEach(esters) { ester in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(ester.label)
                            .font(.caption.weight(.semibold))
                        Text(ester.provenance)
                            .font(.caption2)
                            .foregroundStyle(Theme.secondaryLabel)
                    }
                }
            }
            Text("Older studies used radioimmunoassay; modern LC-MS/MS reads lower. Calibrating to your own results absorbs the difference.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
            analyteSources
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .themeCard()
    }

    @ViewBuilder
    private var analyteSources: some View {
        switch analyte {
        case .estradiol:
            if layout == .single {
                Text("Subcutaneous and intramuscular reach similar levels (196 vs 190 pg/mL head-to-head), so one curve serves both (Herndon 2023; Misakian 2025).")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryLabel)
            }
            Link(destination: URL(string: "https://github.com/WHSAH/estrannaise.js")!) {
                Text("Parameters from estrannaise.js (MIT), checked against the literature")
                    .font(.caption2)
            }
            .tint(Theme.accent)
            Link(destination: URL(string: "https://diyhrt.info/transfem/dosing/")!) {
                Text("More on injectable estradiol dosing (diyhrt.info)")
                    .font(.caption2)
            }
            .tint(Theme.accent)
        case .testosterone:
            Text("Testosterone ester curves are fit from label and primary-literature half-lives. There is no community PK simulator for them, so the band stays wide until your lab results calibrate the model.")
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
    }

    private func confidenceBadge(_ ester: EsterPKRecord) -> some View {
        let label = switch ester.confidence {
        case "high": String(localized: "High confidence")
        case "medium": String(localized: "Medium confidence")
        default: String(localized: "Low confidence")
        }
        return Text(label)
            .font(.caption2.weight(.semibold))
            .textCase(CapsuleChipSize.compact.wordCase)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xxs)
            .background(Theme.accent.opacity(Theme.Opacity.tint), in: skinChipShape())
            .foregroundStyle(Theme.accent)
    }
}

// MARK: - Add lab sheet

struct AddLabResultSheet: View {
    @Environment(\.dismiss) private var dismiss
    let analyte: Analyte
    let ester: EsterPKRecord?
    let onSave: (LabMeasurement) -> Void

    @State private var date = Date.now
    @State private var value: Double?
    @State private var unit: String

    init(analyte: Analyte, ester: EsterPKRecord?, onSave: @escaping (LabMeasurement) -> Void) {
        self.analyte = analyte
        self.ester = ester
        self.onSave = onSave
        _unit = State(initialValue: analyte.canonicalUnit)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Draw date", selection: $date, displayedComponents: [.date])
                    HStack {
                        TextField("Serum level", value: $value, format: .number)
                            .decimalKeyboard()
                        Picker("Unit", selection: $unit) {
                            ForEach(analyte.acceptedUnits, id: \.self) { u in Text(u).tag(u) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                } footer: {
                    Text("Enter it in your lab's unit. Stored in \(analyte.canonicalUnit).")
                }
            }
            .navigationTitle(Text("Add lab result"))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { save() }
                        .disabled((value ?? 0) <= 0)
                }
            }
        }
    }

    private func save() {
        guard let raw = value, raw > 0 else { return }
        let canonical = analyte.toCanonical(raw, from: unit)
        onSave(LabMeasurement(
            date: date, analyteKey: analyte.key, value: canonical,
            inputUnit: unit, esterID: ester?.esterID,
        ))
        dismiss()
    }
}
