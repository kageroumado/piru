import Foundation
import os

/// The people the owner's journal is shared with and the journals shared with the owner, for
/// Settings ▸ Sharing and a paired person's page, with Share My Journal and Stop Sharing.
@Observable
final class SyncPeopleModel {
    static let shared = SyncPeopleModel()

    private(set) var status = SyncLinkedStatus()
    /// A share or a stop is under way.
    private(set) var working = false
    /// The last share or stop failed; cleared by the next.
    private(set) var failed = false
    private let log = Logger(subsystem: "glass.kagerou.piru", category: "sync")

    func load() async {
        status = await SyncCoordinator.shared.linkedStatus() ?? SyncLinkedStatus()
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

    /// Share My Journal, turning sync on first when it is off.
    func share(with person: UUID, scope: SyncShareScope) async {
        await run("Journal not shared") {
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
        await run("Sharing not stopped") {
            try await SyncCoordinator.shared.stopSharing(with: person)
        }
    }

    private func run(_ failure: String, _ body: () async throws -> Void) async {
        working = true
        defer { working = false }
        do {
            try await body()
            failed = false
        } catch {
            failed = true
            log.error("\(failure, privacy: .public): \(String(describing: error), privacy: .public)")
        }
        await load()
    }
}
