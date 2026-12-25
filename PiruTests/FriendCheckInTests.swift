import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import Piru

/// Reminders to check on the other people in a shared session: timed off each
/// person's own doses, merged when they land together, gated like every other
/// check-in, and cleared when the session stops being shared.
@Suite("FriendCheckInScheduler", .serialized)
@MainActor
struct FriendCheckInTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func state(_ name: String = "Test", at timestamp: Date, peak: Double = 180) -> ActiveSubstanceState {
        ActiveSubstanceState(
            substanceName: name,
            tint: P3Color(red: 0.929, green: 0.439, blue: 0.660),
            doseTimestamp: timestamp,
            amount: 1,
            unit: "mg",
            route: "oral",
            onsetEndMinutes: 30,
            comeupEndMinutes: 60,
            peakEndMinutes: peak,
            offsetEndMinutes: 240,
            afterglowEndMinutes: nil,
            totalMinutes: 240,
        )
    }

    private func scratchDefaults(checkInsEnabled: Bool = false) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "FriendCheckInTests.\(UUID().uuidString)")!
        if checkInsEnabled {
            defaults.set(true, forKey: "notificationTypeEnabled_\(NotificationType.checkIn.rawValue)")
        }
        return defaults
    }

    // MARK: - Times

    @Test
    func `A person's times are their ladder, counted from their latest dose`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let friend = FriendCheckInScheduler.Friend(name: "Alice", states: [state(at: start)])
        // An unknown substance asks lightly: the middle of the plateau, and where it turns.
        #expect(FriendCheckInScheduler.dates(for: friend) == [
            start.addingTimeInterval(120 * 60), start.addingTimeInterval(180 * 60),
        ])
        #expect(FriendCheckInScheduler.dates(for: .init(name: "Bob", states: [])).isEmpty)
    }

    @Test
    func `Moments that have passed are left out`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        let friend = FriendCheckInScheduler.Friend(name: "Alice", states: [state(at: start)])
        let moments = FriendCheckInScheduler.moments(for: [friend], now: start.addingTimeInterval(150 * 60))
        #expect(moments == [.init(date: start.addingTimeInterval(180 * 60), names: ["Alice"])])
        #expect(FriendCheckInScheduler.moments(for: [friend], now: start.addingTimeInterval(4 * 3_600)).isEmpty)
    }

    @Test
    func `Two people due together are one reminder naming both`() {
        let merged = FriendCheckInScheduler.merged([
            (date: start, name: "Alice"),
            (date: start.addingTimeInterval(120), name: "Bob"),
            (date: start.addingTimeInterval(180), name: "Alice"),
            (date: start.addingTimeInterval(3_600), name: "Bob"),
        ])
        #expect(merged == [
            .init(date: start, names: ["Alice", "Bob"]),
            .init(date: start.addingTimeInterval(3_600), names: ["Bob"]),
        ])
    }

    @Test
    func `A long night keeps its first and last reminder within the cap`() {
        let many = (0 ..< 30).map { FriendCheckInScheduler.Moment(date: start.addingTimeInterval(Double($0) * 1_800), names: ["Alice"]) }
        let kept = FriendCheckInScheduler.thinned(many)
        #expect(kept.count == CheckInOffsets.maximumCount)
        #expect(kept.first == many.first)
        #expect(kept.last == many.last)
    }

    // MARK: - Requests

    @Test
    func `A reminder names the person and opens the session`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let session = UUID()
        let prompts = FriendCheckInScheduler.prompts(
            sessionID: session, startDate: start,
            friends: [.init(name: "Alice", states: [state(at: start)])],
            now: start, defaults: scratchDefaults(checkInsEnabled: true),
        )
        #expect(prompts.count == 2)
        let first = try #require(prompts.first)
        #expect(first.identifier == FriendCheckInScheduler.identifier(sessionID: session, ordinal: 0))
        #expect(first.identifier.hasPrefix(NotificationType.checkIn.identifierPrefix))
        #expect(!CheckInScheduler.identifiers(sessionID: session).contains(first.identifier))
        #expect(first.content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] as? String == "piru://session/\(session.uuidString)")
    }

    @Test
    func `Check-ins switched off app-wide schedule nothing`() async {
        await SubstanceStore.shared.ensureAllLoaded()
        // Fresh installs default check-in prompts off, and explicit false stays off.
        let fresh = scratchDefaults()
        #expect(!NotificationPreferencesStore.allows(.checkIn, defaults: fresh))
        #expect(FriendCheckInScheduler.prompts(
            sessionID: UUID(), startDate: start,
            friends: [.init(name: "Alice", states: [state(at: start)])],
            now: start, defaults: fresh,
        ).isEmpty)

        let defaults = scratchDefaults()
        defaults.set(false, forKey: "notificationTypeEnabled_\(NotificationType.checkIn.rawValue)")
        #expect(!NotificationPreferencesStore.allows(.checkIn, defaults: defaults))
        let prompts = FriendCheckInScheduler.prompts(
            sessionID: UUID(), startDate: start,
            friends: [.init(name: "Alice", states: [state(at: start)])],
            now: start, defaults: defaults,
        )
        #expect(prompts.isEmpty)
    }

    // MARK: - Scheduling

    /// The owner and Alice in one experience that began an hour ago, so
    /// Alice's 2C-B still has moments ahead.
    private func sharedNight() throws -> (directory: ProfileDirectory, store: SharedExperienceStore, session: Session, alice: UUID) {
        let (directory, _) = try makeScratchProfileDirectory()
        let alice = try directory.addProfile(name: "Alice")
        let experience = UUID()
        let began = Date.now.addingTimeInterval(-3_600)

        let context = directory.activeContainer.mainContext
        let session = Session(startDate: began)
        session.sharedExperienceID = experience
        context.insert(session)
        let mine = DoseEntry(substance: "2C-B", amount: 15, unit: "mg", timestamp: began)
        context.insert(mine)
        mine.session = session
        try context.save()

        let theirs = try #require(directory.container(for: alice.id, writable: true)).mainContext
        let aliceSession = Session(startDate: began)
        aliceSession.sharedExperienceID = experience
        theirs.insert(aliceSession)
        let dose = DoseEntry(substance: "2C-B", amount: 20, unit: "mg", timestamp: began.addingTimeInterval(300))
        theirs.insert(dose)
        dose.session = aliceSession
        try theirs.save()

        var generation = 0
        let store = SharedExperienceStore(directory: directory) { _ in
            generation += 1
            return generation
        }
        return (directory, store, session, alice.id)
    }

    @Test
    func `Turning it on schedules a shared session's reminders, and off clears them`() async throws {
        let night = try sharedNight()
        let center = CheckInReplacementTests.RecordingCenter()
        let defaults = scratchDefaults(checkInsEnabled: true)

        await FriendCheckInScheduler.sync(
            center: center, store: night.store, directory: night.directory, defaults: defaults, isEnabled: true,
        )
        let scheduled = Set(center.pending.keys)
        #expect(!scheduled.isEmpty)
        #expect(scheduled.isSubset(of: Set(FriendCheckInScheduler.identifiers(sessionID: night.session.id))))
        #expect(center.pending.values.allSatisfy { $0.content.title.contains("Alice") || NotificationDisclosure.isHidden($0.content) })

        await FriendCheckInScheduler.sync(
            center: center, store: night.store, directory: night.directory, defaults: defaults, isEnabled: false,
        )
        #expect(center.pending.isEmpty)
    }

    @Test
    func `A session that stops being shared loses its reminders`() async throws {
        let night = try sharedNight()
        let center = CheckInReplacementTests.RecordingCenter()
        let defaults = scratchDefaults(checkInsEnabled: true)
        await FriendCheckInScheduler.sync(
            center: center, store: night.store, directory: night.directory, defaults: defaults, isEnabled: true,
        )
        #expect(!center.pending.isEmpty)

        let experience = try #require(night.session.sharedExperienceID)
        try SharedExperienceLinker.remove(night.alice, from: experience, directory: night.directory)
        night.store.invalidate()
        await FriendCheckInScheduler.sync(
            center: center, store: night.store, directory: night.directory, defaults: defaults, isEnabled: true,
        )
        #expect(center.pending.isEmpty)
    }
}
