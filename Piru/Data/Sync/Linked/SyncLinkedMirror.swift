import Foundation
import SwiftData

/// The viewer's side of linking, on the main actor: the paired people a link can reach, and the
/// sharer's profile, whose store mirrors the sharer's journal while it is shared with the owner.
/// A mirror is never the active profile, so nothing in it reaches the owner's curves,
/// interactions, insights, widgets, Live Activity or notifications.
@MainActor
enum SyncLinkedMirror {
    /// The people the owner paired with, each with this device's pairing identity for the owner.
    static func pairedPeers(directory: ProfileDirectory = .shared, identities: ShareIdentityStore = .shared) -> [SyncPairedPeer] {
        let owner = directory.owner
        guard !owner.isDecoy, let identity = identities.existingIdentity(for: owner.id) else { return [] }
        return directory.people.compactMap { person in
            guard (person.pairedAs ?? owner.id) == owner.id else { return nil }
            return SyncPairedPeer(person: person.id, key: person.publicKey, name: person.profile.name, identity: identity)
        }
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
    /// files them as a person first, under the name and key the link carries. `nil` while the
    /// files cannot be read, or while the decoy journal shows.
    static func container(for link: SyncLinkedJournal, directory: ProfileDirectory = .shared) -> ModelContainer? {
        guard !directory.owner.isDecoy else { return nil }
        if directory.person(id: link.sharer) == nil {
            let saved = try? directory.savePerson(
                personID: link.sharer, name: link.sharerName, avatar: .monogram(for: link.sharerName),
                publicKey: link.sharerKey, pairedAs: directory.owner.id,
            )
            guard saved != nil else { return nil }
        }
        return directory.container(for: link.sharer, writable: true)
    }

    /// Empties the sharer's store before the mirror fills it: the sessions they shared one at a
    /// time come back with the rest of their journal.
    static func startMirror(_ link: SyncLinkedJournal, directory: ProfileDirectory = .shared) throws {
        guard let container = container(for: link, directory: directory) else { return }
        let context = ModelContext(container)
        try deleteJournalRecords(in: context)
        DoseLogService.shared.changed(in: link.sharer)
        SharedExperienceStore.shared.invalidate()
    }

    /// Ends a mirror: what the owner logged into it is copied into a new local profile named after
    /// the sharer, and the store is emptied of the sharer's journal. Answers the new profile, or
    /// `nil` when the owner had logged nothing there.
    @discardableResult
    static func endMirror(_ link: SyncLinkedJournal, directory: ProfileDirectory = .shared) throws -> PiruProfile? {
        guard let source = directory.container(for: link.sharer, writable: true) else { return nil }
        let context = ModelContext(source)
        let keys = try journalKeys(in: context)
        let own = keys.filter { SyncAuthorship.isBound($0.id, to: link.me) }
        var kept: PiruProfile?
        if !own.isEmpty {
            let observed = try SyncStore(context: context).observe(own)
            let profile = try directory.addProfile(name: link.sharerName)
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
