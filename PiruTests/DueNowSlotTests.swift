import Foundation
import SwiftData
import Testing
@testable import Piru

/// The shared "what should I take now?" derivation behind the quick-log My
/// Meds pills' due state and the tab-bar accessory badge.
@MainActor
@Suite("DueNowSlot")
struct DueNowSlotTests {
    /// Noon today — a fixed anchor so slot windows are deterministic.
    private var noon: Date {
        Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
    }

    private func med(
        _ substance: String,
        times: [Int] = [],
        isAsNeeded: Bool = false,
        frequency: DoseFrequency = .daily,
        sortOrder: Int = 0,
    ) -> DailyDoseItem {
        DailyDoseItem(
            substance: substance, amount: 10, unit: "mg", sortOrder: sortOrder,
            frequency: frequency, reminderTimesMinutes: times,
            isAsNeeded: isAsNeeded,
        )
    }

    /// A logged dose that satisfies `item` — same substance name + route, as a
    /// tap in MyMedsCard produces. `substanceUID` lets a test give the dose a
    /// resolved identity the schedule item lacks (the desync repro below).
    private func dose(for item: DailyDoseItem, substanceUID: String? = nil, slotMinutes: Int? = nil) -> DoseEntry {
        DoseEntry(
            substance: item.substance, amount: item.amount, unit: item.unit, route: item.route,
            substanceUID: substanceUID, timestamp: noon, medSlotMinutes: slotMinutes,
        )
    }

    @Test
    func `A passed, uncovered slot is due`() {
        let slots = DueNowSlot.derive(items: [med("Sertraline", times: [480])], todayEntries: [], now: noon)
        #expect(slots.count == 1)
        #expect(slots.first?.slotMinutes == 480)
    }

    @Test
    func `A slot inside the lead window is due; beyond it is not`() {
        let soon = med("Sertraline", times: [12 * 60 + 30])
        let later = med("Melatonin", times: [22 * 60])
        let slots = DueNowSlot.derive(items: [soon, later], todayEntries: [], now: noon)
        #expect(slots.map(\.slotMinutes) == [12 * 60 + 30])
    }

    @Test
    func `Covered slots are skipped — explicit slot first, then nearest slot`() {
        let twice = med("Methylphenidate", times: [480, 11 * 60])
        // A dose checked off for the 8:00 slot covers 8:00, leaving 11:00 uncovered and past.
        let tagged = DueNowSlot.derive(items: [twice], todayEntries: [dose(for: twice, slotMinutes: 480)], now: noon)
        #expect(tagged.map(\.slotMinutes) == [11 * 60])
        // An untagged dose at noon covers the nearest slot (11:00), leaving 8:00 open.
        let untagged = DueNowSlot.derive(items: [twice], todayEntries: [dose(for: twice)], now: noon)
        #expect(untagged.map(\.slotMinutes) == [480])
        // Two doses cover both.
        let none = DueNowSlot.derive(items: [twice], todayEntries: [dose(for: twice), dose(for: twice)], now: noon)
        #expect(none.isEmpty)
    }

    @Test
    func `An anytime med is due all day until taken, and sorts behind timed slots`() {
        let vitamin = med("Vitamin D", sortOrder: 1)
        let ssri = med("Sertraline", times: [480])
        let slots = DueNowSlot.derive(items: [vitamin, ssri], todayEntries: [], now: noon)
        #expect(slots.map(\.slotMinutes) == [480, nil])
        let taken = DueNowSlot.derive(items: [vitamin], todayEntries: [dose(for: vitamin)], now: noon)
        #expect(taken.isEmpty)
    }

    @Test
    func `PRN meds and off-day schedules never appear`() throws {
        let prn = med("Ibuprofen", isAsNeeded: true)
        // Weekly med starting long ago on a different weekday than today —
        // pick a start date 3 days back so today is an off-day.
        let weekly = med("B12", times: [480], frequency: .weekly)
        weekly.startDate = try #require(Calendar.current.date(byAdding: .day, value: -3, to: noon))
        let slots = DueNowSlot.derive(items: [prn, weekly], todayEntries: [], now: noon)
        #expect(slots.isEmpty)
    }

    // MARK: My Meds pills

    @Test
    func `A group pill is due for the member whose slot opened, in that slot's own group`() {
        // 8:00 and 20:00: the morning slot is open at noon, the evening one is
        // not, so only the Morning pill wears the due state.
        let twice = med("Methylphenidate", times: [480, 20 * 60])
        let later = med("Melatonin", times: [22 * 60])
        let vitamin = med("Vitamin D")
        let content = QuickLogContentModel()
        let groups = content.makeDailyGroups(dailyDoseItems: [twice, later, vitamin], now: noon)
        let byID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })

        #expect(byID["morning"]?.due.map(\.item.substance) == ["Methylphenidate"])
        #expect(byID["morning"]?.dueSlotMinutes == 480)
        #expect(byID["evening"]?.isDue == false)
        #expect(byID["night"]?.isDue == false)
        // An anytime med is due all day, with no slot time to show.
        #expect(byID["anytime"]?.isDue == true)
        #expect(byID["anytime"]?.dueSlotMinutes == nil)
    }

    @Test
    func `Staging the due pill's member flips it to staged`() throws {
        let item = med("Sertraline", times: [480])
        let content = QuickLogContentModel()
        let group = try #require(content.makeDailyGroups(dailyDoseItems: [item], now: noon).first)
        #expect(group.isDue)

        let tray = DoseTrayModel()
        #expect(!tray.isPillStaged(group.id))

        // The pill's own tap; it reads its state back from what it staged.
        tray.togglePill(group.id, meds: group.items, colorLookup: [:])
        #expect(tray.isPillStaged(group.id))
        #expect(tray.staged.count == 1)
    }

    /// The search badge reads this list, so a med off its schedule today still
    /// counts, though it has no pill.
    @Test
    func `My Meds are known by lowercased name and by PSID`() {
        let item = med("Methylphenidate", times: [480])
        item.substanceUID = "PSID-1"
        let content = QuickLogContentModel()
        content.rebuildDailyGroups(dailyDoseItems: [item, med("Melatonin")])
        #expect(content.myMedIdentities == ["methylphenidate", "PSID-1", "melatonin"])

        content.rebuildDailyGroups(dailyDoseItems: [])
        #expect(content.myMedIdentities.isEmpty)
    }

    // MARK: Deleted meds

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    @Test
    func `A cached pill survives its med being deleted and saved`() throws {
        // The top crash: the pill read `DailyDoseItem.route` off a group cached
        // before Manage Meds deleted the med, and SwiftData trapped. The group
        // holds snapshots, so every read the pill makes stays on values.
        let context = try ModelContext(makeContainer())
        let item = med("Sertraline", times: [480])
        context.insert(item)
        try context.save()

        let content = QuickLogContentModel()
        let group = try #require(content.makeDailyGroups(dailyDoseItems: [item], now: noon).first)

        context.delete(item)
        try context.save()

        #expect(group.title == group.items[0].displayName)
        #expect(group.items.map(\.route) == [.oral])
        #expect(group.due.map(\.item.substance) == ["Sertraline"])
        let tray = DoseTrayModel()
        tray.togglePill(group.id, meds: group.items, colorLookup: [:])
        #expect(tray.isPillStaged(group.id))
    }

    @Test
    func `Groups built from a stale list skip a med deleted since`() throws {
        let context = try ModelContext(makeContainer())
        let kept = med("Sertraline", times: [480])
        let gone = med("Melatonin", times: [480], sortOrder: 1)
        context.insert(kept)
        context.insert(gone)
        try context.save()
        let stale = [kept, gone]

        context.delete(gone)
        #expect(gone.isDeleted)

        let content = QuickLogContentModel()
        let groups = content.makeDailyGroups(dailyDoseItems: stale, now: noon)
        #expect(groups.flatMap(\.items).map(\.substance) == ["Sertraline"])
    }

    @Test
    func `A dose credits its med even when its PSID resolved differently (accessory desync)`() {
        // A dose whose substanceUID resolved (identityKey "mph-cid-4158") must
        // match a name-only schedule item (identityKey "methylphenidate"). A
        // strict key lookup counts it un-taken, and the accessory reads "1 due"
        // while My Meds shows everything taken. entryMatches's name fallback
        // credits it.
        let item = med("Methylphenidate", times: [480])
        let resolved = dose(for: item, substanceUID: "MPH-CID-4158")
        #expect(resolved.identityKey != item.identityKey) // genuinely differing keys
        let slots = DueNowSlot.derive(items: [item], todayEntries: [resolved], now: noon)
        #expect(slots.isEmpty) // covered — not due
    }

    @Test
    func `Skip Today excludes fixed, window, and quiet slots from DueNowSlot and bumps revision`() throws {
        let context = try ModelContext(makeContainer())
        let today = Calendar.current.journalDay(for: noon)
        let morning = try #require(Calendar.current.date(bySettingHour: 9, minute: 30, second: 0, of: today))

        let synthroid = DailyDoseItem(
            substance: "Levothyroxine", amount: 50, unit: "µg", route: .oral, sortOrder: 0,
            startDate: today, productName: "Synthroid",
            windowStartMinutes: 7 * 60, cutoffMinutes: 11 * 60, preCutoffReminderMinutes: 30,
        )
        let zoloft = DailyDoseItem(
            substance: "Sertraline", amount: 50, unit: "mg", route: .oral, sortOrder: 1,
            startDate: today, productName: "Zoloft", reminderTimesMinutes: [8 * 60],
        )
        let creatine = DailyDoseItem(
            substance: "Creatine Monohydrate", amount: 5, unit: "g", route: .oral, sortOrder: 2,
            startDate: today, reminderTimesMinutes: [9 * 60], isQuiet: true,
        )
        let vitaminD = DailyDoseItem(
            substance: "Vitamin D3", amount: 2_000, unit: "IU", route: .oral, sortOrder: 3,
            startDate: today, reminderTimesMinutes: [9 * 60], isQuiet: true,
        )
        let items = [synthroid, zoloft, creatine, vitaminD]
        for item in items { context.insert(item) }
        try context.save()

        #expect(DueNowSlot.derive(items: items, todayEntries: [], now: morning).count == 4)

        let revisionBefore = DoseLogService.shared.revision
        let synthroidKey = RoutineOccurrenceService.slotKey(
            substance: synthroid.substance, substanceUID: synthroid.substanceUID, route: synthroid.route, slotMinutes: nil,
        )
        RoutineOccurrenceService.skipToday(slotKeys: [synthroidKey], in: context, now: morning)
        #expect(DoseLogService.shared.revision > revisionBefore)
        #expect(DueNowSlot.derive(items: items, todayEntries: [], now: morning).count == 3)

        // Skipping both Supplements drops the due count by 2 more.
        let supplementKeys = Set([creatine, vitaminD].map {
            RoutineOccurrenceService.slotKey(
                substance: $0.substance, substanceUID: $0.substanceUID, route: $0.route, slotMinutes: 9 * 60,
            )
        })
        RoutineOccurrenceService.skipToday(slotKeys: supplementKeys, in: context, now: morning)
        let remaining = DueNowSlot.derive(items: items, todayEntries: [], now: morning)
        #expect(remaining.map(\.item.substance) == ["Sertraline"])

        // Undo Skip restores the due count immediately.
        RoutineOccurrenceService.undoSkip(slotKeys: supplementKeys.union([synthroidKey]), in: context, now: morning)
        #expect(DueNowSlot.derive(items: items, todayEntries: [], now: morning).count == 4)
    }
}
