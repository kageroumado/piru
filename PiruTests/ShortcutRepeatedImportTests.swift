import Foundation
import SwiftData
import Testing
@testable import Piru

/// Import Into Piru run on the same file every day: each run after the first
/// adds nothing, whatever the file's format. Each file goes through the
/// shortcut's own reading of it (``ShortcutJournalImport/plan(_:kind:strategy:)``)
/// and the merge it runs.
@MainActor
@Suite("Shortcuts — the same file imported twice")
struct ShortcutRepeatedImportTests {
    /// A store and the custom substances kept in it. A `ModelContext` holds its
    /// container weakly, so the journal carries both for the test's duration.
    private struct Journal {
        let container: ModelContainer
        let context: ModelContext
        let customs: CustomSubstanceStore
    }

    private func makeJournal() throws -> Journal {
        let container = try ModelContainer(
            for: Schema(PiruSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        )
        return Journal(container: container, context: container.mainContext, customs: .forTesting(context: container.mainContext))
    }

    /// What one journal holds, as counts.
    private struct Counts: Equatable {
        let doses: Int
        let sessions: Int
        let notes: Int
        let customs: Int
    }

    private func counts(_ journal: Journal) throws -> Counts {
        try Counts(
            doses: journal.context.fetchCount(FetchDescriptor<DoseEntry>()),
            sessions: journal.context.fetchCount(FetchDescriptor<Session>()),
            notes: journal.context.fetchCount(FetchDescriptor<SessionNote>()),
            customs: journal.customs.all.count,
        )
    }

    /// The shortcut's merge of a JSON file into `journal`.
    private func merge(_ data: Data, named filename: String, into journal: Journal) async throws -> ImportSummary {
        let plan = try await ShortcutJournalImport.plan(data, kind: .init(filename: filename, data: data), strategy: .merge)
        guard case let .journal(plaintext, sealedWithOwnKey) = plan.payload else {
            Issue.record("A JSON file was read as a sheet")
            return ImportSummary()
        }
        return try BackupRestore.apply(
            journal: plaintext, strategy: plan.strategy, context: journal.context, customStore: journal.customs,
            sealedWithOwnKey: sealedWithOwnKey,
        )
    }

    @Test
    func `A PsychonautWiki file imported again adds no dose, session, note or custom substance`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let journal = try makeJournal()
        let file = Data("""
        {
          "substanceCompanions": [], "tags": [], "exportSource": "iOS Journal 18.2",
          "customUnits": [
            { "id": -345666936, "name": "ZZ Repeat Custom", "unit": "mg", "unitPlural": "mg",
              "note": "", "color": "YELLOW", "tags": [], "primaryTagID": null,
              "halfToleranceInDays": 2, "zeroToleranceInDays": 6, "roaInfos": [], "doseComponents": [],
              "isArchived": false, "isHiddenInTimeline": false, "creationDate": 1797136711000,
              "areTimelinesOfSubcomponentsShown": false, "areTolerancesOfSubcomponentsShown": false }
          ],
          "experiences": [
            {
              "timedNotes": [
                { "creationDate": 1797137000000, "time": 1797137000000, "note": "Felt it", "color": "BLUE",
                  "isPartOfTimeline": true }
              ],
              "text": "Quiet night", "creationDate": 1797133351000, "isFavorite": false, "ratings": [],
              "sortDate": 1797133350000, "title": "Dec 13, 2026", "location": null,
              "ingestions": [
                { "customUnitId": -345666936, "substanceName": null, "estimatedDoseStandardDeviation": null,
                  "consumerName": null, "creationDate": 1797136719000, "isUnconfirmed": false,
                  "isHiddenInTimeline": false, "stomachFullness": "EMPTY", "endTime": null, "time": 1797136717000,
                  "dose": 10, "administrationRoute": "INSUFFLATED", "isDoseAnEstimate": false, "units": "mg",
                  "notes": "" },
                { "customUnitId": null, "substanceName": "Caffeine", "estimatedDoseStandardDeviation": null,
                  "consumerName": null, "creationDate": 1797136800000, "isUnconfirmed": false,
                  "isHiddenInTimeline": false, "stomachFullness": null, "endTime": null, "time": 1797136800000,
                  "dose": 100, "administrationRoute": "ORAL", "isDoseAnEstimate": false, "units": "mg",
                  "notes": "With coffee" }
              ]
            }
          ]
        }
        """.utf8)

        let first = try await merge(file, named: "Journal.json", into: journal)
        let afterFirst = try counts(journal)
        #expect(first.dosesImported == 2)
        #expect(afterFirst.doses == 2)
        #expect(afterFirst.sessions == 1)
        #expect(afterFirst.customs == 1)

        let second = try await merge(file, named: "Journal.json", into: journal)
        #expect(try counts(journal) == afterFirst)
        #expect(second.dosesImported == 0)
        #expect(second.notesImported == 0)
        #expect(second.customSubstancesImported == 0)
        #expect(second.duplicatesSkipped == 2)
    }

    @Test
    func `A Piru export imported twice into another journal adds it once`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let source = try makeJournal()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let session = Session(startDate: start, title: "Repeat night", note: "Summary")
        source.context.insert(session)
        for (index, name) in ["Caffeine", "ZZRepeatNotInLibrary"].enumerated() {
            let dose = DoseEntry(substance: name, amount: 100, unit: "mg", route: .oral, timestamp: start.addingTimeInterval(Double(index) * 600))
            dose.session = session
            source.context.insert(dose)
        }
        SessionNoteService.add(to: session, timestamp: start.addingTimeInterval(900), text: "Halfway")
        SessionNoteService.ensureSummaryNote(for: session)
        try source.context.save()
        let exported = try DataExportImport.exportJSON(format: .piru, context: source.context, customStore: source.customs)
        // The test process's own settings stay out of the file, so importing it touches none.
        var json = try #require(try JSONSerialization.jsonObject(with: exported) as? [String: Any])
        json["settings"] = nil
        let file = try JSONSerialization.data(withJSONObject: json)

        let target = try makeJournal()
        let first = try await merge(file, named: "Piru.json", into: target)
        let afterFirst = try counts(target)
        #expect(first.dosesImported == 2)
        #expect(try counts(source) == afterFirst)

        let second = try await merge(file, named: "Piru.json", into: target)
        #expect(try counts(target) == afterFirst)
        #expect(second.dosesImported == 0)
        #expect(second.notesImported == 0)
    }

    @Test
    func `A sheet imported again adds no dose`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let journal = try makeJournal()
        let sheet = Data("""
        Date,Substance,Dose,Notes
        2026-04-03T10:00:00+00:00,Caffeine,100 mg,Morning
        2026-04-03T15:00:00+00:00,Caffeine,50 mg,
        """.utf8)

        func merge() async throws -> DataExportImport.SpreadsheetImportOutcome {
            let plan = try await ShortcutJournalImport.plan(sheet, kind: .init(filename: "doses.csv", data: sheet), strategy: .merge)
            guard case let .spreadsheet(conversion) = plan.payload else {
                Issue.record("A sheet was read as JSON")
                return try DataExportImport.importSpreadsheet([], context: journal.context)
            }
            return try DataExportImport.importSpreadsheet(conversion.drafts, context: journal.context)
        }

        #expect(try await merge().imported == 2)
        let afterFirst = try counts(journal)
        let second = try await merge()
        #expect(try counts(journal) == afterFirst)
        #expect(second.imported == 0)
        #expect(second.duplicates == 2)
    }
}
