import Foundation
import os
import SwiftData

/// Restores a decrypted backup payload into the journal, by merge (add to existing data) or
/// replace (snapshot the current store via ``StoreRecovery`` first, then delete-all + import),
/// so a restore can never silently destroy data without a recoverable copy. A backup made with
/// several profiles brings every profile back (``applyProfiles(_:plaintext:strategy:context:directory:choices:sealedWithOwnKey:)``).
enum BackupRestore {
    enum Strategy {
        /// Add the backup's entries to the current data (de-duped by the import layer).
        case merge
        /// Snapshot + wipe the current data, then import only the backup's entries.
        case replace
    }

    /// Whether a replace would reach the owner's other devices: sync is on
    /// here and the replace rewrites the journal that syncs
    /// (``replacesOwnerJournal(_:strategy:directory:)``). The screen then
    /// offers the replace together with turning sync off. `plaintext` is the
    /// backup about to be restored, when it is at hand. A backup still sealed
    /// counts as made with every profile this device holds, as the automatic
    /// backup is. `syncSwitch` holds the sync switch (``DefaultsKey/syncEnabled``).
    static func replaceReachesOtherDevices(
        of plaintext: Data? = nil, directory: ProfileDirectory = .shared, syncSwitch: UserDefaults = .standard,
    ) -> Bool {
        guard SyncCoordinator.isConfigured, SyncCoordinator.isEnabled(in: syncSwitch) else { return false }
        if plaintext == nil, directory.lens == .real, directory.profiles.count > 1 { return true }
        return replacesOwnerJournal(plaintext, strategy: .replace, directory: directory)
    }

    /// Whether restoring `plaintext` by `strategy` rewrites the owner's real
    /// journal, the one that syncs: a replace with that journal open, or a
    /// replace from a backup made with several profiles, which carries the
    /// owner's journal whichever profile is open.
    static func replacesOwnerJournal(_ plaintext: Data?, strategy: Strategy, directory: ProfileDirectory) -> Bool {
        guard strategy == .replace, directory.lens == .real else { return false }
        return directory.activeProfile.isOwner || plaintext.flatMap { DataExportImport.profilesSection(in: $0) } != nil
    }

    /// Restores a decrypted backup payload by `strategy`, first asking the
    /// user about any profile it would change or that came from another
    /// device's owner (``ProfileRestoreRequest``). `false` when they cancel,
    /// with nothing restored.
    ///
    /// `sealedWithOwnKey` says a key this device holds sealed the bytes
    /// (``BackupCrypto/opensWithOwnKey(_:)``): only then are the public links
    /// they carry restored
    /// (``apply(journal:strategy:context:customStore:sealedWithOwnKey:)``).
    ///
    /// A replace with `turningSyncOff` first turns sync off on this device,
    /// as turning the switch off does, so the other devices keep the journal they
    /// have; the copy set aside before a restore is taken as for any replace.
    /// Sync stays off when the restore then fails: the journal may be partly
    /// replaced, and off keeps what is in it on this device. `syncSwitch`
    /// holds the sync switch (``DefaultsKey/syncEnabled``).
    @discardableResult
    static func restore(
        plaintext: Data, strategy: Strategy, context: ModelContext, directory: ProfileDirectory = .shared,
        turningSyncOff: Bool = false, syncSwitch: UserDefaults = .standard, sealedWithOwnKey: Bool = false,
    ) async throws -> Bool {
        try await restoreWithSummary(
            plaintext: plaintext, strategy: strategy, context: context, directory: directory, turningSyncOff: turningSyncOff,
            syncSwitch: syncSwitch, sealedWithOwnKey: sealedWithOwnKey,
        ) != nil
    }

    /// Restores a decrypted backup payload by `strategy` and returns structured
    /// import counts, or `nil` when cancelled at profile-conflict selection.
    /// `sealedWithOwnKey` as for ``restore(plaintext:strategy:context:directory:turningSyncOff:syncSwitch:sealedWithOwnKey:)``.
    static func restoreWithSummary(
        plaintext: Data, strategy: Strategy, context: ModelContext, directory: ProfileDirectory = .shared,
        turningSyncOff: Bool = false, syncSwitch: UserDefaults = .standard, sealedWithOwnKey: Bool = false,
    ) async throws -> ImportSummary? {
        let conflicts = profileConflicts(in: plaintext, directory: directory)
        var choices: [UUID: ProfileRestoreChoice] = [:]
        if !conflicts.isEmpty {
            guard let chosen = await ProfileRestoreRequest.shared.ask(conflicts) else { return nil }
            choices = chosen
        }
        let replacingOwnerReal = replacesOwnerJournal(plaintext, strategy: strategy, directory: directory)
        if replacingOwnerReal, turningSyncOff,
           replaceReachesOtherDevices(of: plaintext, directory: directory, syncSwitch: syncSwitch) {
            // A file that cannot import leaves sync on.
            try DataExportImport.validate(plaintext)
            syncSwitch[.syncOffWithOtherDevices] = true
            syncSwitch[.syncEnabled] = false
            await SyncCoordinator.shared.applySwitch()
        }
        if replacingOwnerReal {
            await SyncCoordinator.shared.prepareForReplacement(.replace)
        }
        let summary: ImportSummary
        do {
            summary = try apply(
                plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices,
                sealedWithOwnKey: sealedWithOwnKey,
            )
        } catch {
            if replacingOwnerReal {
                await SyncCoordinator.shared.resume()
            }
            throw error
        }
        if replacingOwnerReal {
            await SyncCoordinator.shared.resume()
        }
        return summary
    }

    /// Imports a decrypted backup payload by `strategy`. A backup made with one
    /// profile restores into the open journal (`context`); one made with
    /// several brings every profile back, settled by `choices`
    /// (``applyProfiles(_:plaintext:strategy:context:directory:choices:sealedWithOwnKey:)``).
    /// `sealedWithOwnKey` says a key this device holds sealed the bytes.
    @discardableResult
    static func apply(
        plaintext: Data,
        strategy: Strategy,
        context: ModelContext,
        directory: ProfileDirectory = .shared,
        choices: [UUID: ProfileRestoreChoice] = [:],
        sealedWithOwnKey: Bool = false,
    ) throws -> ImportSummary {
        let summary: ImportSummary = if let section = DataExportImport.profilesSection(in: plaintext) {
            try applyProfiles(
                section, plaintext: plaintext, strategy: strategy, context: context, directory: directory, choices: choices,
                sealedWithOwnKey: sealedWithOwnKey,
            )
        } else {
            try apply(
                journal: plaintext, strategy: strategy, context: context, customStore: .shared,
                sealedWithOwnKey: sealedWithOwnKey,
            )
        }
        Logger.backupManager.notice("Restore (\(String(describing: strategy), privacy: .public)) completed.")
        return summary
    }

    /// One journal's restore into `context`, whose store is the scoped
    /// profile's (``ProfileScope``).
    ///
    /// The public links a file carries hold a server and a key; a link
    /// restored from a file someone handed over would seal the owner's session
    /// for that person's server. So they are restored only with
    /// `sealedWithOwnKey`, for bytes a key this device holds sealed (an
    /// export sealed with a passphrase can come from anyone who knows it),
    /// and then only as ``PublicShareService/restorePolicy(now:)`` admits them.
    @discardableResult
    static func apply(
        journal plaintext: Data, strategy: Strategy, context: ModelContext, customStore: CustomSubstanceStore,
        sealedWithOwnKey: Bool = false,
    ) throws -> ImportSummary {
        switch strategy {
        case .merge:
            let links = sealedWithOwnKey ? PublicShareService.shared.restorePolicy() : nil
            return try DataExportImport.importJSON(data: plaintext, context: context, customStore: customStore, links: links)
        case .replace:
            // Decode the whole payload before the wipe: a file that cannot
            // import must leave the journal as it was.
            try DataExportImport.validate(plaintext)
            // Never wipe a store on disk without a recoverable copy of it first: a restore that
            // can't set one aside doesn't start. An in-memory journal leaves nothing on disk to keep.
            if let store = context.container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url {
                try StoreRecovery.setAside(reason: "prerestore", at: store)
            }
            // Only the owner's real journal syncs: secondary profiles and the decoy never touch
            // the real journal's sync state.
            let directory = ProfileDirectory.shared
            if directory.lens == .real, ProfileScope.currentID == directory.owner.id {
                SyncCoordinator.journalWillBeReplaced(.replace)
            }
            let held = PublicShareService.shared.linksHeld(in: context)
            let links = sealedWithOwnKey ? PublicShareService.shared.restorePolicy() : nil
            try DataExportImport.deleteAll(context: context)
            // A public link the backup does not hold lost its row to the wipe, and one that was
            // being revoked stays revoked: each is owed a deletion, whether or not the import
            // below succeeds.
            defer { PublicShareService.shared.journalReplaced(holding: held, in: context) }
            // The custom-substance cache still lists the deleted rows until it
            // reloads, and the importer skips any custom it already lists.
            customStore.resetAfterDeletion()
            return try DataExportImport.importJSON(
                data: plaintext, context: context, customStore: customStore, mode: .replace, links: links,
            )
        }
    }
}
