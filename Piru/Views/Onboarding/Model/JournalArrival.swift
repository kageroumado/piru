import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Brings an existing journal in during the first run: a picked file, or the
/// backup already in iCloud. Whatever the file still has to ask (a passphrase,
/// whose doses are whose, whether it may change the library) waits here for the
/// first run to present, and each journal that came in adds to ``arrivals``.
@Observable
@MainActor
final class JournalArrival {
    static let fileTypes: [UTType] = [.json, .commaSeparatedText, .tabSeparatedText, .data]

    private(set) var isWorking = false
    private(set) var arrivals = 0
    private(set) var lastSummary: ImportSummary?
    private(set) var errorMessage: String?
    /// Whether the account's iCloud holds a Piru backup.
    private(set) var hasICloudBackup = false
    var lockedBackup: BackupFileImport.LockedBackup?
    var libraryOverrides: BackupFileImport.LibraryOverrides?

    @ObservationIgnored private let sheets: AppNavigator
    @ObservationIgnored private var dosesBeforeSpreadsheet: Int?

    init(sheets: AppNavigator) {
        self.sheets = sheets
    }

    // MARK: A file

    func open(_ result: Result<URL, any Error>, in context: ModelContext) async {
        if case let .success(url) = result, Self.isSpreadsheet(url) {
            SpreadsheetImportModel.pendingFile = url
            dosesBeforeSpreadsheet = Self.doseCount(in: context)
            sheets.present(.spreadsheetImport)
            return
        }
        await work { await self.settle(BackupFileImport.importPicked(result, context: context), in: context) }
    }

    func accept(_ overrides: BackupFileImport.LibraryOverrides, in context: ModelContext) async {
        await work { await self.settle(BackupFileImport.importAgreed(overrides, context: context), in: context) }
    }

    /// The sheets over the first run closed. The spreadsheet's own screens say
    /// nothing back, so the journal does: it holds more than it did.
    func sheetsClosed(in context: ModelContext) {
        guard let before = dosesBeforeSpreadsheet else { return }
        dosesBeforeSpreadsheet = nil
        if Self.doseCount(in: context) > before {
            lastSummary = nil
            arrivals += 1
        }
    }

    private static func doseCount(in context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<DoseEntry>())) ?? 0
    }

    private static func isSpreadsheet(_ url: URL) -> Bool {
        ["csv", "tsv", "txt"].contains(url.pathExtension.lowercased())
    }

    private func settle(_ outcome: BackupFileImport.Outcome, in context: ModelContext) async {
        switch outcome {
        case let .imported(summary):
            lastSummary = summary
            arrivals += 1
        case let .locked(backup): lockedBackup = backup
        case let .overridesLibrary(overrides): libraryOverrides = overrides
        // Merges: a new journal has nothing to replace.
        case let .asksStrategy(plaintext): await merge(plaintext, in: context, sealedWithOwnKey: false)
        case let .needsPeople(pending):
            PsyLogImportRequest.present(pending, navigator: sheets) { outcome in
                switch outcome {
                case let .imported(summary):
                    self.lastSummary = summary
                    self.arrivals += 1
                case .cancelled: break
                case let .failed(message): self.errorMessage = message
                }
            }
        case .cancelled: break
        case let .failed(message): errorMessage = message
        }
    }

    // MARK: The iCloud backup

    func lookInICloud() async {
        guard FileManager.default.ubiquityIdentityToken != nil else { return }
        hasICloudBackup = await ICloudBackupCopy.backupExists()
    }

    /// Restores only. Never turn automatic backup on from here: a restore is no
    /// consent to keep uploading, and that switch belongs to Devices & Backup.
    func restoreFromICloud(in context: ModelContext) async {
        await work {
            let manager = BackupManager.shared
            do {
                guard let summary = try await manager.restoreFromICloudWithSummary(
                    passphrase: nil, strategy: .merge, context: context,
                ) else { return }
                DataExportImport.refreshLiveStores(container: context.container)
                self.lastSummary = summary
                self.arrivals += 1
            } catch let error as BackupCrypto.BackupError
                where error == .deviceKeyUnavailable || error == .emptyPassphrase {
                // Sealed with what this device doesn't hold: another device's
                // key, or a passphrase. The unlock asks for whichever it is.
                guard let envelope = try? await manager.iCloudBackupEnvelope() else {
                    self.errorMessage = DataExportImport.importErrorMessage(for: error)
                    return
                }
                self.lockedBackup = BackupFileImport.LockedBackup(
                    envelope: envelope, needsPassphrase: error == .emptyPassphrase,
                )
            } catch {
                self.errorMessage = DataExportImport.importErrorMessage(for: error)
            }
        }
    }

    // MARK: Unlocked

    func unlocked(_ unlocked: BackupFileImport.Unlocked, in context: ModelContext) async {
        await work { await self.merge(unlocked.plaintext, in: context, sealedWithOwnKey: unlocked.sealedWithOwnKey) }
    }

    /// `sealedWithOwnKey` says a key this device holds sealed `plaintext`
    /// (``BackupCrypto/opensWithOwnKey(_:)``).
    private func merge(_ plaintext: Data, in context: ModelContext, sealedWithOwnKey: Bool) async {
        do {
            guard let summary = try await BackupRestore.restoreWithSummary(
                plaintext: plaintext, strategy: .merge, context: context, sealedWithOwnKey: sealedWithOwnKey,
            ) else { return }
            DataExportImport.refreshLiveStores(container: context.container)
            lastSummary = summary
            arrivals += 1
        } catch {
            errorMessage = DataExportImport.importErrorMessage(for: error)
        }
    }

    private func work(_ operation: @escaping () async -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        await operation()
        isWorking = false
    }
}
