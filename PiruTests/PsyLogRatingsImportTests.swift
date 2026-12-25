import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("DataExportImport — PsychonautWiki Shulgin ratings")
@MainActor
struct PsyLogRatingsImportTests {
    private struct TestStore {
        let container: ModelContainer
        let context: ModelContext
    }

    private func makeStore() throws -> TestStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        return TestStore(container: container, context: ModelContext(container))
    }

    @Test
    func `PsychonautWiki timed and overall Shulgin ratings import into session notes and re-import idempotently`() throws {
        let store = try makeStore()
        let context = store.context
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "customUnits": [],
          "tags": [],
          "experiences": [
            {
              "title": "Forest Walk",
              "isFavorite": false,
              "creationDate": 1711200000000,
              "sortDate": 1711200000000,
              "text": "Clear afternoon in the woods.",
              "location": null,
              "timedNotes": [
                {
                  "creationDate": 1711207200000,
                  "time": 1711207200000,
                  "note": "Colors feel vivid",
                  "color": "BLUE",
                  "isPartOfTimeline": true
                }
              ],
              "ratings": [
                { "creationDate": 1711201800000, "time": 1711201800000, "option": "MINUS" },
                { "creationDate": 1711203600000, "time": 1711203600000, "option": "PLUS_MINUS" },
                { "creationDate": 1711205400000, "time": 1711205400000, "option": "PLUS" },
                { "creationDate": 1711207200000, "time": 1711207200000, "option": "TWO_PLUS" },
                { "creationDate": 1711210800000, "time": 1711210800000, "option": "THREE_PLUS" },
                { "creationDate": 1711214400000, "time": 1711214400000, "option": "FOUR_PLUS" },
                { "creationDate": 1711220000000, "time": null, "option": "THREE_PLUS" }
              ],
              "ingestions": [
                {
                  "substanceName": "LSD",
                  "customUnitId": null,
                  "dose": 100,
                  "time": 1711200000000,
                  "endTime": null,
                  "administrationRoute": "SUBLINGUAL",
                  "notes": "",
                  "units": "µg",
                  "consumerName": null,
                  "isDoseAnEstimate": false,
                  "estimatedDoseStandardDeviation": null,
                  "isHiddenInTimeline": false,
                  "isUnconfirmed": false
                }
              ]
            }
          ]
        }
        """

        let first = try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        #expect(first.dosesImported == 1)
        // 1 timed note + 4 standalone timed ratings (TWO_PLUS merges into timed note at 1711207200000; MINUS skipped) + 1 overall rating on summary
        #expect(first.notesImported == 6)

        let session = try #require(try context.fetch(FetchDescriptor<Session>()).first)
        let summary = try #require(SessionNoteService.summaryNote(of: session))
        #expect(summary.text == "Clear afternoon in the woods.")
        #expect(summary.shulgin == 3)

        let observations = session.orderedNotes.filter { $0.kind != .summary }
        #expect(observations.count == 5)
        #expect(observations.map(\.shulgin) == [0, 1, 2, 3, 4])
        #expect(observations.map(\.timestamp.msSince1970) == [
            1_711_203_600_000,
            1_711_205_400_000,
            1_711_207_200_000,
            1_711_210_800_000,
            1_711_214_400_000,
        ])
        let merged = try #require(observations.first { $0.timestamp.msSince1970 == 1_711_207_200_000 })
        #expect(merged.text == "Colors feel vivid")
        #expect(merged.shulgin == 2)

        // Re-importing the exact same file adds nothing.
        let second = try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        #expect(second.isEmpty)
        #expect(second.duplicatesSkipped == 1)
        #expect(session.orderedNotes.count == 6)
    }

    @Test
    func `Overall Shulgin rating imports onto a note when experience has no summary text`() throws {
        let store = try makeStore()
        let context = store.context
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "customUnits": [],
          "tags": [],
          "experiences": [
            {
              "title": "Quiet Evening",
              "creationDate": 1711200000000,
              "sortDate": 1711200000000,
              "text": "",
              "timedNotes": [],
              "ratings": [
                { "creationDate": 1711209000000, "time": null, "option": "TWO_PLUS" }
              ],
              "ingestions": [
                {
                  "substanceName": "Psilocybin mushrooms",
                  "dose": 2,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "notes": "",
                  "units": "g"
                }
              ]
            }
          ]
        }
        """

        let first = try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        #expect(first.notesImported == 1)
        let session = try #require(try context.fetch(FetchDescriptor<Session>()).first)
        let notes = session.orderedNotes
        #expect(notes.count == 1)
        #expect(notes.first?.shulgin == 2)
        #expect(notes.first?.timestamp == Date(ms: 1_711_209_000_000))

        let second = try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        #expect(second.isEmpty)
        #expect(session.orderedNotes.count == 1)
    }

    @Test
    func `PsyLog export and re-import round-trips timed and summary Shulgin ratings`() throws {
        let sourceStore = try makeStore()
        let source = sourceStore.context
        let start = Date(timeIntervalSince1970: 1_711_200_000)
        let session = Session(startDate: start, title: "Round Trip", note: "Overall reflection.")
        source.insert(session)
        let dose = DoseEntry(substance: "2C-B", amount: 20, unit: "mg", route: .oral, timestamp: start)
        dose.session = session
        source.insert(dose)

        let summary = SessionNoteService.ensureSummaryNote(for: session)
        summary?.shulgin = 3
        SessionNoteService.add(to: session, timestamp: start.addingTimeInterval(1_800), text: "", shulgin: 1)
        SessionNoteService.add(to: session, timestamp: start.addingTimeInterval(5_400), text: "Peak music", shulgin: 3)
        try source.save()

        let exported = try DataExportImport.exportJSON(format: .psyLog, context: source)
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let experiences = try #require(jsonObject["experiences"] as? [[String: Any]])
        let rawRatings = try #require(experiences.first?["ratings"] as? [[String: Any]])
        #expect(rawRatings.count == 3)
        let overall = try #require(rawRatings.first { $0["time"] is NSNull })
        #expect(overall["option"] as? String == "THREE_PLUS")
        let timedRatings = rawRatings.filter { !($0["time"] is NSNull) }
        #expect(timedRatings.map { $0["option"] as? String } == ["PLUS", "THREE_PLUS"])

        // Pure Shulgin rating note stays out of timedNotes; text+rating note exports to both.
        let rawTimedNotes = try #require(experiences.first?["timedNotes"] as? [[String: Any]])
        #expect(rawTimedNotes.count == 1)
        #expect(rawTimedNotes.first?["note"] as? String == "[+++] Peak music")

        let targetStore = try makeStore()
        let target = targetStore.context
        try DataExportImport.importJSON(data: exported, context: target)

        let restored = try #require(try target.fetch(FetchDescriptor<Session>()).first)
        #expect(SessionNoteService.summaryNote(of: restored)?.shulgin == 3)
        let restoredObs = restored.orderedNotes.filter { $0.kind != .summary }
        #expect(restoredObs.count == 2)
        #expect(restoredObs[0].text.isEmpty)
        #expect(restoredObs[0].shulgin == 1)
        #expect(restoredObs[0].timestamp == start.addingTimeInterval(1_800))
        #expect(restoredObs[1].text == "[+++] Peak music")
        #expect(restoredObs[1].shulgin == 3)
        #expect(restoredObs[1].timestamp == start.addingTimeInterval(5_400))
    }
}
