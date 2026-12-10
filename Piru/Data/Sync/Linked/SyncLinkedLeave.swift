import Foundation

/// A reader's word that they stopped following a journal shared with them (Leave, and unpairing
/// the sharer): their device sends it to the sharer's devices as a control envelope, and the
/// sharer device that takes it signs a stop for the reader's person, as Stop Sharing does
/// (``SyncLinkedFollow/leave(_:from:links:own:by:now:)``). The relay names the sending device, and
/// only one of the reader's person's active devices is heard.
nonisolated struct SyncLinkedLeave: Codable, Hashable, Sendable {
    /// The journal left: the sharer's.
    let journal: UUID
    /// The reader's person in it: who the sharer stops sharing with.
    let person: UUID
}

/// The journals this device's owner left (`left.json`), each with the sharer's devices not told
/// yet: kept after the link is forgotten, so an invite or a link notice under the share the owner
/// left installs nothing again.
nonisolated extension SyncMembershipStore {
    /// A journal the owner left.
    struct Left: Codable, Hashable, Sendable {
        /// The owner's person in the sharer's journal.
        let person: UUID
        /// The share in force for the owner when they left.
        let share: String?
        /// The sharer's devices the leave has not reached yet.
        var owed: [Recipient]
    }

    /// A sharer's device as a leave is sealed for it: the sharer's record is forgotten with the link.
    struct Recipient: Codable, Hashable, Sendable {
        let device: SyncDeviceID
        let signingKey: Data
        let agreementKey: Data
    }

    private var leftFile: URL {
        directory.appending(path: "left.json")
    }

    /// The journals the owner left, by journal.
    var leftJournals: [UUID: Left] {
        (try? Data(contentsOf: leftFile)).flatMap { try? JSONDecoder().decode([UUID: Left].self, from: $0) } ?? [:]
    }

    /// Whether the owner left `journal` while `share` was in force for them.
    func hasLeft(_ journal: UUID, share: String?) -> Bool {
        guard let share, let left = leftJournals[journal] else { return false }
        return left.share == share
    }

    /// Leaves `link`: notes the share in force for the owner and the sharer's active devices to
    /// tell, then forgets the link, its records and its sync state (``removeLinked(_:stateDirectory:)``).
    /// The mirror's store is the caller's to end first.
    func leave(_ link: SyncLinkedJournal, stateDirectory: URL) throws {
        let sharer = try? record(for: link.journal)?.resolve()
        let share = sharer.flatMap { links(for: link.journal).resolve($0).people[link.me]?.share }
        let owed = (sharer?.active ?? []).map {
            Recipient(device: $0.device, signingKey: $0.signingKey, agreementKey: $0.agreementKey)
        }
        var left = leftJournals
        left[link.journal] = Left(person: link.me, share: share, owed: owed)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(left).write(to: leftFile, options: .atomic)
        try removeLinked(link.journal, stateDirectory: stateDirectory)
    }

    /// Stop Sharing: signs the stop into `journal`'s links record and drops the invite still
    /// waiting for `person`. A pass sends nothing more to their devices from then on.
    func stopSharing(with person: UUID, journal: UUID, by identity: SyncIdentity, now: Int64) throws {
        guard let record = try record(for: journal) else { throw SyncMembershipRecord.SignError.notAMember }
        var links = links(for: journal)
        try links.stop(sharingWith: person, by: identity, own: record.resolve(), now: now)
        try saveLinks(links)
        try setPendingInvite(nil, for: person)
    }

    /// Notes that `devices` were told the owner left `journal`.
    func leftTold(_ journal: UUID, devices: Set<SyncDeviceID>) throws {
        var left = leftJournals
        guard var entry = left[journal] else { return }
        entry.owed.removeAll { devices.contains($0.device) }
        left[journal] = entry
        try JSONEncoder().encode(left).write(to: leftFile, options: .atomic)
    }
}
