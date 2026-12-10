import AppIntents
import Foundation
import SwiftData
import UniformTypeIdentifiers
#if canImport(UIKit)
    import UIKit
#endif

/// "Back Up Piru": the journal sealed as Piru's automatic backups are, handed
/// to the shortcut as a file, for an automation to save into a cloud app of
/// its own. The file is the one iCloud Backup and the backup folder hold, and
/// it restores through Import like them.
struct BackUpPiruIntent: AppIntent {
    static let title: LocalizedStringResource = "Back Up Piru"
    static let description = IntentDescription(
        "Makes an encrypted backup of your journal, encrypted with the same key as your iCloud backup, for the shortcut to save wherever you choose.",
        categoryName: "Journal",
    )
    static let openAppWhenRun = false
    // Allowed on a locked phone, so a nightly automation runs: the file is
    // sealed, and only Piru with the backup key, or its passphrase, opens it.
    // App Lock still holds (``DoseIntentLogger/journalIsOpen(lock:)``).
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        #if canImport(UIKit)
            // Seal When iPhone Locks keeps the journal unreadable until the
            // phone is unlocked.
            if PrivacySettings.sealsWhenLocked(), !UIApplication.shared.isProtectedDataAvailable {
                throw Failure.locked
            }
        #endif
        // Whoever holds an unlocked phone with Piru locked has not typed
        // Piru's passcode. The refusal reads as the decoy journal's does.
        guard !AppLockStore.shared.lockIfDue() else { throw BackupManager.ManagerError.unavailable }
        guard let container = DoseIntentLogger.modelContainer else { throw DoseIntentLogger.Failure.storeUnavailable }
        let sealed = try await BackupManager.shared.sealedBackup(context: container.mainContext)
        let file = IntentFile(data: sealed, filename: BackupManager.backupFilename, type: .data)
        return .result(value: file)
    }

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case locked

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .locked: "Unlock your iPhone to back up Piru."
            }
        }
    }
}
