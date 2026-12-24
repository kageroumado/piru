import Foundation
import SwiftData
import Testing
@testable import Piru

/// The file shape PsychonautWiki Journal 18 writes and reads. PW 18 rejects a
/// file in its older shape as "Legacy Data Is Not Compatible", so the export is
/// pinned to it here, and its files import.
@Suite("DataExportImport — PsychonautWiki 18")
@MainActor
struct PsychonautWiki18FormatTests {
    private func makeTestContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
    }

    /// The container stays bound while the store opens its context: SwiftData
    /// traps on a context whose container is already gone.
    private func makeIsolatedCustomStore() throws -> CustomSubstanceStore {
        let container = try makeTestContainer()
        return CustomSubstanceStore.forTesting(context: container.mainContext)
    }

    /// PsychonautWiki decodes every color strictly against its `SubstanceColor`
    /// raw values, so one name outside them makes it reject the whole file.
    @Test
    func `PsyLog export writes only colors PsychonautWiki knows`() throws {
        let psychonautWikiColors: Set = [
            "BLUE", "BROWN", "CYAN", "GREEN", "INDIGO", "MINT", "ORANGE", "PINK", "PURPLE", "RED", "TEAL",
            "YELLOW", "FIRE_ENGINE_RED", "CORAL", "TOMATO", "CINNABAR", "RUST", "ORANGE_RED", "AUBURN",
            "SADDLE_BROWN", "DARK_ORANGE", "DARK_GOLD", "KHAKI", "BRONZE", "GOLD", "OLIVE", "OLIVE_DRAB",
            "DARK_OLIVE_GREEN", "MOSS_GREEN", "LIME_GREEN", "LIME", "FOREST_GREEN", "SEA_GREEN", "JUNGLE_GREEN",
            "LIGHT_SEA_GREEN", "DARK_TURQUOISE", "DODGER_BLUE", "ROYAL_BLUE", "DEEP_LAVENDER", "BLUE_VIOLET",
            "DARK_VIOLET", "HELIOTROPE", "BYZANTIUM", "MAGENTA", "DARK_MAGENTA", "FUCHSIA", "DEEP_PINK",
            "GRAYISH_MAGENTA", "HOT_PINK", "JAZZBERRY_JAM", "MAROON",
        ]
        #expect(Set(PsyLogColorMap.nameToHex.keys).isSubset(of: psychonautWikiColors))

        let note = try JSONEncoder().encode(PsyLogTimedNote(time: 1_735_732_800_000, note: "Peak"))
        let noteJSON = try #require(try JSONSerialization.jsonObject(with: note) as? [String: Any])
        #expect(try psychonautWikiColors.contains(#require(noteJSON["color"] as? String)))
    }

    /// A PsychonautWiki 18 custom substance is a custom unit its doses name by
    /// id; it imports as a Piru custom substance and its doses keep its name.
    @Test
    func `PW 18 custom units import as custom substances`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let json = """
        {
          "substanceCompanions": [], "tags": [], "exportSource": "iOS Journal 18.2",
          "customUnits": [
            { "id": -345666936, "name": "ZZ Test Custom", "unit": "mg", "unitPlural": "plural form test",
              "note": "Notes about the substance", "color": "YELLOW", "tags": [], "primaryTagID": null,
              "halfToleranceInDays": 2, "zeroToleranceInDays": 6, "roaInfos": [], "doseComponents": [],
              "isArchived": false, "isHiddenInTimeline": false, "creationDate": 1797136711000,
              "areTimelinesOfSubcomponentsShown": false, "areTolerancesOfSubcomponentsShown": false }
          ],
          "experiences": [
            {
              "timedNotes": [], "text": "", "creationDate": 1797133351000, "isFavorite": false, "ratings": [],
              "sortDate": 1797133350000, "title": "Dec 13, 2026", "location": null,
              "ingestions": [
                { "customUnitId": -345666936, "substanceName": null, "estimatedDoseStandardDeviation": null,
                  "consumerName": null, "creationDate": 1797136719000, "isUnconfirmed": false,
                  "isHiddenInTimeline": false, "stomachFullness": "EMPTY", "endTime": null, "time": 1797136717000,
                  "dose": 10, "administrationRoute": "INSUFFLATED", "isDoseAnEstimate": false, "units": "mg",
                  "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context, customStore: store)

        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "ZZ Test Custom")
        let custom = try #require(store.all.first)
        #expect(custom.name == "ZZ Test Custom")
        #expect(custom.notes == "Notes about the substance")
        #expect(custom.defaultRoute == .insufflation)
    }

    /// A PsychonautWiki 18 export, shaped like the file the 18.2 app writes:
    /// tags on the file and its companions, and confirmation flags on doses.
    @Test
    func `PW 18 import brings in doses and the experience location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "substanceCompanions": [
            { "tags": [], "isHiddenInTimeline": false, "substanceName": "2C-B", "color": "ORANGE" }
          ],
          "customUnits": [],
          "tags": [],
          "exportSource": "iOS Journal 18.2",
          "experiences": [
            {
              "timedNotes": [], "text": "", "creationDate": 1794758006000, "isFavorite": false, "ratings": [],
              "sortDate": 1794757950000, "title": "Custom Title",
              "location": { "name": "New York", "longitude": -74.007205, "latitude": 40.7129822 },
              "ingestions": [
                { "customUnitId": null, "estimatedDoseStandardDeviation": null, "consumerName": null,
                  "creationDate": 1794758036000, "isUnconfirmed": false, "isHiddenInTimeline": false,
                  "stomachFullness": "HALFFULL", "endTime": 1794759815000, "time": 1794758015000, "dose": 25,
                  "administrationRoute": "ORAL", "isDoseAnEstimate": false, "substanceName": "2C-B",
                  "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)

        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "2C-B")
        #expect(entry.amount == 25)
        #expect(entry.locationName == "New York")
        #expect(entry.endTime == Date(timeIntervalSince1970: 1_794_759_815))
        #expect(entry.consumptionDurationMinutes == 30)
        let session = try #require(try context.fetch(FetchDescriptor<Session>()).first { $0.title == "Custom Title" })
        #expect(session.orderedDoses.count == 1)
    }

    /// PW 18 encodes duration doses with `"endTime": <epoch ms>` and bolus doses
    /// with `"endTime": null`; both round-trip cleanly through export and import.
    @Test
    func `PW 18 duration endTime round-trips and encodes null for bolus`() throws {
        let sourceContainer = try makeTestContainer()
        let source = ModelContext(sourceContainer)
        let tStart = Date(timeIntervalSince1970: 1_798_080_010)
        let tEnd = Date(timeIntervalSince1970: 1_798_081_810)
        let session = Session(startDate: tStart, title: "Dec 24, 2026")
        source.insert(session)

        let overTime = DoseEntry(
            substance: "Amphetamine", amount: 70, unit: "mg", route: .oral,
            timestamp: tStart, endTime: tEnd,
        )
        overTime.session = session
        source.insert(overTime)

        let bolus = DoseEntry(
            substance: "Caffeine", amount: 160, unit: "mg", route: .oral,
            timestamp: tStart.addingTimeInterval(3_600),
        )
        bolus.session = session
        source.insert(bolus)
        try source.save()

        let exported = try DataExportImport.exportJSON(format: .psyLog, context: source)
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let experiences = try #require(jsonObject["experiences"] as? [[String: Any]])
        let ingestions = try #require(experiences.first?["ingestions"] as? [[String: Any]])
        #expect(ingestions.count == 2)

        let ampJSON = try #require(ingestions.first { ($0["substanceName"] as? String) == "Amphetamine" })
        let ampTime = try #require(ampJSON["time"] as? NSNumber)
        let ampEnd = try #require(ampJSON["endTime"] as? NSNumber)
        #expect(ampTime.int64Value == 1_798_080_010_000)
        #expect(ampEnd.int64Value == 1_798_081_810_000)

        let cafJSON = try #require(ingestions.first { ($0["substanceName"] as? String) == "Caffeine" })
        #expect(cafJSON.keys.contains("endTime"))
        #expect(cafJSON["endTime"] is NSNull)

        let targetContainer = try makeTestContainer()
        let target = ModelContext(targetContainer)
        try DataExportImport.importJSON(data: exported, context: target)

        let imported = try target.fetch(FetchDescriptor<DoseEntry>())
        let importedAmp = try #require(imported.first { $0.substance == "Amphetamine" })
        #expect(importedAmp.timestamp == tStart)
        #expect(importedAmp.endTime == tEnd)
        #expect(importedAmp.consumptionDurationMinutes == 30)

        let importedCaf = try #require(imported.first { $0.substance == "Caffeine" })
        #expect(importedCaf.endTime == nil)
        #expect(importedCaf.consumptionDurationMinutes == nil)
    }

    /// Invalid `endTime <= time` is discarded on import, and re-importing a
    /// duplicate entry backfills `endTime` when the stored copy lacks one.
    @Test
    func `PW 18 import clamps invalid endTime and backfills duplicate`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let badEndJSON = """
        {
          "substanceCompanions": [], "customUnits": [], "tags": [], "exportSource": "iOS Journal 18.2",
          "experiences": [{
            "timedNotes": [], "text": "", "creationDate": 1798080010000, "isFavorite": false,
            "ratings": [], "sortDate": 1798080010000, "title": "Dec 24, 2026", "location": null,
            "ingestions": [{
              "customUnitId": null, "estimatedDoseStandardDeviation": null, "consumerName": null,
              "creationDate": 1798080010000, "isUnconfirmed": false, "isHiddenInTimeline": false,
              "stomachFullness": null, "endTime": 1798080010000, "time": 1798080010000, "dose": 70,
              "administrationRoute": "ORAL", "isDoseAnEstimate": false, "substanceName": "Amphetamine",
              "units": "mg", "notes": ""
            }]
          }]
        }
        """
        try DataExportImport.importJSON(data: Data(badEndJSON.utf8), context: context)
        let firstPass = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(firstPass.endTime == nil)

        let validEndJSON = badEndJSON.replacingOccurrences(
            of: "\"endTime\": 1798080010000",
            with: "\"endTime\": 1798081810000",
        )
        try DataExportImport.importJSON(data: Data(validEndJSON.utf8), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.endTime == Date(timeIntervalSince1970: 1_798_081_810))
    }
}
