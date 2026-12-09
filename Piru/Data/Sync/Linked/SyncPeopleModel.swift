import Foundation
import os

/// The people the owner's journal is shared with and the journals shared with the owner, for
/// Settings ▸ Sharing and a paired person's page, with Share My Journal, Stop Sharing and Leave.
@Observable
final class SyncPeopleModel {
    static let shared = SyncPeopleModel()

    private(set) var status = SyncLinkedStatus()
    /// The people a share, a stop or a leave is under way for.
    private(set) var working: Set<UUID> = []
    /// The people whose last share, stop or leave failed; each is cleared by the next for them.
    private(set) var failures: Set<UUID> = []
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func load() async {
        status = await SyncCoordinator.shared.linkedStatus() ?? SyncLinkedStatus()
    }

    /// How often a screen that shows who shares with whom syncs while it is open.
    static let visibleRefresh: Duration = .seconds(5)

    /// Run in the `.task` of a screen that shows who shares with whom: loads the status, then
    /// keeps syncing with the paired people and loading again until the screen goes. A person's
    /// mailbox is otherwise read once a minute at most, and only when a pass runs.
    func refreshWhileVisible() async {
        await load()
        while !Task.isCancelled {
            await SyncCoordinator.shared.passReadingPeople()
            await load()
            try? await Task.sleep(for: Self.visibleRefresh)
        }
    }

    /// What `person` reads of the owner's journal now, or `nil` when it is not shared with them.
    func scope(of person: UUID) -> SyncShareScope? {
        status.shares[person]?.scope
    }

    /// When sharing with `person` began.
    func since(_ person: UUID) -> Date? {
        status.shares[person].flatMap { share in
            share.scope.map { _ in Date(timeIntervalSince1970: TimeInterval(share.since) / 1000) }
        }
    }

    /// Shared with `person`, who has not opened Piru since.
    func isWaiting(on person: UUID) -> Bool {
        status.pending[person] != nil
    }

    /// The people the owner's journal is shared with now, by pairing id.
    var sharedWith: [UUID] {
        status.shares.filter { $0.value.scope != nil }.keys.sorted { $0.uuidString < $1.uuidString }
    }

    /// Whether `person` shares their journal with the owner.
    func sharesWithOwner(_ person: UUID) -> Bool {
        status.linked.contains { $0.sharer == person }
    }

    /// Share My Journal, turning sync on first when it is off. With someone already shared with,
    /// it changes what they read to `scope`.
    func share(with person: UUID, scope: SyncShareScope) async {
        await run(for: person, "Journal not shared") {
            var context = await SyncCoordinator.shared.joinContext
            if context == nil {
                context = await SyncCoordinator.shared.turnOn()
            }
            guard let context else { throw SyncCoordinator.LinkingError.notRunning }
            // The first device to share founds the journal's record, as the device list does.
            _ = try await SyncCoordinator.shared.foundRecord(context, name: SyncDeviceInfo.name)
            try await SyncCoordinator.shared.share(with: person, scope: scope)
        }
    }

    func stopSharing(with person: UUID) async {
        await run(for: person, "Sharing not stopped") {
            try await SyncCoordinator.shared.stopSharing(with: person)
        }
    }

    /// Leave: stops following the journal `sharer` shares with the owner. What the owner logged
    /// into it stays with them, and the sharer's devices stop sending.
    func leave(_ sharer: UUID) async {
        await run(for: sharer, "Journal not left") {
            try await SyncCoordinator.shared.leave(sharer)
        }
    }

    /// What unpairing `person` asks of sync while they are still paired: sharing with them stops,
    /// the journal they share is left, and the pairings other owner devices sent for them are
    /// forgotten here. Throws ``UnpairError/syncNotStopped`` when the stop or the leave failed, so
    /// the person stays paired, and still reachable for a retry, while sync still sends to them.
    func unpair(_ person: UUID) async throws {
        await load()
        if scope(of: person) != nil {
            await stopSharing(with: person)
        }
        if sharesWithOwner(person) {
            await leave(person)
        }
        guard !failures.contains(person) else { throw UnpairError.syncNotStopped }
        do {
            try SyncAdoptedPairings.shared.forget(person: person)
        } catch {
            log.error("Pairings not forgotten: \(String(describing: error), privacy: .public)")
        }
    }

    enum UnpairError: Error {
        /// Sharing with the person, or following their journal, could not be ended.
        case syncNotStopped
    }

    private func run(for person: UUID, _ failure: String, _ body: () async throws -> Void) async {
        working.insert(person)
        defer { working.remove(person) }
        do {
            try await body()
            failures.remove(person)
        } catch {
            failures.insert(person)
            log.error("\(failure, privacy: .public): \(String(describing: error), privacy: .public)")
        }
        await load()
    }
}
