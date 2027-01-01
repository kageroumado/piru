import SwiftData
import SwiftUI

/// Every piece of work behind **Devices & Backup** that takes time or can fail:
/// generating an export, validating a picked file, enumerating the saved
/// copies on disk, and running a restore or a delete.
///
/// The view keeps the presentation toggles; this keeps the results. Nothing here
/// presents anything — a method that needs a follow-up sheet says so in its
/// return value and leaves the choice of surface to the caller.
@Observable
@MainActor
final class DataStorageModel {
    /// The finished encrypted backup, carried to the share sheet by identity so
    /// re-exporting raises a fresh sheet.
    struct ExportedBackup: Identifiable {
        let id = UUID()
        let url: URL
    }

    /// A one-shot result alert: an export that failed, an import that landed.
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var notice: Notice?

    /// The encrypted export waiting to be shared.
    var exported: ExportedBackup?

    /// The temporary encrypted file handed to the share sheet, removed once the
    /// share sheet is dismissed so ciphertext doesn't linger in /tmp.
    private var exportedFileToClean: URL?

    private(set) var plainExportDocument: PiruDocument?
    /// Named when the document is built, so the file carries the export's own
    /// time rather than the moment the screen was first drawn.
    private(set) var plainExportFilename: String?
    /// The file type of the document waiting for the save panel.
    private(set) var plainExportContentType = ExportFormat.piru.contentType
    private(set) var generatingFormat: ExportFormat?

    /// Saved copies — loaded async (enumerating sidecars opens each store).
    private(set) var recoverable: [RecoverableStore] = []
    private(set) var loadingRecoverable = true

    /// The decrypted payload the merge-or-replace choice will restore, filled
    /// by whichever route the user took.
    private var pendingRestore: Data?
    /// Whether a key this device holds sealed ``pendingRestore``
    /// (``BackupCrypto/opensWithOwnKey(_:)``): only then does the restore
    /// take the public links it carries.
    private var pendingRestoreSealedWithOwnKey = false

    /// True while the latest iCloud backup downloads and opens for a restore.
    private(set) var isOpeningICloudBackup = false

    /// Where reading the automatic iCloud backup left the restore.
    enum ICloudRestorePreparation {
        /// Opened: the merge-or-replace choice comes next.
        case ready
        /// Opens only with what this device lacks: the passphrase it was
        /// sealed with, or the backup key of the device that sealed it.
        case locked(BackupFileImport.LockedBackup)
        /// Couldn't be read; ``notice`` says why.
        case failed
    }

    private var manager: BackupManager {
        BackupManager.shared
    }

    var isGenerating: Bool {
        generatingFormat != nil
    }

    // MARK: - Plain (unencrypted) export & import

    /// Builds the plain JSON document off the main actor. `true` means it is
    /// ready and the caller should raise the file exporter.
    func generatePlainExport(format: ExportFormat, context: ModelContext) async -> Bool {
        generatingFormat = format
        defer { generatingFormat = nil }
        do {
            let data = try await DataExportImport.exportJSONInBackground(format: format, context: context)
            plainExportDocument = PiruDocument(data: data)
            plainExportFilename = DataExportImport.exportFilename
            plainExportContentType = format.contentType
            return true
        } catch {
            notice = Notice(title: String(localized: "Export Failed"), message: error.localizedDescription)
            return false
        }
    }

    func finishPlainExport(_ result: Result<URL, any Error>) {
        plainExportDocument = nil
        plainExportFilename = nil
        if case let .failure(error) = result {
            notice = Notice(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    /// Where a picked file goes next.
    enum ImportStep {
        /// A CSV, TSV or plain-text file: the spreadsheet import takes it.
        case spreadsheet(URL)
        /// An encrypted backup this device can't open by itself: its passphrase or key first.
        case locked(BackupFileImport.LockedBackup)
        /// A plain file that would personalize library substances or change the source priority:
        /// the user agrees to it first.
        case overridesLibrary(BackupFileImport.LibraryOverrides)
        /// A backup to restore: the merge-or-replace choice comes next.
        case asksStrategy
        /// Imported, cancelled or failed; ``notice`` says which when there is anything to say.
        case done
    }

    /// Routes a picked file: a spreadsheet goes to the spreadsheet import, and every other file
    /// is read as a Piru, PsychonautWiki or DrugsPRO file or an encrypted backup.
    func route(picked result: Result<URL, any Error>, context: ModelContext) async -> ImportStep {
        if case let .success(url) = result, Self.isSpreadsheet(url) {
            return .spreadsheet(url)
        }
        return await finishImport(BackupFileImport.importPicked(result, context: context))
    }

    /// Imports a file the user agreed may personalize library substances or change the source
    /// priority.
    func importAgreed(_ overrides: BackupFileImport.LibraryOverrides, context: ModelContext) async -> ImportStep {
        await finishImport(BackupFileImport.importAgreed(overrides, context: context))
    }

    private func finishImport(_ outcome: BackupFileImport.Outcome) -> ImportStep {
        switch outcome {
        case let .imported(summary):
            notice = Notice(
                title: String(localized: "Imported"),
                message: summary.formattedMessage(),
            )
        case let .locked(backup):
            return .locked(backup)
        case let .overridesLibrary(overrides):
            return .overridesLibrary(overrides)
        case let .asksStrategy(data):
            pendingRestore = data
            pendingRestoreSealedWithOwnKey = false
            return .asksStrategy
        case let .needsPeople(pending):
            PsyLogImportRequest.present(pending) { [weak self] outcome in
                self?.finishPeopleImport(outcome)
            }
        case .cancelled:
            break
        case let .failed(message):
            notice = Notice(title: String(localized: "Import Failed"), message: message)
        }
        return .done
    }

    private static func isSpreadsheet(_ url: URL) -> Bool {
        ["csv", "tsv", "tab", "txt"].contains(url.pathExtension.lowercased())
    }

    private func finishPeopleImport(_ outcome: PsyLogImportRequest.Outcome) {
        switch outcome {
        case let .imported(summary):
            notice = Notice(
                title: String(localized: "Imported"),
                message: summary.formattedMessage(),
            )
        case .cancelled:
            break
        case let .failed(message):
            notice = Notice(title: String(localized: "Import Failed"), message: message)
        }
    }

    // MARK: - Encrypted export

    func exportEncrypted(passphrase: String, context: ModelContext) async {
        do {
            let url = try await manager.exportEncrypted(context: context, passphrase: passphrase)
            exportedFileToClean = url
            exported = ExportedBackup(url: url)
        } catch {
            notice = Notice(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    func cleanupExportedFile() {
        guard let url = exportedFileToClean else { return }
        try? FileManager.default.removeItem(at: url)
        exportedFileToClean = nil
    }

    // MARK: - Restore

    /// Holds an unlocked backup's payload for the merge-or-replace choice.
    func prepareRestore(_ unlocked: BackupFileImport.Unlocked) {
        pendingRestore = unlocked.plaintext
        pendingRestoreSealedWithOwnKey = unlocked.sealedWithOwnKey
    }

    /// Downloads and opens the latest automatic iCloud backup for the
    /// merge-or-replace choice, so a backup this device can't open asks for
    /// its passphrase or key before that choice is offered.
    func prepareICloudRestore() async -> ICloudRestorePreparation {
        isOpeningICloudBackup = true
        defer { isOpeningICloudBackup = false }
        let envelope: Data
        do {
            envelope = try await manager.iCloudBackupEnvelope()
        } catch {
            notice = Notice(title: String(localized: "Restore Failed"), message: error.localizedDescription)
            return .failed
        }
        do {
            let opened = BackupFileImport.LockedBackup(envelope: envelope, needsPassphrase: false)
            let unlocked = try await BackupFileImport.unlock(opened, passphrase: nil)
            prepareRestore(unlocked)
            return .ready
        } catch BackupCrypto.BackupError.deviceKeyUnavailable {
            return .locked(BackupFileImport.LockedBackup(envelope: envelope, needsPassphrase: false))
        } catch BackupCrypto.BackupError.emptyPassphrase {
            return .locked(BackupFileImport.LockedBackup(envelope: envelope, needsPassphrase: true))
        } catch {
            notice = Notice(title: String(localized: "Restore Failed"), message: error.localizedDescription)
            return .failed
        }
    }

    /// Replacing from the pending backup would reach the owner's other
    /// devices, so the replace is offered as Replace on This Device Only.
    var replaceTurnsSyncOff: Bool {
        BackupRestore.replaceReachesOtherDevices(of: pendingRestore)
    }

    /// Runs the pending restore. A replace with `turningSyncOff` turns sync
    /// off on this device first.
    func executeRestore(_ strategy: BackupRestore.Strategy, context: ModelContext, turningSyncOff: Bool = false) async {
        guard let pending = pendingRestore else { return }
        let ownKey = pendingRestoreSealedWithOwnKey
        clearPending()
        do {
            guard let summary = try await BackupRestore.restoreWithSummary(
                plaintext: pending, strategy: strategy, context: context, turningSyncOff: turningSyncOff,
                sealedWithOwnKey: ownKey,
            ) else { return }
            if turningSyncOff {
                await SyncDevicesModel.shared.load()
                await SyncPeopleModel.shared.load()
            }
            DataExportImport.refreshLiveStores(container: context.container)
            notice = Notice(
                title: String(localized: "Restored"),
                message: summary.formattedMessage(),
            )
        } catch {
            notice = Notice(title: String(localized: "Restore Failed"), message: error.localizedDescription)
        }
    }

    func clearPending() {
        pendingRestore = nil
        pendingRestoreSealedWithOwnKey = false
    }

    // MARK: - Saved copies

    func loadRecoverable() async {
        loadingRecoverable = true
        // The copies recovery set aside are of the owner's store. The decoy
        // journal lists none, so none can be restored over it from there.
        let showsOwnJournal = ProfileDirectory.shared.lens == .real
        recoverable = showsOwnJournal ? await offMain { StoreRecovery.recoverableStores() } : []
        loadingRecoverable = false
    }

    /// Public links still up after the last saved copy's restore, told with the restart.
    private(set) var restoredLinksUp: PublicLinksStillUp.Notice?

    /// Swaps one saved copy into place. `true` means the caller should
    /// raise the "restart Piru" confirmation, with ``restoredLinksUp`` when
    /// it is set. A public link made after the copy loses its row and is
    /// deleted from its server.
    func restoreRecoverable(_ store: RecoverableStore) async -> Bool {
        let directory = ProfileDirectory.shared
        guard directory.lens == .real else { return false }
        let service = PublicShareService.shared
        restoredLinksUp = nil
        do {
            try service.restoreSavedCopy(
                at: store.url, replacing: directory.container(for: directory.owner.id, writable: false)?.mainContext,
            ) {
                try StoreRecovery.restore(from: store.url)
            }
        } catch {
            notice = Notice(title: String(localized: "Restore Failed"), message: error.localizedDescription)
            return false
        }
        await service.askOwed(waitingAtMost: PublicLinksStillUp.wait)
        restoredLinksUp = PublicLinksStillUp.notice(service: service)
        return true
    }

    // MARK: - Delete

    private(set) var isDeleting = false

    func deleteAllData(context: ModelContext) async {
        guard !isDeleting else { return }
        isDeleting = true
        defer { isDeleting = false }
        await AllDataDeletion.endSharing()
        do {
            try AllDataDeletion.deleteJournal(context: context)
        } catch {
            notice = Notice(title: String(localized: "Delete Failed"), message: error.localizedDescription)
            return
        }
        clearPending()
        cleanupExportedFile()
        exported = nil
        plainExportDocument = nil
        plainExportFilename = nil
        recoverable = []
        let cleanupErrors = await AllDataDeletion.resetEverythingElse(context: context)
        await loadRecoverable()
        await PublicShareService.shared.askOwed(waitingAtMost: PublicLinksStillUp.wait)
        if !cleanupErrors.isEmpty {
            notice = Notice(title: String(localized: "Delete Failed"), message: cleanupErrors.joined(separator: "\n"))
        } else if let linksUp = PublicLinksStillUp.notice() {
            notice = Notice(title: linksUp.title, message: linksUp.message)
        }
    }
}
