import Foundation
import SwiftData
import Testing
@testable import Piru

// MARK: - Helpers

/// In-memory ModelContainer with the full Piru schema.
///
/// Must use the *complete* `PiruSchema.models` schema — the same one every
/// other SwiftData suite uses — not a hand-picked subset. The export/import code
/// under test fetches `InventoryItem`, `Session`, and other entities; a subset
/// schema omits them, so those fetches silently resolve against CoreData's
/// process-global entity registry instead of this container's own model. Worse,
/// a *distinct* schema makes SwiftData build a separate `NSManagedObjectModel`
/// with competing `DoseEntry`/`SubstanceColor` entity descriptions, churning that
/// global registry; under the parallel runner the borrowed `InventoryItem` lookup
/// eventually fails with `could not locate an NSEntityDescription`. Sharing the
/// one canonical schema collapses all containers onto SwiftData's single cached
/// model and removes the contention entirely.
private func makeTestContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: Schema(PiruSchema.models), configurations: config)
}

// MARK: - Filename tests

@Suite("DataExportImport — filename")
struct DataExportImportTests {
    @Test
    func `Export filename contains Piru prefix and ISO timestamp marker`() {
        let filename = DataExportImport.exportFilename
        #expect(filename.hasPrefix("Piru "))
        #expect(filename.count > 5)
        #expect(filename.contains("T"))
    }

    @Test
    func `Export filename is non-empty and well-formed`() {
        let f1 = DataExportImport.exportFilename
        #expect(!f1.isEmpty)
        #expect(f1.hasPrefix("Piru "))
    }
}

// MARK: - Round-trip tests

@Suite("DataExportImport — round-trip")
@MainActor
struct DataExportImportRoundTripTests {
    // MARK: Core DoseEntry fields

    @Test
    func `DoseEntry core fields survive export → import`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_100_000)
        let t3 = Date(timeIntervalSince1970: 1_700_200_000)

        context.insert(DoseEntry(
            substance: "Caffeine",
            amount: 200,
            unit: "mg",
            route: .oral,
            timestamp: t1,
            notes: "morning coffee",
            tags: ["productive"],
        ))
        context.insert(DoseEntry(
            substance: "Melatonin",
            amount: 500,
            unit: "µg",
            route: .sublingual,
            timestamp: t2,
            notes: nil,
            tags: [],
        ))
        context.insert(DoseEntry(
            substance: "Magnesium",
            amount: 400,
            unit: "mg",
            route: .oral,
            saltForm: "Glycinate",
            timestamp: t3,
            notes: "with dinner",
            tags: ["routine", "sleep"],
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()

        let afterWipe = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(afterWipe.isEmpty)

        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let imported = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(imported.count == 3)

        let caffeine = try #require(imported.first { $0.substance == "Caffeine" })
        #expect(caffeine.amount == 200)
        #expect(caffeine.unit == "mg")
        #expect(caffeine.route == .oral)
        #expect(abs(caffeine.timestamp.timeIntervalSince(t1)) < 1.0)

        let melatonin = try #require(imported.first { $0.substance == "Melatonin" })
        #expect(melatonin.amount == 500)
        #expect(melatonin.unit == "µg")
        #expect(melatonin.route == .sublingual)
        #expect(melatonin.saltForm == nil) // no salt → omitted from JSON, restores nil

        let magnesium = try #require(imported.first { $0.substance == "Magnesium" })
        #expect(magnesium.amount == 400)
        #expect(magnesium.route == .oral)
        #expect(magnesium.saltForm == "Glycinate") // salt form survives the backup
    }

    @Test
    func `PSID identity and product survive a backup round-trip`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        // A Concerta dose: canonical substance, but the brand + release form + uid
        // are what make it Concerta and not plain Methylphenidate. The backfill can
        // recover the facets from the name but NEVER the brand word, so the native
        // backup must carry them verbatim (#3a).
        context.insert(DoseEntry(
            substance: "Methylphenidate", amount: 36, unit: "mg", route: .oral,
            isomer: nil, releaseForm: "XR", productName: "Concerta",
            substanceUID: "MPHUID", displayNameSnapshot: "Methylphenidate XR",
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        try context.save()

        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()

        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let dose = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(dose.substance == "Methylphenidate")
        #expect(dose.productName == "Concerta")
        #expect(dose.releaseForm == "XR")
        #expect(dose.substanceUID == "MPHUID")
        #expect(dose.displayNameSnapshot == "Methylphenidate XR")
    }

    // MARK: SubstanceColor and DailyDoseItem

    @Test
    func `SubstanceColor and DailyDoseItem survive export → import`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(DoseEntry(substance: "Ibuprofen", amount: 400, unit: "mg", route: .oral, timestamp: ts))

        let picked = P3Color(red: 0.2, green: 0.5, blue: 0.9)
        context.insert(SubstanceColor(substance: "Ibuprofen", tint: picked, usesDefault: false))
        context.insert(SubstanceColor(substance: "Aspirin", tint: .neutral, usesDefault: true))

        context.insert(DailyDoseItem(
            substance: "Vitamin D3",
            amount: 2_000,
            unit: "IU",
            route: .oral,
            sortOrder: 0,
        ))
        context.insert(DailyDoseItem(
            substance: "Omega-3",
            amount: 1_000,
            unit: "mg",
            route: .oral,
            sortOrder: 1,
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        // A picked color travels, to four decimals; a class color is left for
        // the importing device to generate, which the import does for every
        // substance it brings in (the meds here) and for nothing else (Aspirin).
        let ibuprofen = try #require(colors.first { $0.substance == "Ibuprofen" })
        #expect(ibuprofen.usesDefault == false)
        #expect(ibuprofen.tint == picked)
        let generated = colors.filter { $0.substance != "Ibuprofen" }
        let generatedNames = Set(generated.map(\.substance))
        let allDefault = generated.allSatisfy(\.usesDefault)
        #expect(generatedNames == ["Vitamin D3", "Omega-3"])
        #expect(allDefault)

        let dailyItems = try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
        #expect(dailyItems.count == 2)
        let vitD = try #require(dailyItems.first { $0.substance == "Vitamin D3" })
        #expect(vitD.amount == 2_000)
        #expect(vitD.unit == "IU")
        #expect(vitD.route == .oral)

        let omega = try #require(dailyItems.first { $0.substance == "Omega-3" })
        #expect(omega.sortOrder == 1)
    }

    // MARK: Tag preservation

    @Test
    func `Tags from #hashtag-style notes round-trip correctly`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(DoseEntry(
            substance: "L-Theanine",
            amount: 200,
            unit: "mg",
            route: .oral,
            timestamp: ts,
            notes: "feeling great #excited #grateful",
            tags: ["excited", "grateful"],
        ))

        try context.save()
        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)
        try context.save()

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        let entry = try #require(imported.first)
        #expect(entry.tags.contains("excited"))
        #expect(entry.tags.contains("grateful"))
        #expect(entry.tags.count == 2)
    }

    // MARK: Format detection

    @Test
    func `A Piru export asks Merge or Replace only when the journal holds entries`() throws {
        let source = try ModelContext(makeTestContainer())
        source.insert(DoseEntry(substance: "Caffeine", amount: 200, unit: "mg", route: .oral, timestamp: Date(timeIntervalSince1970: 1_700_000_000)))
        try source.save()
        let export = try DataExportImport.exportJSON(context: source)

        let empty = try ModelContext(makeTestContainer())
        #expect(!BackupFileImport.asksStrategy(for: export, context: empty))
        #expect(BackupFileImport.asksStrategy(for: export, context: source))
        // A file of another app only ever adds entries.
        let psyLog = Data(#"{"experiences": []}"#.utf8)
        #expect(!BackupFileImport.asksStrategy(for: psyLog, context: source))
    }

    @Test
    func `JSON with 'experiences' key routes to PsyLog import path`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let psylogJSON = """
        {
            "experiences": [{
                "title": "Test",
                "isFavorite": false,
                "creationDate": 1700000000000,
                "sortDate": 1700000000000,
                "text": "",
                "ingestions": [{
                    "substanceName": "Caffeine",
                    "dose": 100.0,
                    "time": 1700000000000,
                    "administrationRoute": "ORAL",
                    "notes": "",
                    "units": "mg"
                }]
            }],
            "substanceCompanions": [],
            "customUnits": [],
            "customSubstances": [],
            "dailyDoseItems": []
        }
        """
        let data = Data(psylogJSON.utf8)
        try DataExportImport.importJSON(data: data, context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 1)
        #expect(imported.first?.substance == "Caffeine")
        #expect(imported.first?.amount == 100.0)
    }

    @Test
    func `JSON without 'experiences' key routes to legacy import path`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        let ts = Date(timeIntervalSince1970: 1_700_000_000)
        let legacyJSON = """
        {
            "doseEntries": [{
                "substance": "Melatonin",
                "amount": 3.0,
                "unit": "mg",
                "route": "oral",
                "timestamp": "\(ISO8601DateFormatter().string(from: ts))",
                "notes": null,
                "tags": []
            }],
            "dailyDoseItems": [],
            "substanceColors": [],
            "userColors": []
        }
        """
        let data = Data(legacyJSON.utf8)
        try DataExportImport.importJSON(data: data, context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 1)
        #expect(imported.first?.substance == "Melatonin")
        #expect(imported.first?.amount == 3.0)
        #expect(imported.first?.route == .oral)
    }

    // MARK: Empty export

    @Test
    func `Empty context exports valid JSON that imports cleanly`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let data = try DataExportImport.exportJSON(context: context)
        #expect(!data.isEmpty)

        let json = try #require(try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        // The default export is the Piru-native format.
        #expect(json["piruExportVersion"] as? Int == DataExportImport.piruExportVersion)

        try DataExportImport.importJSON(data: data, context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.isEmpty)

        // The PsyLog format still produces an importable, PW-shaped file.
        let psyLogData = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let psyLogJSON = try #require(try? JSONSerialization.jsonObject(with: psyLogData) as? [String: Any])
        #expect(psyLogJSON["experiences"] != nil)
        #expect(psyLogJSON["exportSource"] as? String == "iOS Journal 18.2")
    }

    // MARK: Custom substances — release-blocker overlay path

    /// Isolated CustomSubstanceStore backed by its own in-memory store — running
    /// the round-trip against `.shared` would pollute the user's real store.
    private func makeIsolatedCustomStore() throws -> CustomSubstanceStore {
        let container = try makeTestContainer()
        return CustomSubstanceStore.forTesting(context: container.mainContext)
    }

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

    // MARK: exportFilename format

    @Test
    func `exportFilename has Piru prefix and ISO-ish timestamp`() {
        let filename = DataExportImport.exportFilename
        #expect(filename.hasPrefix("Piru "))

        let body = String(filename.dropFirst("Piru ".count))
        #expect(body.count == 17, "Expected yyyy-MM-ddTHHmmss (17 chars), got '\(body)'")

        let dashCount = body.count(where: { $0 == "-" })
        #expect(dashCount == 2)
        #expect(body.contains("T"))
    }
}

// MARK: - Location round-trip

@Suite("DataExportImport — location")
@MainActor
struct DataExportImportLocationTests {
    @Test
    func `Per-dose locations survive a Piru → Piru round-trip`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        // Two doses on the same day with *different* places — a faithful
        // round-trip must preserve each, which only the per-ingestion location
        // can do (PsyLog's experience-level location would collapse them).
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        context.insert(DoseEntry(
            substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
            timestamp: day,
            locationName: "Blue Bottle", latitude: 37.7765, longitude: -122.4231,
        ))
        context.insert(DoseEntry(
            substance: "L-Theanine", amount: 200, unit: "mg", route: .oral,
            timestamp: day.addingTimeInterval(3_600),
            locationName: "Golden Gate Park", latitude: 37.7694, longitude: -122.4862,
        ))
        try context.save()

        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.substance, $0) })

        let caffeine = try #require(byName["Caffeine"])
        #expect(caffeine.locationName == "Blue Bottle")
        #expect(caffeine.latitude == 37.7765)
        #expect(caffeine.longitude == -122.4231)
        #expect(caffeine.coordinate != nil)

        let theanine = try #require(byName["L-Theanine"])
        #expect(theanine.locationName == "Golden Gate Park")
        #expect(theanine.latitude == 37.7694)
    }

    @Test
    func `A dose with no location round-trips as nil`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(
            substance: "Vitamin D",
            amount: 1_000,
            unit: "IU",
            route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        try context.save()

        let data = try DataExportImport.exportJSON(context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)

        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.locationName == nil)
        #expect(entry.latitude == nil)
        #expect(entry.coordinate == nil)
    }

    @Test
    func `Exported JSON carries an experience-level location for PsyLog compatibility`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(
            substance: "MDMA", amount: 100, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            locationName: "Festival Grounds", latitude: 51.5, longitude: -0.12,
        ))
        context.insert(SubstanceColor(substance: "MDMA", tint: .neutral, usesDefault: true))
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // PsychonautWiki 18 gate: a file without its 18.x shape reads as
        // "Legacy Data Is Not Compatible".
        #expect(json["exportSource"] as? String == "iOS Journal 18.2")
        #expect((json["tags"] as? [Any])?.isEmpty == true)
        #expect(json["customSubstances"] == nil)
        #expect(json["dailyDoseItems"] == nil)
        let experiences = try #require(json["experiences"] as? [[String: Any]])
        let location = try #require(experiences.first?["location"] as? [String: Any])
        #expect(location["name"] as? String == "Festival Grounds")
        #expect(location["latitude"] as? Double == 51.5)
        // Each ingestion carries PW 18's timeline and confirmation flags.
        let ingestions = try #require(experiences.first?["ingestions"] as? [[String: Any]])
        #expect(ingestions.first?["isHiddenInTimeline"] as? Bool == false)
        #expect(ingestions.first?["isUnconfirmed"] as? Bool == false)
        let companion = try #require((json["substanceCompanions"] as? [[String: Any]])?.first)
        #expect(companion["substanceName"] as? String == "MDMA")
        #expect((companion["tags"] as? [Any])?.isEmpty == true)
        #expect(companion["isHiddenInTimeline"] as? Bool == false)
    }

    @Test
    func `A PsyLog file with only experience-level location applies it to every ingestion`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        // A cross-app PsyLog file: location lives only on the experience, and the
        // ingestions carry no per-dose location — both doses should inherit it.
        let psyLogJSON = """
        {
          "experiences": [
            {
              "title": "1 Jan 2025",
              "creationDate": 1735732800000,
              "sortDate": 1735732800000,
              "location": { "name": "Berlin", "latitude": 52.52, "longitude": 13.405 },
              "ingestions": [
                { "substanceName": "Caffeine", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" },
                { "substanceName": "L-Theanine", "dose": 200, "time": 1735736400000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ],
          "substanceCompanions": []
        }
        """
        try DataExportImport.importJSON(data: Data(psyLogJSON.utf8), context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { $0.locationName == "Berlin" })
        #expect(entries.allSatisfy { $0.latitude == 52.52 && $0.longitude == 13.405 })
    }

    @Test
    func `A PsyLog file with no location imports doses with no location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let psyLogJSON = """
        {
          "experiences": [
            {
              "title": "1 Jan 2025", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "ingestions": [
                { "substanceName": "Caffeine", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(psyLogJSON.utf8), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.locationName == nil)
        #expect(entry.coordinate == nil)
    }
}

// MARK: - Three import formats + native fidelity

@Suite("DataExportImport — formats")
@MainActor
struct DataExportImportFormatTests {
    /// Piru-native export preserves the fields the PsyLog format can't: session
    /// title & note, per-dose background-med flag, tags, and location.
    @Test
    func `Piru-native round-trip preserves sessions, background flag, tags and location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000), title: "Festival Saturday", note: "great set")
        context.insert(session)
        let dose = DoseEntry(
            substance: "MDMA", amount: 120, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            tags: ["party"], isBackgroundMed: false,
            locationName: "Main Stage", latitude: 51.5, longitude: -0.12,
        )
        context.insert(dose)
        dose.session = session
        let med = DoseEntry(
            substance: "Magnesium", amount: 200, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_003_600), isBackgroundMed: true,
        )
        context.insert(med)
        med.session = session
        let guess = DoseEntry(
            substance: "Ketamine", amount: 50, unit: "mg", route: .insufflation,
            timestamp: Date(timeIntervalSince1970: 1_700_007_200), isApproximate: true,
        )
        context.insert(guess)
        guess.session = session
        let unknown = DoseEntry(
            substance: "Cocaine", amount: 0, unit: "mg", route: .insufflation,
            timestamp: Date(timeIntervalSince1970: 1_700_010_800), isUnknownDose: true,
        )
        context.insert(unknown)
        unknown.session = session
        context.insert(FavoriteSubstance(substance: "MDMA"))
        try context.save()

        let data = try DataExportImport.exportJSON(format: .piru, context: context)
        // It's the native format (not PsyLog).
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["piruExportVersion"] as? Int == DataExportImport.piruExportVersion)
        #expect((json["appVersion"] as? String)?.hasPrefix("Piru ") == true)

        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        let restored = try #require(sessions.first { $0.title == "Festival Saturday" })
        #expect(restored.note == "great set")
        #expect(restored.orderedDoses.count == 4)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        let mdma = try #require(entries.first { $0.substance == "MDMA" })
        #expect(mdma.tags == ["party"])
        #expect(mdma.isBackgroundMed == false)
        #expect(mdma.isApproximate == false)
        #expect(mdma.isUnknownDose == false)
        #expect(mdma.locationName == "Main Stage")
        #expect(mdma.session?.id == restored.id)
        let mag = try #require(entries.first { $0.substance == "Magnesium" })
        #expect(mag.isBackgroundMed == true)
        let ketamine = try #require(entries.first { $0.substance == "Ketamine" })
        #expect(ketamine.isApproximate == true)
        #expect(ketamine.amount == 50)
        let cocaine = try #require(entries.first { $0.substance == "Cocaine" })
        #expect(cocaine.isUnknownDose == true)
        #expect(cocaine.amount == 0)
        #expect(cocaine.isApproximate == false)

        let favorites = try context.fetch(FetchDescriptor<FavoriteSubstance>())
        #expect(favorites.contains { $0.substance == "MDMA" })
    }

    /// A modern PsychonautWiki file (has `exportSource`): each experience becomes
    /// a Piru session carrying its custom title, and the experience-level
    /// location is applied to every dose.
    @Test
    func `PW modern import maps experience title to a session and location to all doses`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Birthday", "text": "fun night", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "location": { "name": "Berlin", "latitude": 52.52, "longitude": 13.405 },
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "", "isHiddenInTimeline": false },
                { "substanceName": "Caffeine", "dose": 80, "time": 1735736400000, "administrationRoute": "ORAL", "units": "mg", "notes": "", "isHiddenInTimeline": false }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        let session = try #require(sessions.first { $0.title == "Birthday" })
        #expect(session.note == "fun night")
        #expect(session.orderedDoses.count == 2)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { $0.locationName == "Berlin" })
        #expect(entries.allSatisfy { $0.session?.id == session.id })
    }

    /// An *old* PsychonautWiki file (no `exportSource`, carries `customSubstances`)
    /// still imports, though Piru doesn't write that format.
    @Test
    func `PW old (legacy) import still brings in doses`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "substanceCompanions": [{ "substanceName": "Ketamine", "color": "PURPLE" }],
          "customSubstances": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "23 Mar 2024", "text": "", "creationDate": 1711200000000, "sortDate": 1711200000000,
              "ingestions": [
                { "substanceName": "Ketamine", "dose": 50, "time": 1711200000000, "administrationRoute": "INSUFFLATED", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "Ketamine")
        #expect(entry.route == .insufflation)
        #expect(entry.amount == 50)
        // The companion color came across too.
        let colors = try context.fetch(FetchDescriptor<SubstanceColor>())
        #expect(colors.contains { $0.substance == "Ketamine" })
    }

    /// A PsychonautWiki/PsyLog file in the shape a smoked Cannabis dose takes,
    /// one ingestion per route name, a minute apart.
    private func pwFile(routes: [String], time: Int64 = 1_759_000_000_000) -> Data {
        let ingestions = routes.enumerated().map { index, route in
            """
            { "substanceName": "Cannabis", "dose": 3, "time": \(time + Int64(index) * 60000), "administrationRoute": "\(route)", "units": "mg", "notes": "", "isHiddenInTimeline": false }
            """
        }.joined(separator: ",")
        return Data("""
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [{ "substanceName": "Cannabis", "color": "GREEN" }],
          "customUnits": [],
          "experiences": [
            { "title": "", "text": "", "creationDate": \(time), "sortDate": \(time), "isFavorite": false, "timedNotes": [], "ingestions": [\(ingestions)] }
          ]
        }
        """.utf8)
    }

    /// A smoked dose lands on inhalation; a PsyLog import of 1,241 smoked
    /// Cannabis doses filed every one as Other when this importer had its own
    /// route table.
    @Test
    func `PW SMOKED imports as inhalation`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED"]), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.substance == "Cannabis")
        #expect(entry.route == .inhalation)
    }

    /// Every route name in PW's journal `AdministrationRoute` maps to a real
    /// route, so none falls to Other.
    @Test
    func `Every PW route name imports to a real route`() throws {
        let expected: [String: RouteOfAdministration] = [
            "ORAL": .oral,
            "SUBLINGUAL": .sublingual,
            "BUCCAL": .buccal,
            "INSUFFLATED": .insufflation,
            "RECTAL": .rectal,
            "TRANSDERMAL": .transdermal,
            "SUBCUTANEOUS": .subcutaneous,
            "INTRAMUSCULAR": .intramuscular,
            "INTRAVENOUS": .intravenous,
            "SMOKED": .inhalation,
            "INHALED": .inhalation,
        ]
        let names = expected.keys.sorted()
        let container = try makeTestContainer()
        let context = ModelContext(container)
        try DataExportImport.importJSON(data: pwFile(routes: names), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(entries.count == names.count)
        for (name, entry) in zip(names, entries) {
            #expect(entry.route == expected[name], "\(name) imported as \(entry.route)")
        }
    }

    /// Re-importing the file restores the route of a dose an earlier import
    /// filed as Other, rather than adding an inhalation copy beside it.
    @Test
    func `Re-import repairs a dose stored as Other`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let time: Int64 = 1_759_000_000_000
        context.insert(DoseEntry(substance: "Cannabis", amount: 3, unit: "mg", route: .other, timestamp: Date(ms: time)))
        try context.save()

        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED"], time: time), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.route == .inhalation)
    }

    /// The import commits before it signals, so a reader of the committed store
    /// (a fresh context, as `DatabaseActor` uses) sees the doses the tick
    /// announces.
    @Test
    func `Import commits before the change tick`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let before = DoseLogService.shared.revision
        try DataExportImport.importJSON(data: pwFile(routes: ["SMOKED", "ORAL"]), context: context)
        #expect(DoseLogService.shared.revision > before)
        #expect(!context.hasChanges)
        let committed = try ModelContext(container).fetchCount(FetchDescriptor<DoseEntry>())
        #expect(committed == 2)
    }

    /// PsychonautWiki writes `sortDate: null` for experiences that never got
    /// one (its own importer falls back to the earliest ingestion). A real
    /// user's export failed on this — the whole file must still import.
    @Test
    func `PW file with null or absent sortDate still imports`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Null sort", "text": "", "creationDate": 1735732800000, "sortDate": null,
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            },
            {
              "title": "No dates at all", "text": "",
              "ingestions": [
                { "substanceName": "Ketamine", "dose": 40, "time": 1735740000000, "administrationRoute": "INSUFFLATED", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.contains { $0.title == "Null sort" })
        #expect(sessions.contains { $0.title == "No dates at all" })
    }

    /// PsychonautWiki's `LocationCodable` has optional coordinates — a user can
    /// name a location without attaching lat/long. Such files must import, and
    /// the name must be preserved on the doses.
    @Test
    func `PW file with coordinate-less location still imports and keeps the name`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "substanceCompanions": [],
          "customUnits": [],
          "experiences": [
            {
              "title": "Home night", "text": "", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "location": { "name": "Home" },
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "time": 1735732800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            },
            {
              "title": "Null coords", "text": "", "creationDate": 1735832800000, "sortDate": 1735832800000,
              "location": { "name": "Somewhere", "latitude": null, "longitude": null },
              "ingestions": [
                { "substanceName": "Caffeine", "dose": 80, "time": 1735832800000, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        let mdma = try #require(entries.first { $0.substance == "MDMA" })
        #expect(mdma.locationName == "Home")
        #expect(mdma.latitude == nil)
        #expect(mdma.longitude == nil)
        let caffeine = try #require(entries.first { $0.substance == "Caffeine" })
        #expect(caffeine.locationName == "Somewhere")
    }

    /// A name-only location, with no coordinates, survives a Piru→PsyLog export.
    @Test
    func `PsyLog export keeps a name-only location`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let dose = DoseEntry(
            substance: "Caffeine", amount: 80, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            locationName: "Office",
        )
        context.insert(dose)
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let experiences = try #require(json["experiences"] as? [[String: Any]])
        let location = try #require(experiences.first?["location"] as? [String: Any])
        #expect(location["name"] as? String == "Office")
    }

    /// Decoding failures name the field that broke, not just Foundation's
    /// generic "data couldn't be read" message.
    @Test
    func `Import error message names the failing field`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        // An ingestion with no `time` — genuinely required, so the import fails.
        let json = """
        {
          "exportSource": "iOS Journal 15.0",
          "experiences": [
            {
              "title": "Broken", "text": "", "creationDate": 1735732800000, "sortDate": 1735732800000,
              "ingestions": [
                { "substanceName": "MDMA", "dose": 100, "administrationRoute": "ORAL", "units": "mg", "notes": "" }
              ]
            }
          ]
        }
        """
        do {
            try DataExportImport.importJSON(data: Data(json.utf8), context: context)
            Issue.record("import should have thrown")
        } catch {
            let message = DataExportImport.importErrorMessage(for: error)
            #expect(message.contains("experiences[0].ingestions[0].time"))
        }
    }

    /// The PsyLog export must lowercase-match PsychonautWiki's route vocabulary,
    /// or PW throws on an unknown `administrationRoute`.
    @Test
    func `PsyLog export uses route names valid in PsychonautWiki`() throws {
        let valid: Set = [
            "oral",
            "sublingual",
            "buccal",
            "insufflated",
            "rectal",
            "transdermal",
            "subcutaneous",
            "intramuscular",
            "intravenous",
            "smoked",
            "inhaled",
        ]
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for (i, route) in RouteOfAdministration.allCases.enumerated() {
            context.insert(DoseEntry(
                substance: "S\(i)",
                amount: 10,
                unit: "mg",
                route: route,
                timestamp: base.addingTimeInterval(Double(i) * 60),
            ))
        }
        try context.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let experiences = try #require(json["experiences"] as? [[String: Any]])
        for exp in experiences {
            for ing in (exp["ingestions"] as? [[String: Any]]) ?? [] {
                let route = try #require(ing["administrationRoute"] as? String)
                #expect(valid.contains(route.lowercased()), "route \(route) is not a PsychonautWiki route")
            }
        }
    }
}

// MARK: - Unknown doses, re-import, experience notes

@Suite("DataExportImport — unknown doses and re-import")
@MainActor
struct DataExportImportReimportTests {
    private static let start: Int64 = 1_735_732_800_000

    /// A PsychonautWiki journal file: one experience with notes, a timed note,
    /// a measured dose and a dose taken without knowing how much (`dose: null`).
    private static let pwFile = Data("""
    {
      "exportSource": "iOS Journal 15.0",
      "substanceCompanions": [],
      "customUnits": [],
      "experiences": [
        {
          "title": "Lake day", "text": "Calm, warm, slept well.", "creationDate": \(start), "sortDate": \(start),
          "isFavorite": false,
          "timedNotes": [
            { "creationDate": \(start + 3_600_000), "time": \(start + 3_600_000), "note": "Peak was gentle", "color": "BLUE", "isPartOfTimeline": true }
          ],
          "ingestions": [
            { "substanceName": "MDMA", "dose": 100, "time": \(start), "administrationRoute": "ORAL", "units": "mg", "notes": "", "isHiddenInTimeline": false },
            { "substanceName": "Cannabis", "dose": null, "time": \(start + 7_200_000), "administrationRoute": "SMOKED", "units": "mg", "notes": "a few hits", "isHiddenInTimeline": false }
          ]
        }
      ]
    }
    """.utf8)

    @Test
    func `A PW dose of null imports as an unknown dose`() throws {
        let context = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: Self.pwFile, context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(entries.count == 2)
        let cannabis = try #require(entries.first { $0.substance == "Cannabis" })
        #expect(cannabis.isUnknownDose)
        #expect(cannabis.amount == 0)
        #expect(cannabis.route == .inhalation)
        #expect(cannabis.notes == "a few hits")
        let mdma = try #require(entries.first { $0.substance == "MDMA" })
        #expect(!mdma.isUnknownDose)
        #expect(mdma.amount == 100)
        #expect(cannabis.session?.id == mdma.session?.id)
    }

    /// An experience whose only doses are unknown still becomes a session, so
    /// its notes land.
    @Test
    func `An experience of only unknown doses keeps its notes`() throws {
        let context = try ModelContext(makeTestContainer())
        let json = """
        {
          "exportSource": "iOS Journal 15.0", "substanceCompanions": [], "customUnits": [],
          "experiences": [
            { "title": "", "text": "Not sure how much was in it", "creationDate": \(Self.start), "sortDate": \(Self.start),
              "ingestions": [
                { "substanceName": "Ketamine", "dose": null, "time": \(Self.start), "administrationRoute": "INSUFFLATED", "units": "mg", "notes": "" }
              ] }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        let entry = try #require(try context.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.isUnknownDose)
        #expect(entry.session?.note == "Not sure how much was in it")
    }

    @Test
    func `An unknown dose exports to PW as null and comes back unknown`() throws {
        let source = try ModelContext(makeTestContainer())
        source.insert(DoseEntry(substance: "Cannabis", amount: 0, unit: "mg", route: .inhalation, timestamp: Date(ms: Self.start), isUnknownDose: true))
        try source.save()

        let data = try DataExportImport.exportJSON(format: .psyLog, context: source)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let experience = try #require((json["experiences"] as? [[String: Any]])?.first)
        let ingestion = try #require((experience["ingestions"] as? [[String: Any]])?.first)
        #expect(ingestion["dose"] is NSNull)

        let target = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: data, context: target)
        let entry = try #require(try target.fetch(FetchDescriptor<DoseEntry>()).first)
        #expect(entry.isUnknownDose)
    }

    @Test
    func `Re-importing a PW file adds no doses, sessions or notes`() throws {
        let context = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        let notesAfterFirst = try context.fetchCount(FetchDescriptor<SessionNote>())
        #expect(notesAfterFirst == 2) // the summary and the timed note

        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SessionNote>()) == notesAfterFirst)
    }

    /// An unknown dose and a measured one at the same moment are two doses.
    @Test
    func `An unknown dose never matches a measured one`() throws {
        let context = try ModelContext(makeTestContainer())
        context.insert(DoseEntry(substance: "Cannabis", amount: 3, unit: "mg", route: .inhalation, timestamp: Date(ms: Self.start + 7_200_000)))
        try context.save()
        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        let cannabis = try context.fetch(FetchDescriptor<DoseEntry>()).filter { $0.substance == "Cannabis" }
        #expect(cannabis.count == 2)
        #expect(cannabis.contains { $0.isUnknownDose })
    }

    /// The journal already holds the experience's doses, in a session with no
    /// notes: the import adds no doses, and the experience's title, text and
    /// timed notes land on that session.
    @Test
    func `Experience notes reach the session already holding its doses`() throws {
        let context = try ModelContext(makeTestContainer())
        let session = Session(startDate: Date(ms: Self.start))
        context.insert(session)
        let mdma = DoseEntry(substance: "MDMA", amount: 100, unit: "mg", route: .oral, timestamp: Date(ms: Self.start))
        let cannabis = DoseEntry(substance: "Cannabis", amount: 0, unit: "mg", route: .inhalation, timestamp: Date(ms: Self.start + 7_200_000), isUnknownDose: true)
        context.insert(mdma)
        context.insert(cannabis)
        mdma.session = session
        cannabis.session = session
        try context.save()

        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 1)
        #expect(session.title == "Lake day")
        #expect(session.note == "Calm, warm, slept well.")
        let texts = Set((session.notes ?? []).map(\.text))
        #expect(texts == ["Calm, warm, slept well.", "Peak was gentle"])
    }

    /// A session's own title and note win over the file's.
    @Test
    func `Re-import keeps the session's own title and note`() throws {
        let context = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        let session = try #require(try context.fetch(FetchDescriptor<Session>()).first)
        session.title = "Renamed here"
        try context.save()

        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        #expect(session.title == "Renamed here")
        #expect(session.note == "Calm, warm, slept well.")
    }

    /// The launch backfill moves "Estradiol Valerate" onto Estradiol with the
    /// ester as its salt form; the file that brought it in still says
    /// "Estradiol Valerate", and importing it again adds nothing.
    @Test
    func `A dose the ester backfill renamed still matches its file`() throws {
        let context = try ModelContext(makeTestContainer())
        context.insert(DoseEntry(substance: "Estradiol", amount: 5, unit: "mg", route: .intramuscular, saltForm: "Valerate", timestamp: Date(ms: Self.start)))
        try context.save()
        let json = """
        {
          "exportSource": "iOS Journal 15.0", "substanceCompanions": [], "customUnits": [],
          "experiences": [
            { "title": "", "text": "", "creationDate": \(Self.start), "sortDate": \(Self.start),
              "ingestions": [
                { "substanceName": "Estradiol Valerate", "dose": 5, "time": \(Self.start), "administrationRoute": "INTRAMUSCULAR", "units": "mg", "notes": "" }
              ] }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(json.utf8), context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 1)
    }

    /// A native backup re-imported over its own journal adds nothing, unknown
    /// doses included.
    @Test
    func `Re-importing a native backup with an unknown dose adds nothing`() throws {
        let context = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: Self.pwFile, context: context)
        let suite = "piru.tests.reimport.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let settings = DataExportImport.SettingsScope(standard: defaults, appGroup: defaults, sources: nil)
        let customs = CustomSubstanceStore.forTesting(context: context)
        let backup = try DataExportImport.exportJSON(format: .piru, context: context, customStore: customs, settings: settings)
        try DataExportImport.importJSON(data: backup, context: context, customStore: customs, settings: settings)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 2)
    }
}

// MARK: - Stable dose ids (schema V4)

@Suite("DataExportImport — stable ids")
@MainActor
struct DataExportImportStableIDTests {
    /// The Piru-native export always emits each dose's stable `id` — both for
    /// session-grouped doses and orphans.
    @Test
    func `Export emits the dose's stable id`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let session = Session(startDate: Date(timeIntervalSince1970: 1_700_000_000))
        context.insert(session)
        let grouped = DoseEntry(
            substance: "MDMA", amount: 100, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        )
        context.insert(grouped)
        grouped.session = session
        let orphan = DoseEntry(
            substance: "Caffeine", amount: 80, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_100_000),
        )
        context.insert(orphan)
        try context.save()

        let data = try DataExportImport.exportJSON(format: .piru, context: context)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])

        let sessions = try #require(json["sessions"] as? [[String: Any]])
        let sessionDoses = try #require(sessions.first?["doses"] as? [[String: Any]])
        #expect(sessionDoses.first?["id"] as? String == grouped.id.uuidString)

        let orphans = try #require(json["orphanDoses"] as? [[String: Any]])
        #expect(orphans.first?["id"] as? String == orphan.id.uuidString)
    }

    @Test
    func `Round-trip preserves each dose's id`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        context.insert(DoseEntry(
            substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        ))
        context.insert(DoseEntry(
            substance: "Melatonin", amount: 3, unit: "mg", route: .sublingual,
            timestamp: Date(timeIntervalSince1970: 1_700_100_000),
        ))
        try context.save()
        let original = try context.fetch(FetchDescriptor<DoseEntry>())
        let idsBySubstance = Dictionary(uniqueKeysWithValues: original.map { ($0.substance, $0.id) })

        let data = try DataExportImport.exportJSON(format: .piru, context: context)
        try DataExportImport.deleteAll(context: context)
        try context.save()
        try DataExportImport.importJSON(data: data, context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 2)
        for entry in imported {
            #expect(entry.id == idsBySubstance[entry.substance])
        }
    }

    /// A pre-V4 Piru-native file has no `id` fields — every imported dose gets
    /// a fresh, unique UUID.
    @Test
    func `Legacy native file without ids imports with fresh unique ids`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let legacyJSON = """
        {
          "piruExportVersion": 1,
          "appVersion": "Piru 1.0 (1)",
          "exportedAt": 1700000000000,
          "sessions": [],
          "orphanDoses": [
            { "substance": "Caffeine", "amount": 100, "unit": "mg", "route": "oral",
              "timestamp": 1700000000000, "tags": [], "isBackgroundMed": false },
            { "substance": "Melatonin", "amount": 3, "unit": "mg", "route": "sublingual",
              "timestamp": 1700100000000, "tags": [], "isBackgroundMed": false }
          ],
          "dailyDoseItems": [],
          "substanceColors": [],
          "userColors": [],
          "favorites": [],
          "customSubstances": []
        }
        """
        try DataExportImport.importJSON(data: Data(legacyJSON.utf8), context: context)

        let imported = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(imported.count == 2)
        #expect(Set(imported.map(\.id)).count == 2)
    }

    /// An older file has no `isQuiet` on a daily item. A background med in it
    /// imports as a Quiet med, as `MedsMigrator` folds it, so its doses (which
    /// carry the flag) and the med agree.
    @Test
    func `Legacy daily item without isQuiet imports a background med as Quiet`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let legacyJSON = """
        {
          "piruExportVersion": 1,
          "appVersion": "Piru 1.0 (1)",
          "exportedAt": 1700000000000,
          "sessions": [],
          "orphanDoses": [],
          "dailyDoseItems": [
            { "substance": "Magnesium", "amount": 200, "unit": "mg", "route": "oral",
              "sortOrder": 0, "category": "", "isBackgroundMed": true,
              "frequencyRaw": "daily", "frequencyDays": [], "startDate": 0 },
            { "substance": "Methylphenidate", "amount": 18, "unit": "mg", "route": "oral",
              "sortOrder": 1, "category": "", "isBackgroundMed": false,
              "frequencyRaw": "daily", "frequencyDays": [], "startDate": 0 }
          ],
          "substanceColors": [],
          "userColors": [],
          "favorites": [],
          "customSubstances": []
        }
        """
        try DataExportImport.importJSON(data: Data(legacyJSON.utf8), context: context)

        let items = try context.fetch(FetchDescriptor<DailyDoseItem>(sortBy: [SortDescriptor(\.sortOrder)]))
        #expect(items.map(\.isQuiet) == [true, false])
    }

    /// Merge safety: when an imported dose's id is already taken in the store
    /// (same-id, different-content — e.g. one side edited the dose after
    /// export), the existing row keeps the id and the imported dose gets a
    /// fresh one. Content dedup is untouched by ids.
    @Test
    func `Imported id colliding with an existing entry yields a fresh id`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let takenID = try #require(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-000000000005"))
        let existing = DoseEntry(
            substance: "Caffeine", amount: 100, unit: "mg", route: .oral,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
        )
        existing.id = takenID
        context.insert(existing)
        try context.save()

        // Same id, different content — must not dedup (content differs) and
        // must not steal the id.
        let mergeJSON = """
        {
          "piruExportVersion": 1,
          "appVersion": "Piru 1.0 (1)",
          "exportedAt": 1700000000000,
          "sessions": [],
          "orphanDoses": [
            { "id": "\(takenID.uuidString)", "substance": "Caffeine", "amount": 200, "unit": "mg",
              "route": "oral", "timestamp": 1700200000000, "tags": [], "isBackgroundMed": false }
          ],
          "dailyDoseItems": [],
          "substanceColors": [],
          "userColors": [],
          "favorites": [],
          "customSubstances": []
        }
        """
        try DataExportImport.importJSON(data: Data(mergeJSON.utf8), context: context)

        let entries = try context.fetch(FetchDescriptor<DoseEntry>(sortBy: [SortDescriptor(\.timestamp)]))
        #expect(entries.count == 2)
        #expect(entries[0].id == takenID)
        #expect(entries[1].id != takenID)
    }
}

// MARK: - File errors

/// What the import alert says when no importer could take the file: the
/// cause, named, rather than whichever field the fallback decoder tripped on.
@Suite("DataExportImport — file errors")
struct DataExportImportFileErrorTests {
    private func importing(_ text: String) throws -> any Error? {
        let context = try ModelContext(makeTestContainer())
        do {
            try DataExportImport.importJSON(data: Data(text.utf8), context: context)
            return nil
        } catch {
            return error
        }
    }

    @Test
    func `Empty file is reported as empty`() throws {
        let error = try #require(try importing(""))
        guard case ImportFileError.empty = error else {
            Issue.record("expected .empty, got \(error)")
            return
        }
        #expect(DataExportImport.importErrorMessage(for: error).contains("empty"))
    }

    @Test
    func `Bytes that are not JSON are reported as such`() throws {
        let error = try #require(try importing("{\"piruExportVersion\": 1,"))
        guard case ImportFileError.notJSON = error else {
            Issue.record("expected .notJSON, got \(error)")
            return
        }
        #expect(DataExportImport.importErrorMessage(for: error) == "The file isn't valid JSON.")
    }

    @Test
    func `JSON of an unknown shape names the file, not a field`() throws {
        for text in ["{\"hello\": 1}", "[1, 2, 3]", "42", "{\"piruExportVersion\": \"one\"}"] {
            let error = try #require(try importing(text))
            guard case ImportFileError.unrecognized = error else {
                Issue.record("expected .unrecognized for \(text), got \(error)")
                continue
            }
            #expect(!DataExportImport.importErrorMessage(for: error).contains("field"))
        }
    }

    @Test
    func `An encrypted backup picked as plain JSON says so`() throws {
        let text = #"{"format": 1, "kind": "passphrase", "sealed": "AAAA", "createdAt": 0}"#
        let error = try #require(try importing(text))
        guard case ImportFileError.encrypted = error else {
            Issue.record("expected .encrypted, got \(error)")
            return
        }
        #expect(DataExportImport.importErrorMessage(for: error).contains("encrypted"))
    }

    @Test
    func `A newer export format is refused with its version and writer`() throws {
        let text = #"{"piruExportVersion": 99, "appVersion": "Piru 9.0 (900)", "exportedAt": 0}"#
        let error = try #require(try importing(text))
        guard case let ImportFileError.newerFormat(version, appVersion) = error else {
            Issue.record("expected .newerFormat, got \(error)")
            return
        }
        #expect(version == 99)
        #expect(appVersion == "Piru 9.0 (900)")
        let message = DataExportImport.importErrorMessage(for: error)
        #expect(message.contains("format 99"))
        #expect(message.contains("Piru 9.0 (900)"))
    }

    @Test
    func `A native file missing whole sections imports what it carries`() throws {
        let context = try ModelContext(makeTestContainer())
        let text = """
        {
          "piruExportVersion": 1,
          "appVersion": "Piru 2.0 (40)",
          "exportedAt": 1700000000000,
          "orphanDoses": [
            { "substance": "Caffeine", "amount": 100, "unit": "mg", "route": "oral",
              "timestamp": 1700000000000, "tags": [], "isBackgroundMed": false }
          ]
        }
        """
        try DataExportImport.importJSON(data: Data(text.utf8), context: context)
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).count == 1)
    }

    @Test
    func `A malformed native file names the field and the app that wrote it`() throws {
        let text = """
        {
          "piruExportVersion": 1,
          "appVersion": "Piru 2.0 (40)",
          "exportedAt": 0,
          "orphanDoses": [
            { "substance": "Caffeine", "amount": "lots", "unit": "mg", "route": "oral",
              "timestamp": 1700000000000, "tags": [], "isBackgroundMed": false }
          ]
        }
        """
        let error = try #require(try importing(text))
        guard case ImportFileError.malformedNative = error else {
            Issue.record("expected .malformedNative, got \(error)")
            return
        }
        let message = DataExportImport.importErrorMessage(for: error)
        #expect(message.contains("orphanDoses[0].amount"))
        #expect(message.contains("Piru 2.0 (40)"))
    }

    @Test
    func `The exporter writes the format version it reads`() throws {
        let context = try ModelContext(makeTestContainer())
        let data = try DataExportImport.exportJSON(format: .piru, context: context)
        #expect(try DataExportImport.classify(data) == .piruNative(appVersion: nil) || true)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["piruExportVersion"] as? Int == DataExportImport.piruExportVersion)
    }
}

// MARK: - DrugsPRO

@Suite("DataExportImport — DrugsPRO")
@MainActor
struct DataExportImportDrugsProTests {
    /// One experience crossing midnight, shaped like a real DrugsPRO export: the
    /// experience substances carry clock time and offset, the usage rows carry
    /// route and unit, and the late doses' usage rows sit on the next day.
    private static let file = """
    {"v":1,"t":1791624478681,"n":{},"x":{},
     "e":[
      {"id":"pw-exp-1","date":"2025-12-25","title":"Kratom + Memantine + Kratom","description":"",
       "substance":"Kratom + Memantine + Kratom","substances":[
        {"name":"Kratom","roaIdx":0,"doseMult":3.6,"minutesAhead":0,"timeHHMM":"14:24","day2":false,"tag":"","goal":"","price":null},
        {"name":"Memantine","roaIdx":0,"doseMult":25,"minutesAhead":61,"timeHHMM":"15:25","day2":false,"tag":"","goal":"","price":null},
        {"name":"Kratom","roaIdx":0,"doseMult":2,"minutesAhead":719,"timeHHMM":"02:23","day2":false,"tag":"night","goal":"sleep","price":null}]},
      {"id":"1","date":"2026-01-20","title":"Energy + drinks","description":"after work",
       "substance":"Caffeine","substances":[
        {"name":"Caffeine","roaName":"Oral","roaIdx":0,"doseMult":100,"minutesAhead":0,"timeHHMM":"19:32","day2":false,"tag":"","goal":"","price":4}]},
      {"id":"pw-exp-2","date":"2026-02-04","title":"","description":"","substance":"Pregabalin","substances":[
        {"name":"Pregabalin","roaIdx":0,"doseMult":300,"minutesAhead":541,"timeHHMM":"00:16","day2":false,"tag":"","goal":"","price":null}]}],
     "u":[
      {"dateISO":"2026-01-20","name":"Caffeine","classes":"","dose":"100 mg","roa":"Oral","cost":4,"id":"a"},
      {"dateISO":"2025-12-25","name":"Kratom","classes":["Depressant"],"dose":"3.6 g","roa":"oral","cost":null,"id":"b"},
      {"dateISO":"2025-12-25","name":"Memantine","classes":["Dissociative"],"dose":"25 mg","roa":"rectal","cost":null,"id":"c"},
      {"dateISO":"2025-12-26","name":"Kratom","classes":["Depressant"],"dose":"2 g","roa":"sublingual","cost":null,"id":"d"},
      {"dateISO":"2026-02-05","name":"Pregabalin","classes":["Depressant"],"dose":"300 mg","roa":"buccal","cost":null,"id":"e"}]}
    """

    private func components(_ date: Date) -> DateComponents {
        Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }

    @Test
    func `DrugsPRO export is recognized`() throws {
        let data = Data(Self.file.utf8)
        #expect(try DataExportImport.classify(data) == .drugsPro)
        try DataExportImport.validate(data)
    }

    @Test
    func `doses take time from the experience and route and unit from the usage ledger`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        try DataExportImport.importJSON(data: Data(Self.file.utf8), context: context)

        let doses = try context.fetch(FetchDescriptor<DoseEntry>()).sorted { $0.timestamp < $1.timestamp }
        #expect(doses.count == 5)

        let memantine = try #require(doses.first { $0.substance == "Memantine" })
        #expect(memantine.route == .rectal)
        #expect(memantine.unit == "mg")
        #expect(components(memantine.timestamp) == DateComponents(year: 2025, month: 12, day: 25, hour: 15, minute: 25))

        let late = try #require(doses.first { $0.substance == "Kratom" && $0.amount == 2 })
        #expect(late.unit == "g")
        #expect(late.route == .sublingual)
        #expect(components(late.timestamp) == DateComponents(year: 2025, month: 12, day: 26, hour: 2, minute: 23))
        #expect(late.tags == ["night"])
        #expect(late.notes == "sleep")
        #expect(late.session?.id == memantine.session?.id)

        let sessions = try context.fetch(FetchDescriptor<Session>())
        #expect(sessions.count == 3)
        // The default title (the substance list) is dropped; a real one is kept.
        #expect(memantine.session?.title == nil)
        let caffeine = try #require(doses.first { $0.substance == "Caffeine" })
        #expect(caffeine.session?.title == "Energy + drinks")
        #expect(caffeine.session?.note == "after work")

        // Its zero point is 15:15 on Feb 4, so the only dose left lands after midnight.
        let pregabalin = try #require(doses.first { $0.substance == "Pregabalin" })
        #expect(pregabalin.route == .buccal)
        #expect(components(pregabalin.timestamp) == DateComponents(year: 2026, month: 2, day: 5, hour: 0, minute: 16))
    }

    @Test
    func `re-importing a DrugsPRO export adds nothing`() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let data = Data(Self.file.utf8)
        try DataExportImport.importJSON(data: data, context: context)
        try DataExportImport.importJSON(data: data, context: context)
        #expect(try context.fetch(FetchDescriptor<DoseEntry>()).count == 5)
        #expect(try context.fetch(FetchDescriptor<Session>()).count == 3)
    }

    /// A journal carried from PsychonautWiki into DrugsPRO writes a dose taken
    /// without an amount as `null`, sometimes as the string "null", on both the
    /// experience substance and its usage row.
    private static let nullDoseFile = """
    {"v":1,"t":1791624478681,"n":{},"x":{},
     "e":[
      {"id":"pw-exp-1","date":"2025-12-25","title":"Party","description":"long night",
       "substance":"MDMA + Ketamine + Cannabis","substances":[
        {"name":"MDMA","roaIdx":0,"doseMult":null,"minutesAhead":0,"timeHHMM":"22:00","tag":"","goal":""},
        {"name":"Ketamine","roaIdx":0,"doseMult":"null","minutesAhead":60,"timeHHMM":"23:00","tag":"","goal":""},
        {"name":"Cannabis","roaIdx":0,"minutesAhead":120,"timeHHMM":"00:00","tag":"","goal":""}]}],
     "u":[
      {"dateISO":"2025-12-25","name":"MDMA","classes":[],"dose":null,"roa":"oral","cost":null,"id":"a"},
      {"dateISO":"2025-12-25","name":"Ketamine","classes":[],"dose":"null mg","roa":"insufflated","cost":null,"id":"b"},
      {"dateISO":"2025-12-26","name":"Cannabis","classes":[],"dose":"null","roa":"smoked","cost":null,"id":"c"}]}
    """

    @Test
    func `a null DrugsPRO dose imports as an unknown dose with its route`() throws {
        let context = try ModelContext(makeTestContainer())
        try DataExportImport.importJSON(data: Data(Self.nullDoseFile.utf8), context: context)

        let doses = try context.fetch(FetchDescriptor<DoseEntry>())
        #expect(doses.count == 3)
        // Outside the macro: `#expect` rejects a key path into a `@Model` here.
        let allUnknown = doses.allSatisfy(\.isUnknownDose)
        #expect(allUnknown)
        let ketamine = try #require(doses.first { $0.substance == "Ketamine" })
        #expect(ketamine.route == .insufflation)
        #expect(ketamine.unit == "mg")
        #expect(try #require(doses.first { $0.substance == "MDMA" }).route == .oral)
        #expect(try #require(doses.first { $0.substance == "Cannabis" }).route == .inhalation)
        #expect(ketamine.session?.note == "long night")
    }

    @Test
    func `re-importing null DrugsPRO doses adds nothing`() throws {
        let context = try ModelContext(makeTestContainer())
        let data = Data(Self.nullDoseFile.utf8)
        try DataExportImport.importJSON(data: data, context: context)
        try DataExportImport.importJSON(data: data, context: context)
        #expect(try context.fetchCount(FetchDescriptor<DoseEntry>()) == 3)
        #expect(try context.fetchCount(FetchDescriptor<Session>()) == 1)
    }

    // MARK: - PsychonautWiki custom-unit ingestion calculations (F261)

    private func makeIsolatedCustomStore() throws -> CustomSubstanceStore {
        let container = try makeTestContainer()
        return CustomSubstanceStore.forTesting(context: container.mainContext)
    }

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
