import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Piru

@Suite("Shortcuts — Import Into Piru and Export Piru Journal")
@MainActor
struct ShortcutJournalFileTests {
    private typealias Kind = ShortcutJournalImport.FileKind

    @Test
    func `A file is read by its extension, then by its first character`() {
        let json = Data(#"{"experiences": []}"#.utf8)
        let sheet = Data("Date,Substance\n2026-01-01,Caffeine\n".utf8)
        #expect(Kind(filename: "Piru-Backup.piruenc", data: json) == .sealedBackup)
        #expect(Kind(filename: "Doses.CSV", data: json) == .spreadsheet)
        #expect(Kind(filename: "doses.tsv", data: sheet) == .spreadsheet)
        #expect(Kind(filename: "Journal.json", data: sheet) == .json)
        #expect(Kind(filename: "Clipboard.txt", data: Data("\u{FEFF}\n  {\"a\": 1}".utf8)) == .json)
        #expect(Kind(filename: "Clipboard.txt", data: sheet) == .spreadsheet)
        #expect(Kind(filename: "export", data: Data("[1]".utf8)) == .json)
        #expect(Kind(filename: "", data: Data()) == .spreadsheet)
    }

    @Test
    func `Merge and Replace are the restore's strategies, and only a Piru export replaces`() {
        #expect(JournalImportIntentMode.merge.strategy == .merge)
        #expect(JournalImportIntentMode.replace.strategy == .replace)
        #expect(throws: Never.self) { try ShortcutJournalImport.checkReplace(.merge, isPiruNative: false) }
        #expect(throws: Never.self) { try ShortcutJournalImport.checkReplace(.replace, isPiruNative: true) }
        #expect(throws: ShortcutJournalImport.Failure.mergeOnly) {
            try ShortcutJournalImport.checkReplace(.replace, isPiruNative: false)
        }
    }

    @Test
    func `Replace is refused for a PsychonautWiki file and a sheet`() async {
        let psyLog = Data(#"{"experiences": [], "substanceCompanions": [], "customSubstances": []}"#.utf8)
        await #expect(throws: ShortcutJournalImport.Failure.mergeOnly) {
            _ = try await ShortcutJournalImport.plan(psyLog, kind: .json, strategy: .replace)
        }
        let sheet = Data("Date,Substance,Dose\n2024-04-03T10:00:00+00:00,Caffeine,100 mg\n".utf8)
        await #expect(throws: ShortcutJournalImport.Failure.mergeOnly) {
            _ = try await ShortcutJournalImport.plan(sheet, kind: .spreadsheet, strategy: .replace)
        }
    }

    @Test
    func `A file that reads as nothing says so, whatever the mode`() async {
        let unknown = Data(#"{"hello": 1}"#.utf8)
        let message = DataExportImport.importErrorMessage(for: ImportFileError.unrecognized)
        await #expect(throws: ShortcutJournalImport.Failure.message(message)) {
            _ = try await ShortcutJournalImport.plan(unknown, kind: .json, strategy: .replace)
        }
    }

    @Test
    func `A sheet goes in by its inferred columns, unless its date order needs a choice`() async throws {
        let clear = Data("Date,Substance,Dose\n2024-04-03T10:00:00+00:00,Caffeine,100 mg\n".utf8)
        let plan = try await ShortcutJournalImport.plan(clear, kind: .spreadsheet, strategy: .merge)
        guard case let .spreadsheet(conversion) = plan.payload else {
            Issue.record("A sheet plans as a spreadsheet import")
            return
        }
        #expect(conversion.drafts.count == 1)
        #expect(plan.strategy == .merge)
        #expect(!plan.turnsSyncOff)

        let ambiguous = Data("Date,Drug,Dose\n03/04/2024 10:00,Caffeine,100 mg\n".utf8)
        await #expect(throws: ShortcutJournalImport.Failure.sheetNeedsReview) {
            _ = try await ShortcutJournalImport.plan(ambiguous, kind: .spreadsheet, strategy: .merge)
        }
        await #expect(throws: ShortcutJournalImport.Failure.noColumns) {
            _ = try await ShortcutJournalImport.plan(Data("Caffeine\n".utf8), kind: .spreadsheet, strategy: .merge)
        }
    }

    @Test
    func `The answer counts entries added, entries already there and entries skipped`() {
        #expect(ShortcutJournalImport.report(entries: 42, alreadyInJournal: 3, skipped: 0) == "Imported 42 entries, 3 already in your journal.")
        #expect(ShortcutJournalImport.report(entries: 1, alreadyInJournal: 0, skipped: 0) == "Imported 1 entry.")
        #expect(
            ShortcutJournalImport.report(entries: 0, alreadyInJournal: 2, skipped: 0)
                == "No new entries imported. 2 duplicate doses already in your journal.",
        )
        #expect(ShortcutJournalImport.report(entries: 0, alreadyInJournal: 0, skipped: 0) == "No new entries found in this file.")
        #expect(
            ShortcutJournalImport.report(entries: 5, alreadyInJournal: 0, skipped: 2)
                == "Imported 5 entries. Skipped 2 entries Piru couldn't read.",
        )
    }

    @Test
    func `An import's summary is answered in entries, notes counted with doses`() {
        var summary = ImportSummary()
        summary.customSubstancesImported = 2
        #expect(ShortcutJournalImport.report(for: summary) == "Imported 2 custom substances.")
        summary.dosesImported = 3
        summary.notesImported = 1
        summary.duplicatesSkipped = 4
        summary.invalidSkipped = 1
        #expect(
            ShortcutJournalImport.report(for: summary)
                == "Imported 4 entries, 4 already in your journal. Skipped 1 entry Piru couldn't read.",
        )
    }

    @Test
    func `Each export format is the exporter Devices & Backup runs, under a dated name`() {
        #expect(JournalExportIntentFormat.allCases == [.piruBackup, .psychonautWiki, .spreadsheet])
        #expect(JournalExportIntentFormat.piruBackup.exportFormat == .piru)
        #expect(JournalExportIntentFormat.psychonautWiki.exportFormat == .psyLog)
        #expect(JournalExportIntentFormat.spreadsheet.exportFormat == .spreadsheet)
        #expect(JournalExportIntentFormat.spreadsheet.exportFormat.contentType == .commaSeparatedText)
        #expect(JournalExportIntentFormat.psychonautWiki.exportFormat.contentType == .json)
        let stem = DataExportImport.exportFilename
        #expect(JournalExportIntentFormat.piruBackup.filename(stem: stem) == "\(stem).json")
        #expect(JournalExportIntentFormat.psychonautWiki.filename(stem: stem) == "\(stem).json")
        #expect(JournalExportIntentFormat.spreadsheet.filename(stem: stem) == "\(stem).csv")
    }
}
