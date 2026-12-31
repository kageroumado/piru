import AppIntents
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// "Import Into Piru": a Piru backup, a PsychonautWiki Journal file or a
/// spreadsheet, imported into the journal on screen as Devices & Backup ▸
/// Import does, for an automation that picks the file up from somewhere of
/// its own. A file that needs one of the import's questions answered is
/// refused with where to import it instead (``ShortcutJournalImport``).
struct ImportJournalFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Import Into Piru"
    static let description = IntentDescription(
        "Imports a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet into your journal.",
        categoryName: "Journal",
    )
    static let openAppWhenRun = false
    // Never `.alwaysAllowed`: an import writes health data, and a replace
    // deletes it.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(
        title: "File",
        description: "A Piru backup, a PsychonautWiki Journal export, or a CSV or TSV spreadsheet",
        supportedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .plainText, .data],
    )
    var file: IntentFile

    @Parameter(title: "Mode", default: .merge)
    var mode: JournalImportIntentMode

    static var parameterSummary: some ParameterSummary {
        Summary("Import \(\.$file) into Piru") {
            \.$mode
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard DoseIntentLogger.journalIsOpen() else { throw ShortcutJournalImport.Failure.locked }
        guard let container = DoseIntentLogger.ownJournal(), !container.isLaunchFallback else {
            throw DoseIntentLogger.Failure.storeUnavailable
        }
        let lens = ProfileDirectory.shared.lens
        // The replace keeps the journal's copy in Saved Copies, which lists only this device's
        // own profile's: anywhere else it would keep a copy nobody could restore.
        if mode.strategy == .replace, lens == .real, !ProfileDirectory.shared.activeProfile.isOwner {
            throw ShortcutJournalImport.Failure.replaceOtherProfile
        }
        let data = try await Self.contents(of: file)
        let plan = try await ShortcutJournalImport.plan(
            data, kind: .init(filename: file.filename, data: data), strategy: mode.strategy,
        )
        if plan.strategy == .replace {
            let warning: LocalizedStringResource = if plan.turnsSyncOff {
                "Turns off Journal Sync. This device keeps only the file's entries, and your current journal is saved to Saved Copies first. Your other devices keep theirs, and turning Journal Sync back on syncs their entries back."
            } else {
                "This deletes your current journal and restores only the file's entries. A copy of the journal is kept in Saved Copies first."
            }
            try await requestConfirmation(dialog: IntentDialog(warning))
        }
        // Reading the file and waiting for the confirmation leave time for
        // Piru to lock or show another journal; the import goes only where it
        // was read and confirmed for.
        guard DoseIntentLogger.journalIsOpen() else { throw ShortcutJournalImport.Failure.locked }
        guard DoseIntentLogger.ownJournal() === container, ProfileDirectory.shared.lens == lens,
              ShortcutJournalImport.turnsSyncOff(plan) == plan.turnsSyncOff
        else { throw DoseIntentLogger.Failure.storeUnavailable }
        let report = try await ShortcutJournalImport.run(plan, context: container.mainContext)
        return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: report)))
    }

    /// The file's bytes, read from where it lies when it is a file on disk,
    /// within the size an encrypted backup may have.
    @MainActor
    private static func contents(of file: IntentFile) async throws -> Data {
        guard let url = file.fileURL else {
            guard file.data.count <= BackupCrypto.maxEnvelopeBytes else { throw BackupManager.ManagerError.fileTooLarge }
            return file.data
        }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return try await BoundedFileRead.read(
            url, atMost: BackupCrypto.maxEnvelopeBytes, tooLarge: BackupManager.ManagerError.fileTooLarge,
        )
    }
}

/// Merge or Replace, as the restore in Devices & Backup asks. A literal
/// dictionary, because the App Intents metadata processor reads the display
/// names from the source.
nonisolated enum JournalImportIntentMode: String, AppEnum {
    case merge
    case replace

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"

    static let caseDisplayRepresentations: [JournalImportIntentMode: DisplayRepresentation] = [
        .merge: DisplayRepresentation(title: "Merge", subtitle: "Adds the file's entries to your journal"),
        .replace: DisplayRepresentation(title: "Replace", subtitle: "Deletes your journal, then restores the file"),
    ]

    @MainActor
    var strategy: BackupRestore.Strategy {
        switch self {
        case .merge: .merge
        case .replace: .replace
        }
    }
}
