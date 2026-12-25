import Foundation
import UserNotifications

/// Hide Details for notifications: a hidden notification shows "Piru" and
/// "Reminder", and carries what it would have said in its `userInfo`, which
/// iOS never displays. So a pending request can be switched between the two
/// forms in place, keeping its identifier and the moment it fires.
nonisolated enum NotificationDisclosure {
    static let plainTitleKey = "piru.plain.title"
    static let plainBodyKey = "piru.plain.body"
    /// When a one-shot request fires, as seconds since 1970. A pending
    /// interval trigger no longer knows: read back, it counts from now.
    static let fireDateKey = "piru.fireDate"

    /// Whether a notification built now, for the profile in scope
    /// (``ProfileScope``), takes the hidden form: Hide Details is on, or the
    /// decoy journal is showing and the profile is one it hides.
    static func hidesNewContent() -> Bool {
        if PrivacySettings.hidesDetails() { return true }
        return PrivacySettings.lens() == .decoy && ProfileScope.current.lens == .real
    }

    static var hiddenTitle: String {
        "Piru"
    }

    static var hiddenBody: String {
        String(localized: "Reminder")
    }

    /// Whether `content` is in the hidden form.
    static func isHidden(_ content: UNNotificationContent) -> Bool {
        content.userInfo[plainTitleKey] != nil
    }

    /// `content` saying only "Piru" and "Reminder". Its category, thread,
    /// sound and deep link stay, so a tap and the actions still work.
    static func hidden(_ content: UNNotificationContent) -> UNMutableNotificationContent {
        let copy = mutableCopy(of: content)
        guard !isHidden(content) else { return copy }
        copy.userInfo[plainTitleKey] = content.title
        copy.userInfo[plainBodyKey] = content.body
        copy.title = hiddenTitle
        copy.body = hiddenBody
        return copy
    }

    /// `content` saying what it was scheduled to say.
    static func plain(_ content: UNNotificationContent) -> UNMutableNotificationContent {
        let copy = mutableCopy(of: content)
        guard let title = content.userInfo[plainTitleKey] as? String else { return copy }
        copy.title = title
        copy.body = content.userInfo[plainBodyKey] as? String ?? ""
        copy.userInfo[plainTitleKey] = nil
        copy.userInfo[plainBodyKey] = nil
        return copy
    }

    /// A request that fires once, `interval` from `now`, and records when.
    static func oneShot(
        identifier: String, content: UNNotificationContent, after interval: TimeInterval, now: Date = .now,
    ) -> UNNotificationRequest {
        let stamped = mutableCopy(of: content)
        stamped.userInfo[fireDateKey] = now.addingTimeInterval(interval).timeIntervalSince1970
        return UNNotificationRequest(
            identifier: identifier,
            content: stamped,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false),
        )
    }

    /// A request that fires once at `date`'s wall-clock time on its date: a
    /// reminder set for 08:00 still fires at 08:00 after a time-zone change.
    static func oneShot(
        identifier: String, content: UNNotificationContent, atClockTimeOf date: Date, calendar: Calendar = .current,
    ) -> UNNotificationRequest {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false),
        )
    }

    /// `request` in the other form, firing when it would have. `nil` when it
    /// is already in that form, or is a one-shot whose moment has passed.
    static func rewritten(_ request: UNNotificationRequest, hidden: Bool, now: Date = .now) -> UNNotificationRequest? {
        guard isHidden(request.content) != hidden else { return nil }
        let content = hidden ? Self.hidden(request.content) : plain(request.content)
        guard request.trigger is UNTimeIntervalNotificationTrigger else {
            return UNNotificationRequest(identifier: request.identifier, content: content, trigger: request.trigger)
        }
        guard let fires = request.content.userInfo[fireDateKey] as? TimeInterval else { return nil }
        let interval = fires - now.timeIntervalSince1970
        guard interval > 0 else { return nil }
        return UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false),
        )
    }

    /// Switch every pending request `matching` accepts to the hidden or the
    /// plain form. Adding a request under a pending identifier replaces it.
    ///
    /// A one-shot scheduled before fire dates were recorded cannot be
    /// rewritten at its own moment. When hiding, such a request is removed
    /// instead of being left to say what it says; the identifiers come back
    /// so the caller can have its scheduler make them again.
    @discardableResult
    static func rewritePending(hidden: Bool, matching: @Sendable (String) -> Bool = { _ in true }) async -> [String] {
        let center = UNUserNotificationCenter.current()
        var removed: [String] = []
        for request in await center.pendingNotificationRequests() where matching(request.identifier) {
            if let rewritten = rewritten(request, hidden: hidden) {
                try? await center.add(rewritten)
            } else if hidden, !isHidden(request.content), !firesInThePast(request) {
                removed.append(request.identifier)
            }
        }
        if !removed.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: removed)
        }
        return removed
    }

    /// A one-shot whose recorded moment has passed: about to be delivered or
    /// dropped by the system either way.
    private static func firesInThePast(_ request: UNNotificationRequest, now: Date = .now) -> Bool {
        guard request.trigger is UNTimeIntervalNotificationTrigger,
              let fires = request.content.userInfo[fireDateKey] as? TimeInterval else { return false }
        return fires <= now.timeIntervalSince1970
    }

    /// Put every notification already on the Lock Screen in the hidden form.
    /// A delivered notification cannot be edited, so each is posted again
    /// under its own identifier, which replaces it, silently.
    static func hideDelivered() async {
        let center = UNUserNotificationCenter.current()
        for notification in await center.deliveredNotifications() where !isHidden(notification.request.content) {
            let content = hidden(notification.request.content)
            content.sound = nil
            content.interruptionLevel = .passive
            try? await center.add(UNNotificationRequest(
                identifier: notification.request.identifier, content: content, trigger: nil,
            ))
        }
    }

    private static func mutableCopy(of content: UNNotificationContent) -> UNMutableNotificationContent {
        // swiftlint:disable:next force_cast
        content.mutableCopy() as! UNMutableNotificationContent
    }
}
