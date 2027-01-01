import SwiftData
import SwiftUI
#if canImport(UIKit) && !SKIP
    import UIKit
#endif

/// The med's editable fields as they were when the editor opened, so Cancel
/// can put them back.
private struct MedEditSnapshot {
    let amount: Double
    let unit: String
    let route: RouteOfAdministration
    let isAsNeeded: Bool
    let frequency: DoseFrequency
    let frequencyDays: [Int]
    let frequencyIntervalDays: Int
    let intervalHours: Int?
    let shiftsFromLastDose: Bool
    let startDate: Date
    let maxPerDay: Int?
    let reminderTimesMinutes: [Int]
    let windowStartMinutes: Int?
    let cutoffMinutes: Int?
    let preCutoffReminderMinutes: Int?
    let remind: Bool
    let useAlarm: Bool
    let askAgainOverrideMinutes: [Int]?
    let isQuiet: Bool
    let isBackgroundMed: Bool

    init(_ item: DailyDoseItem) {
        amount = item.amount
        unit = item.unit
        route = item.route
        isAsNeeded = item.isAsNeeded
        frequency = item.frequency
        frequencyDays = item.frequencyDays
        frequencyIntervalDays = item.frequencyIntervalDays
        intervalHours = item.intervalHours
        shiftsFromLastDose = item.shiftsFromLastDose
        startDate = item.startDate
        maxPerDay = item.maxPerDay
        reminderTimesMinutes = item.reminderTimesMinutes
        windowStartMinutes = item.windowStartMinutes
        cutoffMinutes = item.cutoffMinutes
        preCutoffReminderMinutes = item.preCutoffReminderMinutes
        remind = item.remind
        useAlarm = item.useAlarm
        askAgainOverrideMinutes = item.askAgainOverrideMinutes
        isQuiet = item.isQuiet
        isBackgroundMed = item.isBackgroundMed
    }

    func restore(to item: DailyDoseItem) {
        item.amount = amount
        item.unit = unit
        item.route = route
        item.isAsNeeded = isAsNeeded
        item.frequency = frequency
        item.frequencyDays = frequencyDays
        item.frequencyIntervalDays = frequencyIntervalDays
        item.intervalHours = intervalHours
        item.shiftsFromLastDose = shiftsFromLastDose
        item.startDate = startDate
        item.maxPerDay = maxPerDay
        item.reminderTimesMinutes = reminderTimesMinutes
        item.windowStartMinutes = windowStartMinutes
        item.cutoffMinutes = cutoffMinutes
        item.preCutoffReminderMinutes = preCutoffReminderMinutes
        item.remind = remind
        item.useAlarm = useAlarm
        item.askAgainOverrideMinutes = askAgainOverrideMinutes
        item.isQuiet = isQuiet
        item.isBackgroundMed = isBackgroundMed
    }
}

/// The med a `PushRoute.medDetail` names, resolved from the store on every
/// change. The editor below binds to the live row, and this view drops it the
/// moment the row is deleted or replaced (Delete Med, Delete Everything, a
/// restore), so the editor never reads a deleted model. A route whose med is
/// gone shows nothing.
struct MedDetailRoute: View {
    let identityKey: String
    let sortOrder: Int

    @Query(sort: \DailyDoseItem.sortOrder) private var items: [DailyDoseItem]

    var body: some View {
        if let item = Self.resolve(identityKey: identityKey, sortOrder: sortOrder, in: items) {
            MedDetailView(item: item)
        }
    }

    /// The live med the route names: the one with its identity and position,
    /// else the one with its identity (a reorder moves `sortOrder`). A med
    /// deleted from its context, saved or not, never matches.
    static func resolve(identityKey: String, sortOrder: Int, in items: [DailyDoseItem]) -> DailyDoseItem? {
        let live = items.filter { $0.modelContext != nil && !$0.isDeleted }
        return live.first { $0.identityKey == identityKey && $0.sortOrder == sortOrder }
            ?? live.first { $0.identityKey == identityKey }
    }
}

/// The per-med editor, pushed from the My Meds hub (`PushRoute.medDetail`).
/// Every row binds straight to the `@Model` — dose, schedule, times,
/// reminders, quiet tier — and the toolbar's ✕ puts back the values the
/// editor opened with, ✓ keeps them. The substance itself is fixed once
/// created (to change it, delete and re-add), so its identity — and the
/// "done today" join — never drifts out from under logged doses. The one
/// identity facet the editor offers, a hormone ester, is held here and written
/// on ✓: the route that shows this editor is keyed by the med's identity.
struct MedDetailView: View {
    @Bindable var item: DailyDoseItem

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appNavigator) private var navigator
    @Environment(\.scenePhase) private var scenePhase

    @State private var showingProductEditor = false
    @State private var showingReconstitutionCalculator = false
    @State private var snapshot: MedEditSnapshot?
    /// The ester chosen in this editor, written to the med on ✓.
    @State private var saltForm: String?
    @State private var alarmAuthStatus: MedAlarmAuthorizationStatus = MedAlarmManager.authorizationStatus

    var body: some View {
        Form {
            MedDetailHeader(substance: item.substance, productName: item.productName)
            if let product = CustomSubstanceStore.shared.combination(named: item.substance) {
                MedProductDetailSection(item: item, product: product) {
                    showingProductEditor = true
                }
            } else {
                MedDosageSection(item: item, saltForm: $saltForm) {
                    showingReconstitutionCalculator = true
                }
            }
            MedScheduleSection(item: item)

            if !item.isAsNeeded {
                MedRemindersSection(item: item, alarmAuthStatus: $alarmAuthStatus)
            }

            MedQuietSection(item: item)

            DeleteMedSection(item: item, onDeleted: close)
        }
        .sheet(isPresented: $showingProductEditor) {
            if let product = CustomSubstanceStore.shared.combination(named: item.substance) {
                MedProductEditSheet(product: product)
            }
        }
        .sheet(isPresented: $showingReconstitutionCalculator) {
            let title = item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
            ReconstitutionCalculatorSheet(
                defaults: ReconstitutionDefaults.forMedication(
                    name: title,
                    amount: item.amount,
                    unit: item.unit,
                    substance: MedDosageSection.catalogSubstance(for: item),
                ),
            )
            .presentationDetents([.medium, .large])
        }
        .themedPage()
        // Titled as the editor it is: every row below writes straight to the
        // med, and a bare page read as a static summary to testers.
        .navigationTitle("Edit Med")
        .inlineNavigationTitle()
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    snapshot?.restore(to: item)
                    close(identityKey: item.identityKey, sortOrder: item.sortOrder)
                } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    let identityKey = item.identityKey, sortOrder = item.sortOrder
                    item.saltForm = saltForm
                    close(identityKey: identityKey, sortOrder: sortOrder)
                } label: {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(canSave ? Theme.accent : Theme.secondaryLabel)
                }
                .disabled(!canSave)
                .accessibilityLabel("Save")
                .accessibilityIdentifier("medDetail.save")
            }
        }
        .onAppear {
            if snapshot == nil {
                snapshot = MedEditSnapshot(item)
                saltForm = item.saltForm
            }
            let current = MedAlarmManager.authorizationStatus
            if current != .notDetermined || alarmAuthStatus != .unsupported {
                alarmAuthStatus = current
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                let current = MedAlarmManager.authorizationStatus
                if current != .notDetermined || alarmAuthStatus != .unsupported {
                    alarmAuthStatus = current
                }
            }
        }
        .tabAccessoryClearance()
        // Every field edits the model directly; one resync on close reschedules
        // reminders from the saved state (times, cadence, quiet grouping).
        .onDisappear {
            DoseNotificationManager.syncMedReminders(in: modelContext)
        }
    }

    /// Leaves the editor: beside a list, `dismiss()` cannot reach the open
    /// record, so its route is taken out instead.
    private func close(identityKey: String, sortOrder: Int) {
        let removed = navigator.removeDeletedRecord {
            $0 == .medDetail(identityKey: identityKey, sortOrder: sortOrder)
        }
        if !removed { dismiss() }
    }

    /// Time Window schedules configure a pre-cutoff reminder (`Before Cutoff`)
    /// rather than a per-med `Follow-Up` cadence, matching `MedFormView`.
    static func showsFollowUpPicker(for item: DailyDoseItem) -> Bool {
        guard !item.isAsNeeded, !item.hasDailyWindow, item.remind else { return false }
        return item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty
    }

    private var canSave: Bool {
        if item.isAsNeeded { return true }
        if !item.isHourlyInterval, item.frequency == .specificDays, item.frequencyDays.isEmpty { return false }
        if !item.isHourlyInterval, let cutoff = item.cutoffMinutes {
            return MedSchedule.isValidWindow(startMinutes: item.windowStartMinutes, cutoffMinutes: cutoff)
        }
        return true
    }
}

// MARK: - Delete

/// Delete Med, offering to delete the product the med takes when no other med
/// takes it, so a product made for this med does not stay behind in Your
/// Products. Logged doses are untouched either way: a dose names its product
/// by label only.
private struct DeleteMedSection: View {
    let item: DailyDoseItem
    let onDeleted: (_ identityKey: String, _ sortOrder: Int) -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var showingConfirmation = false
    @State private var soleProduct: CustomSubstanceEntry?

    var body: some View {
        Section {
            Button("Delete Med", role: .destructive) {
                soleProduct = productOnlyThisMedTakes()
                showingConfirmation = true
            }
            .frame(maxWidth: .infinity)
            // Attached to the button, not the List — the dialog adapts to a
            // popover on this screen, and a List-attached popover anchors to
            // some mid-list row instead of the control that summoned it.
            .confirmationDialog(
                "Delete this med?",
                isPresented: $showingConfirmation,
                titleVisibility: .visible,
            ) {
                Button("Delete Med", role: .destructive) { delete(alsoDeleting: nil) }
                if let product = soleProduct {
                    Button("Delete Med and \(product.resolvedDisplayName)", role: .destructive) {
                        delete(alsoDeleting: product)
                    }
                }
            } message: {
                Text("Reminders and adherence tracking stop. Existing entries stay in your journal.")
            }
        }
        .listRowBackground(CardBackground())
    }

    /// The product this med takes, when no other med takes it.
    private func productOnlyThisMedTakes() -> CustomSubstanceEntry? {
        let store = CustomSubstanceStore.shared
        guard let product = store.combination(named: item.substance) else { return nil }
        let others = ((try? modelContext.fetch(FetchDescriptor<DailyDoseItem>())) ?? [])
            .filter { $0.persistentModelID != item.persistentModelID }
        return store.productNames(takenBy: others.map(\.substance)).contains(product.name) ? nil : product
    }

    private func delete(alsoDeleting product: CustomSubstanceEntry?) {
        let identityKey = item.identityKey, sortOrder = item.sortOrder
        modelContext.delete(item)
        if let product { CustomSubstanceStore.shared.delete(product) }
        onDeleted(identityKey, sortOrder)
    }
}
