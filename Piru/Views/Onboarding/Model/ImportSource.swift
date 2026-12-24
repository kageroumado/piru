import Foundation

/// Where a journal can come from, by the name of the app that holds it.
nonisolated enum ImportSource: String, CaseIterable, Identifiable, Hashable {
    case piruDevice
    case psychonautWiki
    case psyLog
    case drugsPRO
    case piruBackup
    case otherFile

    var id: String {
        rawValue
    }

    /// The sources this build can read: another device only where it syncs.
    static func available(syncs: Bool) -> [Self] {
        allCases.filter { $0 != .piruDevice || syncs }
    }

    var title: LocalizedStringResource {
        switch self {
        case .piruDevice: "Piru on Another Device"
        case .psychonautWiki: "PsychonautWiki Journal"
        case .psyLog: "PsyLog"
        case .drugsPRO: "DrugsPRO"
        case .piruBackup: "Piru Backup"
        case .otherFile: "JSON or CSV File"
        }
    }

    var pageTitle: LocalizedStringResource {
        title
    }

    /// How to get the file out of the other app, in that app's own words.
    var steps: [LocalizedStringResource] {
        switch self {
        case .piruDevice: []
        case .psychonautWiki: ["Open PsychonautWiki Journal, then go to Settings", "Tap Export Data and save the file", Self.comeBack]
        case .psyLog: ["Open Settings in PsyLog", "Tap Export Data and save the file", Self.comeBack]
        case .drugsPRO: ["Export your journal in DrugsPRO", "Save the file", Self.comeBack]
        case .piruBackup: ["In Piru, open Settings ▸ Devices & Backup", "Export your journal and save the file", Self.comeBack]
        case .otherFile: [
                "JSON exports from Piru, PsychonautWiki Journal, PsyLog, or DrugsPRO",
                "CSV or TSV spreadsheets (you'll map columns next)",
            ]
        }
    }

    /// Whether ``steps`` are done one after the other, and so numbered.
    var isStepByStep: Bool {
        self != .otherFile
    }

    private static let comeBack: LocalizedStringResource = "Choose the saved file below"
}
