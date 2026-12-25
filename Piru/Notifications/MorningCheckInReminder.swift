import Foundation
import SwiftData
import UserNotifications

/// One-shot morning-after check-in scheduled at 09:00 the day after a user's
/// first unscheduled log (coffee, drink, cigarette, or session).
///
/// Scheduled medications never trigger or consume this reminder, and the
/// notification copy never names any substance or amount.
enum MorningCheckInReminder {
    nonisolated static let handledKey = "morningCheckInReminderHandled"
    nonisolated static let categoryID = "morningCheckIn"
    private nonisolated static let hour = 9

    /// Profile-scoped request identifier following Piru's `piru.notif.` grammar,
    /// so decoy hiding, profile routing on tap, and journal deletion handle it automatically.
    nonisolated static var identifier: String {
        "piru.notif.\(ProfileScope.notificationNamespace)morningCheckIn"
    }

    nonisolated static var title: String {
        String(localized: "Morning check-in")
    }

    nonisolated static var body: String {
        String(localized: "How did yesterday go?")
    }

    /// 09:00 on the calendar day after `now`.
    nonisolated static func fireDate(after now: Date = .now, calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// Whether `entry` is an unscheduled log rather than a scheduled medication.
    ///
    /// As-needed (PRN) items are unscheduled; scheduled items in My Meds,
    /// ticked reminder slots, and background meds are excluded.
    @MainActor
    static func isUnscheduled(
        _ entry: DoseEntry,
        scheduledMeds: [DailyDoseItem],
        products: [String: MedSchedule.ProductMed] = CustomSubstanceStore.shared.productMeds,
    ) -> Bool {
        guard entry.medSlotMinutes == nil, !entry.isBackgroundMed else { return false }
        return !scheduledMeds.contains { item in
            !item.isAsNeeded && AdherenceCalculator.entryMatches(entry: entry, item: item, products: products)
        }
    }

    /// Build the next-morning check-in request. Never contains substance names or amounts;
    /// respects Hide Details and profile personalization via `UNMutableNotificationContent`.
    nonisolated static func makeRequest(
        after now: Date = .now,
        calendar: Calendar = .current,
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent(
            title: title,
            body: body,
            category: categoryID,
            sound: .default,
        )
        content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] = "\(DeepLink.scheme)://journal"
        return NotificationDisclosure.oneShot(
            identifier: identifier,
            content: content,
            atClockTimeOf: fireDate(after: now, calendar: calendar),
            calendar: calendar,
        )
    }

    /// Schedules the one-shot morning check-in when `entries` contains the current
    /// journal's first unscheduled log for today.
    ///
    /// Never prompts for notification authorization lazily — requests added before
    /// permission is granted deliver once allowed, matching `DoseNotificationManager`.
    @MainActor
    @discardableResult
    static func scheduleIfFirstUnscheduledLog(
        entries: [DoseEntry],
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard,
        center: any PendingNotificationCenter = SystemPendingNotificationCenter(),
    ) -> Task<Bool, Never>? {
        #if !os(Android) && !SKIP
            guard !entries.isEmpty, DoseLogService.takesBookkeeping(ProfileScope.currentID) else { return nil }
            let storageKey = ProfileScope.key(handledKey)
            guard !defaults.bool(forKey: storageKey) else { return nil }

            let scheduledMeds = ((try? context.fetch(FetchDescriptor<DailyDoseItem>())) ?? []).filter { !$0.isAsNeeded }
            let products = CustomSubstanceStore.shared.productMeds
            let unscheduled = entries.filter { isUnscheduled($0, scheduledMeds: scheduledMeds, products: products) }
            guard !unscheduled.isEmpty else { return nil }

            let loggedIDs = Set(entries.map(\.id))
            let existing = (try? context.fetch(FetchDescriptor<DoseEntry>())) ?? []
            let hasPriorUnscheduled = existing.contains { entry in
                !loggedIDs.contains(entry.id) && isUnscheduled(entry, scheduledMeds: scheduledMeds, products: products)
            }
            if hasPriorUnscheduled {
                defaults.set(true, forKey: storageKey)
                return nil
            }

            let today = calendar.journalDay(for: now)
            guard unscheduled.contains(where: { $0.journalDay(in: calendar) == today }) else { return nil }

            defaults.set(true, forKey: storageKey)
            let masterEnabled = defaults.object(forKey: "notificationMasterEnabled") as? Bool ?? true
            guard masterEnabled else { return nil }

            let generation = JournalResetGeneration.current()
            let request = makeRequest(after: now, calendar: calendar)
            let requestID = request.identifier
            return Task { @MainActor in
                guard JournalResetGeneration.current() == generation else { return false }
                do {
                    try await center.add(request)
                } catch {
                    return false
                }
                if JournalResetGeneration.current() != generation {
                    center.removePendingRequests(withIdentifiers: [requestID])
                    return false
                }
                return true
            }
        #else
            return nil
        #endif
    }

    /// Clears the one-shot latch for the active profile after Delete Everything.
    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: ProfileScope.key(handledKey))
    }
}
