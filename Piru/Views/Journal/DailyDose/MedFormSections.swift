import SwiftUI

// The med form's own sections (``MedFormView``), each bound to the draft.

/// One substance or a compound of several, and solid or liquid. Anything but
/// a single solid substance is saved as a product.
struct MedFormKindSection: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        Section {
            Picker("Kind", selection: $draft.isCompounded.animation()) {
                Text("Single compound").tag(false)
                Text("Compounded").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Picker("Form", selection: $draft.isLiquid.animation()) {
                Text("Solid").tag(false)
                Text("Liquid").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } footer: {
            if draft.isCompounded {
                Text("Logged as one item: one tap records every component.")
            } else if draft.isLiquid {
                Text("Measured by volume or weight: enter concentration per unit, then log how much you took.")
            }
        }
    }
}

/// The substance field.
struct MedFormSubstanceSection: View {
    @Bindable var draft: MedFormDraft

    var body: some View {
        Section("Med") {
            SubstanceSearchField(text: $draft.substance, keepsMatchedName: true) { selected, product in
                draft.select(selected, product: product)
            } onCustom: {
                draft.useCustomSubstance()
            }
        }
    }
}

/// Amount, unit, route and ester, plus the reconstitution calculator for a
/// peptide supplied as powder.
struct MedFormDosageSection: View {
    @Bindable var draft: MedFormDraft
    let onShowReconstitution: () -> Void

    var body: some View {
        Section {
            HStack {
                TextField("Amount", value: $draft.amount, format: .number)
                    .accessibilityLabel(Text("Amount"))
                    .accessibilityIdentifier("medForm.amount")
                    .decimalKeyboard()
                Picker("Unit", selection: $draft.unit) {
                    ForEach(draft.unitOptions, id: \.self) { Text($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("medForm.unit")
            }
            Picker("Route", selection: $draft.route) {
                ForEach(draft.availableRoutes) { r in
                    Text(r.localizedName).tag(r)
                }
            }
            .accessibilityIdentifier("medForm.route")
            .onChange(of: draft.route) {
                if let sub = draft.selectedSubstance {
                    draft.unit = MedDefaultUnit.unit(for: sub, route: draft.route)
                }
                // Only an ester follows the route; an imported mineral salt stays.
                if SubstanceStore.shared.isEster(draft.saltForm, forParentUID: draft.selectedSubstance?.substanceUID) {
                    EsterPicker.revalidate(&draft.saltForm, against: draft.esterForms)
                }
            }
            EsterPicker(forms: draft.esterForms, selection: $draft.saltForm, style: .formRow)
            if draft.offersReconstitutionCalculator {
                Button(action: onShowReconstitution) {
                    Label("Reconstitution Calculator", systemImage: "syringe")
                }
                .accessibilityIdentifier("medForm.reconstitutionCalculator")
            }
        } header: {
            Text("Dosage")
        } footer: {
            Text("Auto-checked when you log a dose with the same substance and route.")
        }
    }
}

/// The Quiet Med switch.
struct MedFormQuietSection: View {
    let draft: MedFormDraft

    var body: some View {
        Section {
            ReliableToggle("Quiet Med", isOn: quietBinding, accessibilityID: "medForm.quiet")
        } footer: {
            Text("Lists under Supplements, hides from timeline graphs, and groups reminders by time of day.")
        }
    }

    private var quietBinding: Binding<Bool> {
        Binding(
            get: { draft.isQuiet },
            set: { draft.setQuiet($0) },
        )
    }
}

#if os(iOS) && !SKIP
    /// The Alarm switch, asking AlarmKit for authorization the first time.
    struct MedFormAlarmToggle: View {
        let draft: MedFormDraft

        var body: some View {
            ReliableToggle(isOn: alarmBinding, accessibilityID: "medForm.alarm") {
                Label("Alarm", systemImage: "alarm")
            }
        }

        private var alarmBinding: Binding<Bool> {
            Binding(
                get: { draft.useAlarm },
                set: { isOn in
                    let resolution = MedAlarmTogglePolicy.resolve(
                        requestedOn: isOn,
                        currentStatus: MedAlarmManager.authorizationStatus,
                    )
                    draft.alarmAuthStatus = resolution.authStatus
                    draft.useAlarm = resolution.useAlarm
                    guard resolution.needsAuthorizationRequest else { return }
                    Task(name: "Request med alarm authorization") {
                        let granted = await MedAlarmManager.requestAuthorization()
                        draft.alarmAuthStatus = granted
                        draft.useAlarm = MedAlarmTogglePolicy.applyAuthorizationResult(
                            currentUseAlarm: draft.useAlarm,
                            granted: granted,
                        )
                    }
                },
            )
        }
    }
#endif
