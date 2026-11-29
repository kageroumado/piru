import Foundation
import Testing
import UserNotifications
@testable import Piru

@Suite("Privacy — Hide Details in notifications")
struct NotificationDisclosureTests {
    private func reminder() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Concerta"
        content.body = "Morning dose · 36 mg"
        content.categoryIdentifier = DoseNotificationManager.routineCategoryID
        content.threadIdentifier = "meds"
        content.userInfo = [DoseNotificationManager.deepLinkUserInfoKey: "piru://meds"]
        return content
    }

    @Test
    func `The hidden form names nothing and keeps what a tap needs`() {
        let hidden = NotificationDisclosure.hidden(reminder())
        #expect(hidden.title == "Piru")
        #expect(hidden.body == NotificationDisclosure.hiddenBody)
        #expect(!hidden.body.contains("36"))
        #expect(hidden.categoryIdentifier == DoseNotificationManager.routineCategoryID)
        #expect(hidden.threadIdentifier == "meds")
        #expect(hidden.userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String == "piru://meds")
        #expect(NotificationDisclosure.isHidden(hidden))
    }

    @Test
    func `Hiding twice still restores the original words`() {
        let twice = NotificationDisclosure.hidden(NotificationDisclosure.hidden(reminder()))
        let plain = NotificationDisclosure.plain(twice)
        #expect(plain.title == "Concerta")
        #expect(plain.body == "Morning dose · 36 mg")
        #expect(!NotificationDisclosure.isHidden(plain))
        #expect(plain.userInfo[NotificationDisclosure.plainTitleKey] == nil)
        #expect(plain.userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String == "piru://meds")
    }

    @Test
    func `A repeating reminder is rewritten on its own trigger`() throws {
        var components = DateComponents()
        components.hour = 8
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: "piru.notif.routine.a", content: reminder(), trigger: trigger)

        let hidden = try #require(NotificationDisclosure.rewritten(request, hidden: true))
        #expect(hidden.identifier == request.identifier)
        #expect(hidden.content.title == "Piru")
        #expect((hidden.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour == 8)
        #expect((hidden.trigger as? UNCalendarNotificationTrigger)?.repeats == true)

        // Already in the form asked for: nothing to add again.
        #expect(NotificationDisclosure.rewritten(hidden, hidden: true) == nil)
        let plain = try #require(NotificationDisclosure.rewritten(hidden, hidden: false))
        #expect(plain.content.title == "Concerta")
    }

    @Test
    func `A one-shot keeps the moment it fires`() throws {
        let scheduled = Date(timeIntervalSince1970: 1_800_000_000)
        let request = NotificationDisclosure.oneShot(
            identifier: "piru.notif.followup.a", content: reminder(), after: 3_600, now: scheduled,
        )
        // Rewritten twenty minutes later, it fires forty minutes on.
        let later = scheduled.addingTimeInterval(1_200)
        let hidden = try #require(NotificationDisclosure.rewritten(request, hidden: true, now: later))
        #expect((hidden.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 2_400)
        #expect(hidden.content.title == "Piru")

        let muchLater = scheduled.addingTimeInterval(3_000)
        let plain = try #require(NotificationDisclosure.rewritten(hidden, hidden: false, now: muchLater))
        #expect((plain.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 600)
        #expect(plain.content.title == "Concerta")
    }

    @Test
    func `A one-shot whose moment passed is left alone`() {
        let scheduled = Date(timeIntervalSince1970: 1_800_000_000)
        let request = NotificationDisclosure.oneShot(
            identifier: "piru.notif.followup.a", content: reminder(), after: 60, now: scheduled,
        )
        #expect(NotificationDisclosure.rewritten(request, hidden: true, now: scheduled.addingTimeInterval(61)) == nil)
    }
}
