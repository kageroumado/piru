import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("DataExportImport — PsychonautWiki custom units")
@MainActor
struct DataExportImportPWCustomUnitTests: DataExportImportFixtures {
    // MARK: PsychonautWiki custom-unit ingestion calculations (F261)

    @Test
    func `A PsychonautWiki 17 quantified custom-unit ingestion multiplies count by dose per unit`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let json = """
        {
          "exportSource": "iOS Journal 17.0",
          "substanceCompanions": [],
          "customUnits": [
            {
              "id": 42,
              "substanceName": "MDMA",
              "name": "Blue Punisher",
              "creationDate": 1711200000000,
              "administrationRoute": "ORAL",
              "dose": 200,
              "estimatedDoseStandardDeviation": 20,
              "isEstimate": true,
              "isArchived": false,
              "unit": "pill",
              "unitPlural": "pills",
              "originalUnit": "mg",
              "note": "tested"
            }
          ],
          "experiences": [
            {
              "title": "Night out", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                {
                  "substanceName": "MDMA",
                  "customUnitId": 42,
                  "dose": 0.5,
                  "estimatedDoseStandardDeviation": 0.1,
                  "isDoseAnEstimate": true,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "units": "mg",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context, customStore: store)

        let doses = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.count == 1)
        let entry = try #require(doses.first)
        #expect(entry.substance == "MDMA")
        #expect(abs(entry.amount - 100) < 0.001)
        #expect(entry.unit == "mg")
        #expect(entry.isApproximate)
        // Goodman product SD: sqrt((0.1^2 + 0.5^2)*(20^2 + 200^2) - 0.5^2 * 200^2) = sqrt(504) ≈ 22.4499
        let sd = try #require(entry.amountDeviation)
        #expect(abs(sd - sqrt(504.0)) < 0.001)
        // A PW 17 catalog custom unit is not added as a custom substance.
        #expect(store.all.isEmpty)
    }

    @Test
    func `An unquantified PsychonautWiki 17 custom unit keeps the count in the custom unit`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let json = """
        {
          "exportSource": "iOS Journal 17.0",
          "substanceCompanions": [],
          "customUnits": [
            {
              "id": 7,
              "substanceName": "Cannabis",
              "name": "Live resin cart",
              "creationDate": 1711200000000,
              "administrationRoute": "INHALED",
              "dose": null,
              "estimatedDoseStandardDeviation": null,
              "isEstimate": false,
              "isArchived": false,
              "unit": "puff",
              "unitPlural": "puffs",
              "originalUnit": "mg",
              "note": ""
            }
          ],
          "experiences": [
            {
              "title": "Evening", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                {
                  "substanceName": "Cannabis",
                  "customUnitId": 7,
                  "dose": 2,
                  "time": 1711200000000,
                  "administrationRoute": "INHALED",
                  "units": "mg",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context, customStore: store)

        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "Cannabis")
        #expect(entry.amount == 2)
        #expect(entry.unit == "puff")
    }

    @Test
    func `A PsychonautWiki 18 product custom unit scales its doseComponents by the logged count`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let json = """
        {
          "exportSource": "iOS Journal 18.2",
          "substanceCompanions": [],
          "customUnits": [
            {
              "id": 99,
              "name": "Pressed tab",
              "unit": "tablet",
              "color": "PINK",
              "note": "",
              "creationDate": 1711200000000,
              "doseComponents": [
                { "substanceName": "MDMA", "dose": 100, "unit": "mg", "isEstimate": false },
                { "substanceName": "Caffeine", "dose": 50, "unit": "mg", "isEstimate": true }
              ]
            }
          ],
          "experiences": [
            {
              "title": "Festival", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                {
                  "substanceName": null,
                  "customUnitId": 99,
                  "dose": 1.5,
                  "time": 1711200000000,
                  "administrationRoute": "ORAL",
                  "units": "tablet",
                  "notes": ""
                }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context, customStore: store)

        let doses = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.count == 2)
        let mdma = try #require(doses.first { $0.substance == "MDMA" })
        let caffeine = try #require(doses.first { $0.substance == "Caffeine" })
        #expect(abs(mdma.amount - 150) < 0.001)
        #expect(mdma.unit == "mg")
        #expect(!mdma.isApproximate)
        #expect(mdma.combinationName == "Pressed tab")
        #expect(abs(caffeine.amount - 75) < 0.001)
        #expect(caffeine.unit == "mg")
        #expect(caffeine.isApproximate)
        #expect(caffeine.combinationName == "Pressed tab")
        let product = try #require(store.all.first { $0.name == "Pressed tab" })
        #expect(product.isCombination)
        #expect(product.unit == "tablet")
        #expect(product.components?.count == 2)
    }
}
