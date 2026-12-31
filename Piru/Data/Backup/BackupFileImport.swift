import Foundation
import SwiftData

/// Takes a picked file as whatever it is — a Piru or PsychonautWiki JSON file
/// imports at once, an encrypted backup comes back locked, a Piru export
/// headed for a journal that holds entries comes back for the Merge or Replace
/// question — so every import surface offers one picker rather than asking the
/// user which kind of file they have. A plain file that would personalize
/// library substances, or whose source priority would take the place of this
/// install's, comes back waiting for the user to agree to it first.
enum BackupFileImport {
    /// An encrypted backup read from a picked file, waiting to be unlocked.
    struct LockedBackup: Identifiable {
        let id = UUID()
        let envelope: Data
        /// Sealed with a passphrase, as opposed to this device's backup key.
        let needsPassphrase: Bool
    }

    /// A plain file read from a picked file whose custom substances would
    /// personalize library substances, or whose source priority a merge would
    /// write over this install's, waiting for the user to agree to it.
    /// Anyone can write a plain file, so the name, doses, duration or
    /// half-life it would show in place of the library's, the product it
    /// would log under a library substance's name, and the sources that
    /// decide the doses, durations and classes of the whole library, and with
    /// the classes the interactions, are theirs to accept first. A sealed
    /// backup is not asked; it restores through Merge or Replace once its
    /// passphrase or this device's key has opened it.
    struct LibraryOverrides {
        let data: Data
        let people: PsyLogPendingImport?
        /// The file is a Piru export, so a journal with entries asks Merge or Replace.
        let isPiruNative: Bool
        /// The library substances the file would personalize, by title.
        let substances: [String]
        /// A merge would write the file's source priority over this install's.
        /// No count of sources goes with it: a file that leaves most of them
        /// on can still switch off every one Source Priority lists.
        let changesSourcePriority: Bool
    }

    enum Outcome {
        case imported(ImportSummary)
        case locked(LockedBackup)
        /// A Piru export picked while the journal holds entries: nothing is
        /// imported until the caller has asked whether it merges or replaces.
        case asksStrategy(Data)
        /// A plain file that would personalize library substances or change the
        /// source priority: nothing is imported until the user has agreed to it
        /// (``importAgreed(_:context:)``).
        case overridesLibrary(LibraryOverrides)
        /// A PsychonautWiki file naming other people: nothing is imported until
        /// the people sheet says whose journal each person's doses go into.
        case needsPeople(PsyLogPendingImport)
        /// The user cancelled the question about the file's profiles; nothing
        /// was imported.
        case cancelled
        case failed(String)
    }

    /// Reads the picked file off the main actor and imports it, or returns it
    /// locked when it is an encrypted backup, waiting when it would personalize
    /// library substances or change the source priority, or pending when it is
    /// a PsychonautWiki file that names other people.
    static func importPicked(_ result: Result<URL, any Error>, context: ModelContext) async -> Outcome {
        let url: URL
        switch result {
        case let .success(picked): url = picked
        case let .failure(error): return .failed(error.localizedDescription)
        }
        // False also for a file that needs no scope, as one in the Mac app's own container.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard isScoped || FileManager.default.isReadableFile(atPath: url.path) else {
            return .failed(String(localized: "Couldn't access the selected file."))
        }
        do {
            let picked = try await read(url)
            let data = picked.data
            // A file named as an encrypted backup opens as one or not at all.
            if url.pathExtension.lowercased() == BackupManager.fileExtension { return await locked(data) }
            await SubstanceStore.loaded()
            let overrides = LibraryOverrides(
                data: data, people: picked.people, isPiruNative: picked.isPiruNative,
                substances: DataExportImport.librarySubstances(personalizedBy: picked.customs),
                changesSourcePriority: DataExportImport.sourcePriority(
                    changedBy: picked.table, mayReplace: asksStrategy(isPiruNative: picked.isPiruNative, context: context),
                ),
            )
            guard overrides.substances.isEmpty, !overrides.changesSourcePriority else { return .overridesLibrary(overrides) }
            return await importPlain(overrides, context: context)
        } catch {
            return .failed(DataExportImport.importErrorMessage(for: error))
        }
    }

    /// A picked file and what the import asks about it.
    nonisolated struct Picked: Sendable {
        let data: Data
        let isPiruNative: Bool
        /// The file is an encrypted backup, whatever its name says.
        var isSealed = false
        var people: PsyLogPendingImport?
        var customs: [PiruCustomSubstanceData] = []
        var table: [SubstanceStore.SourcePreference] = []
    }

    /// The picked file, with the people, custom substances and source priority
    /// it holds, read off the main actor.
    @concurrent
    private nonisolated static func read(_ url: URL) async throws -> Picked {
        let data = try BoundedFileRead.contents(
            of: url, atMost: BackupCrypto.maxEnvelopeBytes, tooLarge: BackupManager.ManagerError.fileTooLarge,
        )
        return examine(data)
    }

    /// ``examine(_:)`` off the caller's actor, for bytes already in memory.
    @concurrent
    nonisolated static func examineOffMain(_ data: Data) async -> Picked {
        examine(data)
    }

    /// The people, custom substances and source priority `data` holds: the
    /// file is classified once and decoded once, as the shape it has.
    private nonisolated static func examine(_ data: Data) -> Picked {
        let shape: DataExportImport.FileShape?
        do {
            shape = try DataExportImport.classify(data)
        } catch ImportFileError.encrypted {
            return Picked(data: data, isPiruNative: false, isSealed: true)
        } catch {
            shape = nil
        }
        switch shape {
        case .piruNative:
            var picked = Picked(data: data, isPiruNative: true)
            if let file = try? JSONDecoder().decode(PiruFile.self, from: data) {
                picked.customs = DataExportImport.customSubstances(of: file)
                picked.table = DataExportImport.sourcePreferences(of: file)
            }
            return picked
        case .psyLog:
            var picked = Picked(data: data, isPiruNative: false)
            if let file = try? JSONDecoder().decode(PsyLogFile.self, from: data) {
                picked.people = PsyLogPendingImport.inspect(file, data: data)
                picked.customs = file.piruCustomSubstances
            }
            return picked
        default:
            return Picked(data: data, isPiruNative: false)
        }
    }

    /// Imports a file the user agreed to (``Outcome/overridesLibrary(_:)``),
    /// asking about its people or Merge or Replace as any plain file would.
    static func importAgreed(_ overrides: LibraryOverrides, context: ModelContext) async -> Outcome {
        await importPlain(overrides, context: context)
    }

    private static func importPlain(_ overrides: LibraryOverrides, context: ModelContext) async -> Outcome {
        let data = overrides.data
        if let people = overrides.people { return .needsPeople(people) }
        if asksStrategy(isPiruNative: overrides.isPiruNative, context: context) { return .asksStrategy(data) }
        do {
            guard let summary = try await BackupRestore.restoreWithSummary(
                plaintext: data, strategy: .merge, context: context,
            ) else {
                return .cancelled
            }
            DataExportImport.refreshLiveStores(container: context.container)
            return .imported(summary)
        } catch ImportFileError.encrypted {
            return await locked(data)
        } catch {
            return .failed(DataExportImport.importErrorMessage(for: error))
        }
    }

    /// Whether importing `data` is a choice between merging and replacing: a
    /// Piru export is a whole journal, and the open one holds entries of its
    /// own. Any other file only ever adds, and an empty journal has nothing to
    /// replace. A journal that cannot be counted is asked about.
    static func asksStrategy(for data: Data, context: ModelContext) -> Bool {
        guard case .piruNative = try? DataExportImport.classify(data) else { return false }
        return asksStrategy(isPiruNative: true, context: context)
    }

    /// ``asksStrategy(for:context:)`` for a file already classified.
    private static func asksStrategy(isPiruNative: Bool, context: ModelContext) -> Bool {
        isPiruNative && ((try? SyncJoinLocalData.hasRecords(in: context)) ?? true)
    }

    /// Adds a plain JSON file to the journals it holds, skipping entries
    /// already there, without asking anything: a Piru file carrying several
    /// profiles brings each back as ``ProfileRestorePlan`` places it under
    /// `choices`, as an encrypted backup's Merge does; any other file goes
    /// into the open journal (`context`).
    @MainActor
    @discardableResult
    static func importJSON(
        _ data: Data,
        context: ModelContext,
        directory: ProfileDirectory = .shared,
        choices: [UUID: ProfileRestoreChoice] = [:],
    ) throws -> ImportSummary {
        try BackupRestore.apply(
            plaintext: data, strategy: .merge, context: context, directory: directory, choices: choices,
        )
    }

    /// A locked backup's payload, and whether a key this device holds sealed
    /// it (``BackupCrypto/opensWithOwnKey(_:)``): only then does a restore take
    /// the public links it carries.
    nonisolated struct Unlocked: Sendable {
        let plaintext: Data
        let sealedWithOwnKey: Bool
    }

    /// Decrypts a locked backup off the main actor, returning the plaintext
    /// payload for ``BackupRestore/apply(plaintext:strategy:context:directory:choices:sealedWithOwnKey:)``.
    /// Throws ``BackupCrypto/BackupError/decryptionFailed`` for a wrong passphrase.
    ///
    /// The keys this device holds seal the user's own journals, so while the
    /// decoy journal shows a backup opens as it would on a device without
    /// them, and nothing imported there can carry the real journal in.
    static func unlock(
        _ backup: LockedBackup, passphrase: String?, directory: ProfileDirectory = .shared,
    ) async throws -> Unlocked {
        let opened = if directory.lens == .real {
            try await BackupCrypto.openOffMain(backup.envelope, passphrase: passphrase)
        } else {
            try await BackupCrypto.openWithoutOwnKeysOffMain(backup.envelope, passphrase: passphrase)
        }
        return Unlocked(plaintext: opened.plaintext, sealedWithOwnKey: opened.sealedWithOwnKey)
    }

    /// Opens a locked backup sealed with a device key using the key another
    /// device showed, typed as `keyText`; this device's own key stays as it
    /// is. Throws ``BackupManager/ManagerError/notABackupKey`` for text that
    /// spells no key and ``BackupManager/ManagerError/keyDoesNotOpenBackup``
    /// for a key that didn't seal this backup. A typed key is never this
    /// device's own, so the payload restores no public link.
    static func unlock(_ backup: LockedBackup, keyText: String) async throws -> Unlocked {
        guard let key = BackupCrypto.parseKeyText(keyText) else { throw BackupManager.ManagerError.notABackupKey }
        do {
            let plaintext = try await BackupCrypto.decryptOffMain(backup.envelope, deviceKey: key)
            return Unlocked(plaintext: plaintext, sealedWithOwnKey: false)
        } catch BackupCrypto.BackupError.decryptionFailed {
            throw BackupManager.ManagerError.keyDoesNotOpenBackup
        }
    }

    private static func locked(_ data: Data) async -> Outcome {
        do {
            let kind = try await offMain { try BackupCrypto.inspect(data).kind }
            return .locked(LockedBackup(envelope: data, needsPassphrase: kind == .passphrase))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
