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
    /// person with neither is reached by no link mailbox here.
    static func pairedPeers(
        directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared, adopted: SyncAdoptedPairings = .shared,
    ) -> [SyncPairedPeer] {
        guard !directory.owner.isDecoy else { return [] }
        let own = (ownPairings(directory: directory, identities: identities) ?? []).compactMap(\.peer)
        let paired = Set(own.map(\.person))
        var seen = Set<UUID>()
        let others = adopted.all.map(\.pairing).filter { !paired.contains($0.person) && seen.insert($0.person).inserted }
        return own + others.compactMap(\.peer)
    }

    /// The pairings this device made itself under the owner's identity: the people the owner's
    /// devices send each other (``SyncAdoptedPairings``). A person filed from another device's
    /// pairing is paired as that pairing's identity, so they are none of these. `nil` while they
    /// cannot be told: the files or the identity cannot be read yet, or the decoy journal shows.
    static func ownPairings(directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared) -> [SyncPairing]? {
        let owner = directory.owner
        guard !owner.isDecoy, directory.protectedData.isAvailable else { return nil }
        directory.loadRegistryIfReadable()
        let people = directory.people.filter { ($0.pairedAs ?? owner.id) == owner.id }
        guard !people.isEmpty else { return [] }
        guard let identity = identities.existingIdentity(for: owner.id) else { return nil }
        return people.sorted { $0.id.uuidString < $1.id.uuidString }
            .map { SyncPairing(person: $0.id, name: $0.theirName, key: $0.publicKey, identity: identity) }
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
    ) -> ModelContainer? {
        guard !directory.owner.isDecoy else { return nil }
        if directory.person(id: link.sharer) == nil {
            guard let pairing = adopted.all.map(\.pairing).first(where: {
                $0.person == link.sharer && $0.identity == link.me && $0.key == link.sharerKey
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
