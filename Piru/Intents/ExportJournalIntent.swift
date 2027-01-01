import AppIntents
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// "Export Piru Journal": the journal on screen as one of the plain files
/// Devices & Backup ▸ Export makes, from the same exporter, handed to the
/// shortcut under a dated name for an automation to save or send.
struct ExportJournalIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Piru Journal"
    static let description = IntentDescription(
        "Exports your journal as a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet, unencrypted, for a shortcut to save or send.",
        categoryName: "Journal",
    )
    static let openAppWhenRun = false
    // Never `.alwaysAllowed`: the file is the whole journal, unencrypted.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Format", default: .piruBackup)
    var format: JournalExportIntentFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Export Piru journal as \(\.$format)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard DoseIntentLogger.journalIsOpen() else { throw Failure.locked }
        guard let container = DoseIntentLogger.ownJournal(), !container.isLaunchFallback else {
            throw DoseIntentLogger.Failure.storeUnavailable
        }
        let exportFormat = format.exportFormat
        let data = try await DataExportImport.exportJSONInBackground(format: exportFormat, context: container.mainContext)
        let file = IntentFile(
            data: data, filename: format.filename(stem: DataExportImport.exportFilename), type: exportFormat.contentType,
        )
        return .result(value: file)
    }

    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case locked

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .locked: "Unlock Piru to export your journal."
            }
        }
    }
}

/// The plain files of Devices & Backup ▸ Export. A literal dictionary,
/// because the App Intents metadata processor reads the display names from
/// the source.
nonisolated enum JournalExportIntentFormat: String, AppEnum {
    case piruBackup
    case psychonautWiki
    case spreadsheet

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"

    static let caseDisplayRepresentations: [JournalExportIntentFormat: DisplayRepresentation] = [
        .piruBackup: "Piru Backup",
        .psychonautWiki: "PsychonautWiki Journal",
        .spreadsheet: "Spreadsheet (CSV)",
    ]

    /// The open profile's journal, as This Profile exports it.
    @MainActor
    var exportFormat: ExportFormat {
        switch self {
        case .piruBackup: .piru
        case .psychonautWiki: .psyLog
        case .spreadsheet: .spreadsheet
        }
    }

    /// `stem` with the extension the file's type takes.
    func filename(stem: String) -> String {
        switch self {
        case .piruBackup, .psychonautWiki: "\(stem).json"
        case .spreadsheet: "\(stem).csv"
        }
    }
}
