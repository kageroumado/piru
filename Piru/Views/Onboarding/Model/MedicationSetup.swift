import SwiftData
import SwiftUI
import WidgetKit

/// The one setup screen's answers, and the My Meds entry they become.
@Observable
@MainActor
final class MedicationSetup {
    enum Rhythm: Hashable, CaseIterable, Identifiable {
        case daily
        case everyDays
        case asNeeded

        var id: Self {
            self
        }

        var title: LocalizedStringResource {
            switch self {
            case .daily: "Every day"
            case .everyDays: "Every few days"
            case .asNeeded: "When needed"
            }
        }
    }

    let choice: MedicationChoice
    let kind: LogKind
    let title: String
    let unit: String
    /// The strengths the box is sold in, smallest first; empty when the catalog
    /// doesn't say.
    let strengths: [Double]

    /// The amount as typed, or as the picked strength reads.
    var amountText: String
    /// An amount is typed in rather than picked from ``strengths``.
    private(set) var isTyping: Bool
    var rhythm: Rhythm
    var intervalDays: Int
    /// Reminder times in minutes after midnight, in the order they were added.
    private(set) var times: [Int]
    /// When a dose taken as needed was taken.
    var takenAt = Date.now
    private(set) var isSaving = false

    static let maximumTimes = 4

    init(choice: MedicationChoice, kind: LogKind, region: String?) {
        self.choice = choice
        self.kind = kind
        title = choice.title
        let substance = SubstanceLibrary.lookup(choice.substance)
        let box = choice.productName.flatMap {
            SubstanceStore.shared.boxStrengths(brand: $0, substance: choice.substance, region: region)
        }
        let unit = box?.unit ?? choice.unit ?? substance?.unit(for: choice.route) ?? "mg"
        self.unit = unit
        strengths = box?.amounts ?? []
        // Several strengths leave the choice open: a dose accepted by default
        // would be logged every day after.
        let known = choice.scannedAmount ?? (box?.amounts.count == 1 ? box?.amounts.first : nil)
        amountText = known.map { DecimalInput.editingText($0) } ?? ""
        isTyping = box == nil || known.map { box?.amounts.contains($0) == false } == true

        switch choice.rhythm {
        case let .daily(minutes):
            rhythm = .daily
            intervalDays = DoseFrequency.defaultIntervalDays
            times = [minutes]
        case let .everyDays(days):
            rhythm = .everyDays
            intervalDays = days
            times = [MedicationChoice.Rhythm.morning]
        case .asNeeded:
            rhythm = .asNeeded
            intervalDays = DoseFrequency.defaultIntervalDays
            times = [MedicationChoice.Rhythm.morning]
        }
    }

    // MARK: Amount

    var amount: Double? {
        guard let value = DecimalInput.parse(amountText), value > 0 else { return nil }
        return value
    }

    var doseLabel: String? {
        amount.map { "\($0.doseFormatted) \(unit.unitDisplay(for: $0))" }
    }

    func pick(_ strength: Double) {
        isTyping = false
        amountText = DecimalInput.editingText(strength)
    }

    /// A strength the list doesn't have, or more than one tablet.
    func typeAmount() {
        isTyping = true
        amountText = ""
    }

    // MARK: Times

    /// The next time offered: twelve hours after the last, so the second of two
    /// lands on the other side of the day.
    func addTime() {
        guard times.count < Self.maximumTimes else { return }
        var next = ((times.last ?? MedicationChoice.Rhythm.morning) + 12 * 60) % (24 * 60)
        while times.contains(next) {
            next = (next + 60) % (24 * 60)
        }
        times.append(next)
    }

    func removeTime(at index: Int) {
        guard times.count > 1, times.indices.contains(index) else { return }
        times.remove(at: index)
    }

    func time(at index: Int) -> Date {
        ClockTime.date(times.indices.contains(index) ? times[index] : MedicationChoice.Rhythm.morning)
    }

    func setTime(_ date: Date, at index: Int) {
        guard times.indices.contains(index) else { return }
        times[index] = ClockTime.minutes(of: date)
    }

    /// The set times, earliest first, no time twice.
    var sortedTimes: [Int] {
        Array(Set(times)).sorted()
    }

    // MARK: Reminder

    /// The first reminder of the day as a clock time.
    var firstTimeLabel: String {
        ClockTime.text(sortedTimes.first ?? MedicationChoice.Rhythm.morning)
    }

    /// The reminder's own words, from the scheduler that will send it. An
    /// amount still to be entered leaves only the title.
    func reminder(hidingName: Bool) -> (title: String, message: String?) {
        let item = makeItem(amount: amount ?? 0, remind: true, sortOrder: 0)
        let plan = DoseNotificationManager.planMedRequests(
            items: [item], satisfiedSlots: [], askAgainDefault: [], followUpsAllowed: false, hidesNames: hidingName,
        )
        guard let notice = plan.primaries.first?.notice else { return (title, nil) }
        return (notice.title, amount == nil && !item.isQuiet ? nil : notice.body)
    }

    // MARK: Saving

    /// Adds it to My Meds. With `reminding`, asks the system for permission
    /// first: a refusal keeps the schedule and leaves its reminder off.
    func save(reminding: Bool, in context: ModelContext) async {
        guard let amount, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        let allowed = reminding ? await DoseNotificationManager.requestAuthorization() : false
        let item = makeItem(amount: amount, remind: allowed, sortOrder: (try? context.fetchCount(FetchDescriptor<DailyDoseItem>())) ?? 0)
        context.insert(item)
        let colors = (try? context.fetch(FetchDescriptor<SubstanceColor>())) ?? []
        SubstanceColorStore.ensureRow(for: item.substance, existing: colors, in: context)
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
        DoseNotificationManager.syncMedReminders(in: context)
    }

    func makeItem(amount: Double, remind: Bool, sortOrder: Int, now: Date = .now) -> DailyDoseItem {
        let named = choice.productName ?? choice.substance
        // Supplements fold into one quiet reminder and into the session under
        // way, as the My Meds form saves them.
        let isQuiet = kind == .supplements
        return DailyDoseItem(
            substance: choice.substance, amount: amount, unit: unit, route: choice.route, sortOrder: sortOrder,
            frequency: rhythm == .everyDays ? .everyNDays : .daily, frequencyIntervalDays: intervalDays,
            startDate: Calendar.current.journalDay(for: now), isBackgroundMed: isQuiet,
            substanceUID: SubstanceLibrary.lookup(choice.substance)?.substanceUID,
            isomer: SubstanceLibrary.isomer(for: named), releaseForm: SubstanceLibrary.releaseForm(for: named),
            saltForm: choice.saltForm, productName: choice.productName,
            reminderTimesMinutes: sortedTimes, remind: remind, isQuiet: isQuiet,
        )
    }

    /// Logs one dose taken as needed.
    func logDose(in context: ModelContext) -> LoggedLine? {
        guard let amount else { return nil }
        let named = choice.productName ?? choice.substance
        let dose = StagedDose(
            substanceName: choice.substance, amount: amount, unit: unit, route: choice.route,
            saltForm: choice.saltForm, isomer: SubstanceLibrary.isomer(for: named), productName: choice.productName,
            librarySubstance: SubstanceLibrary.lookup(choice.substance),
        )
        let entry = FirstLog.log(dose, at: takenAt, in: context)
        return LoggedLine(
            title: title, detail: doseLabel ?? "", time: entry.timestamp,
            tint: SubstanceColorStore.defaultTint(for: choice.substance),
        )
    }
}
