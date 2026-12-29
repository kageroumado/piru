import Foundation
import Testing
@testable import Piru

@Suite("DailyDoseItem")
struct DailyDoseItemTests {
    @Test
    func `Initializes with correct default values`() {
        let item = DailyDoseItem(substance: "Caffeine", amount: 200)
        #expect(item.substance == "Caffeine")
        #expect(item.amount == 200)
        #expect(item.unit == "mg")
        #expect(item.route == .oral)
        #expect(item.sortOrder == 0)
    }

    @Test
    func `Meds redesign fields default correctly`() {
        let item = DailyDoseItem(substance: "Caffeine", amount: 200)
        #expect(item.reminderTimesMinutes.isEmpty)
        #expect(item.remind == true)
        #expect(item.useAlarm == false)
        #expect(item.askAgainOverrideMinutes == nil)
        #expect(item.isQuiet == false)
        #expect(item.isAsNeeded == false)
        #expect(item.maxPerDay == nil)
        #expect(item.windowStartMinutes == nil)
        #expect(item.cutoffMinutes == nil)
        #expect(item.preCutoffReminderMinutes == nil)
        #expect(item.hasDailyWindow == false)
        #expect(item.intervalHours == nil)
        #expect(item.shiftsFromLastDose == false)
        #expect(item.isHourlyInterval == false)
        #expect(item.usesShiftingInterval == false)
    }

    @Test
    func `Reminder times round-trip through JSON backing`() {
        let item = DailyDoseItem(substance: "Methylphenidate", amount: 10, reminderTimesMinutes: [480, 780])
        #expect(item.reminderTimesMinutes == [480, 780])
        item.reminderTimesMinutes = [540]
        #expect(item.reminderTimesMinutes == [540])
        item.reminderTimesMinutes = []
        #expect(item.reminderTimesMinutes.isEmpty)
    }

    @Test
    func `Ask Again override distinguishes nil from empty`() {
        let item = DailyDoseItem(substance: "Magnesium", amount: 400)
        #expect(item.askAgainOverrideMinutes == nil) // follow global default

        item.askAgainOverrideMinutes = [] // explicit opt-out
        #expect(item.askAgainOverrideMinutes == [])

        item.askAgainOverrideMinutes = [15, 45]
        #expect(item.askAgainOverrideMinutes == [15, 45])

        item.askAgainOverrideMinutes = nil // back to global
        #expect(item.askAgainOverrideMinutes == nil)
    }

    @Test
    func `As-needed item carries its daily cap`() {
        let item = DailyDoseItem(substance: "Ibuprofen", amount: 400, isAsNeeded: true, maxPerDay: 3)
        #expect(item.isAsNeeded)
        #expect(item.maxPerDay == 3)
    }

    @Test
    func `Custom values are set correctly`() {
        let item = DailyDoseItem(
            substance: "Vitamin D",
            amount: 5_000,
            unit: "IU",
            route: .oral,
            sortOrder: 3,
        )
        #expect(item.substance == "Vitamin D")
        #expect(item.amount == 5_000)
        #expect(item.unit == "IU")
        #expect(item.sortOrder == 3)
    }

    @Test
    func `Defaults to daily frequency`() {
        let item = DailyDoseItem(substance: "Caffeine", amount: 200)
        #expect(item.frequency == .daily)
        #expect(item.frequencyDays.isEmpty)
    }

    @Test
    func `Weekly frequency with start date`() {
        let start = Date.now
        let item = DailyDoseItem(
            substance: "Testosterone",
            amount: 100,
            unit: "mg",
            route: .intramuscular,
            frequency: .weekly,
            startDate: start,
        )
        #expect(item.frequency == .weekly)
        #expect(item.startDate == start)
    }

    @Test
    func `Specific days stores weekday indices`() {
        let item = DailyDoseItem(
            substance: "Methotrexate",
            amount: 15,
            frequency: .specificDays,
            frequencyDays: [2, 4, 6],
        )
        #expect(item.frequency == .specificDays)
        #expect(item.frequencyDays == [2, 4, 6])
    }

    @Test
    func `Daily window fields activate window mode and reminder state`() {
        let item = DailyDoseItem(
            substance: "Lisdexamfetamine",
            amount: 40,
            windowStartMinutes: 7 * 60,
            cutoffMinutes: 11 * 60,
            preCutoffReminderMinutes: 30,
        )
        #expect(item.hasDailyWindow)
        #expect(item.hasConfiguredReminder)
        #expect(item.windowStartMinutes == 420)
        #expect(item.cutoffMinutes == 660)
        #expect(item.preCutoffReminderMinutes == 30)

        item.preCutoffReminderMinutes = nil
        #expect(item.hasDailyWindow)
        #expect(!item.hasConfiguredReminder)
    }

    @Test
    func `Hourly and shifting interval fields derive cadence helpers cleanly`() {
        let hourly = DailyDoseItem(
            substance: "Amoxicillin",
            amount: 500,
            intervalHours: 8,
            shiftsFromLastDose: true,
        )
        #expect(hourly.isHourlyInterval)
        #expect(hourly.supportsShiftingInterval)
        #expect(hourly.usesShiftingInterval)
        #expect(hourly.effectiveIntervalSeconds == 8.0 * 3_600)
        #expect(hourly.hasConfiguredReminder)

        let every3Days = DailyDoseItem(
            substance: "Estradiol",
            amount: 4,
            frequency: .everyNDays,
            frequencyIntervalDays: 3,
            shiftsFromLastDose: true,
        )
        #expect(!every3Days.isHourlyInterval)
        #expect(every3Days.supportsShiftingInterval)
        #expect(every3Days.usesShiftingInterval)
        #expect(every3Days.effectiveIntervalSeconds == 3.0 * 86_400)

        // Daily cadence does not use shifting intervals even if the flag is set.
        let plainDaily = DailyDoseItem(substance: "Caffeine", amount: 100, frequency: .daily, shiftsFromLastDose: true)
        #expect(!plainDaily.supportsShiftingInterval)
        #expect(!plainDaily.usesShiftingInterval)
    }

    @Test
    func `Canonical med units resolve µg, IU, and g for dose-ladderless catalog substances`() {
        #expect(MedDefaultUnit.canonicalUnit(forName: "Levothyroxine") == "µg")
        #expect(MedDefaultUnit.canonicalUnit(forName: "Vitamin D3") == "IU")
        #expect(MedDefaultUnit.canonicalUnit(forName: "Vitamin D2") == "IU")
        #expect(MedDefaultUnit.canonicalUnit(forName: "Creatine Monohydrate") == "g")
        #expect(MedDefaultUnit.canonicalUnit(forName: "BPC-157") == "µg")
        #expect(MedDefaultUnit.canonicalUnit(forName: "Sertraline") == nil)
        #expect(MedDefaultUnit.normalized("mcg") == "µg")
        #expect(MedDefaultUnit.normalized("mg") == "mg")
    }
}
