import Foundation
import os
import UserNotifications

/// What happens to the hidden profiles' notifications while the decoy journal
/// shows. The profile list cannot cover them: they sit in the system's
/// notification center under their own identifiers, with a substance name for
/// a title.
///
/// - **Med reminders** keep firing, so a daily medication is never missed,
///   but in the hidden form whatever Hide Details says.
/// - **Everything else** (session nudges, check-ins, low stock) is about a
///   session or a shelf the decoy does not have. It is taken out of the
///   notification center and held, then put back when the journal returns.
nonisolated enum DecoyNotifications {
    /// Whose journal a request belongs to and what it is, from its identifier
    /// (`piru.notif.[<profile>.]<type>.<anchor>`). A request in an older
    /// grammar is one of the owner's med reminders or stock alerts.
    static func classify(_ identifier: String) -> (profile: UUID, type: NotificationType?) {
        let profile = ProfileScope.profileID(fromNotificationIdentifier: identifier)
        let prefix = "piru.notif."
        guard identifier.hasPrefix(prefix) else {
            let isStock = identifier.hasPrefix(DoseNotificationManager.legacyInventoryLowStockPrefix)
            return (profile, isStock ? .inventory : .routine)
        }
        var rest = identifier.dropFirst(prefix.count)
        if let dot = rest.firstIndex(of: "."), UUID(uuidString: String(rest[..<dot])) != nil {
            rest = rest[rest.index(after: dot)...]
        }
        return (profile, NotificationType(rawValue: String(rest.prefix { $0 != "." })))
    }

    static func isReminder(_ type: NotificationType?) -> Bool {
        type == .routine || type == .routineFollowUp
    }

    // MARK: - Entering

    /// The decoy journal is showing: put the notifications of `hidden` away.
    /// Safe to run again; a second pass finds nothing left to do.
    static func hide(
        profiles hidden: Set<UUID>, center: UNUserNotificationCenter = .current(), holdFile: URL = holdFileURL,
    ) async {
        guard !hidden.isEmpty else { return }
        var held = loadHeld(from: holdFile)
        var withdrawn: [String] = []
        for request in await center.pendingNotificationRequests() {
            let (profile, type) = classify(request.identifier)
            guard hidden.contains(profile) else { continue }
            if isReminder(type) {
                if let rewritten = NotificationDisclosure.rewritten(request, hidden: true) {
                    try? await center.add(rewritten)
                } else if !NotificationDisclosure.isHidden(request.content) {
                    // No fire date on record: it cannot be rewritten at its
                    // moment, and it cannot stay as it is.
                    withdrawn.append(request.identifier)
                }
            } else {
                held.append(request)
                withdrawn.append(request.identifier)
            }
        }
        if !withdrawn.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: withdrawn)
        }
        saveHeld(held, to: holdFile)

        // What is already on the Lock Screen: a reminder is posted again in
        // the hidden form, anything else comes off.
        var stale: [String] = []
        for notification in await center.deliveredNotifications() {
            let request = notification.request
            let (profile, type) = classify(request.identifier)
            guard hidden.contains(profile), !NotificationDisclosure.isHidden(request.content) else { continue }
            if isReminder(type) {
                let content = NotificationDisclosure.hidden(request.content)
                content.sound = nil
                content.interruptionLevel = .passive
                try? await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil))
            } else {
                stale.append(request.identifier)
            }
        }
        if !stale.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: stale)
        }
    }

    // MARK: - Leaving

    /// The user's own journal is back: its reminders say what Hide Details
    /// lets them say, and what was held is scheduled again for the moments
    /// still ahead.
    static func restore(
        hidesDetails: Bool, center: UNUserNotificationCenter = .current(), holdFile: URL = holdFileURL, now: Date = .now,
    ) async {
        await NotificationDisclosure.rewritePending(hidden: hidesDetails, center: center)
        for request in loadHeld(from: holdFile) {
            guard let restored = rescheduled(request, hidden: hidesDetails, now: now) else { continue }
            try? await center.add(restored)
        }
        try? FileManager.default.removeItem(at: holdFile)
    }

    /// A held request as it goes back: firing at its own moment, in the form
    /// Hide Details asks for. `nil` once that moment has passed.
    static func rescheduled(_ request: UNNotificationRequest, hidden: Bool, now: Date = .now) -> UNNotificationRequest? {
        let content = hidden
            ? NotificationDisclosure.hidden(request.content) : NotificationDisclosure.plain(request.content)
        guard request.trigger is UNTimeIntervalNotificationTrigger else {
            return request.trigger == nil
                ? nil : UNNotificationRequest(identifier: request.identifier, content: content, trigger: request.trigger)
        }
        guard let fires = request.content.userInfo[NotificationDisclosure.fireDateKey] as? TimeInterval,
              fires > now.timeIntervalSince1970 else { return nil }
        return UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: fires - now.timeIntervalSince1970, repeats: false),
        )
    }

    // MARK: - The hold

    /// Where held requests wait, beside the stores and under the same
    /// protection: they name what the stores name. Kept out of device backups.
    static var holdFileURL: URL {
        ProfileRegistry.containerURL.appendingPathComponent("held-notifications.archive")
    }

    static func loadHeld(from file: URL) -> [UNNotificationRequest] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClass: UNNotificationRequest.self, from: data)) ?? []
    }

    static func saveHeld(_ requests: [UNNotificationRequest], to file: URL) {
        guard !requests.isEmpty else { return }
        // One request per identifier: a second pass must not hold a copy.
        var seen = Set<String>()
        let unique = requests.reversed().filter { seen.insert($0.identifier).inserted }.reversed()
        do {
            let data = try NSKeyedArchiver.archivedData(withRootObject: Array(unique), requiringSecureCoding: true)
            try data.write(to: file, options: .atomic)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.privacy.error("Held notifications not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
