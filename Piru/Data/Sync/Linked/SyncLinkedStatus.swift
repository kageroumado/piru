import Foundation

/// What Sharing ▸ People and a paired person's page show of linking.
nonisolated struct SyncLinkedStatus: Equatable, Sendable {
    /// The people the owner's journal is shared with, or was, by pairing person id.
    var shares: [UUID: SyncLinksRecord.Share] = [:]
    /// The invites the owner sent that nobody has answered yet, by person.
    var pending: [UUID: SyncPendingInvite] = [:]
    /// The journals shared with the owner.
    var linked: [SyncLinkedJournal] = []
    /// The owner's devices, which Sharing counts.
    var ownerDevices = 0

    /// The people the owner's journal is shared with now, by pairing id.
    var sharedWith: [UUID] {
        shares.filter { $0.value.scope != nil }.keys.sorted { $0.uuidString < $1.uuidString }
    }

    /// The people whose journals this device reads.
    var sharers: Set<UUID> {
        Set(linked.map(\.sharer))
    }

    /// What `person` sees of the owner's journal, counting an invite they have not received yet.
    func sees(_ person: UUID) -> SyncShareScope? {
        shares[person]?.scope ?? pending[person]?.scope
    }
}
