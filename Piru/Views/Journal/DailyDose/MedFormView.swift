import SwiftData
import SwiftUI

/// The 10-second add/edit form of the Meds redesign:
/// what → how much → when → remind me.
/// Replaces `MedicationItemFormView` — no routine to pick, times live on the
/// med itself (Health-app-style rows), supplements default into the Quiet
/// tier, and "As needed" is a schedule choice rather than a separate concept.
struct MedFormView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    /// Always presented as a *local* sheet (from the My Meds hub) — dismissal
    /// must be the environment dismiss, not navigator.dismiss(), which would
    /// pop the hosting navigator sheet out from under it.
    @Environment(\.dismiss) private var dismiss

    var item: DailyDoseItem?

    @State private var draft: MedFormDraft
    @State private var showsNameTaken = false
    @State private var showsComponentPicker = false
    @State private var showingReconstitutionCalculator = false

    /// `product` opens the form on a saved product no med names yet, so
    /// saving makes it one: an As needed med of one unit (or mL) by default.
    init(item: DailyDoseItem? = nil, product: CustomSubstanceEntry? = nil) {
        self.item = item
        let draft = MedFormDraft()
        if let product {
            draft.product = MedProductDraft(product: product)
            draft.isCompounded = (product.components?.count ?? 0) > 1
            draft.schedule = .asNeeded
            draft.amount = 1
        }
        _draft = State(initialValue: draft)
    }

    @Query(sort: \DailyDoseItem.sortOrder) private var existingItems: [DailyDoseItem]

    private var isEditing: Bool {
        item != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    // The kind is chosen once: a saved product keeps it, since
                    // a count of pills and a volume mean different doses.
                    if !isEditing, draft.product.existing == nil {
                        MedFormKindSection(draft: draft)
                    }
                    if draft.isProduct {
                        MedProductNameSection(draft: draft.product, isCompounded: draft.isCompounded)
                        MedProductUnitSection(draft: draft.product, isCompounded: draft.isCompounded)
                        MedProductComponentsSection(draft: draft.product, allowsSeveral: draft.isCompounded) {
                            showsComponentPicker = true
                        }
                        MedProductDoseSection(amount: $draft.amount, unitWord: draft.product.unitWord, isLiquid: draft.isLiquid)
                        if draft.offersReconstitutionCalculator {
                            Section {
                                Button {
                                    showingReconstitutionCalculator = true
                                } label: {
                                    Label("Reconstitution Calculator", systemImage: "syringe")
                                }
                                .accessibilityIdentifier("medForm.reconstitutionCalculator")
                            }
                        }
                    } else {
                        MedFormSubstanceSection(draft: draft)
                        MedFormDosageSection(draft: draft) {
                            showingReconstitutionCalculator = true
                        }
                    }
                    MedFormScheduleSection(draft: draft)
                    MedFormQuietSection(draft: draft)
                }
                .listRowBackground(CardBackground())
            }
            .productComponentPicker(
                isPresented: $showsComponentPicker,
                draft: draft.product,
                allowsSeveral: draft.isCompounded,
            )
            .sheet(isPresented: $showingReconstitutionCalculator) {
                ReconstitutionCalculatorSheet(defaults: draft.reconstitutionDefaults)
                    .presentationDetents([.medium, .large])
            }
            .themedPage()
            .navigationTitle(isEditing ? "Edit Med" : "Add a Med")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                        .accessibilityIdentifier("medForm.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if draft.canSave {
                        Button { save() } label: { Image(systemName: "checkmark").fontWeight(.semibold) }
                            .skinButtonStyle(.prominent)
                            .accessibilityLabel("Save")
                            .accessibilityIdentifier("medForm.save")
                    } else {
                        Button {} label: {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Theme.secondaryLabel)
                        }
                        .disabled(true)
                        .accessibilityLabel("Save")
                        .accessibilityIdentifier("medForm.save")
                    }
                }
            }
            .alert("Name Taken", isPresented: $showsNameTaken) {
                Button("OK") {}
            } message: {
                Text("\"\(draft.product.trimmedName)\" is already used for a substance. Choose another name for this product.")
            }
            .onChange(of: draft.isProduct) {
                // A product is most often taken as needed (a syrup, a
                // co-codamol), so it starts there until the user picks.
                if !draft.scheduleTouched {
                    draft.schedule = draft.isProduct ? .asNeeded : .frequency(.daily)
                }
                if draft.isProduct, draft.amount == nil {
                    draft.amount = 1
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    let current = MedAlarmManager.authorizationStatus
                    if current != .notDetermined || draft.alarmAuthStatus != .unsupported {
                        draft.alarmAuthStatus = current
                    }
                }
            }
            .onAppear {
                if let item { draft.load(item) }
            }
        }
    }

    // MARK: Saving

    /// What the med names: a saved product (written to the custom store
    /// here, except over the demo journal, whose products stay in the demo's
    /// meds), or a substance. `nil` when the product's name is taken.
    private func savedSubstance() -> (
        substance: String, unit: String, route: RouteOfAdministration,
        identity: (uid: String?, isomer: String?, release: String?, product: String?),
    )? {
        if draft.isProduct {
            let store = CustomSubstanceStore.shared
            guard !draft.product.nameIsTaken(in: store) else { return nil }
            let entry = draft.product.makeEntry()
            // The custom store is the person's own library, whichever journal shows.
            if !DemoJournal.shared.isShowing {
                if let existing = draft.product.existing {
                    store.update(entry)
                    if existing.name != entry.name {
                        MedProductStore.rename(existing.name, to: entry.name, in: modelContext)
                    }
                } else {
                    store.add(entry)
                }
            }
            // A product carries no catalog identity of its own: its components do.
            return (entry.name, entry.unit, entry.defaultRoute, (nil, nil, nil, nil))
        }
        // The field text may read as the brand the user picked ("Medikinet"); the
        // stored substance is always the canonical family (Methylphenidate), with
        // the brand kept separately in `productName`. A hand-typed custom substance
        // has no `selectedSubstance`, so its typed name is the substance.
        return (draft.selectedSubstance?.name ?? draft.substance, draft.unit, draft.route, draft.resolvedIdentity())
    }

    private func save() {
        guard draft.canSave, let parsedAmount = draft.amount else { return }
        guard let saved = savedSubstance() else {
            showsNameTaken = true
            return
        }

        let previousSubstance = item?.substance
        let previousWasCustomMed = item.map {
            !draft.isProduct && $0.substanceUID == nil && SubstanceStore.shared.timelineRow($0.substance) == nil
        } ?? false

        let sortedTimes = Array(Set(draft.times.map(\.minutes))).sorted()
        let identity = saved.identity
        let target: DailyDoseItem
        if let item {
            target = item
        } else {
            target = DailyDoseItem(substance: saved.substance, amount: parsedAmount, sortOrder: existingItems.count)
            modelContext.insert(target)
        }

        target.substance = saved.substance
        target.amount = parsedAmount
        target.unit = saved.unit
        target.route = saved.route
        target.frequency = (draft.isAsNeeded || draft.isHourlyInterval) ? .daily : draft.frequency
        target.frequencyDays = Array(draft.selectedWeekdays)
        target.frequencyIntervalDays = draft.intervalDays
        target.intervalHours = draft.isHourlyInterval ? draft.intervalHours : nil
        target.shiftsFromLastDose = draft.supportsShiftingInterval ? draft.shiftsFromLastDose : false
        target.startDate = MedSchedule.startDateToSave(
            stored: item?.startDate, picked: draft.startDate,
            frequency: draft.isHourlyInterval ? .daily : draft.frequency,
            isAsNeeded: draft.isAsNeeded, today: Calendar.current.journalDay(for: .now),
        )
        let usesWindow = !draft.isAsNeeded && !draft.isHourlyInterval && draft.timingMode == .timeWindow
        if draft.isHourlyInterval {
            target.reminderTimesMinutes = draft.hasHourlyStartTime ? [draft.hourlyStartMinutes] : []
        } else {
            target.reminderTimesMinutes = (draft.isAsNeeded || usesWindow) ? [] : sortedTimes
        }
        target.windowStartMinutes = (usesWindow && draft.hasWindowStart) ? draft.windowStartMinutes : nil
        target.cutoffMinutes = usesWindow ? draft.cutoffMinutes : nil
        target.preCutoffReminderMinutes = (usesWindow && draft.remind) ? draft.preCutoffLead.rawValue : nil
        target.remind = draft.remind
        target.useAlarm = draft.isAsNeeded ? false : draft.useAlarm
        target.isAsNeeded = draft.isAsNeeded
        target.maxPerDay = draft.isAsNeeded ? draft.maxPerDay : nil
        target.isQuiet = draft.isQuiet
        // Quiet meds are also background meds: they fold into an active
        // session rather than opening one (see SessionClustering).
        target.isBackgroundMed = draft.isQuiet
        target.substanceUID = identity.uid
        target.isomer = identity.isomer
        target.releaseForm = identity.release
        target.productName = identity.product
        target.saltForm = draft.isProduct ? nil : draft.saltForm

        if previousWasCustomMed, !DemoJournal.shared.isShowing,
           let oldName = previousSubstance,
           identity.uid == nil,
           SubstanceStore.shared.timelineRow(saved.substance) == nil,
           oldName != saved.substance {
            let customStore = CustomSubstanceStore.shared
            if var existingCustom = customStore.first(whereName: oldName),
               !existingCustom.isCombination,
               (customStore.first(whereName: saved.substance)?.id ?? existingCustom.id) == existingCustom.id {
                existingCustom.name = saved.substance
                customStore.update(existingCustom)
            }
            CustomSubstanceRenameService.renameCustomSubstance(
                from: oldName,
                to: saved.substance,
                in: modelContext,
                customStore: customStore,
            )
        }

        NamedRowWrite.prepare(target, in: modelContext)

        // Reschedule from the saved state — times, remind, quiet grouping,
        // and Ask Again cadence all feed the pending-notification set.
        DoseNotificationManager.syncMedReminders(in: modelContext)
        dismiss()
    }
}
