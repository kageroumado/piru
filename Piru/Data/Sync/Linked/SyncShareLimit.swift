import Foundation
import os
import SwiftData

/// How long a share lasts (Sharing Duration): until it is turned off, or a set
/// time, after which it ends by itself.
nonisolated enum ShareDuration: Hashable, CaseIterable, Identifiable, Sendable {
    case untilOff
    case sixHours
    case twelveHours
    case oneDay
    case threeDays
    case oneWeek

    var id: Self {
        self
    }

    /// The share's length, or `nil` for one that lasts until turned off.
    var seconds: TimeInterval? {
        switch self {
        case .untilOff: nil
        case .sixHours: 6 * 3_600
        case .twelveHours: 12 * 3_600
        case .oneDay: 24 * 3_600
        case .threeDays: 3 * 24 * 3_600
        case .oneWeek: 7 * 24 * 3_600
        }
    }

    /// When a share of this length made at `start` ends.
    func end(from start: Date) -> Date? {
        seconds.map { start.addingTimeInterval($0) }
    }

    var title: LocalizedStringResource {
        switch self {
        case .untilOff: "Until Turned Off"
        case .sixHours: "6 Hours"
        case .twelveHours: "12 Hours"
        case .oneDay: "1 Day"
        case .threeDays: "3 Days"
        case .oneWeek: "1 Week"
        }
    }
}

/// The shares set to end by themselves, and when: sharing the journal with a
/// person, and a person's place in one session's audience.
///
/// The sharer's own device keeps the time and ends the share when it passes
/// (``ShareLimitSweeper``), by the stop that Stop Sharing signs or by taking
/// the person out of the session, so the other side sees it end the way it
/// sees either done by hand. Nothing about the time travels: the list lives in
/// this device's defaults, and a share made on another of the owner's devices
/// is that device's to end.
@Observable
@MainActor
final class ShareLimitStore {
    static let shared = ShareLimitStore()

    nonisolated static let defaultsKey = "shareLimits"

    /// One person's place in one session's audience, and when it ends.
    nonisolated struct SessionLimit: Codable, Hashable, Sendable {
        let session: UUID
        let person: UUID
        let until: Date
    }

    nonisolated struct Limits: Codable, Equatable, Sendable {
        /// Sharing the journal with a person, by person.
        var journal: [String: Date] = [:]
        var sessions: [SessionLimit] = []
    }

    private(set) var limits: Limits
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        limits = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(Limits.self, from: $0) } ?? Limits()
    }

    /// When sharing the journal with `person` ends by itself; `nil` when it
    /// lasts until turned off.
    func journalEnd(for person: UUID) -> Date? {
        limits.journal[person.uuidString]
    }

    /// Ends sharing the journal with `person` at `end`, or with `nil` leaves
    /// it on until turned off.
    func setJournalEnd(_ end: Date?, for person: UUID) {
        limits.journal[person.uuidString] = end
        save()
    }

    /// When `person` leaves `session`'s audience by themselves.
    func sessionEnd(session: UUID, person: UUID) -> Date? {
        limits.sessions.first { $0.session == session && $0.person == person }?.until
    }

    func setSessionEnd(_ end: Date?, session: UUID, person: UUID) {
        limits.sessions.removeAll { $0.session == session && $0.person == person }
        if let end { limits.sessions.append(SessionLimit(session: session, person: person, until: end)) }
        save()
    }

    /// Forgets every time: the journal they were set in is gone (Delete Everything).
    func clear() {
        limits = Limits()
        save()
    }

    /// The people whose journal share has run out at `now`.
    func dueJournal(now: Date) -> [UUID] {
        limits.journal.filter { $0.value <= now }.keys.sorted().compactMap(UUID.init(uuidString:))
    }

    /// The session places that have run out at `now`.
    func dueSessions(now: Date) -> [SessionLimit] {
        limits.sessions.filter { $0.until <= now }
    }

    /// The earliest time anything ends.
    var next: Date? {
        (Array(limits.journal.values) + limits.sessions.map(\.until)).min()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(limits), forKey: Self.defaultsKey)
    }
}

/// Ends the shares whose time has run out (``ShareLimitStore``): when the app
/// comes forward, and at the next end time while it stays open. A share that
/// could not be ended (sync could not sign the stop, the owner's journal is
/// not the one syncing) keeps its time and is tried again.
@MainActor
enum ShareLimitSweeper {
    /// What ending a share does, so tests can stand in for sync and the store.
    struct Actions {
        /// Stop Sharing with a person; `true` once nothing is shared with them.
        var stopSharing: (UUID) async -> Bool
        /// Take a person out of a session's audience; `true` once they are not in it.
        var removeFromSession: (_ session: UUID, _ person: UUID) -> Bool
    }

    /// How long to wait before trying again a share that could not be ended.
    static let retryDelay: TimeInterval = 60

    private static let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")
    private static var timer: Task<Void, Never>?

    /// Ends everything due at `now`. Returns whether anything due is left.
    @discardableResult
    static func sweep(store: ShareLimitStore = .shared, actions: Actions = .live, now: Date = .now) async -> Bool {
        var left = false
        for person in store.dueJournal(now: now) {
            if await actions.stopSharing(person) {
                store.setJournalEnd(nil, for: person)
            } else {
                left = true
            }
        }
        for limit in store.dueSessions(now: now) {
            if actions.removeFromSession(limit.session, limit.person) {
                store.setSessionEnd(nil, session: limit.session, person: limit.person)
            } else {
                left = true
            }
        }
        return left
    }

    /// Ends the share with `person` through `stop`, once `status` has been read. Before sync has
    /// started this launch, as when Piru opens after the end time passed, the read throws: the share
    /// keeps its time for the next sweep rather than counting as stopped by hand. A status that
    /// shows nothing shared with them means it was stopped by hand, here or on another device.
    ///
    /// A time ends whatever share is in force when it passes, including one the owner stopped
    /// and made again on another device since. Never skip the stop by the share's signer or
    /// signing time: taking an invite's answer re-signs the share on whichever device takes it,
    /// so either test also matches an ordinary accept, and that share would run on with no end.
    static func stopSharing(
        _ person: UUID,
        status: () async throws -> SyncLinkedStatus?,
        stop: (UUID) async -> Bool,
    ) async -> Bool {
        let read: SyncLinkedStatus?
        do {
            read = try await status()
        } catch {
            return false
        }
        guard read?.sees(person) != nil else { return true }
        return await stop(person)
    }

    /// The app came forward, or a time was set: end what is due, then wait for
    /// the next end time.
    static func refresh(store: ShareLimitStore = .shared) {
        timer?.cancel()
        guard store.next != nil else { return }
        timer = Task(name: "End time-limited shares") {
            // A share that cannot be ended can stay that way (a journal that cannot sync here):
            // said once per run, retried quietly.
            var reported = false
            while !Task.isCancelled, let next = store.next {
                let wait = next.timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled else { return }
                }
                if await sweep(store: store) {
                    if !reported {
                        log.error("A time-limited share could not be ended; trying again every minute")
                        reported = true
                    }
                    try? await Task.sleep(for: .seconds(retryDelay))
                }
            }
        }
    }
}

extension ShareLimitSweeper.Actions {
    /// The real thing: Stop Sharing through sync, and the session's audience in
    /// the owner's store. Both wait while the owner's journal is not the one
    /// syncing (another local profile or the decoy is showing).
    static var live: Self {
        Self(
            stopSharing: { person in
                // Unpaired since: removing them already stopped the share.
                guard ProfileDirectory.shared.person(id: person) != nil else { return true }
                guard ProfileDirectory.shared.syncsOwnerJournal else { return false }
                let stopped = await ShareLimitSweeper.stopSharing(person, status: { try await SyncCoordinator.shared.linkedStatus() }) { person in
                    let model = SyncPeopleModel.shared
                    await model.load()
                    await model.stopSharing(with: person)
                    return model.failures[person] == nil && model.sees(person) == nil
                }
                // Always Together is a share of everything; it ends with the share.
                if stopped { AlwaysTogether.stop(person) }
                return stopped
            },
            removeFromSession: { sessionID, person in
                let directory = ProfileDirectory.shared
                guard directory.syncsOwnerJournal, let container = directory.syncContainer else { return false }
                var descriptor = FetchDescriptor<Session>(predicate: #Predicate { $0.id == sessionID })
                descriptor.fetchLimit = 1
                do {
                    // A session that is gone took its audience with it.
                    guard let session = try container.mainContext.fetch(descriptor).first else { return true }
                    try SessionAudience.remove(person, from: session)
                    return true
                } catch {
                    return false
                }
            },
        )
    }
}
