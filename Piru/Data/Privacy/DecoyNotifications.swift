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
                // One with no moment on record (it fires at once, or predates
                // fire dates) has nothing to go back to.
                if let record = Held(request) { held.append(record) }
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
        for record in loadHeld(from: holdFile) {
            guard let restored = record.request(hidden: hidesDetails, now: now) else { continue }
            try? await center.add(restored)
        }
        try? FileManager.default.removeItem(at: holdFile)
    }

    // MARK: - The hold

    /// Where held requests wait, beside the stores and under the same
    /// protection: they name what the stores name. Kept out of device backups.
    static var holdFileURL: URL {
        ProfileRegistry.containerURL.appendingPathComponent("held-notifications.json")
    }

    /// A withdrawn one-shot, as plain values: what it said, when it fires and
    /// what a tap needs. A `UNNotificationRequest` does not survive archiving.
    struct Held: Codable, Equatable, Sendable {
        var identifier: String
        var title: String
        var body: String
        var category: String
        var thread: String
        /// The string entries of `userInfo`: the deep link and the skip target.
        var links: [String: String]
        /// Seconds since 1970.
        var fires: TimeInterval
        var isSilent: Bool
        var interruption: UInt

        /// `nil` for a request with no fire date on record.
        init?(_ request: UNNotificationRequest) {
            let plain = NotificationDisclosure.plain(request.content)
            guard request.trigger is UNTimeIntervalNotificationTrigger,
                  let fires = plain.userInfo[NotificationDisclosure.fireDateKey] as? TimeInterval else { return nil }
            identifier = request.identifier
            title = plain.title
            body = plain.body
            category = plain.categoryIdentifier
            thread = plain.threadIdentifier
            links = plain.userInfo.reduce(into: [:]) { links, entry in
                if let key = entry.key as? String, let value = entry.value as? String { links[key] = value }
            }
            self.fires = fires
            isSilent = plain.sound == nil
            interruption = plain.interruptionLevel.rawValue
        }

        /// The request as it goes back: firing at its own moment, in the form
        /// Hide Details asks for. `nil` once that moment has passed.
        func request(hidden: Bool, now: Date = .now) -> UNNotificationRequest? {
            let interval = fires - now.timeIntervalSince1970
            guard interval > 0 else { return nil }
            let plain = UNMutableNotificationContent()
            plain.title = title
            plain.body = body
            plain.categoryIdentifier = category
            plain.threadIdentifier = thread
            plain.sound = isSilent ? nil : .default
            plain.interruptionLevel = UNNotificationInterruptionLevel(rawValue: interruption) ?? .active
            for (key, value) in links {
                plain.userInfo[key] = value
            }
            plain.userInfo[NotificationDisclosure.fireDateKey] = fires
            return UNNotificationRequest(
                identifier: identifier,
                content: hidden ? NotificationDisclosure.hidden(plain) : plain,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false),
            )
        }
    }

    static func loadHeld(from file: URL) -> [Held] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Held].self, from: data)) ?? []
    }

    static func saveHeld(_ records: [Held], to file: URL) {
        guard !records.isEmpty else { return }
        // One record per identifier: a second pass must not hold a copy.
        var seen = Set<String>()
        let unique = records.reversed().filter { seen.insert($0.identifier).inserted }.reversed()
        do {
            try JSONEncoder().encode(Array(unique))
                .write(to: file, options: StoreSeal.writingOptions(sealed: PrivacySettings.sealsWhenLocked()))
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            Logger.privacy.error("Held notifications not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
