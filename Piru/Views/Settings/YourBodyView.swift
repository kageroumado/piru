import SwiftUI

/// Settings ▸ Your Body: what Piru knows about the person's body, and what it reads from Apple
/// Health. Weight lives in a **single** editable row (nudge it inline, or pull it from Health);
/// the metabolism flags say what each one changes; the Apple Health section owns the one combined
/// connect action, and the heart-data toggle sits under it. Health hands Piru weight + HR + BP
/// through a single system sheet, so there is exactly one authorization prompt here — never a
/// separate weight-vs-vitals flow.
struct YourBodyView: View {
    @State private var profile = UserProfileStore.shared
    @State private var bodyMass = HealthKitBodyMass.shared
    @State private var vitals = HealthKitVitals.shared
    @AppStorage(HealthKitVitals.overlayKey, store: HealthKitVitals.settingsStore)
    private var showSessionVitals = false

    @State private var weightKg: Double = UserProfileStore.shared.weightKg ?? UserProfileStore.defaultWeightKg
    /// Suppresses the "user edited → save as manual" side effect when *we* set the
    /// weight (a Health sync or a reset), so a pulled value keeps its provenance.
    @State private var isProgrammaticWeightChange = false
    @State private var isConnecting = false
    /// Whether "Connect" would still surface a prompt. Once everything grantable is
    /// answered, the row is hidden — tapping it would only flash an empty sheet.
    /// Nil until the first async status check resolves, so the row doesn't flicker.
    @State private var connectWouldPrompt: Bool?

    var body: some View {
        Form {
            weightSection
            sleepSection
            metabolismSection
            if vitals.isAvailable {
                if connectWouldPrompt == true { connectSection }
                overlaySection
            } else {
                unavailableSection
            }
        }
        .themedPage()
        .navigationTitle("Your Body")
        .inlineNavigationTitle()
        .task { connectWouldPrompt = await vitals.connectWouldPrompt() }
    }

    // MARK: - Sleep (usual bedtime)

    private var bedtimeDateBinding: Binding<Date> {
        Binding(
            get: {
                let calendar = Calendar.current
                let start = calendar.startOfDay(for: Date.now)
                let minutes = profile.effectiveBedtimeMinutes
                return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start)
                    ?? start.addingTimeInterval(Double(minutes) * 60)
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let total = (comps.hour ?? 23) * 60 + (comps.minute ?? 0)
                profile.setBedtimeMinutes(min(max(total, 0), 1_439))
            },
        )
    }

    private var sleepSection: some View {
        Section {
            DatePicker(
                selection: bedtimeDateBinding,
                displayedComponents: .hourAndMinute,
            ) {
                Label("Usual bedtime", systemImage: "moon.stars")
            }
            .tint(Theme.accent)

            if profile.bedtimeMinutes != nil {
                Button {
                    profile.setBedtimeMinutes(nil)
                } label: {
                    let defaultTime = CaffeineBedtimeEstimate.formatClockMinutes(UserProfileStore.defaultBedtimeMinutes)
                    Text("Use default (\(defaultTime))")
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        } header: {
            Text("Sleep")
        } footer: {
            Text("Used to estimate caffeine remaining at bedtime.")
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Weight (one row: shows the value, edits it, no separate status/manual sections)

    private var weightSection: some View {
        Section {
            BodyWeightStepper(weightKg: $weightKg)
                .onChange(of: weightKg) { _, newValue in
                    if isProgrammaticWeightChange {
                        isProgrammaticWeightChange = false
                        return
                    }
                    profile.setManualWeight(newValue)
                }
            if profile.weightKg != nil {
                Button(action: useAverageWeight) {
                    Text("Use the average (\(UserProfileStore.defaultWeight.bodyWeightFormatted))")
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
        } header: {
            Text("Your Weight")
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Metabolism

    private var metabolismSection: some View {
        Section {
            GrapefruitRow(isOn: Binding(
                get: { profile.grapefruitLoggingEnabled },
                set: { profile.setGrapefruitLoggingEnabled($0) },
            ))
            AlcoholFlushRow(isOn: Binding(
                get: { profile.aldh2Deficient },
                set: { profile.setALDH2Deficient($0) },
            ))
            ForEach(PharmacogeneticEnzyme.allCases) { enzyme in
                MetabolizerStatusRow(
                    enzyme: enzyme,
                    selection: Binding(
                        get: { profile.metabolizerStatus(for: enzyme) },
                        set: { profile.setMetabolizerStatus($0, for: enzyme) },
                    ),
                )
            }
        } header: {
            Text("Metabolism")
        } footer: {
            Text("Metabolizer status highlights matching pharmacogenetic notes on substance pages. Modeled curves remain unchanged.")
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Apple Health (access) — only while there's still something to grant

    private var connectSection: some View {
        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                    Spacer()
                    if isConnecting { ProgressView() }
                }
            }
            .disabled(isConnecting)
            .accessibilityValue(isConnecting ? Text("Connecting…") : Text(verbatim: ""))
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Shows your body weight, heart rate, blood pressure and workouts from Health alongside your journal. Change what Piru can see in the Health app's settings.")
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Heart data (the session overlay)

    private var overlaySection: some View {
        Section {
            Toggle(isOn: $showSessionVitals) {
                Label("Show heart data on sessions", systemImage: "waveform.path.ecg")
            }
            .tint(Theme.accent)
            .onChange(of: showSessionVitals) { _, isOn in
                // Only prompt if there's actually something undetermined to grant;
                // otherwise just flip the overlay on (no empty-sheet flash).
                if isOn, !isConnecting, connectWouldPrompt == true { Task { await connect() } }
            }
        } header: {
            Text("Heart Data")
        } footer: {
            Text("Shows your heart rate and blood pressure on each session's timeline. If something didn't connect (blood pressure especially, which iOS doesn't always prompt for), open **Settings ▸ Privacy & Security ▸ Health ▸ Piru** and turn it on there.")
        }
        .listRowBackground(CardBackground())
    }

    private var unavailableSection: some View {
        Section {
            Text("Apple Health isn't available on this device.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .listRowBackground(CardBackground())
    }

    // MARK: - Actions

    /// The one combined flow: a single Health sheet covering weight + heart rate +
    /// blood pressure, the overlay switched on, then a silent weight read.
    private func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        await HealthKitVitals.shared.requestFullAccess()
        showSessionVitals = true
        let result = await bodyMass.syncLatest()
        connectWouldPrompt = await vitals.connectWouldPrompt()
        isConnecting = false
        if case let .updated(kg) = result { setWeightProgrammatically(kg) }
    }

    /// Revert to the population-average default (not a personal estimate — just the
    /// fallback Piru uses when no weight is set).
    private func useAverageWeight() {
        profile.clearWeight()
        setWeightProgrammatically(UserProfileStore.defaultWeightKg)
    }

    /// Set the stepper's value without it counting as a manual edit (so a Health
    /// sync or reset doesn't flip the source to `.manual`).
    private func setWeightProgrammatically(_ kg: Double) {
        guard weightKg != kg else { return }
        isProgrammaticWeightChange = true
        weightKg = kg
    }
}

// MARK: - Metabolism rows

private struct GrapefruitRow: View {
    @Binding var isOn: Bool
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 18

    var body: some View {
        Toggle(isOn: $isOn) {
            CaptionedRowLabel(
                title: "Grapefruit dose logging",
                caption: Text("Adds a per-dose grapefruit toggle for substances metabolized via CYP3A4, whose breakdown grapefruit slows."),
            ) {
                GrapefruitIcon()
                    .frame(width: iconSize, height: iconSize)
            }
        }
        .tint(Theme.accent)
    }
}

private struct AlcoholFlushRow: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            CaptionedRowLabel(
                title: "I get the alcohol flush",
                systemImage: "wineglass",
                caption: Text("Shows acetaldehyde buildup on alcohol entries. The ALDH2 variant slows its clearance, causing flushing."),
            )
        }
        .tint(Theme.accent)
    }
}

private struct MetabolizerStatusRow: View {
    let enzyme: PharmacogeneticEnzyme
    @Binding var selection: MetabolizerStatus?

    var body: some View {
        Picker(selection: $selection) {
            Text("Not set").tag(MetabolizerStatus?.none)
            ForEach(MetabolizerStatus.allCases) { status in
                Text(status.displayName).tag(MetabolizerStatus?.some(status))
            }
        } label: {
            Label {
                Text(verbatim: enzyme.rawValue)
                    .font(.body.monospaced())
            } icon: {
                Image(systemName: "atom")
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

#Preview {
    NavigationStack { YourBodyView() }
}
