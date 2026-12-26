import Foundation
import SwiftData
import Testing
@testable import Piru

/// The med detail screen resolves its med from the store on every change, so a
/// med deleted or replaced underneath it (Delete Med, Delete Everything, a
/// restore) is never read.
@MainActor
@Suite("MedDetailRoute")
struct MedDetailRouteTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return ModelContext(container)
    }

    private func items(_ context: ModelContext) throws -> [DailyDoseItem] {
        try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
    }

    @Test
    func `Resolves the med by identity and position`() throws {
        let context = try makeContext()
        let oral = DailyDoseItem(substance: "ZZTestMed", amount: 10, sortOrder: 0)
        let second = DailyDoseItem(substance: "ZZTestMed", amount: 20, sortOrder: 1)
        context.insert(oral)
        context.insert(second)
        try context.save()

        let resolved = try MedDetailRoute.resolve(identityKey: second.identityKey, sortOrder: 1, in: items(context))
        #expect(resolved === second)
    }

    @Test
    func `A reordered med still resolves by identity`() throws {
        let context = try makeContext()
        let med = DailyDoseItem(substance: "ZZTestMed", amount: 10, sortOrder: 3)
        context.insert(med)
        try context.save()

        let resolved = try MedDetailRoute.resolve(identityKey: med.identityKey, sortOrder: 0, in: items(context))
        #expect(resolved === med)
    }

    @Test
    func `A deleted med resolves to nothing, before and after the save`() throws {
        let context = try makeContext()
        let med = DailyDoseItem(substance: "ZZTestMed", amount: 10, sortOrder: 0)
        context.insert(med)
        try context.save()
        let key = med.identityKey
        let held = try items(context)

        context.delete(med)
        #expect(MedDetailRoute.resolve(identityKey: key, sortOrder: 0, in: held) == nil)
        try context.save()
        #expect(MedDetailRoute.resolve(identityKey: key, sortOrder: 0, in: held) == nil)
        #expect(try MedDetailRoute.resolve(identityKey: key, sortOrder: 0, in: items(context)) == nil)
    }

    @Test
    func `A wipe leaves no med to resolve, and a restored one resolves to the new row`() throws {
        let context = try makeContext()
        let med = DailyDoseItem(substance: "ZZTestMed", amount: 10, sortOrder: 0)
        context.insert(med)
        try context.save()
        let key = med.identityKey
        let held = try items(context)

        try PiruSchema.deleteAll(in: context)
        #expect(MedDetailRoute.resolve(identityKey: key, sortOrder: 0, in: held) == nil)

        let restored = DailyDoseItem(substance: "ZZTestMed", amount: 10, sortOrder: 0)
        context.insert(restored)
        try context.save()
        #expect(try MedDetailRoute.resolve(identityKey: key, sortOrder: 0, in: items(context)) === restored)
    }

    @Test
    func `Edit Med hides Follow-Up picker for Time Window meds while showing it for fixed-time and hourly reminders`() {
        let timeWindow = DailyDoseItem(
            substance: "Levothyroxine",
            amount: 50,
            unit: "µg",
            remind: true,
            windowStartMinutes: 7 * 60,
            cutoffMinutes: 11 * 60,
            preCutoffReminderMinutes: 30,
        )
        #expect(!MedDetailView.showsFollowUpPicker(for: timeWindow))

        let fixedTimes = DailyDoseItem(
            substance: "Sertraline",
            amount: 50,
            reminderTimesMinutes: [8 * 60],
            remind: true,
        )
        #expect(MedDetailView.showsFollowUpPicker(for: fixedTimes))

        let fixedTimesNoRemind = DailyDoseItem(
            substance: "Sertraline",
            amount: 50,
            reminderTimesMinutes: [8 * 60],
            remind: false,
        )
        #expect(!MedDetailView.showsFollowUpPicker(for: fixedTimesNoRemind))

        let anytime = DailyDoseItem(substance: "Sertraline", amount: 50, reminderTimesMinutes: [], remind: true)
        #expect(!MedDetailView.showsFollowUpPicker(for: anytime))

        let hourly = DailyDoseItem(substance: "Ibuprofen", amount: 400, remind: true, intervalHours: 6)
        #expect(MedDetailView.showsFollowUpPicker(for: hourly))

        let prn = DailyDoseItem(substance: "Ibuprofen", amount: 400, reminderTimesMinutes: [8 * 60], remind: true, isAsNeeded: true)
        #expect(!MedDetailView.showsFollowUpPicker(for: prn))
    }

    @Test
    func `Alarm toggle policy preserves fallback state when denied and reverts only when unsupported`() {
        #expect(
            MedAlarmTogglePolicy.resolve(requestedOn: true, currentStatus: .authorized)
                == .init(useAlarm: true, authStatus: .authorized, needsAuthorizationRequest: false),
        )
        #expect(
            MedAlarmTogglePolicy.resolve(requestedOn: true, currentStatus: .denied)
                == .init(useAlarm: true, authStatus: .denied, needsAuthorizationRequest: false),
        )
        #expect(
            MedAlarmTogglePolicy.resolve(requestedOn: true, currentStatus: .unsupported)
                == .init(useAlarm: false, authStatus: .unsupported, needsAuthorizationRequest: false),
        )
        #expect(
            MedAlarmTogglePolicy.resolve(requestedOn: true, currentStatus: .notDetermined)
                == .init(useAlarm: true, authStatus: .notDetermined, needsAuthorizationRequest: true),
        )
        #expect(
            MedAlarmTogglePolicy.resolve(requestedOn: false, currentStatus: .denied)
                == .init(useAlarm: false, authStatus: .denied, needsAuthorizationRequest: false),
        )

        #expect(MedAlarmTogglePolicy.applyAuthorizationResult(currentUseAlarm: true, granted: .authorized))
        #expect(MedAlarmTogglePolicy.applyAuthorizationResult(currentUseAlarm: true, granted: .denied))
        #expect(!MedAlarmTogglePolicy.applyAuthorizationResult(currentUseAlarm: true, granted: .unsupported))
        #expect(!MedAlarmTogglePolicy.applyAuthorizationResult(currentUseAlarm: false, granted: .authorized))
    }
}
