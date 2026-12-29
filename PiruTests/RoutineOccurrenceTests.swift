import Foundation
import SwiftData
import Testing
@testable import Piru

/// Noon today: inside the current journal day for any Day Starts At hour before noon, so the
/// suite never depends on the hour CI happens to run at.
private let suiteNow = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!

/// The occurrence test matrix, re-keyed by the Meds redesign:
/// per-slot materialization, the
/// matching rules with nearest-slot claims, re-derivation (edit/delete
/// robustness), sticky skips, end-of-day expiry, and the satisfied-slot gate
/// the follow-ups read.
@Suite("RoutineOccurrences", .serialized)
@MainActor
struct RoutineOccurrenceTests {
    /// A throwaway in-memory container. Each test must hold this for its
    /// whole body: a `ModelContext` does NOT retain its container, and an
    /// orphaned context traps (EXC_BREAKPOINT) on the first mutation — the
    /// lifetime rule documented on `UserProfileStore`.
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    @discardableResult
    private func addItem(
        _ substance: String,
        times: [Int] = [9 * 60],
        route: RouteOfAdministration = .oral,
        uid: String? = nil,
        frequency: DoseFrequency = .daily,
        isAsNeeded: Bool = false,
        in context: ModelContext,
    ) -> DailyDoseItem {
        let item = DailyDoseItem(
            substance: substance, amount: 10, unit: "mg", route: route,
            reminderTimesMinutes: times, isAsNeeded: isAsNeeded,
        )
        item.substanceUID = uid
        item.frequency = frequency
        item.startDate = .distantPast
        context.insert(item)
        return item
    }

    @discardableResult
    private func addEntry(
        _ substance: String,
        route: RouteOfAdministration = .oral,
        uid: String? = nil,
        at timestamp: Date = suiteNow,
        in context: ModelContext,
    ) -> DoseEntry {
        let entry = DoseEntry(substance: substance, amount: 10, unit: "mg", route: route, substanceUID: uid, timestamp: timestamp)
        context.insert(entry)
        return entry
    }

    private func occurrences(in context: ModelContext) throws -> [RoutineOccurrence] {
        try context.fetch(FetchDescriptor<RoutineOccurrence>())
    }

    private func key(_ item: DailyDoseItem, slot: Int?) -> String {
        RoutineOccurrenceService.slotKey(
            substance: item.substance, substanceUID: item.substanceUID,
            route: item.route, slotMinutes: slot,
        )
    }

    // MARK: - Materialization

    @Test
    func `Due items get one occurrence per slot; off-schedule items don't; reruns are idempotent`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Methylphenidate", times: [8 * 60, 13 * 60], in: context)
        // Weekly item off its cycle day — no occurrence today.
        let weekly = addItem("B12", frequency: .weekly, in: context)
        weekly.startDate = try #require(Calendar.current.date(byAdding: .day, value: -3, to: suiteNow))

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let first = try occurrences(in: context)
        #expect(first.count == 2)
        #expect(Set(first.map(\.slotMinutes)) == [8 * 60, 13 * 60])
        #expect(first.allSatisfy { $0.state == .pending })

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).count == 2)
    }

    @Test
    func `A med with no set times gets a single anytime slot`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Vitamin D3", times: [], in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let all = try occurrences(in: context)
        #expect(all.count == 1)
        #expect(all.first?.slotMinutes == nil)
    }

    @Test
    func `As-needed meds get no occurrences`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Ibuprofen", times: [], isAsNeeded: true, in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).isEmpty)
    }

    // MARK: - Matching

    @Test
    func `A logged dose satisfies its occurrence by name`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Vitamin D3", in: context)
        let entry = addEntry("vitamin d3", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let occurrence = try #require(try occurrences(in: context).first)
        #expect(occurrence.state == .logged)
        #expect(occurrence.satisfyingEntryID == entry.id)
    }

    @Test
    func `Identity matching prefers substanceUID over the name`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Concerta", uid: "psid:mph", in: context)
        // Relabeled dose: different name, same identity.
        addEntry("Methylphenidate XR", uid: "psid:mph", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .logged)
    }

    @Test
    func `A re-pinned PSID still matches by name, so the checklist agrees with the Log sheet`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // The med was scheduled against one PSID family and the dose logged
        // against the family it was re-pinned to. The quick-log chips credit
        // this by name; the checklist must too, or one screen reads 0/1 while
        // the other shows a tick.
        addItem("Methylphenidate", uid: "psid:41276", in: context)
        let entry = addEntry("Methylphenidate", uid: "psid:4158", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let occurrence = try #require(try occurrences(in: context).first)
        #expect(occurrence.state == .logged)
        #expect(occurrence.satisfyingEntryID == entry.id)
        #expect(try AdherenceCalculator.entryMatches(entry: entry, item: #require(
            try context.fetch(FetchDescriptor<DailyDoseItem>()).first,
        )))
    }

    @Test
    func `A route mismatch does not match`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Melatonin", route: .oral, in: context)
        addEntry("Melatonin", route: .sublingual, in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .pending)
    }

    @Test
    func `One entry claims the nearest slot; a second entry fills the other`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        addItem("Methylphenidate", times: [8 * 60, 22 * 60], in: context)

        let morning = try #require(calendar.date(bySettingHour: 8, minute: 10, second: 0, of: suiteNow))
        addEntry("Methylphenidate", at: morning, in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        var all = try occurrences(in: context)
        #expect(all.count == 2)
        #expect(all.first { $0.slotMinutes == 8 * 60 }?.state == .logged)
        #expect(all.first { $0.slotMinutes == 22 * 60 }?.state == .pending)

        let night = try #require(calendar.date(bySettingHour: 21, minute: 45, second: 0, of: suiteNow))
        addEntry("Methylphenidate", at: night, in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        all = try occurrences(in: context)
        #expect(all.allSatisfy { $0.state == .logged })
    }

    @Test
    func `An ad-hoc dose matching nothing claims nothing`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Vitamin D3", in: context)
        addEntry("Caffeine", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .pending)
    }

    // MARK: - Re-derivation

    @Test
    func `An occurrence made before its med had an identifier takes it, so Skip Today still finds the slot`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = addItem("Methylphenidate", times: [8 * 60], in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.substanceUID == nil)

        item.substanceUID = "DUGOZIWVEXMGBE"
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let stamped = try occurrences(in: context)
        #expect(stamped.count == 1)
        #expect(stamped.first.map(RoutineOccurrenceService.slotKey(for:)) == key(item, slot: 8 * 60))

        RoutineOccurrenceService.skipToday(slotKeys: [key(item, slot: 8 * 60)], in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .skipped)
    }

    @Test
    func `Deleting the satisfying dose returns the occurrence to pending`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addItem("Vitamin D3", in: context)
        let entry = addEntry("Vitamin D3", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .logged)

        context.delete(entry)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let occurrence = try #require(try occurrences(in: context).first)
        #expect(occurrence.state == .pending)
        #expect(occurrence.satisfyingEntryID == nil)
    }

    @Test
    func `Removing a reminder time drops its pending occurrence`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = addItem("Methylphenidate", times: [8 * 60, 13 * 60], in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).count == 2)

        item.reminderTimesMinutes = [8 * 60]
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let all = try occurrences(in: context)
        #expect(all.count == 1)
        #expect(all.first?.slotMinutes == 8 * 60)
    }

    @Test
    func `Skipped is sticky through reconciles and matching`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = addItem("Vitamin D3", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        RoutineOccurrenceService.skipToday(slotKeys: [key(item, slot: 9 * 60)], in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .skipped)

        // Neither a plain reconcile nor a matching dose reclaims it.
        addEntry("Vitamin D3", in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first?.state == .skipped)
    }

    // MARK: - Expiry

    @Test
    func `Yesterday's pending expires to missed; history states survive`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: suiteNow)))
        let stale = RoutineOccurrence(substance: "Vitamin D3", route: .oral, dueDay: yesterday, slotMinutes: 9 * 60)
        let done = RoutineOccurrence(substance: "Magnesium", route: .oral, dueDay: yesterday, slotMinutes: 9 * 60)
        done.state = .logged
        context.insert(stale)
        context.insert(done)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(stale.state == .missed)
        #expect(done.state == .logged)
    }

    // MARK: - The follow-up gate

    @Test
    func `Satisfied slot keys cover logged and skipped, not pending`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let d3 = addItem("Vitamin D3", times: [9 * 60], in: context)
        let mag = addItem("Magnesium", times: [21 * 60], in: context)
        addEntry("Vitamin D3", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        var satisfied = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: suiteNow)
        #expect(satisfied.contains(key(d3, slot: 9 * 60)))
        #expect(!satisfied.contains(key(mag, slot: 21 * 60)))

        RoutineOccurrenceService.skipToday(slotKeys: [key(mag, slot: 21 * 60)], in: context, now: suiteNow)
        satisfied = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: suiteNow)
        #expect(satisfied.contains(key(mag, slot: 21 * 60)))
    }

    @Test
    func `A multi-time med is satisfied per slot, not per med`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let item = addItem("Methylphenidate", times: [8 * 60, 13 * 60], in: context)
        let morning = try #require(calendar.date(bySettingHour: 8, minute: 5, second: 0, of: suiteNow))
        addEntry("Methylphenidate", at: morning, in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let satisfied = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: suiteNow)
        #expect(satisfied.contains(key(item, slot: 8 * 60)))
        #expect(!satisfied.contains(key(item, slot: 13 * 60)))
    }

    @Test
    func `A dose taken hours before its slot satisfies it`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = addItem("Magnesium", times: [21 * 60], in: context)
        addEntry("Magnesium", in: context)

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let satisfied = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: suiteNow)
        #expect(satisfied.contains(key(item, slot: 21 * 60)))
    }

    @Test
    func `Backfilling yesterday clears its missed occurrence while keeping skipped sticky`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let today = calendar.journalDay(for: suiteNow)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))

        _ = addItem("Memantine", times: [8 * 60, 20 * 60], in: context)
        let missedMorning = RoutineOccurrence(substance: "Memantine", route: .oral, dueDay: yesterday, slotMinutes: 8 * 60)
        missedMorning.state = .missed
        let skippedEvening = RoutineOccurrence(substance: "Memantine", route: .oral, dueDay: yesterday, slotMinutes: 20 * 60)
        skippedEvening.state = .skipped
        context.insert(missedMorning)
        context.insert(skippedEvening)
        try context.save()

        let backfill = DoseEntry(
            substance: "Memantine", amount: 10, unit: "mg", route: .oral,
            timestamp: AdherenceCalculator.slotDate(minutes: 8 * 60, on: yesterday),
            medSlotMinutes: 8 * 60,
        )
        context.insert(backfill)
        try context.save()

        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(missedMorning.state == .logged)
        #expect(missedMorning.satisfyingEntryID == backfill.id)
        #expect(skippedEvening.state == .skipped)

        // Removing the backfilled dose restores missed without touching skipped.
        context.delete(backfill)
        try context.save()
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(missedMorning.state == .missed)
        #expect(missedMorning.satisfyingEntryID == nil)
        #expect(skippedEvening.state == .skipped)
    }

    // MARK: - Skip Today & Undo Skip (F013)

    @Test
    func `Skip Today materializes un-reconciled single-slot med and Undo Skip restores it`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let item = addItem("Sertraline", times: [9 * 60], in: context)

        // Calling skipToday directly without a prior reconcile materializes and skips.
        let slotKey = key(item, slot: 9 * 60)
        RoutineOccurrenceService.skipToday(slotKeys: [slotKey], in: context, now: suiteNow)
        let skippedSlots = try MyMedsModel.slots(items: [item], occurrences: occurrences(in: context), now: suiteNow)
        #expect(skippedSlots.count == 1)
        #expect(skippedSlots.first?.state == .skipped)
        #expect(skippedSlots.first?.slotKey == slotKey)

        // Undo Skip returns the occurrence to pending.
        RoutineOccurrenceService.undoSkip(slotKeys: [slotKey], in: context, now: suiteNow)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        let restoredSlots = try MyMedsModel.slots(items: [item], occurrences: occurrences(in: context), now: suiteNow)
        #expect(restoredSlots.first?.state == .pending)
    }

    @Test
    func `Skip Today and Undo Skip work per-slot on multi-slot meds and anytime meds`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let multi = addItem("Methylphenidate", times: [8 * 60, 13 * 60], in: context)
        let anytime = addItem("Vitamin D3", times: [], in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)

        let morningKey = key(multi, slot: 8 * 60)
        let afternoonKey = key(multi, slot: 13 * 60)
        let anytimeKey = key(anytime, slot: nil)

        // Skip only the morning slot of the multi-slot med and the anytime med.
        RoutineOccurrenceService.skipToday(slotKeys: [morningKey, anytimeKey], in: context, now: suiteNow)
        var slots = try MyMedsModel.slots(items: [multi, anytime], occurrences: occurrences(in: context), now: suiteNow)
        #expect(slots.first { $0.slotKey == morningKey }?.state == .skipped)
        #expect(slots.first { $0.slotKey == afternoonKey }?.state == .pending)
        #expect(slots.first { $0.slotKey == anytimeKey }?.state == .skipped)

        // Undo Skip on morning leaves anytime skipped and afternoon pending.
        RoutineOccurrenceService.undoSkip(slotKeys: [morningKey], in: context, now: suiteNow)
        slots = try MyMedsModel.slots(items: [multi, anytime], occurrences: occurrences(in: context), now: suiteNow)
        #expect(slots.first { $0.slotKey == morningKey }?.state == .pending)
        #expect(slots.first { $0.slotKey == afternoonKey }?.state == .pending)
        #expect(slots.first { $0.slotKey == anytimeKey }?.state == .skipped)
    }

    @Test
    func `Skip Today skips a missed slot without overwriting a logged slot; Undo Skip lets an existing dose reclaim the slot`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let itemA = addItem("Sertraline", times: [8 * 60], in: context)
        let itemB = addItem("Melatonin", times: [21 * 60], in: context)
        addEntry("Sertraline", in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)

        // Simulate itemB marked missed today; skipToday transitions missed -> skipped,
        // while logged itemA stays logged.
        let all = try occurrences(in: context)
        let occB = try #require(all.first { $0.substance == "Melatonin" })
        occB.state = .missed
        try context.save()

        let keyA = key(itemA, slot: 8 * 60)
        let keyB = key(itemB, slot: 21 * 60)
        RoutineOccurrenceService.skipToday(slotKeys: [keyA, keyB], in: context, now: suiteNow)
        #expect(try occurrences(in: context).first { $0.substance == "Sertraline" }?.state == .logged)
        #expect(try occurrences(in: context).first { $0.substance == "Melatonin" }?.state == .skipped)

        // Log Melatonin while skipped, then undo skip -> reconcile matches the dose.
        addEntry("Melatonin", in: context)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first { $0.substance == "Melatonin" }?.state == .skipped)

        RoutineOccurrenceService.undoSkip(slotKeys: [keyB], in: context, now: suiteNow)
        RoutineOccurrenceService.reconcile(in: context, now: suiteNow)
        #expect(try occurrences(in: context).first { $0.substance == "Melatonin" }?.state == .logged)
    }

    @Test
    func `Skipping a slot cancels today's pending reminder and Undo Skip restores it`() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = try #require(Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: suiteNow))
        let item = addItem("Sertraline", times: [9 * 60], in: context)
        RoutineOccurrenceService.reconcile(in: context, now: now)

        let slotKey = key(item, slot: 9 * 60)
        RoutineOccurrenceService.skipToday(slotKeys: [slotKey], in: context, now: now)
        let satisfiedSkipped = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: now)
        let skippedPlan = DoseNotificationManager.planMedRequests(
            items: [item], satisfiedSlots: satisfiedSkipped, askAgainDefault: [10], now: now,
        )
        let todayNine = try #require(Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now))
        #expect(skippedPlan.primaries.allSatisfy { $0.fireDate != nil && $0.fireDate != todayNine })

        RoutineOccurrenceService.undoSkip(slotKeys: [slotKey], in: context, now: now)
        let satisfiedRestored = RoutineOccurrenceService.satisfiedSlotKeys(in: context, now: now)
        #expect(!satisfiedRestored.contains(slotKey))
        let restoredPlan = DoseNotificationManager.planMedRequests(
            items: [item], satisfiedSlots: satisfiedRestored, askAgainDefault: [10], now: now,
        )
        // Repeating daily trigger restored once unskipped.
        #expect(restoredPlan.primaries.count == 1)
        #expect(restoredPlan.primaries.first?.fireDate == nil)
    }
}
