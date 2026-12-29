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
    @Query private var substanceColors: [SubstanceColor]

    @State private var showingProductEditor = false
    @State private var showingReconstitutionCalculator = false
    @State private var snapshot: MedEditSnapshot?
    /// The ester chosen in this editor, written to the med on ✓.
    @State private var saltForm: String?
    @State private var alarmAuthStatus: MedAlarmAuthorizationStatus = MedAlarmManager.authorizationStatus

    private let defaultUnits = ["mg", "g", "µg", "mL", "IU", "drops", "puffs"]

    /// The Ask Again override choices. `nil` = follow the global default;
    /// `[]` = opted out.
    private enum AskAgainChoice: String, CaseIterable, Identifiable {
        case globalDefault
        case off
        case ten
        case tenThirty

        var id: String {
            rawValue
        }

        var override: [Int]? {
            switch self {
            case .globalDefault: nil
            case .off: []
            case .ten: [10]
            case .tenThirty: [10, 30]
            }
        }

        var label: LocalizedStringResource {
            switch self {
            case .globalDefault: "Default"
            case .off: "Off"
            case .ten: "10 min later"
            case .tenThirty: "10 and 30 min later"
            }
        }

        static func from(_ override: [Int]?) -> AskAgainChoice {
            switch override {
            case nil: .globalDefault
            case []: .off
            case [10]: .ten
            case [10, 30]: .tenThirty
            default: .globalDefault
            }
        }
    }

    var body: some View {
        Form {
            headerSection
            if let product = CustomSubstanceStore.shared.combination(named: item.substance) {
                MedProductDetailSection(item: item, product: product) {
                    showingProductEditor = true
                }
            } else {
                dosageSection
            }
            scheduleSection

            if !item.isAsNeeded {
                remindersSection
            }

            quietSection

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
                    substance: resolvedSubstance,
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

    // MARK: Sections

    private var headerSection: some View {
        let title = item.productName ?? CustomSubstanceStore.shared.displayName(for: item.substance)
        let brandSubtitle = DoseTitle.localBrandSubtitle(forSubstance: item.substance, displayedTitle: title)
        return Section {
            HStack(spacing: Spacing.xl) {
                Circle()
                    .fill(SubstancePalette.color(for: item.substance, colorMap: substanceColors.colorMap))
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

    private var dosageSection: some View {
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
                Button {
                    showingReconstitutionCalculator = true
                } label: {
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

    private var scheduleSection: some View {
        Section {
            Picker("Repeats", selection: scheduleBinding) {
                Text(DoseFrequency.daily.displayName).tag(MedScheduleChoice.frequency(.daily))
                Text("Every N hours").tag(MedScheduleChoice.everyNHours)
                ForEach(DoseFrequency.allCases.filter { $0 != .daily }) { freq in
                    Text(freq.displayName).tag(MedScheduleChoice.frequency(freq))
                }
                Text("As needed").tag(MedScheduleChoice.asNeeded)
            }

            if item.isAsNeeded {
                Stepper(value: dailyLimit, in: 0 ... 12) {
                    if let limit = item.maxPerDay {
                        Text("Up to \(limit)× daily")
                    } else {
                        Text("No daily limit entered")
                    }
                }
            } else if item.isHourlyInterval {
                Stepper(value: intervalHoursBinding, in: DailyDoseItem.intervalHoursRange) {
                    Text("Every \(item.intervalHours ?? DailyDoseItem.defaultIntervalHours) hours")
                }
                ReliableToggle("Shift next dose from last taken", isOn: $item.shiftsFromLastDose, accessibilityID: "medDetail.shiftsFromLastDose")
                ReliableToggle("Starting Time", isOn: hasHourlyStartBinding, accessibilityID: "medDetail.hasHourlyStartTime")
                if !item.reminderTimesMinutes.isEmpty {
                    DatePicker("First dose", selection: hourlyStartBinding, displayedComponents: .hourAndMinute)
                        .accessibilityLabel("First dose")
                        .accessibilityIdentifier("medForm.hourlyStart")
                }
            } else {
                if item.frequency == .specificDays {
                    WeekdayPicker(selection: weekdays)
                } else if item.frequency.countsFromStartDate {
                    if item.frequency == .everyNDays {
                        Stepper(value: $item.frequencyIntervalDays, in: DoseFrequency.intervalRange) {
                            Text("Every \(item.frequencyIntervalDays) days")
                        }
                    }
                    DatePicker("Starting from", selection: startDateBinding, displayedComponents: .date)
                        .accessibilityLabel("Starting from")
                        .accessibilityIdentifier("medForm.startDate")
                }

                if item.supportsShiftingInterval {
                    ReliableToggle("Shift next dose from last taken", isOn: $item.shiftsFromLastDose, accessibilityID: "medDetail.shiftsFromLastDose")
                }

                Picker("Timing", selection: timingModeBinding) {
                    Text("Fixed Times").tag(MedTimingMode.fixedTimes)
                    Text("Time Window").tag(MedTimingMode.timeWindow)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if item.hasDailyWindow {
                    windowRows
                } else {
                    timeRows
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            scheduleFooter
        }
        .listRowBackground(CardBackground())
    }

    /// One row per reminder time, then the button that adds one.
    @ViewBuilder
    private var timeRows: some View {
        // Each row carries its own value: Cancel can restore a shorter list
        // while a row for a removed index is still being rendered.
        ForEach(Array(item.reminderTimesMinutes.enumerated()), id: \.offset) { index, minutes in
            DatePicker(
                selection: timeBinding(at: index),
                displayedComponents: .hourAndMinute,
            ) {
                Text(MedTimeGroup.group(forMinutes: minutes).label)
            }
            // Deletes the row's own time, never an offset: on Android the
            // swipe can report a delete twice, and a second offset into
            // the shortened list removes the next time or traps.
            .swipeActions(edge: .trailing) {
                Button("Delete", role: .destructive) {
                    withAnimation(.snappy) { item.reminderTimesMinutes.removeAll { $0 == minutes } }
                }
            }
        }

        Button {
            var times = item.reminderTimesMinutes
            times.append(nextSuggestedTime(after: times))
            withAnimation(.snappy) { item.reminderTimesMinutes = times.sorted() }
        } label: {
            Label(
                item.reminderTimesMinutes.isEmpty ? "Add a Time" : "Add Time",
                systemImage: "plus.circle.fill",
            )
        }
    }

    @ViewBuilder
    private var windowRows: some View {
        ReliableToggle("Window Start", isOn: hasWindowStartBinding, accessibilityID: "medDetail.hasWindowStart")
        if item.windowStartMinutes != nil {
            DatePicker("Opens at", selection: windowStartBinding, displayedComponents: .hourAndMinute)
                .accessibilityLabel("Opens at")
                .accessibilityIdentifier("medForm.windowStart")
        }
        DatePicker("Take by", selection: cutoffBinding, displayedComponents: .hourAndMinute)
            .accessibilityLabel("Take by")
            .accessibilityIdentifier("medForm.windowCutoff")
    }

    private var remindersSection: some View {
        Section {
            // Never `.disabled` on an empty time list: `remind` defaults on, so
            // a med with no set time would sit lit and ignore every tap.
            ReliableToggle("Remind Me", isOn: remindBinding, accessibilityID: "medDetail.remind")
                .tint(Theme.accent)

            if item.hasDailyWindow {
                if item.remind, item.preCutoffReminderMinutes != nil {
                    Picker("Before Cutoff", selection: preCutoffLeadBinding) {
                        ForEach(PreCutoffLeadChoice.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    #if os(iOS) && !SKIP
                        if !item.isQuiet, MedAlarmManager.isSupported {
                            ReliableToggle(isOn: alarmBinding, accessibilityID: "medDetail.alarm") {
                                Label("Alarm", systemImage: "alarm")
                            }
                            .tint(Theme.accent)
                        }
                    #endif
                }
            } else if Self.showsFollowUpPicker(for: item) {
                #if os(iOS) && !SKIP
                    if !item.isQuiet, MedAlarmManager.isSupported {
                        ReliableToggle(isOn: alarmBinding, accessibilityID: "medDetail.alarm") {
                            Label("Alarm", systemImage: "alarm")
                        }
                        .tint(Theme.accent)
                    }
                #endif
                Picker(selection: askAgainBinding) {
                    ForEach(AskAgainChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                } label: {
                    Text("Follow-Up")
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            remindersFooter
        }
        .listRowBackground(CardBackground())
    }

    private var quietSection: some View {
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

    /// The model stores the days as an array; the picker edits them as a set.
    private var weekdays: Binding<Set<Int>> {
        Binding(
            get: { Set(item.frequencyDays) },
            set: { item.frequencyDays = Array($0) },
        )
    }

    @ViewBuilder
    private var scheduleFooter: some View {
        if item.isAsNeeded {
            Text("Never marked missed. Setting a daily limit enables cumulative dose warnings.")
        } else if let hours = item.intervalHours, hours > 0 {
            if item.shiftsFromLastDose {
                Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
            } else {
                Text("Repeats every \(hours) hours.")
            }
        } else if item.frequency == .specificDays, item.frequencyDays.isEmpty {
            Text("Select at least one day.")
        } else if let cutoff = item.cutoffMinutes {
            if !MedSchedule.isValidWindow(startMinutes: item.windowStartMinutes, cutoffMinutes: cutoff) {
                Text("Window start must be before the cutoff time.")
                    .foregroundStyle(.red)
            } else if item.usesShiftingInterval {
                Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
            } else {
                Text("Marked missed after \(ClockTime.text(cutoff)), still loggable if taken late.")
            }
        } else if item.usesShiftingInterval {
            Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
        } else if item.reminderTimesMinutes.isEmpty {
            Text("No set time. This med still counts toward adherence once per due day.")
        }
    }

    // MARK: Bindings & helpers

    private var canSave: Bool {
        if item.isAsNeeded { return true }
        if !item.isHourlyInterval, item.frequency == .specificDays, item.frequencyDays.isEmpty { return false }
        if !item.isHourlyInterval, let cutoff = item.cutoffMinutes {
            return MedSchedule.isValidWindow(startMinutes: item.windowStartMinutes, cutoffMinutes: cutoff)
        }
        return true
    }

    private var intervalHoursBinding: Binding<Int> {
        Binding(
            get: { item.intervalHours ?? DailyDoseItem.defaultIntervalHours },
            set: { item.intervalHours = $0 },
        )
    }

    private var hasHourlyStartBinding: Binding<Bool> {
        Binding(
            get: { !item.reminderTimesMinutes.isEmpty },
            set: { enabled in
                withAnimation(.snappy) {
                    item.reminderTimesMinutes = enabled ? [8 * 60] : []
                }
            },
        )
    }

    private var hourlyStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.reminderTimesMinutes.first ?? (8 * 60)) },
            set: { item.reminderTimesMinutes = [ClockTime.minutes(of: $0)] },
        )
    }

    private var timingModeBinding: Binding<MedTimingMode> {
        Binding(
            get: { item.hasDailyWindow ? .timeWindow : .fixedTimes },
            set: { mode in
                withAnimation(.snappy) {
                    switch mode {
                    case .fixedTimes:
                        item.windowStartMinutes = nil
                        item.cutoffMinutes = nil
                        item.preCutoffReminderMinutes = nil
                    case .timeWindow:
                        item.reminderTimesMinutes = []
                        if item.cutoffMinutes == nil {
                            item.cutoffMinutes = MedTimingMode.defaultCutoffMinutes
                        }
                        if item.remind, item.preCutoffReminderMinutes == nil {
                            item.preCutoffReminderMinutes = MedTimingMode.defaultPreCutoffLeadMinutes
                        }
                    }
                }
            },
        )
    }

    private var hasWindowStartBinding: Binding<Bool> {
        Binding(
            get: { item.windowStartMinutes != nil },
            set: { enabled in
                withAnimation(.snappy) {
                    if enabled {
                        let cutoff = item.cutoffMinutes ?? MedTimingMode.defaultCutoffMinutes
                        let fallback = MedTimingMode.defaultWindowStartMinutes
                        item.windowStartMinutes = MedSchedule.isValidWindow(startMinutes: fallback, cutoffMinutes: cutoff)
                            ? fallback
                            : max(0, cutoff - 60)
                    } else {
                        item.windowStartMinutes = nil
                    }
                }
            },
        )
    }

    private var windowStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.windowStartMinutes ?? MedTimingMode.defaultWindowStartMinutes) },
            set: { item.windowStartMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var cutoffBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(item.cutoffMinutes ?? MedTimingMode.defaultCutoffMinutes) },
            set: { item.cutoffMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var preCutoffLeadBinding: Binding<PreCutoffLeadChoice> {
        Binding(
            get: { PreCutoffLeadChoice.nearest(to: item.preCutoffReminderMinutes) },
            set: { item.preCutoffReminderMinutes = $0.rawValue },
        )
    }

    private var scheduleBinding: Binding<MedScheduleChoice> {
        Binding(
            get: {
                if item.isAsNeeded { return .asNeeded }
                if item.isHourlyInterval { return .everyNHours }
                return .frequency(item.frequency)
            },
            set: { choice in
                switch choice {
                case .asNeeded:
                    item.isAsNeeded = true
                    item.intervalHours = nil
                    item.shiftsFromLastDose = false
                    item.windowStartMinutes = nil
                    item.cutoffMinutes = nil
                    item.preCutoffReminderMinutes = nil
                case .everyNHours:
                    item.isAsNeeded = false
                    item.frequency = .daily
                    item.intervalHours = item.intervalHours ?? DailyDoseItem.defaultIntervalHours
                    item.windowStartMinutes = nil
                    item.cutoffMinutes = nil
                    item.preCutoffReminderMinutes = nil
                    if item.reminderTimesMinutes.count > 1, let first = item.reminderTimesMinutes.min() {
                        item.reminderTimesMinutes = [first]
                    }
                    let today = Calendar.current.journalDay(for: .now)
                    if item.startDate > today { item.startDate = today }
                case let .frequency(freq):
                    // The first cadence that counts from a start date counts
                    // from today, never from the day the med was saved. A
                    // daily or weekday schedule hides its start date, so one
                    // still ahead comes back to today rather than hiding the
                    // med until then.
                    let countedFromStart = !item.isAsNeeded && !item.isHourlyInterval && item.frequency.countsFromStartDate
                    item.isAsNeeded = false
                    item.intervalHours = nil
                    item.frequency = freq
                    if !item.supportsShiftingInterval {
                        item.shiftsFromLastDose = false
                    }
                    let today = Calendar.current.journalDay(for: .now)
                    if freq.countsFromStartDate {
                        if !countedFromStart || item.startDate == .distantPast { item.startDate = today }
                    } else if item.startDate > today {
                        item.startDate = today
                    }
                }
            },
        )
    }

    private var startDateBinding: Binding<Date> {
        Binding(
            get: { item.startDate == .distantPast ? Calendar.current.journalDay(for: .now) : item.startDate },
            set: { item.startDate = $0 },
        )
    }

    /// Reads on only when a reminder can actually fire (a set time or pre-cutoff
    /// lead exists). Turning it on adds the suggested default time or lead.
    private var remindBinding: Binding<Bool> {
        Binding(
            get: { item.hasConfiguredReminder },
            set: { isOn in
                if item.hasDailyWindow {
                    if isOn, item.preCutoffReminderMinutes == nil {
                        item.preCutoffReminderMinutes = MedTimingMode.defaultPreCutoffLeadMinutes
                    }
                    item.remind = isOn
                    return
                }
                if item.isHourlyInterval {
                    item.remind = isOn
                    return
                }
                if isOn, item.reminderTimesMinutes.isEmpty {
                    withAnimation(.snappy) {
                        item.reminderTimesMinutes = [nextSuggestedTime(after: [])]
                    }
                }
                item.remind = isOn
            },
        )
    }

    private var askAgainBinding: Binding<AskAgainChoice> {
        Binding(
            get: { AskAgainChoice.from(item.askAgainOverrideMinutes) },
            set: { item.askAgainOverrideMinutes = $0.override },
        )
    }

    @ViewBuilder
    private var remindersFooter: some View {
        if let cutoff = item.cutoffMinutes, item.remind, let lead = item.preCutoffReminderMinutes {
            let fireMinutes = MedSchedule.preCutoffReminderMinutes(
                cutoffMinutes: cutoff,
                leadMinutes: lead,
                windowStartMinutes: item.windowStartMinutes,
            )
            if item.isQuiet {
                Text("Reminds quietly at \(ClockTime.text(fireMinutes)) only if not yet logged.")
            } else {
                #if os(iOS) && !SKIP
                    if MedAlarmManager.isSupported, alarmAuthStatus == .unsupported {
                        Text("Alarms aren't available on this device. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                    } else if item.useAlarm, MedAlarmManager.isSupported {
                        if alarmAuthStatus == .denied {
                            Text("Alarms are turned off in Settings. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                        } else {
                            Text("Rings an alarm at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                        }
                    } else {
                        Text("Reminds at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                    }
                #else
                    Text("Reminds at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                #endif
            }
        } else if item.remind, item.isQuiet, item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty {
            if item.isHourlyInterval {
                Text("Reminds quietly without an alarm.")
            } else {
                Text("Shares one grouped reminder per time of day with your other quiet meds.")
            }
        } else {
            #if os(iOS) && !SKIP
                if item.remind, item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty, !item.isQuiet, MedAlarmManager.isSupported {
                    if alarmAuthStatus == .unsupported {
                        Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                    } else if item.useAlarm {
                        if alarmAuthStatus == .denied {
                            Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                        } else {
                            Text("Rings an alarm at each time, even in Silent or Focus mode.")
                        }
                    } else {
                        Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
                    }
                } else {
                    Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
                }
            #else
                Text("Sends a follow-up if no dose is logged. Default uses Notification Settings.")
            #endif
        }
    }

    /// Time Window schedules configure a pre-cutoff reminder (`Before Cutoff`)
    /// rather than a per-med `Follow-Up` cadence, matching `MedFormView`.
    static func showsFollowUpPicker(for item: DailyDoseItem) -> Bool {
        guard !item.isAsNeeded, !item.hasDailyWindow, item.remind else { return false }
        return item.isHourlyInterval || !item.reminderTimesMinutes.isEmpty
    }

    #if os(iOS) && !SKIP
        private var alarmBinding: Binding<Bool> {
            Binding(
                get: { item.useAlarm },
                set: { isOn in
                    let resolution = MedAlarmTogglePolicy.resolve(
                        requestedOn: isOn,
                        currentStatus: MedAlarmManager.authorizationStatus,
                    )
                    alarmAuthStatus = resolution.authStatus
                    item.useAlarm = resolution.useAlarm
                    guard resolution.needsAuthorizationRequest else { return }
                    Task(name: "Request med alarm authorization") {
                        let granted = await MedAlarmManager.requestAuthorization()
                        alarmAuthStatus = granted
                        guard !item.isDeleted, item.modelContext != nil else { return }
                        item.useAlarm = MedAlarmTogglePolicy.applyAuthorizationResult(
                            currentUseAlarm: item.useAlarm,
                            granted: granted,
                        )
                    }
                },
            )
        }
    #endif

    /// Stepper binding where 0 renders as "No daily limit entered" (`maxPerDay == nil`).
    private var dailyLimit: Binding<Int> {
        Binding(
            get: { item.maxPerDay ?? 0 },
            set: { item.maxPerDay = $0 == 0 ? nil : $0 },
        )
    }

    private func timeBinding(at index: Int) -> Binding<Date> {
        Binding(
            get: {
                let times = item.reminderTimesMinutes
                guard times.indices.contains(index) else { return .now }
                return ClockTime.date(times[index])
            },
            set: { newValue in
                var times = item.reminderTimesMinutes
                guard times.indices.contains(index) else { return }
                times[index] = ClockTime.minutes(of: newValue)
                item.reminderTimesMinutes = times
            },
        )
    }

    /// The substance's catalog entry, when its name resolves — supplies the
    /// route + unit options. `nil` for a hand-typed custom med. Batch-projection
    /// dict hit, guarded to an exact canonical-name match (an alias match stays
    /// `nil`).
    private var resolvedSubstance: Substance? {
        guard let substance = SubstanceLibrary.lookup(item.substance),
              substance.name.lowercased() == item.substance.lowercased() else { return nil }
        return substance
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
        for unit in routeUnits + defaultUnits where !ordered.contains(unit) {
            ordered.append(unit)
        }
        return ordered
    }

    /// The next time to append: 9:00 for the first, then 6 hours after the
    /// latest (capped to late evening).
    private func nextSuggestedTime(after times: [Int]) -> Int {
        guard let latest = times.max() else { return 9 * 60 }
        return min(latest + 6 * 60, 22 * 60)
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

// MARK: - Alarm toggle policy & switch tap recovery

/// Pure state transition for the Alarm toggle shared by `MedDetailView` and
/// `MedFormView`. Keeps `useAlarm` enabled when authorization is `.denied` so
/// the fallback footer explains regular notifications will fire until Alarms
/// are re-enabled in Settings, and reverts `useAlarm` only when AlarmKit
/// reports `.unsupported`.
nonisolated enum MedAlarmTogglePolicy {
    struct Resolution: Equatable, Sendable {
        let useAlarm: Bool
        let authStatus: MedAlarmAuthorizationStatus
        let needsAuthorizationRequest: Bool
    }

    static func resolve(
        requestedOn: Bool,
        currentStatus: MedAlarmAuthorizationStatus,
    ) -> Resolution {
        guard requestedOn else {
            return Resolution(useAlarm: false, authStatus: currentStatus, needsAuthorizationRequest: false)
        }
        switch currentStatus {
        case .authorized, .denied:
            return Resolution(useAlarm: true, authStatus: currentStatus, needsAuthorizationRequest: false)
        case .unsupported:
            return Resolution(useAlarm: false, authStatus: .unsupported, needsAuthorizationRequest: false)
        case .notDetermined:
            return Resolution(useAlarm: true, authStatus: .notDetermined, needsAuthorizationRequest: true)
        }
    }

    static func applyAuthorizationResult(
        currentUseAlarm: Bool,
        granted: MedAlarmAuthorizationStatus,
    ) -> Bool {
        granted == .unsupported ? false : currentUseAlarm
    }
}

/// Native `Toggle` that recovers from iOS 27 Liquid Glass `UISwitch` dropping
/// rapid (<13 ms) taps before firing `UIControl.Event.valueChanged`.
///
/// Native human taps, switch dragging, haptics, and VoiceOver activation remain
/// untouched: the UIKit tap observer only toggles if a tap landed on this row's
/// switch and neither the binding setter nor `UISwitch.isOn` changed within the
/// grace window.
struct ReliableToggle<Label: View>: View {
    private let isOn: Binding<Bool>
    private let accessibilityID: String?
    private let label: Label

    #if canImport(UIKit) && !SKIP
        @Environment(\.isEnabled) private var isEnabled
        @State private var tracker = ReliableToggleTracker()
    #endif

    init(isOn: Binding<Bool>, accessibilityID: String? = nil, @ViewBuilder label: () -> Label) {
        self.isOn = isOn
        self.accessibilityID = accessibilityID
        self.label = label()
    }

    init(_ titleKey: LocalizedStringKey, isOn: Binding<Bool>, accessibilityID: String? = nil) where Label == Text {
        self.isOn = isOn
        self.accessibilityID = accessibilityID
        self.label = Text(titleKey)
    }

    var body: some View {
        #if canImport(UIKit) && !SKIP
            let tracked = Binding<Bool>(
                get: { isOn.wrappedValue },
                set: { newValue in
                    tracker.recordNativeWrite()
                    isOn.wrappedValue = newValue
                },
            )
            // Attach the accessibility identifier directly on the `Toggle` rather than
            // on the outer wrapper so SwiftUI does not duplicate the `AXUniqueId` onto
            // the background `UIViewRepresentable` fallback host.
            toggleControl(isOn: tracked)
                .background {
                    SwitchFastTapFallback(
                        tracker: tracker,
                        isEnabled: isEnabled,
                        currentValue: { isOn.wrappedValue },
                        setValue: { newValue in
                            withAnimation(.snappy(duration: 0.25)) {
                                isOn.wrappedValue = newValue
                            }
                        },
                    )
                    .accessibilityHidden(true)
                }
        #else
            toggleControl(isOn: isOn)
        #endif
    }

    @ViewBuilder
    private func toggleControl(isOn: Binding<Bool>) -> some View {
        if let accessibilityID {
            Toggle(isOn: isOn) { label }
                .accessibilityIdentifier(accessibilityID)
        } else {
            Toggle(isOn: isOn) { label }
        }
    }
}

#if canImport(UIKit) && !SKIP
    @MainActor
    private final class ReliableToggleTracker {
        private(set) var nativeWriteCount = 0
        var fallbackTask: Task<Void, Never>?

        func recordNativeWrite() {
            nativeWriteCount += 1
            fallbackTask?.cancel()
            fallbackTask = nil
        }

        func cancelPendingFallback() {
            fallbackTask?.cancel()
            fallbackTask = nil
        }
    }

    private struct SwitchFastTapFallback: UIViewRepresentable {
        let tracker: ReliableToggleTracker
        let isEnabled: Bool
        let currentValue: () -> Bool
        let setValue: (Bool) -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator(tracker: tracker, isEnabled: isEnabled, currentValue: currentValue, setValue: setValue)
        }

        func makeUIView(context: Context) -> HostView {
            let view = HostView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            view.coordinator = context.coordinator
            context.coordinator.hostView = view
            return view
        }

        func updateUIView(_ uiView: HostView, context: Context) {
            context.coordinator.hostView = uiView
            context.coordinator.tracker = tracker
            context.coordinator.isEnabled = isEnabled
            context.coordinator.currentValue = currentValue
            context.coordinator.setValue = setValue
        }

        static func dismantleUIView(_: HostView, coordinator: Coordinator) {
            coordinator.detach()
        }

        final class HostView: UIView {
            weak var coordinator: Coordinator?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if let window {
                    coordinator?.attach(to: window)
                } else {
                    coordinator?.detach()
                }
            }

            override func hitTest(_: CGPoint, with _: UIEvent?) -> UIView? {
                nil
            }
        }

        @MainActor
        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            private enum Metrics {
                static let switchZoneWidth: CGFloat = 84
                static let switchHitInset: CGFloat = -8
                static let nativeControlGraceMilliseconds = 80
            }

            weak var hostView: HostView?
            var tracker: ReliableToggleTracker
            var isEnabled: Bool
            var currentValue: () -> Bool
            var setValue: (Bool) -> Void

            private weak var window: UIWindow?
            private weak var recognizer: UITapGestureRecognizer?
            private weak var pendingSwitch: UISwitch?

            init(
                tracker: ReliableToggleTracker,
                isEnabled: Bool,
                currentValue: @escaping () -> Bool,
                setValue: @escaping (Bool) -> Void,
            ) {
                self.tracker = tracker
                self.isEnabled = isEnabled
                self.currentValue = currentValue
                self.setValue = setValue
            }

            func attach(to window: UIWindow) {
                if self.window === window, recognizer != nil { return }
                detach()
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
                self.window = window
                recognizer = tap
            }

            func detach() {
                tracker.cancelPendingFallback()
                pendingSwitch = nil
                if let recognizer {
                    window?.removeGestureRecognizer(recognizer)
                }
                recognizer = nil
                window = nil
            }

            @objc
            private func handleTap() {
                guard isEnabled, let hostView, Self.isEffectivelyVisible(hostView) else { return }
                let capturedSwitch = pendingSwitch
                let switchOnAtTap = capturedSwitch?.isOn
                let writeCountAtTap = tracker.nativeWriteCount
                let valueAtTap = currentValue()

                tracker.cancelPendingFallback()
                tracker.fallbackTask = Task(name: "Recover rapid switch tap") { [weak self, weak capturedSwitch] in
                    try? await Task.sleep(for: .milliseconds(Metrics.nativeControlGraceMilliseconds))
                    guard !Task.isCancelled, let self, self.isEnabled else { return }
                    guard self.tracker.nativeWriteCount == writeCountAtTap else { return }
                    if let capturedSwitch, let switchOnAtTap, capturedSwitch.isOn != switchOnAtTap {
                        return
                    }
                    guard self.currentValue() == valueAtTap else { return }
                    self.setValue(!valueAtTap)
                }
            }

            func gestureRecognizer(
                _: UIGestureRecognizer,
                shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer,
            ) -> Bool {
                true
            }

            func gestureRecognizer(
                _: UIGestureRecognizer,
                shouldReceive touch: UITouch,
            ) -> Bool {
                pendingSwitch = nil
                guard isEnabled, let hostView, Self.isEffectivelyVisible(hostView) else { return false }

                if let hitSwitch = Self.enclosingSwitch(of: touch.view) {
                    guard hitSwitch.isEnabled, hitSwitch.isUserInteractionEnabled else { return false }
                    let switchRect = hostView.convert(hitSwitch.bounds, from: hitSwitch)
                    guard hostView.bounds
                        .insetBy(dx: Metrics.switchHitInset, dy: Metrics.switchHitInset)
                        .intersects(switchRect) else { return false }
                    pendingSwitch = hitSwitch
                    return true
                }

                guard let hitView = touch.view,
                      !Self.isTextInput(hitView),
                      Self.owningViewController(of: hitView) === Self.owningViewController(of: hostView) else {
                    return false
                }
                let point = touch.location(in: hostView)
                guard hostView.bounds.contains(point) else { return false }
                let isRTL = hostView.effectiveUserInterfaceLayoutDirection == .rightToLeft
                return isRTL
                    ? point.x <= Metrics.switchZoneWidth
                    : point.x >= hostView.bounds.width - Metrics.switchZoneWidth
            }

            private static func enclosingSwitch(of view: UIView?) -> UISwitch? {
                var current = view
                while let candidate = current {
                    if let switchControl = candidate as? UISwitch { return switchControl }
                    current = candidate.superview
                }
                return nil
            }

            private static func isTextInput(_ view: UIView?) -> Bool {
                var current = view
                while let candidate = current {
                    if candidate is UITextField || candidate is UITextView { return true }
                    current = candidate.superview
                }
                return false
            }

            private static func isEffectivelyVisible(_ view: UIView) -> Bool {
                guard view.window != nil else { return false }
                var current: UIView? = view
                while let candidate = current {
                    if candidate.isHidden || candidate.alpha <= 0.01 { return false }
                    current = candidate.superview
                }
                return true
            }

            private static func owningViewController(of view: UIView?) -> UIViewController? {
                var responder: UIResponder? = view
                while let current = responder {
                    if let controller = current as? UIViewController { return controller }
                    responder = current.next
                }
                return nil
            }
        }
    }
#endif
