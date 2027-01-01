import Foundation

/// The invites to paired people this device sends over `relay` and keeps pending in `members`
/// (``SyncPendingInvite``), each tied to the share it offers: Share My Journal's, and the ones a
/// pass owes (``sendIfOwed(to:journal:)``).
@DatabaseActor
struct SyncLinkInvites {
    /// An invite unanswered this long is sent again, before the relay drops the first.
    private static let resendMillis: Int64 = 20 * 3600 * 1000

    let members: SyncMembershipStore
    let relay: SyncRelayTransport

    /// Sends `peer` the invite this device owes them under `journal`: its pending one again, a
    /// day after it went out unanswered, while its share is in force; or a new one under the
    /// share in force when their steward is no active owner device
    /// (``SyncLinkedFollow/needsInvite(_:own:)``). Pending invites whose share is no longer in
    /// force are dropped first.
    func sendIfOwed(to peer: SyncPairedPeer, journal: UUID) async throws {
        guard let record = try members.record(for: journal) else { return }
        let own = try record.resolve()
        let resolved = members.links(for: journal).resolve(own)
        if let pending = try members.dropStaleInvites(resolved)[peer.person] {
            guard SyncCoordinator.now - pending.sentAt >= Self.resendMillis else { return }
            try await send(id: pending.id, share: pending.share, record: record, scope: pending.scope, to: peer)
        } else if let person = resolved.people[peer.person], SyncLinkedFollow.needsInvite(person, own: own),
                  let share = person.share, let scope = person.scope {
            try await send(id: UUID(), share: share, record: record, scope: scope, to: peer)
        }
    }

    /// Sends `peer` an invite under `share` and keeps it pending, tied to that share: under each key
    /// of the owner's they may hold (``SyncPairedPeer/identities``), since they read the mailbox of
    /// one. A key whose mailbox refuses it leaves the others sent; it throws only when none took it.
    func send(
        id: UUID, share: String, record: SyncMembershipRecord, scope: SyncShareScope, to peer: SyncPairedPeer,
    ) async throws {
        guard let key = peer.publicKey else { throw SyncCoordinator.LinkingError.notPaired }
        let links = members.links(for: record.journal)
        let invite = try SyncPersonLink.Invite(
            id: id, journal: record.journal, record: record, links: links.part(for: peer.person, in: links.resolve(record.resolve())),
            share: share, scope: scope,
        )
        var failure: any Error?
        var sent = false
        for identity in peer.identities {
            do {
                let channel = peer.through(identity)
                guard let mailbox = try channel.outboxMailbox() else { throw SyncCoordinator.LinkingError.notPaired }
                let blob = try SyncPersonLink.seal(.invite(invite), from: channel.identity, to: peer.person, key: key)
                try await relay.send(blob: blob, toMailboxes: [mailbox])
                sent = true
            } catch {
                failure = error
            }
        }
        if !sent, let failure { throw failure }
        try members.setPendingInvite(
            SyncPendingInvite(id: id, journal: record.journal, share: share, scope: scope, sentAt: SyncCoordinator.now),
            for: peer.person,
        )
    }
}
