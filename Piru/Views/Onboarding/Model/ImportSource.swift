import Foundation

/// Where a journal can come from, by the name of the app that holds it.
nonisolated enum ImportSource: String, CaseIterable, Identifiable, Hashable {
    case piruDevice
    case psychonautWiki
    case psyLog
    case drugsPRO
    case bearable
    case appleHealth
    case piruBackup
    case otherFile

    var id: String {
        rawValue
    }

    /// The sources this build can read: another device only where it syncs.
    static func available(syncs: Bool) -> [Self] {
        allCases.filter { $0 != .piruDevice || syncs }
    }

    /// File-based sources shown in Settings ▸ Devices & Backup before opening
    /// the file picker (excludes device-to-device sync, which has its own row).
    static var fileGuideSources: [Self] {
        allCases.filter { $0 != .piruDevice }
    }

    var title: LocalizedStringResource {
        switch self {
        case .piruDevice: "Piru on Another Device"
        case .psychonautWiki: "PsychonautWiki Journal"
        case .psyLog: "PsyLog"
        case .drugsPRO: "DrugsPRO"
        case .bearable: "Bearable"
        case .appleHealth: "Apple Health"
        case .piruBackup: "Piru Backup"
        case .otherFile: "JSON or CSV File"
        }
    }

    var pageTitle: LocalizedStringResource {
        title
    }

    /// Example filename the other app saves, so the user recognizes it in Recents.
    var expectedFilenameHint: String? {
        switch self {
        case .piruDevice, .appleHealth: nil
        case .psychonautWiki: "Journal 17 Dec 2026.json"
        case .psyLog: "PsyLog 2026-12-17.json"
        case .drugsPRO: "drugspro-journal-2026-12-17.json"
        case .bearable: "Bearable_export.csv"
        case .piruBackup: "Piru backup.piruenc"
        case .otherFile: "journal.csv"
        }
    }

    /// How to get the file out of the other app, in that app's own words.
    var steps: [LocalizedStringResource] {
        switch self {
        case .piruDevice: []
        case .psychonautWiki: ["Open PsychonautWiki Journal, then go to Settings", "Tap Export Data and save the file", Self.comeBack]
        case .psyLog: ["Open Settings in PsyLog", "Tap Export Data and save the file", Self.comeBack]
        case .drugsPRO: ["Export your journal in DrugsPRO", "Save the file", Self.comeBack]
        case .bearable: ["Open Bearable, then go to Settings ▸ Export Data", "Choose CSV export and save the file", "Choose the saved file below to map its columns"]
        case .appleHealth: [
                "Connect Apple Health directly to read body weight, heart rate, and blood pressure on sessions",
                "Medication history exported from another app as CSV can also be picked below",
            ]
        case .piruBackup: ["In Piru, open Settings ▸ Devices & Backup", "Tap Export… and save the file", Self.comeBack]
        case .otherFile: [
                "JSON exports from Piru, PsychonautWiki Journal, PsyLog, or DrugsPRO",
                "CSV or TSV spreadsheets from Bearable, Excel, Numbers, or Google Sheets (you'll map columns next)",
            ]
        }
    }

    /// Whether ``steps`` are done one after the other, and so numbered.
    var isStepByStep: Bool {
        self != .otherFile && self != .appleHealth
    }

    private static let comeBack: LocalizedStringResource = "Choose the saved file below"
}
