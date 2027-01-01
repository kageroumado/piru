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
            case .asNeeded: "As needed"
            }
        }
    }

    let choice: MedicationChoice
    let kind: LogKind
    let title: String
    private(set) var unit: String
    /// Routes the user can switch between on the setup screen (e.g. subcutaneous
    /// vs intramuscular for hormone esters, or oral/sublingual/transdermal/rectal
    /// for base hormones).
    let availableRoutes: [RouteOfAdministration]
    var route: RouteOfAdministration {
        didSet {
            guard route != oldValue else { return }
            if let resolved = Self.resolvedUnit(
                for: choice,
                route: route,
                substance: SubstanceLibrary.lookup(choice.substance),
                boxUnit: boxUnit,
            ) {
                unit = resolved
            }
        }
    }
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
    private(set) var isSaved = false
    @ObservationIgnored private let boxUnit: String?

    static let maximumTimes = 4

    init(choice: MedicationChoice, kind: LogKind, region: String?) {
        self.choice = choice
        self.kind = kind
        title = choice.title
        let substance = SubstanceLibrary.lookup(choice.substance)
        let box = Self.resolveBoxStrengths(for: choice, kind: kind, region: region)
        boxUnit = box?.unit
        availableRoutes = Self.routes(for: choice, kind: kind, substance: substance)
        route = choice.route
        unit = Self.resolvedUnit(for: choice, route: choice.route, substance: substance, boxUnit: box?.unit) ?? "mg"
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

    /// Fill the strength (and unit when provided) from a scanned medication box.
    func applyScanned(strength: Double?, unit scannedUnit: String? = nil) {
        if let scannedUnit, !scannedUnit.isEmpty {
            unit = scannedUnit
        }
        guard let strength, strength > 0 else { return }
        amountText = DecimalInput.editingText(strength)
        isTyping = !strengths.contains(strength)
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

    /// The reminder's own words, from the scheduler that will send it. Before
    /// a strength is picked, falls back to the un-dosed prompt so the preview
    /// reads as a notification and holds its height.
    func reminder(hidingName: Bool) -> (title: String, message: String?) {
        let item = makeItem(amount: amount ?? 0, remind: true, sortOrder: 0)
        let plan = DoseNotificationManager.planMedRequests(
            items: [item], satisfiedSlots: [], askAgainDefault: [], followUpsAllowed: false, hidesNames: hidingName,
        )
        guard let notice = plan.primaries.first?.notice else { return (title, nil) }
        if amount == nil, !hidingName, !item.isQuiet {
            return (notice.title, String(localized: "Time to log your dose."))
        }
        return (notice.title, notice.body)
    }

    // MARK: Saving

    /// Adds it to My Meds, reminder off, once per setup. The med is saved before
    /// any permission prompt: a prompt that is slow to appear then neither holds the
    /// screen nor lets a second tap, or a second setup of the same med, save it twice.
    /// Returns the saved med's `syncID`, or nil when there is nothing to save.
    func save(in context: ModelContext) -> UUID? {
        guard let amount, !isSaved else { return nil }
        isSaved = true
        let item = makeItem(amount: amount, remind: false, sortOrder: (try? context.fetchCount(FetchDescriptor<DailyDoseItem>())) ?? 0)
        context.insert(item)
        NamedRowWrite.prepare(item, in: context)
        context.saveOrLog("onboarding meds")
        WidgetCenter.shared.reloadAllTimelines()
        return item.syncID
    }

    /// Asks the system for permission, then turns the saved med's reminder on.
    /// A refusal keeps the schedule and leaves its reminder off.
    static func turnOnReminder(forMed syncID: UUID, in context: ModelContext) async {
        guard await DoseNotificationManager.requestAuthorization() else { return }
        // Fetched again: the med may have been deleted while the prompt was up.
        var descriptor = FetchDescriptor<DailyDoseItem>(predicate: #Predicate { $0.syncID == syncID })
        descriptor.fetchLimit = 1
        guard let item = try? context.fetch(descriptor).first else { return }
        item.remind = true
        context.saveOrLog("onboarding meds reminder")
        WidgetCenter.shared.reloadAllTimelines()
        DoseNotificationManager.syncMedReminders(in: context)
    }

    private static func resolveBoxStrengths(
        for choice: MedicationChoice,
        kind: LogKind,
        region: String?,
    ) -> BoxStrengths? {
        if let brand = choice.productName {
            return SubstanceStore.shared.boxStrengths(brand: brand, substance: choice.substance, region: region)
        }
        guard kind == .medication, choice.route == .oral else { return nil }
        if let localBrand = LocalBrandName.resolve(canonicalName: choice.substance, region: region, active: true),
           let brandBox = SubstanceStore.shared.boxStrengths(brand: localBrand, substance: choice.substance, region: region) {
            return brandBox
        }
        return SubstanceStore.shared.boxStrengths(brand: choice.substance, substance: choice.substance, region: region)
    }

    private static func resolvedUnit(
        for choice: MedicationChoice,
        route: RouteOfAdministration,
        substance: Substance?,
        boxUnit: String?,
    ) -> String? {
        if let boxUnit { return boxUnit }
        if route == choice.route, let preferred = choice.unit { return preferred }
        if let catalogUnit = substance?.unit(for: route) { return catalogUnit }
        return choice.unit ?? substance?.defaultUnit
    }

    private static func routes(
        for choice: MedicationChoice,
        kind: LogKind,
        substance: Substance?,
    ) -> [RouteOfAdministration] {
        guard kind == .hormones else {
            return [choice.route]
        }
        if choice.saltForm != nil {
            return orderedUnique([.subcutaneous, .intramuscular, choice.route])
        }
        switch choice.substance.lowercased() {
        case "estradiol":
            return orderedUnique([.oral, .sublingual, .transdermal, .subcutaneous, .intramuscular, choice.route])
        case "progesterone":
            return orderedUnique([.oral, .rectal, .sublingual, .transdermal, .intramuscular, choice.route])
        case "testosterone":
            return orderedUnique([.transdermal, .subcutaneous, .intramuscular, .oral, choice.route])
        default:
            let catalog = substance?.routes.map(\.route) ?? []
            return orderedUnique(
                [choice.route] + catalog + [.oral, .sublingual, .transdermal, .subcutaneous, .intramuscular, .rectal],
            )
        }
    }

    private static func orderedUnique(_ routes: [RouteOfAdministration]) -> [RouteOfAdministration] {
        var seen = Set<RouteOfAdministration>()
        return routes.filter { seen.insert($0).inserted }
    }

    func makeItem(amount: Double, remind: Bool, sortOrder: Int, now: Date = .now) -> DailyDoseItem {
        let named = choice.productName ?? choice.substance
        // Supplements fold into one quiet reminder and into the session under
        // way, as the My Meds form saves them.
        let isQuiet = kind == .supplements
        return DailyDoseItem(
            substance: choice.substance, amount: amount, unit: unit, route: route, sortOrder: sortOrder,
            frequency: rhythm == .everyDays ? .everyNDays : .daily, frequencyIntervalDays: intervalDays,
            startDate: Calendar.current.journalDay(for: now), isBackgroundMed: isQuiet,
            substanceUID: SubstanceLibrary.lookup(choice.substance)?.substanceUID,
            isomer: choice.isomer, releaseForm: SubstanceLibrary.releaseForm(for: named),
            saltForm: choice.saltForm, productName: choice.productName,
            reminderTimesMinutes: sortedTimes, remind: remind, isQuiet: isQuiet,
        )
    }
}
