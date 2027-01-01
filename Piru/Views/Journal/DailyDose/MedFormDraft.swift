import SwiftData
import SwiftUI

/// One reminder time on the med, carried with a stable identity. The times
/// list is edited by row (add, delete, drag) while a DatePicker in each row
/// reads its own value — an index-keyed `ForEach` crashes here, because a
/// delete shrinks the array before SwiftUI reconciles the children and a
/// stale index subscripts out of range. Identity keeps every row bound to
/// its own element, never to a position.
struct MedReminderTime: Identifiable {
    let id = UUID()
    var minutes: Int
}

/// The form's edit draft — one `@Observable` model instead of a pile of
/// `@State` fields, so the form has a single source of mutable state and
/// each section invalidates from the draft it actually reads.
@Observable
@MainActor
final class MedFormDraft {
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

    private static let defaultUnits = ["mg", "g", "µg", "mL", "IU", "drops", "puffs"]

    /// A schedule that makes sense, a substance (or a complete product), and an amount.
    var canSave: Bool {
        guard !(frequency == .specificDays && !isHourlyInterval && selectedWeekdays.isEmpty) else { return false }
        if !isAsNeeded, !isHourlyInterval, timingMode == .timeWindow, !isValidWindow {
            return false
        }
        if isProduct {
            return product.canSave && (amount ?? 0) > 0
        }
        return !substance.isEmpty && amount != nil
    }

    /// The units the picker offers: the substance's own for its route, the
    /// current one, its aliases, then the common units.
    var unitOptions: [String] {
        let aliases = CustomUnitStore.shared
            .mergedAliases(for: selectedSubstance, named: substance)
            .map(\.label)
        var ordered: [String] = []
        if let sub = selectedSubstance {
            ordered.append(MedDefaultUnit.unit(for: sub, route: route))
        }
        let current = MedDefaultUnit.normalized(unit)
        if !current.isEmpty, !ordered.contains(current) {
            ordered.append(current)
        }
        for label in aliases where !ordered.contains(label) {
            ordered.append(label)
        }
        let routeUnits = selectedSubstance?.routes.map { MedDefaultUnit.normalized($0.unit) } ?? []
        for unit in routeUnits + Self.defaultUnits where !ordered.contains(unit) {
            ordered.append(unit)
        }
        return ordered
    }

    var offersReconstitutionCalculator: Bool {
        if isProduct {
            if isLiquid { return true }
            return product.components.contains { component in
                ReconstitutionDefaults.appliesToMedication(
                    unit: component.unit,
                    route: component.route,
                    suppliedForm: nil,
                )
            }
        }
        return ReconstitutionDefaults.appliesToMedication(
            unit: unit,
            route: route,
            suppliedForm: selectedSubstance?.peptideProfile?.suppliedForm,
        )
    }

    var reconstitutionDefaults: ReconstitutionDefaults {
        if isProduct {
            let lead = product.components.first
            let leadSubstance = lead.flatMap { SubstanceLibrary.lookup($0.substance) }
            let title = product.trimmedName.isEmpty
                ? (lead?.displayName ?? String(localized: "Medication"))
                : product.trimmedName
            return ReconstitutionDefaults.forMedication(
                name: title,
                amount: lead?.amount ?? (amount ?? 0),
                unit: lead?.unit ?? product.savedUnitWord,
                substance: leadSubstance,
            )
        }
        let title: String = if let productName, !productName.isEmpty {
            productName
        } else if !substance.isEmpty {
            CustomSubstanceStore.shared.displayName(for: substance)
        } else {
            String(localized: "Medication")
        }
        return ReconstitutionDefaults.forMedication(
            name: title,
            amount: amount ?? 0,
            unit: unit,
            substance: selectedSubstance,
        )
    }

    /// The esters offered for the picked substance on the current route
    /// (Estradiol → Cypionate / Valerate / Enanthate); empty for a product, a
    /// custom substance, or a route the esters don't apply to.
    var esterForms: [String] {
        guard !isProduct else { return [] }
        return EsterPicker.forms(
            forSubstanceName: substance,
            uid: selectedSubstance?.substanceUID,
            route: route,
        )
    }

    /// The onset/wear-off/sleep readout for the picked med and route, shared by
    /// every time row, which differ only in the clock anchor. `nil` for a hand-typed substance or a chronic med with no
    /// acute profile, in which case the rows stay bare.
    var timeConsequence: MedTimeConsequence? {
        MedTimeConsequence.resolve(
            substance: selectedSubstance, route: route,
            productDuration: DoseEntry.productDuration(named: productName, releaseForm: nil),
        )
    }

    /// The next time to append: 9:00 for the first, then 6 hours after the
    /// latest existing time (capped to late evening) — a sensible booster gap
    /// the user adjusts with one tap.
    func nextSuggestedTime() -> Int {
        guard let latest = times.map(\.minutes).max() else { return 9 * 60 }
        return min(latest + 6 * 60, 22 * 60)
    }

    /// The schedule the picker chose, recording that the user chose one.
    func chooseSchedule(_ newValue: MedScheduleChoice) {
        // The first cadence that counts from a start date counts from
        // today, never from the day the med was first saved. A daily
        // or weekday schedule hides its start date, so one still ahead
        // comes back to today rather than hiding the med until then.
        let countedFromStart = !isAsNeeded && !isHourlyInterval && frequency.countsFromStartDate
        schedule = newValue
        scheduleTouched = true
        if !supportsShiftingInterval {
            shiftsFromLastDose = false
        }
        let today = Calendar.current.journalDay(for: .now)
        if !isAsNeeded, !isHourlyInterval, frequency.countsFromStartDate {
            if !countedFromStart { startDate = today }
        } else {
            startDate = min(startDate, today)
        }
    }

    /// The Quiet Med switch, recording that the user chose.
    func setQuiet(_ newValue: Bool) {
        isQuiet = newValue
        userTouchedQuiet = true
    }

    /// The catalog substance picked in the field, with the product or ester
    /// alias it was picked by.
    func select(_ sub: Substance, product: String? = nil) {
        selectedSubstance = sub
        let trimmed = product?.trimmingCharacters(in: .whitespaces)
        let alias = (trimmed?.isEmpty == false) ? trimmed : nil
        // An ester alias ("Estradiol Valerate") names the ester, not a product,
        // and starts on the ester's injection route — the split the quick-log
        // search row makes.
        let ester = alias.flatMap(SubstanceLibrary.saltForm(for:))
            .flatMap { SubstanceStore.shared.isEster($0, forParentUID: sub.substanceUID) ? $0 : nil }
        let named = NamedSubstance(substance: sub, productName: ester == nil ? alias : nil, saltForm: ester)
        productName = named.productName
        saltForm = named.saltForm
        route = named.esterRoute ?? sub.defaultRoute
        unit = MedDefaultUnit.unit(for: sub, route: route)
        availableRoutes = sub.orderedRoutes
        // Supplements default into the Quiet tier — a smart default only, so
        // it never overrides a choice the user already made.
        if !userTouchedQuiet {
            isQuiet = sub.category == .supplement
        }
    }

    /// A hand-typed name the catalog does not hold.
    func useCustomSubstance() {
        selectedSubstance = nil
        // A hand-typed custom substance names no catalog product or ester.
        productName = nil
        saltForm = nil
        availableRoutes = RouteOfAdministration.allCases
    }

    /// The identity to stamp on the saved item, derived from the picked product
    /// (or its canonical name): the PSID family plus the release/isomer the name
    /// resolves to, and the user's product word. Mirrors the quick-log capture, so
    /// a "Concerta" med joins the same identity a Concerta dose logs under.
    func resolvedIdentity() -> (uid: String?, isomer: String?, release: String?, product: String?) {
        let product = (productName?.isEmpty == false) ? productName : nil
        let nameForFacets = product ?? substance
        return (
            selectedSubstance?.substanceUID,
            SubstanceLibrary.isomer(for: nameForFacets),
            SubstanceLibrary.releaseForm(for: nameForFacets),
            product,
        )
    }

    /// The saved med's values, for editing.
    func load(_ item: DailyDoseItem) {
        // Show the brand the med was saved under ("Medikinet") in the field,
        // while identity resolution below still keys off the canonical name.
        substance = item.productName ?? item.substance
        amount = item.amount
        unit = item.unit
        route = item.route
        if item.isAsNeeded {
            schedule = .asNeeded
        } else if let hours = item.intervalHours, hours > 0 {
            schedule = .everyNHours
            intervalHours = hours
            hasHourlyStartTime = !item.reminderTimesMinutes.isEmpty
            hourlyStartMinutes = item.reminderTimesMinutes.min() ?? (8 * 60)
        } else {
            schedule = .frequency(item.frequency)
        }
        shiftsFromLastDose = item.shiftsFromLastDose
        selectedWeekdays = Set(item.frequencyDays)
        intervalDays = item.frequencyIntervalDays
        startDate = item.startDate == .distantPast ? Calendar.current.journalDay(for: .now) : item.startDate
        maxPerDay = item.maxPerDay
        times = item.reminderTimesMinutes.map { MedReminderTime(minutes: $0) }
        if let cutoff = item.cutoffMinutes {
            timingMode = .timeWindow
            cutoffMinutes = cutoff
            hasWindowStart = item.windowStartMinutes != nil
            windowStartMinutes = item.windowStartMinutes ?? MedTimingMode.defaultWindowStartMinutes
            preCutoffLead = PreCutoffLeadChoice.nearest(to: item.preCutoffReminderMinutes)
        } else {
            timingMode = .fixedTimes
        }
        remind = item.remind
        useAlarm = item.useAlarm
        alarmAuthStatus = MedAlarmManager.authorizationStatus
        isQuiet = item.isQuiet
        userTouchedQuiet = true
        scheduleTouched = true
        productName = item.productName
        saltForm = item.saltForm

        if let saved = CustomSubstanceStore.shared.combination(named: item.substance) {
            product = MedProductDraft(product: saved)
            isCompounded = (saved.components?.count ?? 0) > 1
        } else if let match = SubstanceLibrary.lookup(item.substance),
                  match.name.lowercased() == item.substance.lowercased() {
            selectedSubstance = match
            availableRoutes = match.orderedRoutes
        }
    }
}
