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

    var body: some View {
        OnboardingPage(Text(verbatim: setup.title), subtitle: setup.choice.detail(for: setup.kind).map { Text(verbatim: $0) }) {
            SetupAmountCard(setup: setup)
            SetupScheduleCard(setup: setup)
            if setup.rhythm != .asNeeded {
                SetupReminderCard(setup: setup)
            }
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
    }

    /// Asking the system for permission can take a while, so a second tap
    /// during it does nothing.
    private func save(reminding: Bool) {
        guard !setup.isSaving else { return }
        Task(name: "Save the first medication") {
            await setup.save(reminding: reminding, in: modelContext)
            flow.finish()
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
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = IconSize.touchTarget

    var body: some View {
        OnboardingCard {
            if !setup.strengths.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Which strength?")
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
