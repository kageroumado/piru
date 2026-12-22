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
        case .piruBackup: "A Piru Backup"
        case .otherFile: "Another File"
        }
    }

    var pageTitle: LocalizedStringResource {
        switch self {
        case .piruDevice: "From Your Other Device"
        case .psychonautWiki: "From PsychonautWiki Journal"
        case .psyLog: "From PsyLog"
        case .drugsPRO: "From DrugsPRO"
        case .piruBackup: "From a Piru Backup"
        case .otherFile: "From a File"
        }
    }

    /// How to get the file out of the other app, in that app's own words.
    var steps: [LocalizedStringResource] {
        switch self {
        case .piruDevice: []
        case .psychonautWiki: ["Open the Journal app, then Settings", "Tap Export Data, then Save", Self.comeBack]
        case .psyLog: ["Open Settings in PsyLog", "Tap Export Data, then Save", Self.comeBack]
        case .drugsPRO: ["Export your journal in DrugsPRO", "Save the file", Self.comeBack]
        case .piruBackup: ["In Piru, open Settings, then Devices & Backup", "Export your journal and save the file", Self.comeBack]
        case .otherFile: ["Piru reads JSON from the apps in this list", "It also reads a spreadsheet saved as CSV"]
        }
    }

    /// Whether ``steps`` are done one after the other, and so numbered.
    var isStepByStep: Bool {
        self != .otherFile
    }

    private static let comeBack: LocalizedStringResource = "Come back and choose the file"
}
