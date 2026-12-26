import SwiftData
import SwiftUI

/// One reminder time on the med, carried with a stable identity. The times
/// list is edited by row (add, delete, drag) while a DatePicker in each row
/// reads its own value — an index-keyed `ForEach` crashes here, because a
/// delete shrinks the array before SwiftUI reconciles the children and a
/// stale index subscripts out of range. Identity keeps every row bound to
/// its own element, never to a position.
private struct MedReminderTime: Identifiable {
    let id = UUID()
    var minutes: Int
}

/// The form's edit draft — one `@Observable` model instead of a pile of
/// `@State` fields, so the form has a single source of mutable state and
/// each section invalidates from the draft it actually reads.
@Observable
@MainActor
private final class MedFormDraft {
    var substance = ""
    var amount: Double?
    var unit = "mg"
    var route: RouteOfAdministration = .oral

    // Schedule
    var schedule: MedScheduleChoice = .frequency(.daily)
    var selectedWeekdays: Set<Int> = []
    var intervalDays = DoseFrequency.defaultIntervalDays
    var intervalHours = DailyDoseItem.defaultIntervalHours
    var shiftsFromLastDose = false
    var hasHourlyStartTime = true
    var hourlyStartMinutes = 8 * 60
    /// The first due day of a cadence that counts from it: today's journal
    /// day until the user picks another.
    var startDate: Date = Calendar.current.journalDay(for: .now)
    var maxPerDay: Int?

    // Times & reminders
    var timingMode: MedTimingMode = .fixedTimes
    var times: [MedReminderTime] = []
    var hasWindowStart = false
    var windowStartMinutes = MedTimingMode.defaultWindowStartMinutes
    var cutoffMinutes = MedTimingMode.defaultCutoffMinutes
    var preCutoffLead: PreCutoffLeadChoice = .thirty
    var remind = true
    var useAlarm = false
    var alarmAuthStatus: MedAlarmAuthorizationStatus = MedAlarmManager.authorizationStatus

    // Quiet tier — `userTouchedQuiet` keeps the supplement smart-default from
    // overriding an explicit choice when the substance changes afterwards.
    var isQuiet = false
    var userTouchedQuiet = false

    var selectedSubstance: Substance?
    /// The brand the user picked ("Concerta"), kept so the med logs — and its
    /// "done today" check joins — as that form, not the canonical family.
    /// `nil` when they picked the canonical name. See ``QuickLogDose/identityKey``.
    var productName: String?
    /// The hormone ester the med is taken as ("Valerate"), or a salt carried in
    /// from an import. Logged onto every dose, so Hormone Levels models the
    /// ester actually taken.
    var saltForm: String?
    var availableRoutes: [RouteOfAdministration] = RouteOfAdministration.allCases

    // Product — a liquid, or a compound of several substances, is saved as a
    // combination product (``MedProductDraft``) that the med then names.

    /// Several substances in one product (co-codamol), rather than one.
    var isCompounded = false
    var product = MedProductDraft()
    /// Whether the user picked a schedule, so switching to a product keeps it
    /// rather than moving it to As needed on their behalf.
    var scheduleTouched = false

    /// Taken by volume, each component's amount per mL.
    var isLiquid: Bool {
        get { product.isLiquid }
        set { product.isLiquid = newValue }
    }

    /// The med is a product rather than a plain substance: a liquid, a
    /// compound, or a product already saved (one solid component included).
    var isProduct: Bool {
        isCompounded || isLiquid || product.existing != nil
    }

    var isAsNeeded: Bool {
        schedule == .asNeeded
    }

    var isHourlyInterval: Bool {
        schedule == .everyNHours
    }

    var supportsShiftingInterval: Bool {
        guard !isAsNeeded else { return false }
        return isHourlyInterval || frequency.intervalDays(custom: intervalDays) != nil
    }

    var isValidWindow: Bool {
        !hasWindowStart || MedSchedule.isValidWindow(startMinutes: windowStartMinutes, cutoffMinutes: cutoffMinutes)
    }

    var frequency: DoseFrequency {
        if case let .frequency(freq) = schedule { freq } else { .daily }
    }
}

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
    @Query private var notificationPreferences: [NotificationPreferences]

    private var isEditing: Bool {
        item != nil
    }

    private let defaultUnits = ["mg", "g", "µg", "mL", "IU", "drops", "puffs"]

    private var currentUnits: [String] {
        let aliases = CustomUnitStore.shared
            .mergedAliases(for: draft.selectedSubstance, named: draft.substance)
            .map(\.label)
        var ordered: [String] = []
        if let sub = draft.selectedSubstance {
            ordered.append(MedDefaultUnit.unit(for: sub, route: draft.route))
        }
        let current = MedDefaultUnit.normalized(draft.unit)
        if !current.isEmpty, !ordered.contains(current) {
            ordered.append(current)
        }
        for label in aliases where !ordered.contains(label) {
            ordered.append(label)
        }
        let routeUnits = draft.selectedSubstance?.routes.map { MedDefaultUnit.normalized($0.unit) } ?? []
        for unit in routeUnits + defaultUnits where !ordered.contains(unit) {
            ordered.append(unit)
        }
        return ordered
    }

    private var offersReconstitutionCalculator: Bool {
        if draft.isProduct {
            if draft.isLiquid { return true }
            return draft.product.components.contains { component in
                ReconstitutionDefaults.appliesToMedication(
                    unit: component.unit,
                    route: component.route,
                    suppliedForm: nil,
                )
            }
        }
        return ReconstitutionDefaults.appliesToMedication(
            unit: draft.unit,
            route: draft.route,
            suppliedForm: draft.selectedSubstance?.peptideProfile?.suppliedForm,
        )
    }

    private var reconstitutionDefaults: ReconstitutionDefaults {
        if draft.isProduct {
            let lead = draft.product.components.first
            let leadSubstance = lead.flatMap { SubstanceLibrary.lookup($0.substance) }
            let title = draft.product.trimmedName.isEmpty
                ? (lead?.displayName ?? String(localized: "Medication"))
                : draft.product.trimmedName
            return ReconstitutionDefaults.forMedication(
                name: title,
                amount: lead?.amount ?? (draft.amount ?? 0),
                unit: lead?.unit ?? draft.product.savedUnitWord,
                substance: leadSubstance,
            )
        }
        let title: String = if let productName = draft.productName, !productName.isEmpty {
            productName
        } else if !draft.substance.isEmpty {
            CustomSubstanceStore.shared.displayName(for: draft.substance)
        } else {
            String(localized: "Medication")
        }
        return ReconstitutionDefaults.forMedication(
            name: title,
            amount: draft.amount ?? 0,
            unit: draft.unit,
            substance: draft.selectedSubstance,
        )
    }

    private var askAgainCadence: [Int] {
        notificationPreferences.first?.askAgainDefaultMinutes ?? [10]
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    // The kind is chosen once: a saved product keeps it, since
                    // a count of pills and a volume mean different doses.
                    if !isEditing, draft.product.existing == nil {
                        kindSection
                    }
                    if draft.isProduct {
                        MedProductNameSection(draft: draft.product, isCompounded: draft.isCompounded)
                        MedProductUnitSection(draft: draft.product, isCompounded: draft.isCompounded)
                        MedProductComponentsSection(draft: draft.product, allowsSeveral: draft.isCompounded) {
                            showsComponentPicker = true
                        }
                        MedProductDoseSection(amount: $draft.amount, unitWord: draft.product.unitWord, isLiquid: draft.isLiquid)
                        if offersReconstitutionCalculator {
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
                        substanceSection
                        dosageSection
                    }
                    scheduleSection
                    quietSection
                }
                .listRowBackground(CardBackground())
            }
            .productComponentPicker(
                isPresented: $showsComponentPicker,
                draft: draft.product,
                allowsSeveral: draft.isCompounded,
            )
            .sheet(isPresented: $showingReconstitutionCalculator) {
                ReconstitutionCalculatorSheet(defaults: reconstitutionDefaults)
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
                    if canSave {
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
            .onAppear(perform: loadItem)
        }
    }

    /// A schedule that makes sense, a substance (or a complete product), and an amount.
    private var canSave: Bool {
        guard !(draft.frequency == .specificDays && !draft.isHourlyInterval && draft.selectedWeekdays.isEmpty) else { return false }
        if !draft.isAsNeeded, !draft.isHourlyInterval, draft.timingMode == .timeWindow, !draft.isValidWindow {
            return false
        }
        if draft.isProduct {
            return draft.product.canSave && (draft.amount ?? 0) > 0
        }
        return !draft.substance.isEmpty && draft.amount != nil
    }

    // MARK: Sections

    /// One substance or a compound of several, and solid or liquid. Anything
    /// but a single solid substance is saved as a product.
    private var kindSection: some View {
        @Bindable var draft = draft
        return Section {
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

    private var substanceSection: some View {
        @Bindable var draft = draft
        return Section("Med") {
            SubstanceSearchField(text: $draft.substance, keepsMatchedName: true) { selected, product in
                selectSubstance(selected, product: product)
            } onCustom: {
                useCustomSubstance()
            }
        }
    }

    private var dosageSection: some View {
        @Bindable var draft = draft
        return Section {
            HStack {
                TextField("Amount", value: $draft.amount, format: .number)
                    .accessibilityLabel(Text("Amount"))
                    .accessibilityIdentifier("medForm.amount")
                    .decimalKeyboard()
                Picker("Unit", selection: $draft.unit) {
                    ForEach(currentUnits, id: \.self) { Text($0) }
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
                    EsterPicker.revalidate(&draft.saltForm, against: esterForms)
                }
            }
            EsterPicker(forms: esterForms, selection: $draft.saltForm, style: .formRow)
            if offersReconstitutionCalculator {
                Button {
                    showingReconstitutionCalculator = true
                } label: {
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

    /// The esters offered for the picked substance on the current route
    /// (Estradiol → Cypionate / Valerate / Enanthate); empty for a product, a
    /// custom substance, or a route the esters don't apply to.
    private var esterForms: [String] {
        guard !draft.isProduct else { return [] }
        return EsterPicker.forms(
            forSubstanceName: draft.substance,
            uid: draft.selectedSubstance?.substanceUID,
            route: draft.route,
        )
    }

    private var scheduleSection: some View {
        @Bindable var draft = draft
        return Section {
            Picker("Repeats", selection: scheduleBinding) {
                Text(DoseFrequency.daily.displayName).tag(MedScheduleChoice.frequency(.daily))
                Text("Every N hours").tag(MedScheduleChoice.everyNHours)
                ForEach(DoseFrequency.allCases.filter { $0 != .daily }) { freq in
                    Text(freq.displayName).tag(MedScheduleChoice.frequency(freq))
                }
                Text("As needed").tag(MedScheduleChoice.asNeeded)
            }

            if draft.isAsNeeded {
                Stepper(value: dailyLimit, in: 0 ... 12) {
                    if let limit = draft.maxPerDay {
                        Text("Up to \(limit)× daily")
                    } else {
                        Text("No daily limit entered")
                    }
                }
            } else if draft.isHourlyInterval {
                hourlyRows
            } else {
                if draft.frequency == .specificDays {
                    WeekdayPicker(selection: $draft.selectedWeekdays)
                }

                if draft.frequency == .everyNDays {
                    Stepper(value: $draft.intervalDays, in: DoseFrequency.intervalRange) {
                        Text("Every \(draft.intervalDays) days")
                    }
                }

                if draft.frequency.countsFromStartDate {
                    DatePicker("Starting from", selection: $draft.startDate, displayedComponents: .date)
                        .accessibilityLabel("Starting from")
                        .accessibilityIdentifier("medForm.startDate")
                }

                if draft.supportsShiftingInterval {
                    Toggle("Shift next dose from last taken", isOn: $draft.shiftsFromLastDose)
                        .accessibilityIdentifier("medForm.shiftsFromLastDose")
                }

                Picker("Timing", selection: $draft.timingMode.animation()) {
                    Text("Fixed Times").tag(MedTimingMode.fixedTimes)
                    Text("Time Window").tag(MedTimingMode.timeWindow)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if draft.timingMode == .timeWindow {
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
    }

    /// Hourly interval controls: interval hours stepper, shifting toggle,
    /// optional starting time, and reminder switches.
    private var hourlyRows: some View {
        @Bindable var draft = draft
        return Group {
            Stepper(value: $draft.intervalHours, in: DailyDoseItem.intervalHoursRange) {
                Text("Every \(draft.intervalHours) hours")
            }
            Toggle("Shift next dose from last taken", isOn: $draft.shiftsFromLastDose)
                .accessibilityIdentifier("medForm.shiftsFromLastDose")
            Toggle("Starting Time", isOn: $draft.hasHourlyStartTime.animation())
                .accessibilityIdentifier("medForm.hasHourlyStartTime")
            if draft.hasHourlyStartTime {
                DatePicker("First dose", selection: hourlyStartBinding, displayedComponents: .hourAndMinute)
                    .accessibilityLabel("First dose")
                    .accessibilityIdentifier("medForm.hourlyStart")
            }
            Toggle("Remind Me", isOn: $draft.remind)
                .accessibilityIdentifier("medForm.remind")
            #if os(iOS) && !SKIP
                if draft.remind, !draft.isQuiet, MedAlarmManager.isSupported {
                    Toggle(isOn: alarmBinding) {
                        Label("Alarm", systemImage: "alarm")
                    }
                    .accessibilityIdentifier("medForm.alarm")
                }
            #endif
        }
    }

    /// One row per time, the button that adds one, and the reminder switch.
    private var timeRows: some View {
        @Bindable var draft = draft
        return Group {
            ForEach($draft.times) { $time in
                VStack(alignment: .leading, spacing: 0) {
                    DatePicker(
                        selection: clockBinding(for: $time),
                        displayedComponents: .hourAndMinute,
                    ) {
                        Text(MedTimeGroup.group(forMinutes: time.minutes).label)
                    }
                    // What that time actually does — onset, easing off, and (for
                    // the wake-promoting classes) how it sits against sleep.
                    // Silent when the med has no acute profile to state.
                    if let consequence {
                        MedTimeConsequenceLine(consequence: consequence, minutesOfDay: time.minutes)
                    }
                }
                // Deletes by identity, never an offset; see MedDetailView's times.
                .swipeActions(edge: .trailing) {
                    Button("Delete", role: .destructive) {
                        let id = time.id
                        withAnimation(.snappy) { draft.times.removeAll { $0.id == id } }
                    }
                }
            }

            Button {
                withAnimation(.snappy) { draft.times.append(MedReminderTime(minutes: nextSuggestedTime())) }
            } label: {
                Label(draft.times.isEmpty ? "Add a Time" : "Add Time", systemImage: "plus.circle.fill")
            }

            if !draft.times.isEmpty {
                Toggle("Remind Me", isOn: $draft.remind)
                    .accessibilityIdentifier("medForm.remind")
                #if os(iOS) && !SKIP
                    if draft.remind, !draft.isQuiet, MedAlarmManager.isSupported {
                        Toggle(isOn: alarmBinding) {
                            Label("Alarm", systemImage: "alarm")
                        }
                        .accessibilityIdentifier("medForm.alarm")
                    }
                #endif
            }
        }
    }

    /// Daily-window controls: optional start time, cutoff ("Take by"), and conditional
    /// pre-cutoff reminder lead time.
    private var windowRows: some View {
        @Bindable var draft = draft
        return Group {
            Toggle("Window Start", isOn: $draft.hasWindowStart.animation())
                .accessibilityIdentifier("medForm.hasWindowStart")
            if draft.hasWindowStart {
                DatePicker(
                    "Opens at",
                    selection: windowStartBinding,
                    displayedComponents: .hourAndMinute,
                )
                .accessibilityLabel("Opens at")
                .accessibilityIdentifier("medForm.windowStart")
            }
            DatePicker(
                "Take by",
                selection: cutoffBinding,
                displayedComponents: .hourAndMinute,
            )
            .accessibilityLabel("Take by")
            .accessibilityIdentifier("medForm.windowCutoff")
            Toggle("Remind Me", isOn: $draft.remind)
                .accessibilityIdentifier("medForm.remind")
            if draft.remind {
                Picker("Before Cutoff", selection: $draft.preCutoffLead) {
                    ForEach(PreCutoffLeadChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                #if os(iOS) && !SKIP
                    if !draft.isQuiet, MedAlarmManager.isSupported {
                        Toggle(isOn: alarmBinding) {
                            Label("Alarm", systemImage: "alarm")
                        }
                        .accessibilityIdentifier("medForm.alarm")
                    }
                #endif
            }
        }
    }

    /// The onset/wear-off/sleep readout for the picked med and route, resolved
    /// once for the whole section — every time row shares it, only the clock
    /// anchor differs. `nil` for a hand-typed substance or a chronic med with no
    /// acute profile, in which case the rows stay bare.
    private var consequence: MedTimeConsequence? {
        MedTimeConsequence.resolve(substance: draft.selectedSubstance, route: draft.route)
    }

    private var quietSection: some View {
        Section {
            Toggle("Quiet Med", isOn: quietBinding)
                .accessibilityIdentifier("medForm.quiet")
        } footer: {
            Text("Lists under Supplements, hides from timeline graphs, and groups reminders by time of day.")
        }
    }

    @ViewBuilder
    private var scheduleFooter: some View {
        if draft.isAsNeeded {
            Text("Never marked missed. Setting a daily limit enables cumulative dose warnings.")
        } else if draft.isHourlyInterval {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if draft.shiftsFromLastDose {
                    Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
                } else {
                    Text("Repeats every \(draft.intervalHours) hours.")
                }
                if draft.remind {
                    #if os(iOS) && !SKIP
                        if !draft.isQuiet, MedAlarmManager.isSupported {
                            if draft.alarmAuthStatus == .unsupported {
                                Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                            } else if draft.useAlarm {
                                if draft.alarmAuthStatus == .denied {
                                    Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                                } else {
                                    Text("Rings an alarm at each time, even in Silent or Focus mode.")
                                }
                            }
                        } else if draft.isQuiet {
                            Text("Reminds quietly without an alarm.")
                        }
                    #else
                        if draft.isQuiet {
                            Text("Reminds quietly without an alarm.")
                        }
                    #endif
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if draft.frequency == .specificDays, draft.selectedWeekdays.isEmpty {
                    Text("Select at least one day.")
                }
                if draft.supportsShiftingInterval, draft.shiftsFromLastDose {
                    Text("Taking a dose late shifts the next due time and reminder forward from when you logged it.")
                }
                if draft.timingMode == .timeWindow {
                    if !draft.isValidWindow {
                        Text("Window start must be before the cutoff time.")
                            .foregroundStyle(.red)
                    } else if draft.remind {
                        let fireMinutes = MedSchedule.preCutoffReminderMinutes(
                            cutoffMinutes: draft.cutoffMinutes,
                            leadMinutes: draft.preCutoffLead.rawValue,
                            windowStartMinutes: draft.hasWindowStart ? draft.windowStartMinutes : nil,
                        )
                        if draft.isQuiet {
                            Text("Reminds quietly at \(ClockTime.text(fireMinutes)) only if not yet logged.")
                        } else {
                            #if os(iOS) && !SKIP
                                if MedAlarmManager.isSupported, draft.alarmAuthStatus == .unsupported {
                                    Text("Alarms aren't available on this device. Piru will send a regular notification at \(ClockTime.text(fireMinutes)) if not yet logged.")
                                } else if draft.useAlarm, MedAlarmManager.isSupported {
                                    if draft.alarmAuthStatus == .denied {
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
                    } else {
                        Text("Marked missed after \(ClockTime.text(draft.cutoffMinutes)), still loggable if taken late.")
                    }
                } else if draft.times.isEmpty {
                    Text("No set time. This med still counts toward adherence once per due day.")
                } else if draft.remind {
                    if draft.isQuiet {
                        Text("Shares one grouped reminder per time of day with your other quiet meds.")
                    } else {
                        #if os(iOS) && !SKIP
                            if MedAlarmManager.isSupported, draft.alarmAuthStatus == .unsupported {
                                Text("Alarms aren't available on this device. Piru will send a regular notification instead.")
                            } else if draft.useAlarm, MedAlarmManager.isSupported {
                                if draft.alarmAuthStatus == .denied {
                                    Text("Alarms are turned off in Settings. Piru will send a regular notification instead.")
                                } else {
                                    Text("Rings an alarm at each time, even in Silent or Focus mode.")
                                }
                            } else {
                                Text("A reminder at each time. If you don't log it, Piru asks again \(askAgainListText) later.")
                            }
                        #else
                            Text("A reminder at each time. If you don't log it, Piru asks again \(askAgainListText) later.")
                        #endif
                    }
                }
                if draft.timingMode == .fixedTimes, !draft.times.isEmpty, consequence != nil {
                    Text("Estimated onset and offset times come from this med's duration data, using the same model as the timeline.")
                }
            }
        }
    }

    // MARK: Bindings & helpers

    /// The schedule picker, recording that the user chose one.
    private var scheduleBinding: Binding<MedScheduleChoice> {
        Binding(
            get: { draft.schedule },
            set: { newValue in
                // The first cadence that counts from a start date counts from
                // today, never from the day the med was first saved. A daily
                // or weekday schedule hides its start date, so one still ahead
                // comes back to today rather than hiding the med until then.
                let countedFromStart = !draft.isAsNeeded && !draft.isHourlyInterval && draft.frequency.countsFromStartDate
                draft.schedule = newValue
                draft.scheduleTouched = true
                if !draft.supportsShiftingInterval {
                    draft.shiftsFromLastDose = false
                }
                let today = Calendar.current.journalDay(for: .now)
                if !draft.isAsNeeded, !draft.isHourlyInterval, draft.frequency.countsFromStartDate {
                    if !countedFromStart { draft.startDate = today }
                } else {
                    draft.startDate = min(draft.startDate, today)
                }
            },
        )
    }

    private var quietBinding: Binding<Bool> {
        Binding(
            get: { draft.isQuiet },
            set: { newValue in
                draft.isQuiet = newValue
                draft.userTouchedQuiet = true
            },
        )
    }

    #if os(iOS) && !SKIP
        private var alarmBinding: Binding<Bool> {
            Binding(
                get: { draft.useAlarm },
                set: { isOn in
                    guard isOn else {
                        draft.useAlarm = false
                        return
                    }
                    let status = MedAlarmManager.authorizationStatus
                    draft.alarmAuthStatus = status
                    switch status {
                    case .authorized, .denied:
                        draft.useAlarm = true
                    case .unsupported:
                        draft.useAlarm = false
                    case .notDetermined:
                        draft.useAlarm = true
                        Task {
                            let granted = await MedAlarmManager.requestAuthorization()
                            draft.alarmAuthStatus = granted
                            if granted == .unsupported {
                                draft.useAlarm = false
                            }
                        }
                    }
                },
            )
        }
    #endif

    /// Stepper binding where 0 renders as "No daily limit entered" (`maxPerDay == nil`).
    private var dailyLimit: Binding<Int> {
        Binding(
            get: { draft.maxPerDay ?? 0 },
            set: { draft.maxPerDay = $0 == 0 ? nil : $0 },
        )
    }

    private func clockBinding(for time: Binding<MedReminderTime>) -> Binding<Date> {
        Binding(
            get: { ClockTime.date(time.wrappedValue.minutes) },
            set: { time.wrappedValue.minutes = ClockTime.minutes(of: $0) },
        )
    }

    private var windowStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.windowStartMinutes) },
            set: { draft.windowStartMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var cutoffBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.cutoffMinutes) },
            set: { draft.cutoffMinutes = ClockTime.minutes(of: $0) },
        )
    }

    private var hourlyStartBinding: Binding<Date> {
        Binding(
            get: { ClockTime.date(draft.hourlyStartMinutes) },
            set: { draft.hourlyStartMinutes = ClockTime.minutes(of: $0) },
        )
    }

    /// The next time to append: 9:00 for the first, then 6 hours after the
    /// latest existing time (capped to late evening) — a sensible booster gap
    /// the user adjusts with one tap.
    private func nextSuggestedTime() -> Int {
        guard let latest = draft.times.map(\.minutes).max() else { return 9 * 60 }
        return min(latest + 6 * 60, 22 * 60)
    }

    private var askAgainListText: String {
        askAgainCadence.map { String(localized: "\($0) min") }.joined(separator: ", ")
    }

    private func selectSubstance(_ sub: Substance, product: String? = nil) {
        draft.selectedSubstance = sub
        let trimmed = product?.trimmingCharacters(in: .whitespaces)
        let alias = (trimmed?.isEmpty == false) ? trimmed : nil
        // An ester alias ("Estradiol Valerate") names the ester, not a product,
        // and starts on the ester's injection route — the split the quick-log
        // search row makes.
        let ester = alias.flatMap(SubstanceLibrary.saltForm(for:))
            .flatMap { SubstanceStore.shared.isEster($0, forParentUID: sub.substanceUID) ? $0 : nil }
        let named = NamedSubstance(substance: sub, productName: ester == nil ? alias : nil, saltForm: ester)
        draft.productName = named.productName
        draft.saltForm = named.saltForm
        draft.route = named.esterRoute ?? sub.defaultRoute
        draft.unit = MedDefaultUnit.unit(for: sub, route: draft.route)
        draft.availableRoutes = sub.orderedRoutes
        // Supplements default into the Quiet tier — a smart default only, so
        // it never overrides a choice the user already made.
        if !draft.userTouchedQuiet {
            draft.isQuiet = sub.category == .supplement
        }
    }

    private func useCustomSubstance() {
        draft.selectedSubstance = nil
        // A hand-typed custom substance names no catalog product or ester.
        draft.productName = nil
        draft.saltForm = nil
        draft.availableRoutes = RouteOfAdministration.allCases
    }

    /// The identity to stamp on the saved item, derived from the picked product
    /// (or its canonical name): the PSID family plus the release/isomer the name
    /// resolves to, and the user's product word. Mirrors the quick-log capture, so
    /// a "Concerta" med joins the same identity a Concerta dose logs under.
    private func resolvedIdentity() -> (uid: String?, isomer: String?, release: String?, product: String?) {
        let product = (draft.productName?.isEmpty == false) ? draft.productName : nil
        let nameForFacets = product ?? draft.substance
        return (
            draft.selectedSubstance?.substanceUID,
            SubstanceLibrary.isomer(for: nameForFacets),
            SubstanceLibrary.releaseForm(for: nameForFacets),
            product,
        )
    }

    private func loadItem() {
        if let item {
            // Show the brand the med was saved under ("Medikinet") in the field,
            // while identity resolution below still keys off the canonical name.
            draft.substance = item.productName ?? item.substance
            draft.amount = item.amount
            draft.unit = item.unit
            draft.route = item.route
            if item.isAsNeeded {
                draft.schedule = .asNeeded
            } else if let hours = item.intervalHours, hours > 0 {
                draft.schedule = .everyNHours
                draft.intervalHours = hours
                draft.hasHourlyStartTime = !item.reminderTimesMinutes.isEmpty
                draft.hourlyStartMinutes = item.reminderTimesMinutes.min() ?? (8 * 60)
            } else {
                draft.schedule = .frequency(item.frequency)
            }
            draft.shiftsFromLastDose = item.shiftsFromLastDose
            draft.selectedWeekdays = Set(item.frequencyDays)
            draft.intervalDays = item.frequencyIntervalDays
            draft.startDate = item.startDate == .distantPast ? Calendar.current.journalDay(for: .now) : item.startDate
            draft.maxPerDay = item.maxPerDay
            draft.times = item.reminderTimesMinutes.map { MedReminderTime(minutes: $0) }
            if let cutoff = item.cutoffMinutes {
                draft.timingMode = .timeWindow
                draft.cutoffMinutes = cutoff
                draft.hasWindowStart = item.windowStartMinutes != nil
                draft.windowStartMinutes = item.windowStartMinutes ?? MedTimingMode.defaultWindowStartMinutes
                draft.preCutoffLead = PreCutoffLeadChoice.nearest(to: item.preCutoffReminderMinutes)
            } else {
                draft.timingMode = .fixedTimes
            }
            draft.remind = item.remind
            draft.useAlarm = item.useAlarm
            draft.alarmAuthStatus = MedAlarmManager.authorizationStatus
            draft.isQuiet = item.isQuiet
            draft.userTouchedQuiet = true
            draft.scheduleTouched = true
            draft.productName = item.productName
            draft.saltForm = item.saltForm

            if let product = CustomSubstanceStore.shared.combination(named: item.substance) {
                draft.product = MedProductDraft(product: product)
                draft.isCompounded = (product.components?.count ?? 0) > 1
            } else if let match = SubstanceLibrary.lookup(item.substance),
                      match.name.lowercased() == item.substance.lowercased() {
                draft.selectedSubstance = match
                draft.availableRoutes = match.orderedRoutes
            }
        }
    }

    /// What the med names: a saved product (written to the custom store
    /// here), or a substance. `nil` when the product's name is taken.
    private func savedSubstance() -> (
        substance: String, unit: String, route: RouteOfAdministration,
        identity: (uid: String?, isomer: String?, release: String?, product: String?),
    )? {
        if draft.isProduct {
            let store = CustomSubstanceStore.shared
            guard !draft.product.nameIsTaken(in: store) else { return nil }
            let entry = draft.product.makeEntry()
            if let existing = draft.product.existing {
                store.update(entry)
                if existing.name != entry.name {
                    MedProductStore.rename(existing.name, to: entry.name, in: modelContext)
                }
            } else {
                store.add(entry)
            }
            // A product carries no catalog identity of its own: its components do.
            return (entry.name, entry.unit, entry.defaultRoute, (nil, nil, nil, nil))
        }
        // The field text may read as the brand the user picked ("Medikinet"); the
        // stored substance is always the canonical family (Methylphenidate), with
        // the brand kept separately in `productName`. A hand-typed custom substance
        // has no `selectedSubstance`, so its typed name is the substance.
        return (draft.selectedSubstance?.name ?? draft.substance, draft.unit, draft.route, resolvedIdentity())
    }

    private func save() {
        guard canSave, let parsedAmount = draft.amount else { return }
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

        if previousWasCustomMed,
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

        // Reschedule from the saved state — times, remind, quiet grouping,
        // and Ask Again cadence all feed the pending-notification set.
        DoseNotificationManager.syncMedReminders(in: modelContext)
        dismiss()
    }
}
