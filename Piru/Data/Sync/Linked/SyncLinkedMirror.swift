import Foundation
import SwiftData

/// The viewer's side of linking, on the main actor: the paired people a link can reach, and the
/// sharer's profile, whose store mirrors the sharer's journal while it is shared with the owner.
/// A mirror becomes the active profile only when the owner switches to it; the owner's curves,
/// interactions, insights, widgets, Live Activity and notifications read the owner's own journals
/// while it is not. Emptying a mirror that is on screen switches to the owner first.
@MainActor
enum SyncLinkedMirror {
    /// The people the owner is paired with, each reached through one pairing: the one this device
    /// made, else one another of the owner's devices made and sent (``SyncAdoptedPairings``). A
    /// person with neither is reached by no link mailbox here. A person known to hold the owner's
    /// current key is reached under it alone (``SyncPairingAcknowledgments``), and a pairing kept
    /// with a key its owner rotated since is read under the new one (``SyncTakenRotations``).
    static func pairedPeers(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared, adopted: SyncAdoptedPairings = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, rotations: SyncTakenRotations = .shared,
    ) -> [SyncPairedPeer] {
        guard !directory.owner.isDecoy else { return [] }
        let own = (ownPairings(directory: directory, identities: identities, acknowledgments: acknowledgments) ?? [])
            .compactMap(\.peer)
        let paired = Set(own.map(\.person))
        var seen = Set<UUID>()
        let others = adopted.all.map(\.pairing).filter { !paired.contains($0.person) && seen.insert($0.person).inserted }
            .compactMap { pairing -> SyncPairedPeer? in
                var pairing = pairing
                pairing.key = rotations.current(for: pairing.person, key: pairing.key)
                return pairing.peer
            }
        let held = Set(acknowledgments.all)
        return (own + others).map { peer in
            var peer = peer
            if held.contains(SyncPairingAcknowledgment(person: peer.person, key: peer.identity.publicKey.rawRepresentation)) {
                peer.earlier = []
            }
            return peer
        }
    }

    /// The pairings this device made itself under the owner's identity: the people the owner's
    /// devices send each other (``SyncAdoptedPairings``). A person filed from another device's
    /// pairing is paired as that pairing's identity, so they are none of these. Each names the keys
    /// the identity was rotated out of while its person has not acknowledged the current one.
    /// `nil` while they cannot be told: the files or the identity cannot be read yet, or the decoy
    /// journal shows.
    static func ownPairings(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared,
    ) -> [SyncPairing]? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable else { return nil }
        directory.loadRegistryIfReadable()
        let people = directory.people.filter { ($0.pairedAs ?? owner.id) == owner.id }
        guard !people.isEmpty else { return [] }
        guard let identity = identities.existingIdentity(for: owner.id) else { return nil }
        let earlier = identities.retiredIdentities(for: owner.id)
        let current = identity.publicKey.rawRepresentation
        return people.sorted { $0.id.uuidString < $1.id.uuidString }.map { person in
            SyncPairing(
                person: person.id, name: person.theirName, key: person.publicKey, identity: identity, earlier: earlier,
                holdCurrent: earlier.isEmpty || acknowledgments.holds(person.id, key: current),
            )
        }
    }

    /// Gives the owner's pairing identity a new key after a device that held the old one left the
    /// journal (``ShareIdentityStore/rotate(profileID:)``), and answers it with its epoch. `nil`
    /// while the decoy journal shows or the owner has no identity yet.
    static func rotateOwnerKey(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
    ) throws -> (identity: ShareIdentity, epoch: Int)? {
        let owner = directory.owner
        guard !owner.isDecoy, let rotated = try identities.rotate(profileID: owner.id) else { return nil }
        return (rotated, identities.epoch(for: owner.id))
    }

    /// The owner's pairing identity now, with its epoch, when it was ever rotated and the decoy
    /// journal is not showing; its earlier keys are forgotten first once every person paired
    /// under it holds the current one.
    static func rotatedOwnerKey(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared,
    ) -> (identity: ShareIdentity, epoch: Int)? {
        let owner = directory.owner
        guard !owner.isDecoy, let identity = identities.existingIdentity(for: owner.id) else { return nil }
        let epoch = identities.epoch(for: owner.id)
        guard epoch > 0 else { return nil }
        if !identities.retiredIdentities(for: owner.id).isEmpty, directory.protectedData.isAvailable,
           let pairings = ownPairings(directory: directory, identities: identities, acknowledgments: acknowledgments),
           pairings.allSatisfy({ $0.keys == nil }) {
            try? identities.forgetRetired(profileID: owner.id)
        }
        return (identity, epoch)
    }

    /// Takes the owner's rotated key for the paired person `person`: their record here and every
    /// pairing kept for them from the owner's other devices name `key` from now on. Answers the
    /// keys it replaced.
    static func rekey(
        _ person: UUID, to key: Data, directory: ProfileDirectory = .shared, adopted: SyncAdoptedPairings = .shared,
    ) throws -> [Data] {
        guard !directory.owner.isDecoy else { return [] }
        var replaced = Set(adopted.all.map(\.pairing).filter { $0.person == person && $0.key != key }.map(\.key))
        if let known = directory.person(id: person), known.publicKey != key {
            replaced.insert(known.publicKey)
            try directory.savePerson(
                personID: known.id, name: known.theirName, avatar: known.profile.avatar, publicKey: key, replacingKey: true,
            )
        }
        try adopted.rekey(person, from: replaced, to: key)
        return replaced.sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// Read-only containers for paired people currently shared with in `.sessions` scope, so
    /// ``SyncEngine`` can check which `sharedExperienceID`s each person actually participates in.
    static func readableContainers(for people: [UUID], directory: ProfileDirectory = .shared) -> [UUID: ModelContainer] {
        guard !directory.owner.isDecoy else { return [:] }
        var containers: [UUID: ModelContainer] = [:]
        for person in people {
            if let container = directory.container(for: person, writable: false) {
                containers[person] = container
            }
        }
        return containers
    }

    /// Reads the non-nil `Session.sharedExperienceID`s held in `container` (a paired person's
    /// store). Safe off the main actor on a `Sendable` `ModelContainer`.
    nonisolated static func sharedExperienceIDs(in container: ModelContainer) -> Set<UUID> {
        let context = ModelContext(container)
        let sessions = (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.sharedExperienceID != nil }))) ?? []
        return Set(sessions.compactMap(\.sharedExperienceID))
    }

    /// The sharer's store, writable. A device of the owner's that never paired with the sharer
    /// files them as a person first, from the pairing another owner device sent of them, under
    /// that pairing's identity (``PiruPerson/pairedAs``); with no such pairing it files no one, so
    /// a person the owner removed comes back only by pairing again. `nil` while the files cannot be
    /// read, while the decoy journal shows, or while the sharer is no paired person here.
    static func container(
        for link: SyncLinkedJournal, directory: ProfileDirectory = .shared, adopted: SyncAdoptedPairings = .shared,
        rotations: SyncTakenRotations = .shared,
    ) -> ModelContainer? {
        guard !directory.owner.isDecoy else { return nil }
        if directory.person(id: link.sharer) == nil {
            let sharerKey = rotations.current(for: link.sharer, key: link.sharerKey)
            guard let pairing = adopted.all.map(\.pairing).first(where: {
                $0.person == link.sharer && $0.identity == link.me && $0.key == sharerKey
            }),
                (try? directory.savePerson(
                    personID: pairing.person, name: pairing.name, avatar: .monogram(for: pairing.name),
                    publicKey: pairing.key, pairedAs: pairing.identity,
                )) != nil
            else { return nil }
        }
        return directory.container(for: link.sharer, writable: true)
    }

    /// Empties the sharer's store before the mirror fills it: the sessions they shared one at a
    /// time come back with the rest of their journal.
    static func startMirror(_ link: SyncLinkedJournal, directory: ProfileDirectory = .shared) throws {
        ProfileSwitcher.leaveLinkedProfile(link.sharer, directory: directory)
        guard let container = container(for: link, directory: directory) else { return }
        let context = ModelContext(container)
        try deleteJournalRecords(in: context)
        DoseLogService.shared.changed(in: link.sharer)
        SharedExperienceStore.shared.invalidate()
    }

    /// Ends a mirror: what the owner logged into it is copied out, and the store is emptied of the
    /// sharer's journal. The copy goes into a new local profile named after the sharer, or on
    /// Android, which has no Profiles screen to reach one, into the owner's own journal: they are
    /// the owner's own entries. Answers the profile the entries went to, or `nil` when the owner
    /// had logged nothing there.
    @discardableResult
    static func endMirror(_ link: SyncLinkedJournal, directory: ProfileDirectory = .shared) throws -> PiruProfile? {
        ProfileSwitcher.leaveLinkedProfile(link.sharer, directory: directory)
        guard let source = directory.container(for: link.sharer, writable: true) else { return nil }
        let context = ModelContext(source)
        let keys = try journalKeys(in: context)
        let own = keys.filter { SyncAuthorship.isBound($0.id, to: link.me) }
        var kept: PiruProfile?
        if !own.isEmpty {
            let observed = try SyncStore(context: context).observe(own)
            #if os(Android)
                let profile = directory.owner
            #else
                let profile = try directory.addProfile(name: link.sharerName)
            #endif
            if let target = directory.container(for: profile.id, writable: true) {
                let targetContext = ModelContext(target)
                var scratch = SyncReplica(journal: link.journal, device: SyncDeviceID(UUID()))
                let applications = observed.compactMap { key, values in values.map { SyncApplication.create(key, $0) } }
                _ = try SyncStore(context: targetContext).applyWithoutSaving(applications, to: &scratch)
                try targetContext.save()
                DoseLogService.shared.changed(in: profile.id)
            }
            kept = profile
        }
        try deleteJournalRecords(in: context)
        DoseLogService.shared.changed(in: link.sharer)
        SharedExperienceStore.shared.invalidate()
        return kept
    }

    private static func journalKeys(in context: ModelContext) throws -> Set<SyncRecordKey> {
        try Set(
            Session.fetchAllForSync(in: context).map(\.syncKey) + DoseEntry.fetchAllForSync(in: context).map(\.syncKey)
                + SessionNote.fetchAllForSync(in: context).map(\.syncKey),
        )
    }

    private static func deleteJournalRecords(in context: ModelContext) throws {
        for note in try SessionNote.fetchAllForSync(in: context) {
            context.delete(note)
        }
        for dose in try DoseEntry.fetchAllForSync(in: context) {
            context.delete(dose)
        }
        for session in try Session.fetchAllForSync(in: context) {
            context.delete(session)
        }
        try context.save()
    }
}
