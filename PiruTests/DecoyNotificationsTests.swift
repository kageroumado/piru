import Foundation
import Testing
import UserNotifications
@testable import Piru

@Suite("Privacy — notifications while the decoy shows")
struct DecoyNotificationsTests {
    private let other = UUID()

    private func content(_ title: String, _ body: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = [DoseNotificationManager.deepLinkUserInfoKey: "piru://meds"]
        return content
    }

    @Test
    func `An identifier says whose request it is and what kind`() {
        let namespace = other.uuidString.lowercased()
        let cases: [(String, NotificationType?, Bool)] = [
            ("piru.notif.routine.Concerta", .routine, true),
            ("piru.notif.routineFollowUp.Concerta.3.1", .routineFollowUp, true),
            ("piru.notif.phase.\(UUID().uuidString).peak", .phase, false),
            ("piru.notif.checkIn.\(UUID().uuidString).2", .checkIn, false),
            ("piru.notif.inventory.\(UUID().uuidString)", .inventory, false),
            ("piru.notif.\(namespace).routine.Vitamin D", .routine, true),
            ("piru.notif.\(namespace).hydration.\(UUID().uuidString).1", .hydration, false),
            ("routineReminder_Concerta", .routine, true),
            ("inventoryLowStock_\(UUID().uuidString)", .inventory, false),
        ]
        for (identifier, type, reminder) in cases {
            let parsed = DecoyNotifications.classify(identifier)
            #expect(parsed.type == type, "\(identifier)")
            #expect(DecoyNotifications.isReminder(parsed.type) == reminder, "\(identifier)")
        }
        #expect(DecoyNotifications.classify("piru.notif.\(namespace).routine.X").profile == other)
        #expect(DecoyNotifications.classify("piru.notif.routine.X").profile == ProfileRegistry.ownerID())
    }

    @Test
    func `A reminder of a hidden profile keeps its identifier and trigger and loses its words`() throws {
        var components = DateComponents()
        components.hour = 8
        let request = UNNotificationRequest(
            identifier: "piru.notif.routine.Concerta",
            content: content("Concerta", "Morning dose · 36 mg"),
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true),
        )
        let hidden = try #require(NotificationDisclosure.rewritten(request, hidden: true))
        #expect(hidden.identifier == request.identifier)
        #expect(hidden.content.title == "Piru")
        #expect(!hidden.content.body.contains("36"))
        #expect((hidden.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour == 8)
        // On the way back it says what it said.
        let back = try #require(NotificationDisclosure.rewritten(hidden, hidden: false))
        #expect(back.content.title == "Concerta")
    }

    @Test
    func `Held requests wait in a file and go back at their own moment`() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let scheduled = Date(timeIntervalSince1970: 1_800_000_000)
        let peak = try #require(DecoyNotifications.Held(NotificationDisclosure.oneShot(
            identifier: "piru.notif.phase.a.peak", content: content("2C-B", "Peak"), after: 3_600, now: scheduled,
        )))
        // Withdrawn while Hide Details was on: what is held is what it says.
        let checkIn = try #require(DecoyNotifications.Held(NotificationDisclosure.oneShot(
            identifier: "piru.notif.checkIn.b.1",
            content: NotificationDisclosure.hidden(content("How is it going?", "Add a note")), after: 600, now: scheduled,
        )))
        #expect(checkIn.title == "How is it going?")
        DecoyNotifications.saveHeld([peak, checkIn, peak], to: file)
        #expect(DeviceBackupExclusion.isExcluded(file))

        let held = DecoyNotifications.loadHeld(from: file)
        #expect(held.map(\.identifier) == ["piru.notif.checkIn.b.1", "piru.notif.phase.a.peak"])
        #expect(held.last == peak)

        // Half an hour later: the check-in's moment has passed, the peak
        // alert goes back for the half hour left, with its deep link.
        let later = scheduled.addingTimeInterval(1_800)
        let restored = held.compactMap { $0.request(hidden: false, now: later) }
        #expect(restored.map(\.identifier) == ["piru.notif.phase.a.peak"])
        #expect((restored.first?.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval == 1_800)
        #expect(restored.first?.content.title == "2C-B")
        #expect(restored.first?.content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String == "piru://meds")

        // With Hide Details on it goes back in the hidden form.
        let hidden = try #require(peak.request(hidden: true, now: later))
        #expect(hidden.content.title == "Piru")
        #expect(NotificationDisclosure.plain(hidden.content).title == "2C-B")
    }

    @Test
    func `A request with no moment on record is not held`() {
        let immediate = UNNotificationRequest(identifier: "piru.notif.inventory.x", content: content("Low", "3 left"), trigger: nil)
        #expect(DecoyNotifications.Held(immediate) == nil)
    }

    @Test
    func `Turning Hide Details off in the decoy leaves the hidden profiles' reminders hidden`() {
        // The pass that follows the decoy's own Hide Details skips every
        // request of a profile behind the decoy.
        let behind: Set<UUID> = [ProfileRegistry.ownerID(), other]
        let skips: @Sendable (String) -> Bool = { !behind.contains(DecoyNotifications.classify($0).profile) }
        #expect(!skips("piru.notif.routine.Concerta"))
        #expect(!skips("piru.notif.\(other.uuidString.lowercased()).routine.Vitamin D"))
        #expect(!skips("routineReminder_Concerta"))
        let decoy = UUID()
        #expect(skips("piru.notif.\(decoy.uuidString.lowercased()).routine.Vitamin D"))
    }

    @Test
    func `Nothing is held when nothing was withdrawn`() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString).json")
        DecoyNotifications.saveHeld([], to: file)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(DecoyNotifications.loadHeld(from: file).isEmpty)
    }
}
