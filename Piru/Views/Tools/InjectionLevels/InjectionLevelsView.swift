import Charts
import SwiftData
import SwiftUI

/// Tools-tab screen projecting serum hormone levels from injectable ester doses,
/// calibrated to the user's own lab results.
/// Reachable via `PushRoute.tool(.injectionLevels)`.
///
/// Log-first: it reads qualifying IM/SC estradiol/testosterone doses from the dose
/// log and draws immediately, falling back to a manual schedule when the log has
/// none. It predicts a concentration — never a dose or a level to aim for.
struct InjectionLevelsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DoseEntry.timestamp) private var doseEntries: [DoseEntry]
    @Query(sort: \LabMeasurement.date) private var labs: [LabMeasurement]

    @State private var model = InjectionLevelsModel()
    @State private var showingAddLab = false

    // Durable calibration preferences, mirrored into the model each session (the
    // model is the live source during a session; these persist it across launches).
    @AppStorage(InjectionLevelsModel.StorageKey.personalMultiplier) private var storedMultiplier = 1.0
    @AppStorage(InjectionLevelsModel.StorageKey.autoCalibrate) private var storedAutoCalibrate = true
    @AppStorage(InjectionLevelsModel.StorageKey.fitRates) private var storedFitRates = true
    /// Vial strength for mL-logged injections, per analyte (`0` = unset).
    @AppStorage(InjectionLevelsModel.StorageKey.volumeConcentration(.estradiol)) private var storedEstradiolConcentration = 0.0
    @AppStorage(InjectionLevelsModel.StorageKey.volumeConcentration(.testosterone)) private var storedTestosteroneConcentration = 0.0

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if model.availableEsters.isEmpty {
                    InjectionLevelsNoDataCard()
                } else {
                    InjectionLevelsInputSection(model: model)

                    if let result = model.result, let ester = model.selectedEster {
                        DepotCurveCard(
                            model: model,
                            result: result,
                            analyte: model.analyte,
                            referenceLow: model.referenceLow,
                            referenceHigh: model.referenceHigh,
                        )
                        InjectionLevelsMetricsCard(result: result, analyte: model.analyte)
                        LabCalibrationCard(
                            analyte: model.analyte, labs: analyteLabs,
                            onAdd: { showingAddLab = true },
                            onToggleExclude: toggleExclude, onDelete: deleteLab,
                        ) {
                            CalibrationControl(model: model)
                            ReferenceLinesEditor(model: model, unit: model.analyte.canonicalUnit)
                        }
                        DepotProvenanceCard(analyte: model.analyte, esters: [ester], layout: .single)
                    }
                    InjectionLevelsExplanationCard()
                }
            }
            .padding()
        }
        .skinBackdrop()
        .task {
            await SubstanceStore.shared.ensureAllLoaded()
            model.personalMultiplier = storedMultiplier
            model.autoCalibrateFromLabs = storedAutoCalibrate
            model.fitRates = storedFitRates
            model.volumeConcentrationMgPerML = storedConcentration
            model.selectDefaultsIfNeeded()
            syncAndRefresh()
        }
        .onChange(of: model.recomputeKey) { model.refresh() }
        .onChange(of: model.analyte) {
            model.volumeConcentrationMgPerML = storedConcentration
            model.selectDefaultsIfNeeded()
            syncAndRefresh()
        }
        .onChange(of: model.volumeConcentrationMgPerML) {
            storedConcentration = model.volumeConcentrationMgPerML
            syncAndRefresh()
        }
        .onChange(of: DoseLogService.shared.shownRevision) { syncAndRefresh() }
        .onChange(of: labs.count) { syncAndRefresh() }
        .onChange(of: model.personalMultiplier) { storedMultiplier = model.personalMultiplier }
        .onChange(of: model.autoCalibrateFromLabs) { storedAutoCalibrate = model.autoCalibrateFromLabs }
        .onChange(of: model.fitRates) { storedFitRates = model.fitRates }
        .sheet(isPresented: $showingAddLab) {
            AddLabResultSheet(analyte: model.analyte, ester: model.selectedEster) { measurement in
                modelContext.insert(measurement)
                try? modelContext.save()
                syncAndRefresh()
            }
        }
    }

    // MARK: - Sync

    private var analyteLabs: [LabMeasurement] {
        labs.filter { $0.analyteKey == model.analyte.key }
    }

    /// The persisted vial concentration for the active analyte; `nil` when unset.
    private var storedConcentration: Double? {
        get {
            let stored = switch model.analyte {
            case .estradiol: storedEstradiolConcentration
            case .testosterone: storedTestosteroneConcentration
            }
            return stored > 0 ? stored : nil
        }
        nonmutating set {
            switch model.analyte {
            case .estradiol: storedEstradiolConcentration = newValue ?? 0
            case .testosterone: storedTestosteroneConcentration = newValue ?? 0
            }
        }
    }

    private func syncAndRefresh() {
        let log = HormoneLevelsLog.injections(
            from: doseEntries, analyte: model.analyte,
            volumeConcentrationMgPerML: model.volumeConcentrationMgPerML,
        )
        let measurements = analyteLabs
            .filter { !$0.excludedFromCalibration }
            .map { DepotCalibration.Measurement(date: $0.date, value: $0.value) }
        let preferred = HormoneLevelsLog.dominantEsterID(from: doseEntries, analyte: model.analyte)
        model.sync(
            injections: log.injections,
            volumeLoggedCount: log.volumeLoggedCount,
            suggestedConcentration: log.latestLoggedConcentration,
            measurements: measurements,
            preferredEsterID: preferred,
        )
        model.selectDefaultsIfNeeded()
        model.refresh()
    }

    private func toggleExclude(_ lab: LabMeasurement) {
        lab.excludedFromCalibration.toggle()
        try? modelContext.save()
        syncAndRefresh()
    }

    private func deleteLab(_ lab: LabMeasurement) {
        modelContext.delete(lab)
        try? modelContext.save()
        syncAndRefresh()
    }
}

// MARK: - Input

private struct InjectionLevelsInputSection: View {
    @Bindable var model: InjectionLevelsModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            let analytes = analytes
            if model.availableEsters.count > 0, analytes.count > 1 {
                Picker("Hormone", selection: $model.analyte) {
                    ForEach(analytes) { a in Text(a.displayName).tag(a) }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Ester")
                    .captionSecondary()
                Picker("Ester", selection: $model.selectedEsterID) {
                    ForEach(model.availableEsters) { ester in
                        Text(ester.label).tag(Optional(ester.esterID))
                    }
                }
                .pickerStyle(.segmented)
            }

            if model.volumeLoggedInjectionCount > 0 {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    labeledField(String(localized: "Vial concentration"), value: $model.volumeConcentrationMgPerML, unit: "mg/mL")
                    if model.volumeConcentrationMgPerML ?? 0 > 0 {
                        Text("\(model.volumeLoggedInjectionCount) mL injections converted at this strength")
                            .captionSecondary()
                    } else {
                        Text("\(model.volumeLoggedInjectionCount) injections are in mL. Enter the vial strength to include them.")
                            .captionSecondary()
                    }
                }
            }

            if model.hasLogHistory {
                Picker("Source", selection: $model.useLogHistory) {
                    Text("From your log").tag(true)
                    Text("Manual schedule").tag(false)
                }
                .pickerStyle(.segmented)
            }

            if model.useLogHistory, model.hasLogHistory {
                Text("\(model.loggedInjections.count) injections from your log")
                    .captionSecondary()
            } else {
                HStack(spacing: Spacing.xl) {
                    labeledField(String(localized: "Dose"), value: $model.doseMg, unit: "mg")
                    labeledField(String(localized: "Every"), value: $model.intervalDays, unit: String(localized: "days"))
                }
                if model.hasLogHistory {
                    Toggle(isOn: $model.startFromLog) {
                        Text("Start from your log")
                            .font(.subheadline)
                    }
                    .tint(Theme.accent)
                }
                if model.continuesFromLog {
                    Text("Starts at today's level from your log. Next dose one interval after your last.")
                        .captionSecondary()
                } else {
                    labeledField(String(localized: "Starting level"), placeholder: String(localized: "Optional"), value: $model.startingLevel, unit: model.analyte.canonicalUnit)
                    Text("Optional baseline serum level. Assumes first dose today.")
                        .captionSecondary()
                }
            }
        }
        .padding()
        .themeCard()
    }

    private var analytes: [Analyte] {
        let withEsterData = SubstanceStore.shared.analytesWithEsterData()
        return Analyte.allCases.filter { withEsterData.contains($0.key) }
    }

    private func labeledField(_ label: String, placeholder: String? = nil, value: Binding<Double?>, unit: String) -> some View {
        VStack(alignment: .leading) {
            Text(label).captionSecondary()
            HStack(spacing: 0) {
                TextField(placeholder ?? label, value: value, format: .number)
                    .accessibilityLabel(Text(label))
                    .decimalKeyboard()
                    .padding(Spacing.md)
                Divider().frame(height: 20)
                Text(unit)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(Spacing.md)
            }
            .background(Theme.inputBackground, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.input))
        }
    }
}

// MARK: - Metrics

struct InjectionLevelsMetricsCard: View {
    let result: DepotCurveResult
    let analyte: Analyte

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Spacing.xl) {
            metricTile(
                key: String(localized: "Estimated trough"),
                value: format(result.trough),
                sub: String(localized: "\(format(result.troughLow))–\(format(result.troughHigh)) \(analyte.canonicalUnit)"),
            )
            metricTile(
                key: String(localized: "Estimated peak"),
                value: format(result.peak),
                sub: String(localized: "\(format(result.peakLow))–\(format(result.peakHigh)) \(analyte.canonicalUnit)"),
            )
            if let tir = result.timeInRange {
                metricTile(
                    key: String(localized: "Time in range"),
                    value: "\(Int((tir * 100).rounded()))%",
                    sub: String(localized: "of the cycle, between your lines"),
                )
            }
        }
        .padding()
        .themeCard()
    }

    private func format(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(v < 10 ? 1 : 0)))
    }

    private func metricTile(key: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(key)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.secondaryLabel)
                .textCase(.uppercase)
            Text(value)
                .font(.piru(.title2, design: .rounded, weight: .bold))
            Text(sub)
                .font(.caption2)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.xl)
        .background(Theme.inputBackground, in: RoundedRectangle(cornerRadius: Theme.CornerRadius.medium))
    }
}

// MARK: - Explanation / no-data

private struct InjectionLevelsExplanationCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("An injected ester releases slowly from the oil depot, splits into the free hormone, and clears. The curve models that from your doses.")
                .captionSecondary()
            Text("This model estimates hormone levels and never suggests a dose or target. Your lab results fit the model to your measurements, which does not establish accuracy between blood draws.")
                .captionSecondary()
            Text("Levels vary widely between people, so an uncalibrated curve is a rough estimate, not a lab measurement. One blood test fits the height; two on different days fit the shape as well. Retest after any change in dose, ester, interval, or site.")
                .captionSecondary()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .themeCard()
    }
}

private struct InjectionLevelsNoDataCard: View {
    var body: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "syringe")
                .font(.title2)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            Text("No injectable ester data is available.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .themeCard()
    }
}
