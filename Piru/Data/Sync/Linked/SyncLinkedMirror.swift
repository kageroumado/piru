import CryptoKit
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
    /// with a key its owner rotated since is read under the new one (``SyncTakenRotations``); while
    /// those cannot be read, no pairing kept from another device is.
    static func pairedPeers(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared, adopted: SyncAdoptedPairings = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, rotations: SyncTakenRotations = .shared,
        now: Int64 = HybridClock.millis(Date()),
    ) -> [SyncPairedPeer] {
        guard !directory.owner.isDecoy else { return [] }
        let own = (ownPairings(directory: directory, identities: identities, acknowledgments: acknowledgments, now: now) ?? [])
            .compactMap(\.peer)
        let paired = Set(own.map(\.person))
        var seen = Set<UUID>()
        let others = adopted.all.map(\.pairing).filter { !paired.contains($0.person) && seen.insert($0.person).inserted }
            .compactMap { pairing -> SyncPairedPeer? in
                var pairing = pairing
                guard let key = try? rotations.current(for: pairing.person, key: pairing.key) else { return nil }
                pairing.key = key
                return pairing.peer
            }
        let held = (try? acknowledgments.held()) ?? []
        return (own + others).map { peer in
            var peer = peer
            if held.contains(SyncPairingAcknowledgment(person: peer.person, key: peer.identity.publicKey.rawRepresentation)) {
                peer.earlier = []
            }
            return peer
        }
    }

    /// Mints the owner's pairing identity when it has none and someone is paired under it: a
    /// person added on a build that made the owner no identity, before this device showed an
    /// invite, is otherwise reached by no link mailbox. Nothing while the decoy journal shows or
    /// the files cannot be read.
    static func mintOwnerIdentityIfPaired(directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared) {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable, identities.existingIdentity(for: owner.id) == nil,
              !ownPeople(directory).isEmpty
        else { return }
        _ = try? identities.identity(for: owner.id)
    }

    /// The people this device paired with under the owner's identity. A person filed from another
    /// device's pairing is paired as that pairing's identity, so they are none of these.
    private static func ownPeople(_ directory: ProfileDirectory) -> [PiruPerson] {
        let owner = directory.owner
        directory.loadRegistryIfReadable()
        return directory.people.filter { ($0.pairedAs ?? owner.id) == owner.id }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The pairings this device made itself under the owner's identity: the people the owner's
    /// devices send each other (``SyncAdoptedPairings``). Each names, beside the current key, the
    /// earlier one its person holds (``SyncPairingKeyring/key(heldBy:)``). `nil` while they cannot
    /// be told: the files or the identity cannot be read yet, or the decoy journal shows.
    static func ownPairings(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, now: Int64 = HybridClock.millis(Date()),
    ) -> [SyncPairing]? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable else { return nil }
        let people = ownPeople(directory)
        guard !people.isEmpty else { return [] }
        guard let keyring = try? SyncPairingKeyring(
            profileID: owner.id, identities: identities, acknowledgments: acknowledgments, now: now,
        ) else { return nil }
        return people.map { person in
            SyncPairing(
                person: person.id, name: person.theirName, key: person.publicKey, identity: keyring.current,
                held: keyring.key(heldBy: person.id),
            )
        }
    }

    /// Gives the owner's pairing identity a new key at `now` after a device that held the old one
    /// left the journal (``ShareIdentityStore/rotate(profileID:now:)``), and answers it with its
    /// epoch. Each person paired under it who has shown no key first gets the key they hold kept
    /// as known (unproved), so the rotation leaves what they hold as it was. `nil` while the decoy
    /// journal shows, the files cannot be read, or the owner has no identity yet.
    static func rotateOwnerKey(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, now: Int64,
    ) throws -> (identity: ShareIdentity, epoch: Int)? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable,
              let keyring = try SyncPairingKeyring(profileID: owner.id, identities: identities, acknowledgments: acknowledgments, now: now)
        else { return nil }
        for person in ownPeople(directory) {
            try acknowledgments.record(person.id, key: keyring.key(heldBy: person.id).publicKey.rawRepresentation, proved: false)
        }
        guard let rotated = try identities.rotate(profileID: owner.id, now: now) else { return nil }
        return (rotated, identities.epoch(for: owner.id))
    }

    /// The owner's rotated pairing identity as announcements need it: the current key, its epoch,
    /// and the people paired under it who are not known to hold it. `nil` when it was never
    /// rotated, while the decoy journal shows, or while the files cannot be read. Throws when the
    /// acknowledgments cannot be read.
    static func rotationState(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared,
    ) throws -> (identity: ShareIdentity, epoch: Int, waiting: [UUID])? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable, let identity = identities.existingIdentity(for: owner.id)
        else { return nil }
        let epoch = identities.epoch(for: owner.id)
        guard epoch > 0 else { return nil }
        let held = try acknowledgments.held()
        let key = identity.publicKey.rawRepresentation
        let waiting = ownPeople(directory).map(\.id).filter { !held.contains(SyncPairingAcknowledgment(person: $0, key: key)) }
        return (identity, epoch, waiting)
    }

    /// The owner's pairing keys as tidying them needs: the keys it was rotated out of that are kept,
    /// and for each person paired under it, their pairing key and the owner's key they hold. `nil`
    /// when none are kept, while the decoy journal shows, or while the files cannot be read.
    /// Throws when the acknowledgments cannot be read.
    static func retiredKeys(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
        acknowledgments: SyncPairingAcknowledgments = .shared, now: Int64,
    ) throws -> (retired: [ShareIdentity], people: [(person: UUID, key: Data, held: Data)])? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable,
              let keyring = try SyncPairingKeyring(profileID: owner.id, identities: identities, acknowledgments: acknowledgments, now: now),
              !keyring.retired.isEmpty
        else { return nil }
        let people = ownPeople(directory).map { person in
            (person: person.id, key: person.publicKey, held: keyring.key(heldBy: person.id).publicKey.rawRepresentation)
        }
        return (keyring.retired.map(\.identity), people)
    }

    /// Forgets the owner's rotated-out keys whose public key is not in `keeping`.
    static func forgetRetiredKeys(
        keeping: Set<Data>, directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared,
    ) throws {
        let owner = directory.owner
        guard !owner.isDecoy else { return }
        try identities.forgetRetired(profileID: owner.id, keeping: keeping)
    }

    /// The keys of the paired person `person`'s that taking `key` for them replaces here: the one
    /// their record names and those of the pairings kept for them from the owner's other devices,
    /// sorted. `nil` while the decoy journal shows, which keeps the people it hides.
    static func replacedKeys(_ person: UUID, by key: Data, directory: ProfileDirectory = .shared, adopted: SyncAdoptedPairings = .shared)
        -> [Data]? {
        guard !directory.owner.isDecoy else { return nil }
        var replaced = Set(adopted.all.map(\.pairing).filter { $0.person == person }.map(\.key))
        if let known = directory.person(id: person) {
            replaced.insert(known.publicKey)
        }
        replaced.remove(key)
        return replaced.sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// Takes the owner's rotated key for the paired person `person`: their record here and every
    /// pairing kept for them from the owner's other devices name `key` from now on. Changes nothing
    /// while the decoy journal shows.
    static func rekey(
        _ person: UUID, to key: Data, directory: ProfileDirectory = .shared, adopted: SyncAdoptedPairings = .shared,
    ) throws {
        guard !directory.owner.isDecoy, let replaced = replacedKeys(person, by: key, directory: directory, adopted: adopted)
        else { return }
        if let known = directory.person(id: person), known.publicKey != key {
            try directory.savePerson(
                personID: known.id, name: known.theirName, avatar: known.profile.avatar, publicKey: key, replacingKey: true,
            )
        }
        try adopted.rekey(person, from: Set(replaced), to: key)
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
            guard let sharerKey = try? rotations.current(for: link.sharer, key: link.sharerKey),
                  let pairing = adopted.all.map(\.pairing).first(where: {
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
