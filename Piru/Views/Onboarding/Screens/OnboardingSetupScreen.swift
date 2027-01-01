import SwiftData
import SwiftUI

/// One medication's strength, times and reminder on one screen. Switching to
/// "When needed" hands off to the normal quick log with the chosen substance
/// and strength pre-filled.
struct OnboardingSetupScreen: View {
    let choice: MedicationChoice
    let kind: LogKind
    @State private var setup: MedicationSetup?

    var body: some View {
        Group {
            if let setup {
                MedicationSetupForm(setup: setup)
            } else {
                Color.clear.skinBackdrop()
            }
        }
        .onAppear {
            if setup == nil { setup = MedicationSetup(choice: choice, kind: kind, region: .firstRunRegion) }
        }
    }
}

private struct MedicationSetupForm: View {
    @Environment(OnboardingFlow.self) private var flow
    @Environment(\.modelContext) private var modelContext
    @Bindable var setup: MedicationSetup
    @State private var scanning = false

    private var canScanStrength: Bool {
        LabelScannerSupport.isAvailable && setup.kind != .hormones && setup.choice.scannedAmount == nil
    }

    var body: some View {
        OnboardingPage(Text(verbatim: setup.title), subtitle: setup.choice.detail(for: setup.kind).map { Text(verbatim: $0) }) {
            SetupAmountCard(setup: setup, onScan: canScanStrength ? { scanning = true } : nil)
            SetupScheduleCard(setup: setup)
            if setup.rhythm != .asNeeded {
                SetupReminderCard(setup: setup)
            }
            SetupBodyOptionsCard(includesAlcohol: flow.selectedKinds.contains(.drinks))
        } footer: {
            if setup.rhythm == .asNeeded {
                GlassPillButton(title: "Log") {
                    flow.finish(landing: .quickLog(
                        substance: setup.choice.substance,
                        productName: setup.choice.productName,
                        route: setup.route == .oral ? nil : setup.route,
                        unit: setup.unit,
                        amount: setup.amount,
                    ))
                }
            } else {
                GlassPillButton(title: setup.missingAmountTitle ?? setup.remindTitle) { save(reminding: true) }
                    .disabled(setup.amount == nil)
                OnboardingLinkButton(title: "Save Without Reminder") { save(reminding: false) }
                    .disabled(setup.amount == nil)
            }
        }
        .dismissesKeyboardOnTap()
        #if os(iOS)
            .fullScreenCover(isPresented: $scanning) {
                LabelScannerView(
                    onResolved: { drug in
                        setup.applyScanned(strength: drug.strength, unit: drug.unit)
                    },
                    onSearch: { _ in },
                )
            }
        #endif
    }

    /// The med is saved and the first run ends at once; the permission prompt,
    /// which can take a while to appear, follows over the journal.
    private func save(reminding: Bool) {
        guard let syncID = setup.save(in: modelContext) else { return }
        flow.finish()
        guard reminding else { return }
        let context = modelContext
        Task(name: "Turn on the first medication's reminder") {
            await MedicationSetup.turnOnReminder(forMed: syncID, in: context)
        }
    }
}

private extension MedicationSetup {
    /// What the button waits for, while there is no amount to save.
    var missingAmountTitle: LocalizedStringResource? {
        guard amount == nil else { return nil }
        return isTyping || strengths.isEmpty ? "Enter Amount" : "Choose a Strength"
    }

    var remindTitle: LocalizedStringResource {
        guard rhythm == .daily else { return "Remind Me on Dose Days" }
        let times = sortedTimes.map(ClockTime.text)
        return switch times.count {
        case 1: "Remind Me at \(times[0])"
        case 2: "Remind Me at \(times[0]) and \(times[1])"
        default: "Remind Me \(times.count) Times a Day"
        }
    }
}

// MARK: - Amount

/// The strengths on the box as chips, and a field for any other amount.
private struct SetupAmountCard: View {
    let setup: MedicationSetup
    var onScan: (() -> Void)?
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = IconSize.touchTarget

    var body: some View {
        OnboardingCard {
            if !setup.strengths.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Strength")
                    FlowLayout(spacing: Spacing.md) {
                        ForEach(setup.strengths, id: \.self) { strength in
                            StagedDoseValueChip(
                                title: Text(verbatim: "\(strength.doseFormatted) \(setup.unit.unitDisplay(for: strength))"),
                                isSelected: !setup.isTyping && setup.amount == strength, pillHeight: chipHeight,
                            ) { setup.pick(strength) }
                        }
                        StagedDoseValueChip(title: Text("Other"), isSelected: setup.isTyping, pillHeight: chipHeight) {
                            setup.typeAmount()
                        }
                    }
                }
                .onboardingRow(isFirst: true)
                .padding(.vertical, Spacing.xs)
            }
            if setup.isTyping {
                SetupAmountField(setup: setup, isFirst: setup.strengths.isEmpty)
            }
            if let onScan {
                Button(action: onScan) {
                    Label {
                        Text("Scan Package for Strength")
                    } icon: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .onboardingRow(isFirst: setup.strengths.isEmpty && !setup.isTyping)
                }
                .buttonStyle(PressableCardStyle(scale: 1))
            }
        }
        .sensoryFeedback(.selection, trigger: setup.amount)
    }
}

private struct SetupAmountField: View {
    @Bindable var setup: MedicationSetup
    let isFirst: Bool
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text("Dose")
            Spacer()
            TextField("Amount", text: $setup.amountText)
                .textFieldStyle(.plain)
                .decimalKeyboard()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($isFocused)
                .accessibilityLabel(Text("Amount"))
                .accessibilityIdentifier("onboarding.medication.amount")
            #if os(iOS)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") {
                            isFocused = false
                        }
                    }
                }
            #endif
            Text(verbatim: setup.unit.unitDisplay(for: setup.amount ?? 0))
                .foregroundStyle(Theme.secondaryLabel)
        }
        .onboardingRow(isFirst: isFirst)
        .onTapGesture { isFocused = true }
        // Opened by the Other chip, the field is what was asked for.
        .task { if !isFirst, setup.amountText.isEmpty { isFocused = true } }
    }
}

// MARK: - Schedule

private struct SetupScheduleCard: View {
    @Bindable var setup: MedicationSetup

    var body: some View {
        OnboardingCard {
            if setup.availableRoutes.count > 1 {
                OnboardingMenuRow(title: "Route", value: setup.route.localizedName, isFirst: true) {
                    Picker("Route", selection: $setup.route.animation(.snappy)) {
                        ForEach(setup.availableRoutes) { Text($0.localizedName).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }

            OnboardingMenuRow(
                title: "How Often",
                value: setup.rhythm.title,
                isFirst: setup.availableRoutes.count <= 1,
            ) {
                Picker("How Often", selection: $setup.rhythm.animation(.snappy)) {
                    ForEach(MedicationSetup.Rhythm.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            switch setup.rhythm {
            case .daily:
                timeRows
                if setup.times.count < MedicationSetup.maximumTimes {
                    OnboardingAddRow(title: "Add a Time") { withAnimation(.snappy) { setup.addTime() } }
                }
            case .everyDays:
                Stepper(value: $setup.intervalDays, in: DoseFrequency.intervalRange) {
                    Text("Every \(setup.intervalDays) days")
                        .monospacedDigit()
                }
                .onboardingRow()
                timeRows
            case .asNeeded:
                EmptyView()
            }
        }
    }

    private var timeRows: some View {
        ForEach(setup.times.indices, id: \.self) { index in
            SetupTimeRow(
                time: Binding(get: { setup.time(at: index) }, set: { setup.setTime($0, at: index) }),
                onRemove: setup.times.count > 1 ? { withAnimation(.snappy) { setup.removeTime(at: index) } } : nil,
            )
        }
    }
}

private struct SetupTimeRow: View {
    @Binding var time: Date
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: Spacing.md) {
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            if let onRemove {
                Button("Remove Time", systemImage: "minus.circle.fill", action: onRemove)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(width: IconSize.touchTarget, height: IconSize.touchTarget)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
                    .padding(.trailing, -OnboardingMetrics.accessoryOutset)
            }
        }
        .onboardingRow()
    }
}

// MARK: - Reminder

/// The notification as it will read, and the switch that takes the name out.
private struct SetupReminderCard: View {
    let setup: MedicationSetup
    @State private var privacy = PrivacyStore.shared

    var body: some View {
        let reminder = privacy.hidesDetails
            ? (title: NotificationDisclosure.hiddenTitle, message: NotificationDisclosure.hiddenBody)
            : setup.reminder(hidingName: privacy.hidesReminderNames)
        VStack(alignment: .leading, spacing: Spacing.md) {
            OnboardingCard {
                ReminderPreview(title: reminder.title, message: reminder.message, time: setup.firstTimeLabel)
                    .onboardingRow(isFirst: true)
                HideReminderNamesToggle { Text("Hide Substance Name") }
                    .onboardingRow()
            }
            .animation(.snappy, value: privacy.hidesReminderNames)
            Text("Piru only sends reminders you set.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
                .padding(.horizontal, Spacing.xs)
        }
    }
}

// MARK: - Optional Body & Health Hooks

/// Optional Apple Health (HR/BP/weight) and ALDH2 alcohol-flush toggles, shown
/// without turning setup into a separate questionnaire screen.
private struct SetupBodyOptionsCard: View {
    let includesAlcohol: Bool

    @State private var profile = UserProfileStore.shared
    @State private var vitals = HealthKitVitals.shared
    @State private var isConnecting = false
    @AppStorage(.showSessionVitals) private var showSessionVitals

    private var hasRows: Bool {
        vitals.isAvailable || includesAlcohol
    }

    var body: some View {
        if hasRows {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Optional")
                    .sectionHeader()
                    .padding(.horizontal, Spacing.xs)
                OnboardingCard {
                    if vitals.isAvailable {
                        Toggle(isOn: healthBinding) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("Show heart data on sessions")
                                Text("Reads heart rate, blood pressure, and weight from Apple Health.")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(Theme.accent)
                        .disabled(isConnecting)
                        .onboardingRow(isFirst: true)
                    }
                    if includesAlcohol {
                        Toggle(isOn: Binding(
                            get: { profile.aldh2Deficient },
                            set: { profile.setALDH2Deficient($0) },
                        )) {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text("I get the alcohol flush")
                                Text("Shows acetaldehyde buildup on alcohol entries.")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(Theme.accent)
                        .onboardingRow(isFirst: !vitals.isAvailable)
                    }
                }
            }
        }
    }

    private var healthBinding: Binding<Bool> {
        Binding(
            get: { showSessionVitals },
            set: { enabled in
                guard enabled else {
                    showSessionVitals = false
                    return
                }
                guard !isConnecting else { return }
                isConnecting = true
                Task(name: "Connect Apple Health from onboarding") {
                    await vitals.requestFullAccess()
                    _ = await HealthKitBodyMass.shared.syncLatest()
                    _ = await vitals.syncHabitualSleepSchedule()
                    showSessionVitals = true
                    isConnecting = false
                }
            },
        )
    }
}
