import Foundation
import os
import SwiftData

/// The profiles part of a backup made with more than one profile, or with an
/// owner who has a photo: who they are, their photos, and each journal but
/// the owner's. The owner's journal is the backup's own top level, so a build
/// that predates profiles restores the owner's.
nonisolated struct PiruProfilesSection: Codable, Sendable {
    /// Every profile on the device that made the backup, the owner first.
    var registry: [PiruProfile]
    var journals: [PiruProfileJournal]
    /// Each profile photo by its file name in ``ProfilePhotoStore``.
    var photos: [String: Data]?

    /// The largest photo a restore writes; a saved avatar is ~20 KB.
    static let maxPhotoBytes = 1_000_000
}

/// One profile's journal, in the same shape as a whole Piru file.
nonisolated struct PiruProfileJournal: Codable, Sendable {
    var profileID: UUID
    var file: PiruFile
}

extension DataExportImport {
    /// The journal a backup writes: today's single-journal file while the
    /// owner is alone, and otherwise the owner's journal at the top level with
    /// every other profile's in ``PiruFile/profiles``. `context` is the open
    /// journal's, read in place; the others are read through their own stores.
    ///
    /// `forSealedBackup` adds each journal's public links
    /// (``PiruFile/publishedShares``). Pass `true` only for bytes that are sealed before they
    /// leave this function's caller: a link's row holds the key that opens it.
    @MainActor
    static func exportBackupJSON(
        context: ModelContext, directory: ProfileDirectory = .shared, forSealedBackup: Bool = false,
    ) throws -> Data {
        try encodeJSON(makeBackupFile(context: context, directory: directory, forSealedBackup: forSealedBackup))
    }

    /// The file ``exportBackupJSON(context:directory:forSealedBackup:)`` encodes, read on the
    /// main actor.
    @MainActor
    static func makeBackupFile(
        context: ModelContext, directory: ProfileDirectory = .shared, forSealedBackup: Bool = false,
    ) throws -> PiruFile {
        let sources = try backupSources(context: context, directory: directory)
        return try backupFile(from: sources, forSealedBackup: forSealedBackup) { journal in
            journal.profileID == directory.activeProfileID ? context : journal.container.mainContext
        }
    }

    /// The file ``makeBackupFile(context:directory:forSealedBackup:)`` builds, read on
    /// ``DatabaseActor`` through fresh contexts. Those read what is saved, so
    /// the caller saves `context` first.
    @MainActor
    static func captureBackupFile(
        context: ModelContext, directory: ProfileDirectory = .shared, forSealedBackup: Bool = false,
    ) async throws -> PiruFile {
        try await gatherBackupFile(backupSources(context: context, directory: directory), forSealedBackup: forSealedBackup)
    }

    /// ``captureBackupFile(context:directory:forSealedBackup:)`` with its revision, which is
    /// hashed off the main actor too.
    @MainActor
    static func captureBackupSnapshot(
        context: ModelContext, directory: ProfileDirectory = .shared, forSealedBackup: Bool = false,
    ) async throws -> BackupSnapshot {
        let file = try await captureBackupFile(context: context, directory: directory, forSealedBackup: forSealedBackup)
        return try await offMain { try BackupSnapshot(file: file) }
    }

    /// The journals a backup reads and what goes with them, gathered where
    /// the profile directory and the custom-substance stores live.
    @MainActor
    private static func backupSources(context: ModelContext, directory: ProfileDirectory) throws -> BackupSources {
        func journal(_ profileID: UUID) throws -> BackupSources.Journal {
            if profileID == directory.activeProfileID {
                return BackupSources.Journal(
                    profileID: profileID, container: context.container,
                    stores: ExportStoresSnapshot(customStore: .shared, settings: .live),
                )
            }
            guard let container = directory.container(for: profileID, writable: false) else {
                throw ProfileDirectory.DirectoryError.unknownProfile
            }
            return BackupSources.Journal(
                profileID: profileID, container: container,
                stores: ExportStoresSnapshot(customStore: .inactiveProfile(container: container), settings: .live),
            )
        }
        guard directory.hasMultipleProfiles || directory.owner.avatar.photo != nil else {
            return try BackupSources(owner: journal(directory.activeProfileID), others: [], profiles: nil)
        }
        let photos = directory.profiles.compactMap(\.avatar.photo).reduce(into: [String: Data]()) { photos, name in
            photos[name] = ProfilePhotoStore.data(named: name, in: directory.containerURL)
        }
        return try BackupSources(
            owner: journal(directory.owner.id),
            others: directory.profiles.filter { !$0.isOwner }.map { try journal($0.id) },
            profiles: BackupSources.Profiles(registry: directory.profiles, photos: photos),
        )
    }

    @DatabaseActor
    private static func gatherBackupFile(_ sources: BackupSources, forSealedBackup: Bool) throws -> PiruFile {
        try backupFile(from: sources, forSealedBackup: forSealedBackup) { ModelContext($0.container) }
    }

    /// The backup's file from `sources`, each journal read through the
    /// context `context` gives for it. `forSealedBackup` adds each journal's
    /// public links (``PiruFile/publishedShares``): only for bytes sealed
    /// before they leave the caller, since a link's row holds the key that
    /// opens it.
    private nonisolated static func backupFile(
        from sources: BackupSources, forSealedBackup: Bool, context: (BackupSources.Journal) -> ModelContext,
    ) throws -> PiruFile {
        func journalFile(_ journal: BackupSources.Journal) throws -> PiruFile {
            let journalContext = context(journal)
            var file = try makePiruFile(context: journalContext, stores: journal.stores)
            if forSealedBackup { file.publishedShares = try publishedShareRecords(in: journalContext) }
            return file
        }
        var file = try journalFile(sources.owner)
        guard let profiles = sources.profiles else { return file }
        let journals = try sources.others.map { journal in
            var other = try journalFile(journal)
            // App preferences travel once, with the top level.
            other.settings = nil
            return PiruProfileJournal(profileID: journal.profileID, file: other)
        }
        file.profiles = PiruProfilesSection(
            registry: profiles.registry, journals: journals, photos: profiles.photos.isEmpty ? nil : profiles.photos,
        )
        return file
    }

    /// The profiles section of a Piru file, or `nil` for any other file and for
    /// a backup made with one profile.
    nonisolated static func profilesSection(in data: Data) -> PiruProfilesSection? {
        guard case .piruNative = try? classify(data) else { return nil }
        return (try? JSONDecoder().decode(PiruFile.self, from: data))?.profiles
    }

    /// A profile's context and custom-substance store: the open journal's own
    /// (`openContext` and the shared store) for the active profile, otherwise
    /// its store opened through `directory`.
    @MainActor
    static func store(
        for profile: PiruProfile, openContext: ModelContext, directory: ProfileDirectory, writable: Bool,
    ) throws -> (ModelContext, CustomSubstanceStore) {
        if profile.id == directory.activeProfileID {
            return (openContext, .shared)
        }
        guard let container = directory.container(for: profile.id, writable: writable) else {
            throw ProfileDirectory.DirectoryError.unknownProfile
        }
        return (container.mainContext, .inactiveProfile(container: container))
    }
}

extension BackupRestore {
    /// What a backup made with more than one profile needs the user to settle
    /// before it restores here; empty for any other file.
    static func profileConflicts(in plaintext: Data, directory: ProfileDirectory = .shared) -> [ProfileRestoreConflict] {
        guard let section = DataExportImport.profilesSection(in: plaintext) else { return [] }
        return plan(for: section, directory: directory, choices: [:]).conflicts
    }

    static func plan(
        for section: PiruProfilesSection, directory: ProfileDirectory, choices: [UUID: ProfileRestoreChoice],
    ) -> ProfileRestorePlan {
        ProfileRestorePlan(
            registry: section.registry,
            local: directory.profiles,
            reserved: Set(directory.people.map(\.id)),
            choices: choices,
        )
    }

    /// Restore a backup made with more than one profile, each profile where
    /// ``ProfileRestorePlan`` puts it under `choices`: the top level into the
    /// backup owner's target, each other journal into its profile's, each by
    /// `strategy`. Inventory shared between the backup's profiles is shared
    /// between the profiles they land in. The whole file is decoded before any
    /// store is touched. `sealedWithOwnKey` as for
    /// ``apply(journal:strategy:context:customStore:sealedWithOwnKey:)``, for
    /// every journal.
    @discardableResult
    static func applyProfiles(
        _ section: PiruProfilesSection,
        plaintext: Data,
        strategy: Strategy,
        context: ModelContext,
        directory: ProfileDirectory,
        choices: [UUID: ProfileRestoreChoice] = [:],
        sealedWithOwnKey: Bool = false,
    ) throws -> ImportSummary {
        try DataExportImport.validate(plaintext)
        var top = try JSONDecoder().decode(PiruFile.self, from: plaintext)
        top.profiles = nil
        let plan = plan(for: section, directory: directory, choices: choices)
        let targets = plan.targets.merging([PiruProfile.legacyOwnerID: directory.owner.id]) { mine, _ in mine }

        // Only photos a profile takes from the backup, at a photo's size.
        let named = Set(plan.steps.filter(\.takesDetails).compactMap(\.incoming.avatar.photo))
        for (name, data) in section.photos ?? [:] where named.contains(name) && data.count <= PiruProfilesSection.maxPhotoBytes {
            try? directory.writeRestoredPhoto(data, named: name)
        }
        for step in plan.steps {
            try directory.restoreProfile(step.incoming, as: step.target, takingDetails: step.takesDetails)
        }

        var journals = [(plan.ownerTarget ?? directory.owner.id, top)]
        for journal in section.journals {
            guard let target = targets[journal.profileID] else { continue }
            var file = journal.file
            // A journal's preferences are never applied: app preferences travel
            // once, with the top level, where a picked file is asked about them.
            file.settings = nil
            journals.append((target, file))
        }
        var combined = ImportSummary()
        for (target, file) in journals {
            guard let profile = directory.profile(id: target) else { continue }
            let (journalContext, customs) = try DataExportImport.store(
                for: profile, openContext: context, directory: directory, writable: true,
            )
            let data = try DataExportImport.encodeJSON(file.remappingProfiles(targets))
            let partial = try ProfileScope.$pinned.withValue(profile.id) {
                try apply(
                    journal: data, strategy: strategy, context: journalContext, customStore: customs,
                    sealedWithOwnKey: sealedWithOwnKey,
                )
            }
            combined.merge(partial)
        }
        Logger.backupManager.notice("Restored \(journals.count, privacy: .public) profiles' journals.")
        return combined
    }
}

/// What a backup reads: each journal's store and the values kept outside
/// it, and with more than one profile, who they are.
private nonisolated struct BackupSources: Sendable {
    struct Journal: Sendable {
        let profileID: UUID
        let container: ModelContainer
        let stores: ExportStoresSnapshot
    }

    struct Profiles: Sendable {
        /// Every profile, the owner first.
        let registry: [PiruProfile]
        /// Each profile photo by its file name in ``ProfilePhotoStore``.
        let photos: [String: Data]
    }

    /// The top level: the owner's journal, or the open one in a backup made
    /// with one profile.
    let owner: Journal
    let others: [Journal]
    /// `nil` for a backup made with one profile.
    let profiles: Profiles?
}

nonisolated extension PiruFile {
    /// The file with every inventory item's sharing pointed at the profiles
    /// the backup's profiles restore into; an id with no target stays.
    func remappingProfiles(_ targets: [UUID: UUID]) -> PiruFile {
        var file = self
        file.inventory = inventory?.map { item in
            var item = item
            item.sharedWith = item.sharedWith?.map { targets[$0] ?? $0 }
            return item
        }
        return file
    }
}
