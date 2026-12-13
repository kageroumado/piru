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
        let session = try #require(try context.fetch(FetchDescriptor<Session>()).first { $0.title == "Custom Title" })
        #expect(session.orderedDoses.count == 1)
    }
}
