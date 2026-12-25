import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Piru

@MainActor
@Suite("MorningCheckInReminder")
struct MorningCheckInReminderTests {
    private final class MockNotificationCenter: PendingNotificationCenter {
        var added: [UNNotificationRequest] = []
        var removed: [String] = []

        func removePendingRequests(withIdentifiers identifiers: [String]) {
            removed.append(contentsOf: identifiers)
        }

        func add(_ request: UNNotificationRequest) async throws {
            added.append(request)
        }
    }

    private func makeStore() throws -> (container: ModelContainer, context: ModelContext, defaults: UserDefaults, suite: String) {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        let suite = "piru.tests.morningCheckIn.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (container, container.mainContext, defaults, suite)
    }

    private func tearDown(suite: String) {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private static var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    @Test
    func `Fire date lands at 09:00 the following morning`() throws {
        let calendar = Self.paris
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 23, minute: 30)))
        let fire = MorningCheckInReminder.fireDate(after: night, calendar: calendar)
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            == DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 0))
    }

    @Test
    func `Notification copy is calm, never uses rejected phrasing, and omits substance details`() throws {
        let calendar = Self.paris
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15, minute: 0)))
        let request = MorningCheckInReminder.makeRequest(after: now, calendar: calendar)

        #expect(request.identifier == MorningCheckInReminder.identifier)
        #expect(request.content.title != "Yesterday, in one picture")
        #expect(request.content.title == MorningCheckInReminder.title)
        #expect(request.content.body == MorningCheckInReminder.body)
        #expect(request.content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String == "piru://journal")

        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents.hour == 9)
        #expect(trigger.dateComponents.minute == 0)
        #expect(trigger.dateComponents.day == 26)
    }

    @Test
    func `First unscheduled log schedules once and subsequent logs do not reschedule`() async throws {
        let (container, context, defaults, suite) = try makeStore()
        defer { tearDown(suite: suite) }
        _ = container
        let center = MockNotificationCenter()
        let calendar = Self.paris
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 14, minute: 0)))

        let coffee = DoseEntry(substance: "Caffeine", amount: 95, unit: "mg", route: .oral, timestamp: now)
        context.insert(coffee)
        try context.save()

        let first = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [coffee], in: context, now: now, calendar: calendar, defaults: defaults, center: center,
        )
        #expect(await first?.value == true)
        #expect(center.added.count == 1)
        let added = try #require(center.added.first)
        #expect(!added.content.title.localizedCaseInsensitiveContains("caffeine"))
        #expect(!added.content.body.localizedCaseInsensitiveContains("caffeine"))
        #expect(!added.content.body.contains("95"))

        let secondEntry = DoseEntry(substance: "Alcohol", amount: 14, unit: "g", route: .oral, timestamp: now.addingTimeInterval(3_600))
        context.insert(secondEntry)
        try context.save()

        let second = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [secondEntry], in: context, now: now.addingTimeInterval(3_600), calendar: calendar, defaults: defaults, center: center,
        )
        #expect(second == nil)
        #expect(center.added.count == 1)
    }

    @Test
    func `Scheduled medication logs never trigger or consume the reminder`() async throws {
        let (container, context, defaults, suite) = try makeStore()
        defer { tearDown(suite: suite) }
        _ = container
        let center = MockNotificationCenter()
        let calendar = Self.paris
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9, minute: 0)))

        let med = DailyDoseItem(
            substance: "Sertraline", amount: 50, unit: "mg", route: .oral,
            reminderTimesMinutes: [540], remind: true,
        )
        context.insert(med)

        // Logged from My Meds (with slotMinutes) and from LogMedicationsView (without slotMinutes).
        let slotted = DoseEntry(medication: med, timestamp: now, slotMinutes: 540)
        let unslottedMed = DoseEntry(medication: med, timestamp: now)
        let quietMed = DoseEntry(substance: "Magnesium", amount: 300, route: .oral, timestamp: now, isBackgroundMed: true)
        context.insert(slotted)
        context.insert(unslottedMed)
        context.insert(quietMed)
        try context.save()

        let medResult = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [slotted, unslottedMed, quietMed], in: context, now: now, calendar: calendar, defaults: defaults, center: center,
        )
        #expect(medResult == nil)
        #expect(center.added.isEmpty)

        // The first real unscheduled log later that day still triggers it once.
        let drink = DoseEntry(substance: "Alcohol", amount: 12, unit: "g", route: .oral, timestamp: now.addingTimeInterval(10 * 3_600))
        context.insert(drink)
        try context.save()

        let unscheduledResult = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [drink], in: context, now: now.addingTimeInterval(10 * 3_600), calendar: calendar, defaults: defaults, center: center,
        )
        #expect(await unscheduledResult?.value == true)
        #expect(center.added.count == 1)
    }

    @Test
    func `Existing journal with prior unscheduled logs marks handled without scheduling`() throws {
        let (container, context, defaults, suite) = try makeStore()
        defer { tearDown(suite: suite) }
        _ = container
        let center = MockNotificationCenter()
        let calendar = Self.paris
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 16, minute: 0)))

        let older = DoseEntry(substance: "Caffeine", amount: 80, route: .oral, timestamp: now.addingTimeInterval(-48 * 3_600))
        let fresh = DoseEntry(substance: "Caffeine", amount: 100, route: .oral, timestamp: now)
        context.insert(older)
        context.insert(fresh)
        try context.save()

        let task = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [fresh], in: context, now: now, calendar: calendar, defaults: defaults, center: center,
        )
        #expect(task == nil)
        #expect(center.added.isEmpty)
        #expect(defaults.bool(forKey: ProfileScope.key(MorningCheckInReminder.handledKey)))
    }

    @Test
    func `Master pause prevents scheduling while still consuming the one-shot flag`() throws {
        let (container, context, defaults, suite) = try makeStore()
        defer { tearDown(suite: suite) }
        _ = container
        let center = MockNotificationCenter()
        let calendar = Self.paris
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12, minute: 0)))
        defaults.set(false, forKey: "notificationMasterEnabled")

        let entry = DoseEntry(substance: "Nicotine", amount: 2, route: .inhalation, timestamp: now)
        context.insert(entry)
        try context.save()

        let task = MorningCheckInReminder.scheduleIfFirstUnscheduledLog(
            entries: [entry], in: context, now: now, calendar: calendar, defaults: defaults, center: center,
        )
        #expect(task == nil)
        #expect(center.added.isEmpty)
    }
}
