import Foundation
import UserNotifications

/// The one notification offered after a first log with no schedule behind it:
/// the next morning at nine, once, pointing at the day just recorded.
enum MorningReminder {
    static let identifier = "piru.firstMorning"
    private static let hour = 9

    static func fireDate(after now: Date = .now, calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    static var title: String {
        String(localized: "Yesterday, in one picture")
    }

    /// Asks the system for permission, then schedules it. `false` when refused.
    static func schedule() async -> Bool {
        guard await DoseNotificationManager.requestAuthorization() else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] = "piru://journal"
        let request = NotificationDisclosure.oneShot(
            identifier: identifier,
            content: NotificationDisclosure.hidesNewContent() ? NotificationDisclosure.hidden(content) : content,
            atClockTimeOf: fireDate(),
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }
}
