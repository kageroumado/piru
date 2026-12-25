import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("DataExportImport — PsychonautWiki 18 custom unit components")
@MainActor
struct PsyLogCustomUnitComponentsTests {
    private struct TestEnv {
        let container: ModelContainer
        let context: ModelContext
        let customStore: CustomSubstanceStore
    }

    private func makeEnv() throws -> TestEnv {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
        let context = ModelContext(container)
        let customStore = CustomSubstanceStore.forTesting(context: container.mainContext)
        return TestEnv(container: container, context: context, customStore: customStore)
    }

    @Test
    func `Single-component PW 18 custom unit maps doses to real substance and registers both product and custom unit preset`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "tags": [],
          "customUnits": [
            {
              "id": 501,
              "name": "Lager 5% (330 mL)",
              "unit": "can",
              "color": "YELLOW",
              "note": "Standard 330 mL can",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "substanceName": "Alcohol", "dose": 13, "unit": "g", "isEstimate": false }
              ]
            }
          ],
          "experiences": [
            {
              "title": "Dinner",
              "creationDate": 1711200000000,
              "sortDate": 1711200000000,
              "text": "",
              "ratings": [],
              "timedNotes": [],
              "ingestions": [
                {
                  "substanceName": null,
                  "customUnitId": 501,
                  "dose": 2,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "units": "can",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """

        let first = try DataExportImport.importJSON(data: Data(json.utf8), context: env.context, customStore: env.customStore)
        #expect(first.dosesImported == 1)
        #expect(first.customSubstancesImported == 1)

        let doses = try env.context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.count == 1)
        let entry = try #require(doses.first)
        #expect(entry.substance == "Alcohol")
        #expect(abs(entry.amount - 26) < 0.001)
        #expect(entry.unit == "g")
        #expect(entry.combinationName == "Lager 5% (330 mL)")

        let product = try #require(env.customStore.first(whereName: "Lager 5% (330 mL)"))
        #expect(product.isCombination)
        #expect(product.unit == "can")
        #expect(product.notes == "Standard 330 mL can")
        #expect(product.components == [
            CombinationComponent(substance: "Alcohol", amountPerUnit: 13, unit: "g", route: .oral),
        ])

        let presets = try env.context.fetch(FetchDescriptor<CustomUnitPreset>())
        #expect(presets.count == 1)
        let preset = try #require(presets.first)
        #expect(preset.substanceName == "alcohol")
        #expect(preset.label == "Lager 5% (330 mL)")
        #expect(preset.amountPerUnit == 13)
        #expect(preset.unit == "g")

        // Re-importing the same file is idempotent.
        let second = try DataExportImport.importJSON(data: Data(json.utf8), context: env.context, customStore: env.customStore)
        #expect(second.isEmpty)
        #expect(env.customStore.all.count == 1)
        #expect(try env.context.fetchCount(FetchDescriptor<CustomUnitPreset>()) == 1)
    }

    @Test
    func `Multi-component and liquid PW 18 custom units preserve component mappings, routes, and volume metadata`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "tags": [],
          "customUnits": [
            {
              "id": 601,
              "name": "Co-codamol 30/500",
              "unit": "tablet",
              "color": "BLUE",
              "note": "Prescription tablets",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "substanceName": "Paracetamol", "dose": 500, "unit": "mg", "administrationRoute": "ORAL" },
                { "substanceName": "Codeine", "dose": 30, "unit": "mg", "administrationRoute": "ORAL" }
              ]
            },
            {
              "id": 602,
              "name": "Ketamine Nasal Solution",
              "unit": "mL",
              "color": "PURPLE",
              "note": "100 mg/mL spray",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "substanceName": "Ketamine", "dose": 100, "unit": "mg", "administrationRoute": "INSUFFLATED" }
              ]
            }
          ],
          "experiences": [
            {
              "title": "Combined",
              "creationDate": 1711200000000,
              "sortDate": 1711200000000,
              "text": "",
              "ratings": [],
              "timedNotes": [],
              "ingestions": [
                {
                  "substanceName": null,
                  "customUnitId": 601,
                  "dose": 2,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "units": "tablet",
                  "notes": ""
                },
                {
                  "substanceName": null,
                  "customUnitId": 602,
                  "dose": 0.25,
                  "time": 1711203600000,
                  "administrationRoute": "INSUFFLATED",
                  "units": "mL",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """

        try DataExportImport.importJSON(data: Data(json.utf8), context: env.context, customStore: env.customStore)

        let doses = try env.context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.count == 3)

        let codeine = try #require(doses.first { $0.substance == "Codeine" })
        #expect(abs(codeine.amount - 60) < 0.001)
        #expect(codeine.combinationName == "Co-codamol 30/500")
        #expect(codeine.volumeML == nil)

        let ketamine = try #require(doses.first { $0.substance == "Ketamine" })
        #expect(abs(ketamine.amount - 25) < 0.001)
        #expect(ketamine.route == .insufflation)
        #expect(ketamine.combinationName == "Ketamine Nasal Solution")
        #expect(ketamine.volumeML == 0.25)
        #expect(ketamine.abv == 100)

        let cocodamol = try #require(env.customStore.first(whereName: "Co-codamol 30/500"))
        #expect(cocodamol.isCombination)
        #expect(cocodamol.components?.count == 2)
        #expect(cocodamol.unit == "tablet")

        let solution = try #require(env.customStore.first(whereName: "Ketamine Nasal Solution"))
        #expect(solution.isLiquidCombination)
        #expect(solution.defaultRoute == .insufflation)
        #expect(solution.components == [
            CombinationComponent(substance: "Ketamine", amountPerUnit: 100, unit: "mg", route: .insufflation),
        ])
    }

    @Test
    func `Component referencing a standalone PW 18 custom substance resolves both definitions cleanly`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "tags": [],
          "customUnits": [
            {
              "id": -10,
              "name": "ZZ Compound X",
              "unit": "mg",
              "note": "Base powder",
              "creationDate": 1711200000000,
              "doseComponents": []
            },
            {
              "id": -11,
              "name": "ZZ Cap X",
              "unit": "capsule",
              "note": "25 mg caps",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "customUnitId": -10, "dose": 25, "unit": "mg" }
              ]
            }
          ],
          "experiences": [
            {
              "title": "Test",
              "creationDate": 1711200000000,
              "sortDate": 1711200000000,
              "text": "",
              "ratings": [],
              "timedNotes": [],
              "ingestions": [
                {
                  "substanceName": null,
                  "customUnitId": -11,
                  "dose": 2,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "units": "capsule",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """

        try DataExportImport.importJSON(data: Data(json.utf8), context: env.context, customStore: env.customStore)

        let entry = try #require(try env.context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "ZZ Compound X")
        #expect(entry.amount == 50)
        #expect(entry.unit == "mg")
        #expect(entry.combinationName == "ZZ Cap X")

        let base = try #require(env.customStore.first(whereName: "ZZ Compound X"))
        #expect(!base.isCombination)
        let cap = try #require(env.customStore.first(whereName: "ZZ Cap X"))
        #expect(cap.isCombination)
        #expect(cap.components == [
            CombinationComponent(substance: "ZZ Compound X", amountPerUnit: 25, unit: "mg", route: .oral),
        ])
    }

    @Test
    func `Catalog-named PW 18 single-component unit skips CustomSubstanceStore collision and still saves CustomUnitPreset`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let env = try makeEnv()
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "tags": [],
          "customUnits": [
            {
              "id": 701,
              "name": "MDMA",
              "unit": "pill",
              "note": "",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "substanceName": "MDMA", "dose": 150, "unit": "mg" }
              ]
            }
          ],
          "experiences": []
        }
        """

        try DataExportImport.importJSON(data: Data(json.utf8), context: env.context, customStore: env.customStore)

        #expect(env.customStore.all.isEmpty)
        let preset = try #require(try env.context.fetch(FetchDescriptor<CustomUnitPreset>()).first)
        #expect(preset.substanceName == "mdma")
        #expect(preset.label == "pill")
        #expect(preset.amountPerUnit == 150)
        #expect(preset.unit == "mg")
    }
}
