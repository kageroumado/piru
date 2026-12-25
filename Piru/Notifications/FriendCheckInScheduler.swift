import Foundation
import os
import SwiftData
import UserNotifications

/// Opt-in reminders to check on the other people in a shared session: "Check
/// on Alice", at the moments Alice's own doses change character. Off unless
/// Settings › Notifications › Check on Friends (or the same switch under a
/// shared session's people) turns them on.
///
/// The times are ``CheckInLadder``'s, read off each person's own curve and
/// counted from their latest dose, the way a session's own check-ins are
/// counted from the owner's. Only someone who logged a dose in the shared
/// experience has moments to read, so a session nobody else logged in
/// schedules nothing.
///
/// They are check-ins: the Check-ins switch and quiet hours gate them, and
/// their requests sit under the check-in identifier prefix
/// (`piru.notif.checkIn.friends.<sessionID>.<n>`), so turning Check-ins off
/// clears them with the rest. A session that stops being shared (unlinked, a
/// time-limited share that ended, the session deleted) loses its reminders on
/// the next ``sync(center:store:directory:defaults:now:)``, which runs after
/// every dose-log commit while the switch is on.
@MainActor
enum FriendCheckInScheduler {
    nonisolated static let categoryID = "friendCheckIn"

    /// Settings › Notifications › Check on Friends, in the app-group defaults.
    nonisolated static let enabledKey = "checkOnFriends"

    nonisolated static var isEnabled: Bool {
        (UserDefaults(suiteName: AppIdentity.appGroup) ?? .standard).bool(forKey: enabledKey)
    }

    /// How far back a shared session may have started and still have a
    /// reminder ahead: the furthest a check-in sits after a dose
    /// (``CheckInOffsets/maximumMinutes``), and the longest a session runs
    /// before that dose.
    static let lookback: TimeInterval =
        .init(CheckInOffsets.maximumMinutes * 60) + SessionClustering.Constants.horizon

    /// Reminders closer together than this are one reminder naming everyone.
    nonisolated static let mergeWindow: TimeInterval = 5 * 60

    /// One other person in a shared session, as the reminders need them.
    struct Friend: Hashable {
        let name: String
        /// Their doses that draw a curve.
        let states: [ActiveSubstanceState]
    }

    /// One reminder: when, and about whom.
    struct Moment: Equatable {
        let date: Date
        var names: [String]
    }

    // MARK: - Times

    /// When one person's doses are worth asking about, as dates: every dose's
    /// ladder moments counted from their latest dose. Needs the substance
    /// catalog loaded.
    static func dates(for friend: Friend) -> [Date] {
        guard let anchor = friend.states.map(\.doseTimestamp).max() else { return [] }
        var minutes = Set<Int>()
        for state in friend.states {
            let category = SubstanceLibrary.lookup(state.canonicalName)?.category ?? .other
            minutes.formUnion(CheckInLadder.offsets(for: state, depth: CheckInLadder.Depth(category: category), anchor: anchor))
        }
        return minutes.sorted().map { anchor.addingTimeInterval(TimeInterval($0 * 60)) }
    }

    /// The reminders still ahead of `now` for a session's other people:
    /// everyone's dates in order, those within ``mergeWindow`` of each other
    /// folded into one that names each person once, and the whole list thinned
    /// to what one session may keep pending (``CheckInOffsets/maximumCount``).
    static func moments(for friends: [Friend], now: Date = .now) -> [Moment] {
        let all = friends
            .flatMap { friend in dates(for: friend).map { (date: $0, name: friend.name) } }
            .filter { $0.date > now.addingTimeInterval(5) }
            .sorted { $0.date < $1.date }
        return thinned(merged(all))
    }

    /// Pure, for tests: `dated` in ascending order, folded by ``mergeWindow``.
    nonisolated static func merged(_ dated: [(date: Date, name: String)]) -> [Moment] {
        var moments: [Moment] = []
        for item in dated {
            if let last = moments.last, item.date.timeIntervalSince(last.date) < mergeWindow {
                if !last.names.contains(item.name) { moments[moments.count - 1].names.append(item.name) }
            } else {
                moments.append(Moment(date: item.date, names: [item.name]))
            }
        }
        return moments
    }

    /// At most `limit` moments, keeping the first and the last
    /// (``CheckInLadder/thinned(_:limit:)`` on their positions).
    nonisolated static func thinned(_ moments: [Moment], limit: Int = CheckInOffsets.maximumCount) -> [Moment] {
        CheckInLadder.thinned(Array(moments.indices), limit: limit).map { moments[$0] }
    }

    // MARK: - Requests

    /// Every identifier a friend reminder of the session can be scheduled under.
    nonisolated static func identifiers(sessionID: UUID) -> [String] {
        (0 ..< CheckInOffsets.maximumCount).map { identifier(sessionID: sessionID, ordinal: $0) }
    }

    nonisolated static func identifier(sessionID: UUID, ordinal: Int) -> String {
        NotificationType.checkIn.identifier(anchor: "friends.\(sessionID.uuidString)", ordinal: String(ordinal))
    }

    /// "Check on Alice", "Check on Alice and Bob": the locale's list of names.
    nonisolated static func title(names: [String]) -> String {
        String(localized: "Check on \(names.formatted(.list(type: .and)))")
    }

    /// The reminders to schedule for one shared session: none while Check-ins
    /// are off app-wide, and none inside quiet hours.
    static func prompts(
        sessionID: UUID, startDate: Date, friends: [Friend], now: Date = .now, defaults: UserDefaults = .standard,
    ) -> [CheckInScheduler.Prompt] {
        guard NotificationPreferencesStore.allows(.checkIn, defaults: defaults) else { return [] }
        let thread = SessionNotificationScheduler.sessionIdentifier(for: startDate)
        let deepLink = "\(DeepLink.scheme)://session/\(sessionID.uuidString)"
        return moments(for: friends, now: now).enumerated().compactMap { index, moment in
            if NotificationPreferencesStore.isInQuietHours(moment.date, defaults: defaults) { return nil }
            let content = UNMutableNotificationContent(
                title: title(names: moment.names),
                body: String(localized: "You are in a session together. Take a moment to check how they are doing."),
                category: categoryID,
                threadIdentifier: thread,
            )
            content.userInfo[DoseNotificationManager.deepLinkUserInfoKey] = deepLink
            return CheckInScheduler.Prompt(
                identifier: identifier(sessionID: sessionID, ordinal: index), date: moment.date, content: content,
            )
        }
    }

    // MARK: - Scheduling

    /// The sessions the last sync left reminders pending for, per profile, so
    /// the next one can clear a session that is no longer shared.
    private nonisolated static var scheduledKey: String {
        ProfileScope.key("friendCheckInSessions")
    }

    /// Advanced by every ``sync(center:store:directory:defaults:now:)``; one
    /// that is no longer the newest stops at its next step.
    private static var generation = 0

    /// Replace every pending friend reminder of the journal on screen with what
    /// its shared sessions ask for now. With the switch off, Check-ins off, or
    /// a linked profile showing (its sessions are the sharer's), that is
    /// nothing, and what was pending is cleared.
    static func sync(
        center: any PendingNotificationCenter = SystemPendingNotificationCenter(),
        store: SharedExperienceStore = .shared,
        directory: ProfileDirectory = .shared,
        defaults: UserDefaults = .standard,
        isEnabled: Bool = FriendCheckInScheduler.isEnabled,
        now: Date = .now,
    ) async {
        generation += 1
        let current = generation
        var prompts: [UUID: [CheckInScheduler.Prompt]] = [:]
        if isEnabled, NotificationPreferencesStore.allows(.checkIn, defaults: defaults), !directory.showsLinkedProfile {
            await SubstanceStore.shared.ensureAllLoaded()
            await store.refreshIndex()
            guard generation == current else { return }
            for session in recentSharedSessions(directory: directory, now: now) {
                guard store.participantsBySession[session.id] != nil else { continue }
                let friends = await store.participants(for: session.experienceID).compactMap { participant in
                    directory.profile(id: participant.id).map { Friend(name: $0.name, states: participant.personStates) }
                }
                guard generation == current else { return }
                let asked = Self.prompts(
                    sessionID: session.id, startDate: session.startDate, friends: friends, now: now, defaults: defaults,
                )
                if !asked.isEmpty { prompts[session.id] = asked }
            }
        }

        let previous = (defaults.stringArray(forKey: scheduledKey) ?? []).compactMap(UUID.init(uuidString:))
        guard !previous.isEmpty || !prompts.isEmpty else { return }
        for sessionID in Set(previous).union(prompts.keys) {
            center.removePendingRequests(withIdentifiers: identifiers(sessionID: sessionID))
        }
        defaults.set(prompts.keys.map(\.uuidString).sorted(), forKey: scheduledKey)
        for prompt in prompts.values.flatMap(\.self) {
            guard generation == current else { return }
            let interval = prompt.date.timeIntervalSince(now)
            guard interval > 0 else { continue }
            do {
                try await center.add(NotificationDisclosure.oneShot(identifier: prompt.identifier, content: prompt.content, after: interval))
            } catch {
                Logger.checkIn.error("Friend check-in schedule failed: \(error.localizedDescription, privacy: .public)")
            }
            guard generation == current else {
                center.removePendingRequests(withIdentifiers: [prompt.identifier])
                return
            }
        }
    }

    private struct SharedSessionRef {
        let id: UUID
        let experienceID: UUID
        let startDate: Date
    }

    /// The shared sessions of the journal on screen recent enough to have a
    /// reminder ahead.
    private static func recentSharedSessions(directory: ProfileDirectory, now: Date) -> [SharedSessionRef] {
        guard let container = directory.openedActiveContainer else { return [] }
        let earliest = now.addingTimeInterval(-lookback)
        let descriptor = FetchDescriptor<Session>(
            predicate: #Predicate { $0.sharedExperienceID != nil && $0.startDate >= earliest },
        )
        return ((try? container.mainContext.fetch(descriptor)) ?? []).compactMap { session in
            session.sharedExperienceID.map { SharedSessionRef(id: session.id, experienceID: $0, startDate: session.startDate) }
        }
    }

    // MARK: - Following the journals

    private static var following: Task<Void, Never>?

    /// Keep the reminders in step with every journal from now on: a dose
    /// logged here or arriving from someone else, a session linked or
    /// unlinked. While the switch is off a commit costs one defaults read.
    static func follow() {
        guard following == nil else { return }
        following = Task(name: "Friend check-ins follow the journals") {
            if isEnabled { await sync() }
            for await _ in DoseLogService.shared.changeStream() {
                guard isEnabled else { continue }
                // A burst of commits (a share arriving dose by dose) settles first.
                try? await Task.sleep(for: .seconds(1))
                await sync()
            }
        }
    }

    /// The switch moved: schedule now, or clear what was pending.
    static func enabledChanged() {
        Task(name: "Friend check-ins switch") { await sync() }
    }
}
