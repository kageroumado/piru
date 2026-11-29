import UserNotifications

nonisolated extension UNMutableNotificationContent {
    /// The fields every Piru notification sets, built in one place so the
    /// schedulers (`SessionNotificationScheduler`, `DoseNotificationManager`) cannot
    /// drift on the basics. Policy stays with the caller: quiet-hours gating,
    /// quiet-tier delivery, relevance, and `userInfo` are site-specific.
    ///
    /// With more than one profile on the device the title names whose
    /// journal it is about ("Alice · Concerta"; ``ProfileScope``).
    ///
    /// With Hide Details on, or for a profile the decoy journal hides, the
    /// notification shows "Piru" and "Reminder", and keeps the title and body
    /// in its `userInfo` (``NotificationDisclosure``).
    /// A caller adding to `userInfo` merges into it.
    convenience init(
        title: String,
        body: String,
        category: String,
        threadIdentifier: String? = nil,
        sound: UNNotificationSound? = .default,
        interruptionLevel: UNNotificationInterruptionLevel = .active,
    ) {
        self.init()
        if NotificationDisclosure.hidesNewContent() {
            self.title = NotificationDisclosure.hiddenTitle
            self.body = NotificationDisclosure.hiddenBody
            userInfo[NotificationDisclosure.plainTitleKey] = ProfileScope.personalized(title)
            userInfo[NotificationDisclosure.plainBodyKey] = body
        } else {
            self.title = ProfileScope.personalized(title)
            self.body = body
        }
        categoryIdentifier = category
        if let threadIdentifier {
            self.threadIdentifier = threadIdentifier
        }
        self.sound = sound
        self.interruptionLevel = interruptionLevel
    }
}
