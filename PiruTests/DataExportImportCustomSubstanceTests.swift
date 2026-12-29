import Foundation
import SwiftData
import Testing
@testable import Piru

@Suite("DataExportImport — custom substances and combinations")
@MainActor
struct DataExportImportCustomSubstanceTests: DataExportImportFixtures {
    // MARK: Custom substances — release-blocker overlay path

    @Test
    func `Custom substances survive export → import with duration preserved`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let store = try makeIsolatedCustomStore()

        let duration = DurationProfile(
            onset: DurationRange(min: 5, max: 15),
            comeup: DurationRange(min: 15, max: 30),
            peak: DurationRange(min: 30, max: 90),
            offset: DurationRange(min: 60, max: 120),
            afterglow: nil,
            total: DurationRange(min: 120, max: 240),
        )
        store.add(CustomSubstanceEntry(
            name: "2-MMC",
            category: .stimulant,
            defaultRoute: .insufflation,
            unit: "mg",
            notes: "custom notes",
            duration: duration,
        ))
        // Need at least one DoseEntry — exportJSON's PsyLog shape groups
        // experiences from entries; an empty journal can still export.
        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))

        let data = try DataExportImport.exportJSON(context: context, customStore: store)

        // The exported JSON should carry the custom as a structured object,
        // not the legacy `customSubstances: []` placeholder.
        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let customs = try #require(raw["customSubstances"] as? [[String: Any]])
        #expect(customs.count == 1)
        #expect(customs.first?["name"] as? String == "2-MMC")
        #expect((customs.first?["duration"] as? [String: Any])?["peak"] != nil)

        // Importing into a fresh store recreates the same entry.
        let freshStore = try makeIsolatedCustomStore()
        let freshContext = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: data, context: freshContext, customStore: freshStore)

        #expect(freshStore.all.count == 1)
        let imported = try #require(freshStore.all.first)
        #expect(imported.name == "2-MMC")
        #expect(imported.category == .stimulant)
        #expect(imported.defaultRoute == .insufflation)
        #expect(imported.duration?.peak?.midpoint == 60)
        #expect(imported.notes == "custom notes")
    }

    @Test
    func `The PsychonautWiki export carries the custom substances its doses name, in PW's shape`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let store = try makeIsolatedCustomStore()
        store.add(CustomSubstanceEntry(name: "ZZ Garden Blend", defaultRoute: .inhalation, unit: "g", notes: "from the allotment"))
        store.add(CustomSubstanceEntry(name: "ZZ Never Taken", unit: "mg"))
        // A personal relabel of a library substance stays a catalog substance.
        store.add(CustomSubstanceEntry(name: "Caffeine", displayName: "coffee"))
        for substance in ["ZZ Garden Blend", "Caffeine"] {
            context.insert(DoseEntry(
                substance: substance, amount: 1, unit: substance == "Caffeine" ? "mg" : "g", route: .inhalation,
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            ))
        }
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context, customStore: store)

        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // PW 18 reads a `customSubstances` key as legacy: a custom substance is
        // a custom unit, and its doses name it by id.
        #expect(raw["customSubstances"] == nil)
        let units = try #require(raw["customUnits"] as? [[String: Any]])
        #expect(units.count == 1)
        let unit = try #require(units.first)
        #expect(unit["name"] as? String == "ZZ Garden Blend")
        #expect(unit["unit"] as? String == "g")
        #expect(unit["note"] as? String == "from the allotment")
        #expect(unit["primaryTagID"] is NSNull)
        let unitID = try #require(unit["id"] as? Int)
        let experiences = try #require(raw["experiences"] as? [[String: Any]])
        let ingestions = experiences.flatMap { ($0["ingestions"] as? [[String: Any]]) ?? [] }
        let blend = try #require(ingestions.first { $0["customUnitId"] as? Int == unitID })
        #expect(blend["substanceName"] is NSNull)
        #expect(ingestions.contains { $0["substanceName"] as? String == "Caffeine" && $0["customUnitId"] is NSNull })

        let freshStore = try makeIsolatedCustomStore()
        let freshContext = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: data, context: freshContext, customStore: freshStore)

        #expect(freshStore.all.map(\.name) == ["ZZ Garden Blend"])
        let imported = try #require(freshStore.all.first)
        #expect(imported.unit == "g")
        #expect(imported.notes == "from the allotment")
        #expect(imported.defaultRoute == .inhalation)
    }

    @Test
    func `A PsychonautWiki file's custom substances import as custom, leaving an existing one alone`() async throws {
        await SubstanceStore.shared.ensureAllLoaded()
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        store.add(CustomSubstanceEntry(name: "ZZ Mine Already", category: .stimulant, unit: "mg", notes: "keep me"))
        let json = """
        {
          "exportSource": "Android Journal",
          "substanceCompanions": [],
          "customUnits": [],
          "customSubstances": [
            { "name": "ZZ Swamp Tea", "units": "cups", "description": "bitter" },
            { "name": "ZZ Mine Already", "units": "g", "description": "" }
          ],
          "experiences": [
            {
              "title": "Tea", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                { "substanceName": "ZZ Swamp Tea", "dose": 2, "time": 1711200000000, "administrationRoute": "SUBLINGUAL", "units": "cups", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context, customStore: store)

        let tea = try #require(store.all.first { $0.name == "ZZ Swamp Tea" })
        #expect(tea.unit == "cups")
        #expect(tea.notes == "bitter")
        #expect(tea.defaultRoute == .sublingual)
        let mine = try #require(store.all.first { $0.name == "ZZ Mine Already" })
        #expect(mine.category == .stimulant)
        #expect(mine.notes == "keep me")
    }

    @Test
    func `Custom personalization (display name, doses, half-life) survives export → import`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()

        store.add(CustomSubstanceEntry(
            name: "THC",
            displayName: "joint",
            category: .stimulant,
            doses: DoseRange(common: 5 ... 10, heavy: 30),
            halfLifeMinutes: 180,
        ))
        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 100,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))

        let data = try DataExportImport.exportJSON(context: context, customStore: store)

        let freshStore = try makeIsolatedCustomStore()
        let freshContext = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: data, context: freshContext, customStore: freshStore)

        let imported = try #require(freshStore.all.first)
        // The wire format must carry these three, or a backup silently loses them.
        #expect(imported.displayName == "joint")
        #expect(imported.doses?.common == 5 ... 10)
        #expect(imported.doses?.heavy == 30)
        #expect(imported.halfLifeMinutes == 180)
    }

    @Test
    func `Re-importing the same file is idempotent (no duplicate customs)`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let store = try makeIsolatedCustomStore()

        store.add(CustomSubstanceEntry(name: "MyCustom", category: .stimulant))
        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 50,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        let data = try DataExportImport.exportJSON(context: context, customStore: store)

        try DataExportImport.importJSON(data: data, context: context, customStore: store)
        try DataExportImport.importJSON(data: data, context: context, customStore: store)

        #expect(store.all.count == 1)
    }

    @Test
    func `Imported custom replaces existing entry with the same name`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let store = try makeIsolatedCustomStore()

        // Existing custom — different category and no duration.
        let preExisting = CustomSubstanceEntry(
            name: "Foo",
            category: .other,
            defaultRoute: .oral,
            unit: "mg",
            notes: "stale notes",
            duration: nil,
        )
        store.add(preExisting)
        let originalId = try #require(store.all.first).id

        // Build a JSON containing a different "Foo" with a duration profile.
        let exportContext = try ModelContext(makeTestContainer())
        let sourceStore = try makeIsolatedCustomStore()
        sourceStore.add(CustomSubstanceEntry(
            name: "Foo",
            category: .stimulant,
            defaultRoute: .insufflation,
            unit: "mg",
            notes: "imported notes",
            duration: DurationProfile(
                onset: DurationRange(min: 1, max: 5),
                comeup: nil, peak: DurationRange(min: 30, max: 60),
                offset: DurationRange(min: 30, max: 60),
                afterglow: nil,
                total: DurationRange(min: 120, max: 180),
            ),
        ))
        exportContext.insert(DoseEntry(
            substance: "Caffeine",
            amount: 50,
            unit: "mg",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        let data = try DataExportImport.exportJSON(context: exportContext, customStore: sourceStore)

        try DataExportImport.importJSON(data: data, context: context, customStore: store)

        #expect(store.all.count == 1, "Same-name custom should replace, not duplicate")
        let merged = try #require(store.all.first)
        #expect(merged.id == originalId, "Stored UUID should be preserved across the merge")
        #expect(merged.category == .stimulant)
        #expect(merged.defaultRoute == .insufflation)
        #expect(merged.notes == "imported notes")
        #expect(merged.duration?.peak?.midpoint == 45)
    }

    // MARK: Combinations

    @Test
    func `A combination's components survive export → import`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let components = [
            CombinationComponent(substance: "Paracetamol", amountPerUnit: 500, unit: "mg", route: .oral),
            CombinationComponent(substance: "Codeine", amountPerUnit: 30, unit: "mg", route: .oral),
        ]
        store.add(CustomSubstanceEntry(name: "Co-codamol", category: .opioid, unit: "tablet", components: components))
        context.insert(DoseEntry(
            substance: "Paracetamol", amount: 500, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000), combinationName: "Co-codamol",
        ))

        let data = try DataExportImport.exportJSON(context: context, customStore: store)

        let freshStore = try makeIsolatedCustomStore()
        let freshContext = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: data, context: freshContext, customStore: freshStore)

        let imported = try #require(freshStore.all.first)
        #expect(imported.isCombination)
        #expect(imported.unit == "tablet")
        #expect(imported.components == components)
        let dose = try #require(try freshContext.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.combinationName == "Co-codamol")
    }

    /// A same-name import replaces the components too — the merge keeps the
    /// row's UUID and takes every field from the file, components included.
    @Test
    func `Imported combination replaces an existing entry's components`() throws {
        let context = try ModelContext(makeTestContainer())
        let store = try makeIsolatedCustomStore()
        let one = CombinationComponent(substance: "Paracetamol", amountPerUnit: 500, unit: "mg", route: .oral)
        let two = CombinationComponent(substance: "Codeine", amountPerUnit: 30, unit: "mg", route: .oral)
        store.add(CustomSubstanceEntry(name: "Co-codamol", unit: "tablet", components: [one]))
        let originalID = try #require(store.all.first?.id)

        let sourceStore = try makeIsolatedCustomStore()
        sourceStore.add(CustomSubstanceEntry(name: "Co-codamol", unit: "tablet", components: [one, two]))
        let sourceContext = try ModelContext(makeTestContainer())
        sourceContext.insert(DoseEntry(substance: "Caffeine", amount: 100, timestamp: Date(timeIntervalSince1970: 1_700_000_000)))
        let data = try DataExportImport.exportJSON(context: sourceContext, customStore: sourceStore)

        try DataExportImport.importJSON(data: data, context: context, customStore: store)

        #expect(store.all.count == 1)
        let merged = try #require(store.all.first)
        #expect(merged.id == originalID)
        #expect(merged.components == [one, two])
    }
}
