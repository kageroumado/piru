import Foundation
import SwiftData
import Testing
@testable import Piru

@MainActor
@Suite("ImportSummary & per-app export guides (F303)")
struct ImportSummaryTests {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
    }

    @Test
    func `Piru-native import returns exact counts, date range, and duplicate skips on re-import`() throws {
        let sourceContainer = try makeContainer()
        let sourceContext = ModelContext(sourceContainer)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_735_000_000)
        let session = Session(startDate: t1, title: "Morning")
        sourceContext.insert(session)
        let d1 = DoseEntry(substance: "Caffeine", amount: 100, unit: "mg", route: .oral, timestamp: t1)
        d1.session = session
        let d2 = DoseEntry(substance: "L-Theanine", amount: 200, unit: "mg", route: .oral, timestamp: t2)
        d2.session = session
        sourceContext.insert(d1)
        sourceContext.insert(d2)
        sourceContext.insert(SessionNote(timestamp: t1.addingTimeInterval(600), text: "Calm focus", session: session))
        sourceContext.insert(DailyDoseItem(substance: "Magnesium", amount: 300, unit: "mg", route: .oral, sortOrder: 0))
        try sourceContext.save()

        let data = try DataExportImport.exportJSON(format: .piru, context: sourceContext)

        let destContainer = try makeContainer()
        let destContext = ModelContext(destContainer)
        let customs = CustomSubstanceStore.forTesting(context: destContext)

        let first = try DataExportImport.importJSON(data: data, context: destContext, customStore: customs)
        #expect(first.dosesImported == 2)
        #expect(first.distinctSubstances == 2)
        #expect(first.notesImported >= 1)
        #expect(first.dailyMedsImported == 1)
        #expect(first.duplicatesSkipped == 0)
        #expect(first.invalidSkipped == 0)
        #expect(first.earliestDate != nil)
        #expect(first.latestDate != nil)
        #expect(first.dateRangeText != nil)
        #expect(first.formattedMessage().contains("2 doses"))

        // Re-importing the exact same file skips both doses as duplicates with a clear reason.
        let second = try DataExportImport.importJSON(data: data, context: destContext, customStore: customs)
        #expect(second.dosesImported == 0)
        #expect(second.duplicatesSkipped == 2)
        #expect(second.totalSkipped == 2)
        #expect(!second.skippedReasons.isEmpty)
        #expect(second.formattedMessage().contains("2 duplicate doses"))
    }

    @Test
    func `PsychonautWiki import reports imported doses, invalid rows, and duplicate skips`() throws {
        let json = Data("""
        {
          "experiences": [{
            "title": "Evening",
            "text": "Test note",
            "creationDate": 1700000000000,
            "sortDate": 1700000000000,
            "ingestions": [
              { "substanceName": "Caffeine", "dose": 90, "time": 1700000000000, "administrationRoute": "ORAL", "units": "mg", "notes": "" },
              { "substanceName": "Caffeine", "dose": 0, "time": 1700003600000, "administrationRoute": "ORAL", "units": "mg", "notes": "" },
              { "dose": 50, "time": 1700007200000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
            ],
            "timedNotes": [
              { "time": 1700001800000, "note": "Alert" }
            ]
          }]
        }
        """.utf8)

        let container = try makeContainer()
        let context = ModelContext(container)
        let customs = CustomSubstanceStore.forTesting(context: context)

        let summary = try DataExportImport.importJSON(data: json, context: context, customStore: customs)
        #expect(summary.dosesImported == 1)
        #expect(summary.distinctSubstances == 1)
        #expect(summary.notesImported == 1)
        #expect(summary.invalidSkipped == 2)
        #expect(summary.duplicatesSkipped == 0)
        #expect(summary.skippedReasons.count == 1)

        let reimport = try DataExportImport.importJSON(data: json, context: context, customStore: customs)
        #expect(reimport.dosesImported == 0)
        #expect(reimport.duplicatesSkipped == 1)
        #expect(reimport.invalidSkipped == 2)
        #expect(reimport.totalSkipped == 3)
        #expect(reimport.skippedReasons.count == 2)
    }

    @Test
    func `DrugsPRO import counts imported doses, duplicates, and zero-dose skips`() throws {
        let json = Data("""
        {
          "v": 1,
          "e": [{
            "date": "2026-10-12",
            "title": "Focus",
            "description": "",
            "substance": "Caffeine",
            "substances": [
              { "name": "Caffeine", "doseMult": 100, "minutesAhead": 0, "timeHHMM": "09:00", "roaName": "Oral", "tag": "", "goal": "" },
              { "name": "Caffeine", "doseMult": 0, "minutesAhead": 30, "timeHHMM": "09:30", "roaName": "Oral", "tag": "", "goal": "" }
            ]
          }],
          "u": [
            { "dateISO": "2026-10-12", "name": "Caffeine", "dose": "100 mg", "roa": "Oral" }
          ]
        }
        """.utf8)

        let container = try makeContainer()
        let context = ModelContext(container)
        let customs = CustomSubstanceStore.forTesting(context: context)

        let first = try DataExportImport.importJSON(data: json, context: context, customStore: customs)
        #expect(first.dosesImported == 1)
        #expect(first.distinctSubstances == 1)
        #expect(first.invalidSkipped == 1)
        #expect(first.duplicatesSkipped == 0)

        let second = try DataExportImport.importJSON(data: json, context: context, customStore: customs)
        #expect(second.dosesImported == 0)
        #expect(second.duplicatesSkipped == 1)
        #expect(second.invalidSkipped == 1)
    }

    @Test
    func `ImportSummary merge combines counts, date bounds, and distinct substances`() {
        let d1 = Date(timeIntervalSince1970: 1_650_000_000)
        let d2 = Date(timeIntervalSince1970: 1_750_000_000)
        var a = ImportSummary()
        a.recordDose(substance: "Caffeine", timestamp: d1)
        a.duplicatesSkipped = 1

        var b = ImportSummary()
        b.recordDose(substance: "Caffeine", timestamp: d2)
        b.recordDose(substance: "Sertraline", timestamp: d2)
        b.duplicatesSkipped = 2
        b.notesImported = 3

        a.merge(b)
        #expect(a.dosesImported == 3)
        #expect(a.distinctSubstances == 2)
        #expect(a.notesImported == 3)
        #expect(a.duplicatesSkipped == 3)
        #expect(a.earliestDate == d1)
        #expect(a.latestDate == d2)
        #expect(a.skippedReasons.count == 1)
    }

    @Test
    func `ImportSource supplies export steps for PsychonautWiki, Bearable, Apple Health, and other formats`() {
        let required: [ImportSource] = [.psychonautWiki, .psyLog, .drugsPRO, .bearable, .appleHealth, .piruBackup, .otherFile]
        for source in required {
            #expect(!source.steps.isEmpty, "Missing export steps for \(source.rawValue)")
            #expect(ImportSource.fileGuideSources.contains(source))
        }
        #expect(ImportSource.psychonautWiki.expectedFilenameHint != nil)
        #expect(ImportSource.bearable.expectedFilenameHint?.hasSuffix(".csv") == true)
    }
}
